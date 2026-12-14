import datetime
import hashlib
import plistlib
import stat
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from ios_release import verify


def write_zip(path, files):
    with zipfile.ZipFile(path, "w") as archive:
        for name, data in files.items():
            archive.writestr(name, data)
    return path


class ArtifactTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.dest = Path(temp.name) / "out"
        self.archive = Path(temp.name) / "artifact.zip"
        self.files = {
            "export/Runner.ipa": b"ipa", "ipa-inspection.json": b"{}", "build-metadata.json": b"{}",
            "dSYMs.zip": b"symbols", "logs/archive.log": b"log", "asc-status.json": b"{}",
        }

    def extract(self, status=False):
        return verify.extract_artifact(write_zip(self.archive, self.files), self.dest, status)

    def test_whitelist_and_idempotent_download(self):
        paths = self.extract()
        self.assertEqual(set(paths), {"ipa", "metadata", "inspection", "dsym"})
        self.assertEqual(paths["ipa"].read_bytes(), b"ipa")
        self.assertEqual(set(self.dest.iterdir()), set(paths.values()))
        self.assertEqual(paths, self.extract())
        self.assertEqual(self.extract(True), {"asc": self.dest / "asc-status.json"})
        self.files["export/Runner.ipa"] = b"different"
        with self.assertRaisesRegex(RuntimeError, "拒绝覆盖"):
            self.extract()
        self.assertEqual(paths["ipa"].read_bytes(), b"ipa")

    def test_conflict_does_not_publish_partial_files(self):
        self.dest.mkdir()
        (self.dest / "ipa-inspection.json").symlink_to(self.archive)
        with self.assertRaisesRegex(RuntimeError, "拒绝覆盖"):
            self.extract()
        self.assertEqual([p.name for p in self.dest.iterdir()], ["ipa-inspection.json"])

    def test_expected_structure(self):
        del self.files["dSYMs.zip"]
        self.assertNotIn("dsym", self.extract())
        self.files["export/Another.ipa"] = b"ipa"
        with self.assertRaisesRegex(RuntimeError, "唯一"):
            self.extract()
        del self.files["asc-status.json"]
        with self.assertRaisesRegex(RuntimeError, "asc-status"):
            self.extract(True)

    def test_reject_unsafe_members_even_in_ignored_directories(self):
        link = zipfile.ZipInfo("logs/symlink")
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        for name in ("../escape", "/abs", "a/../../file", "a\\b", "C:/dir", "a//b", "./a",
                     "a/./b", "export/runner.IPA", "a\nname", link):
            with self.subTest(member=name):
                self.files[name] = b"bad"
                with self.assertRaisesRegex(RuntimeError, "ZIP"):
                    self.extract()
                del self.files[name]
                self.assertFalse(self.dest.exists())
                self.assertFalse((self.dest.parent / "escape").exists())

    def test_bad_zip(self):
        self.archive.write_bytes(b"corrupt")
        with self.assertRaisesRegex(RuntimeError, "ZIP"):
            verify.extract_artifact(self.archive, self.dest)


class IpaTests(unittest.TestCase):
    bundle = "com.example.app"
    team = "A123456789"
    leaf = b"distribution-certificate"
    uuid = b"00000000-1111-2222-3333-444444444444"

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.ipa = root / "Runner.ipa"
        self.dsym = write_zip(root / "dSYMs.zip", {
            "dSYMs/Runner.app.dSYM/Contents/Resources/DWARF/Runner": b"symbols"
        })
        self.files = {}
        self.main = "Payload/Runner.app/"
        self.add_app(self.main, self.bundle)
        self.profile_changes = {}
        self.prefix = self.team
        self.arch = b"arm64"
        self.symbol_uuid = self.uuid
        tools = patch.object(verify, "_run", side_effect=self.tool)
        self.calls = tools.start()
        self.addCleanup(tools.stop)

    def add_app(self, path, identifier):
        self.files[path + "Info.plist"] = plistlib.dumps({
            "CFBundleIdentifier": identifier, "CFBundleShortVersionString": "1.0.0",
            "CFBundleVersion": "1", "CFBundleExecutable": "Runner", "DTPlatformName": "iphoneos",
        })
        self.files[path + "Runner"] = b"executable"
        self.files[path + "embedded.mobileprovision"] = identifier.encode()

    def tool(self, tool, *args):
        out = err = b""
        if tool == "security" or (tool == "codesign" and "-d" in args):
            app = args[-1].parent if tool == "security" else args[-1]
            identifier = (app / "embedded.mobileprovision").read_text()
            entitlements = {
                "application-identifier": self.prefix + "." + identifier,
                "com.apple.developer.team-identifier": self.team,
                "get-task-allow": False, "beta-reports-active": True,
            }
            if tool == "security":
                out = plistlib.dumps({
                    "TeamIdentifier": [self.team], "DeveloperCertificates": [self.leaf],
                    "Platform": ["iOS"], "ApplicationIdentifierPrefix": [self.prefix],
                    "CreationDate": datetime.datetime(2020, 1, 1),
                    "ExpirationDate": datetime.datetime(2100, 1, 1), "Entitlements": entitlements,
                    **self.profile_changes,
                })
            else:
                prefix = next(a.split("=", 1)[1] for a in args if str(a).startswith("--extract-certificates="))
                Path(prefix + "0").write_bytes(self.leaf)
                out = plistlib.dumps(entitlements)
                err = f"TeamIdentifier={self.team}\n".encode()
        elif tool == "lipo":
            out = self.arch
        elif tool == "dwarfdump":
            out = b"UUID: " + (self.symbol_uuid if args[-1].name == "symbols" else self.uuid) + b" (arm64)"
        else:
            self.assertEqual(tool, "codesign")
            self.assertTrue({"--verify", "--deep", "--strict"}.issubset(args))
        return subprocess.CompletedProcess(args, 0, out, err)

    def check(self, **options):
        write_zip(self.ipa, self.files)
        return verify.verify_ipa(self.ipa, self.bundle, "1.0.0", "1", **options)

    def test_multiple_targets_main_profile_and_symbols(self):
        self.add_app(self.main + "PlugIns/Widget.appex/", self.bundle + ".widget")
        report = self.check(
            team=self.team, dsym=self.dsym, certificate_sha256=hashlib.sha256(self.leaf).hexdigest(),
            profile_sha256=hashlib.sha256(self.bundle.encode()).hexdigest(),
        )
        self.assertEqual(report["bundles"], [self.bundle, self.bundle + ".widget"])
        self.assertEqual(report["dsym_uuid"], self.uuid.decode())
        self.assertEqual(report["ipa_sha256"], hashlib.sha256(self.ipa.read_bytes()).hexdigest())
        self.assertEqual(self.calls.call_args_list[0].args[:4], ("codesign", "--verify", "--deep", "--strict"))
        self.assertFalse(self.calls.call_args_list[0].args[-1].exists())

    def test_unsafe_ipa_rejected_before_tools(self):
        self.files["Payload/../escape"] = b"bad"
        with self.assertRaisesRegex(RuntimeError, "ZIP"):
            self.check()
        self.calls.assert_not_called()

    def test_credential_in_payload(self):
        self.files[self.main + "AuthKey.p8"] = b"fixture"
        with self.assertRaisesRegex(RuntimeError, "私钥"):
            self.check()
        self.calls.assert_not_called()

    def test_arm64_simulator_is_not_an_iphone_build(self):
        key = self.main + "Info.plist"
        info = plistlib.loads(self.files[key])
        info["DTPlatformName"] = "iphonesimulator"
        self.files[key] = plistlib.dumps(info)
        with self.assertRaisesRegex(RuntimeError, "真机包"):
            self.check()

    def test_bad_identity_pins_and_entitlements(self):
        for key in ("team", "certificate_sha256", "profile_sha256"):
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                self.check(**{key: "wrong"})
        for update in ({"ProvisionedDevices": []}, {"ProvisionsAllDevices": True},
                       {"ExpirationDate": datetime.datetime(2000, 1, 1)}, {"DeveloperCertificates": []},
                       {"Entitlements": {}}, {"TeamIdentifier": ["OTHER"]}):
            with self.subTest(field=list(update)), self.assertRaisesRegex(RuntimeError, "描述文件"):
                self.profile_changes = update
                self.check()

    def test_legacy_app_prefix_must_match_but_can_differ_from_team(self):
        self.prefix = "HISTORIC01"
        self.assertEqual(self.check()["team_id"], self.team)
        self.profile_changes = {"ApplicationIdentifierPrefix": [self.team]}
        with self.assertRaisesRegex(RuntimeError, "描述文件"):
            self.check()

    def test_inconsistent_version_or_identifier(self):
        self.add_app(self.main + "PlugIns/Widget.appex/", "com.example.other")
        with self.assertRaisesRegex(RuntimeError, "Bundle ID"):
            self.check()
        info = plistlib.loads(self.files[self.main + "Info.plist"])
        info["CFBundleVersion"] = "2"
        self.files[self.main + "Info.plist"] = plistlib.dumps(info)
        with self.assertRaisesRegex(RuntimeError, "构建号"):
            self.check()

    def test_wrong_architecture_or_symbols(self):
        self.symbol_uuid = self.uuid.replace(b"0", b"1")
        with self.assertRaisesRegex(RuntimeError, "UUID"):
            self.check(dsym=self.dsym)
        self.arch = b"x86_64"
        with self.assertRaisesRegex(RuntimeError, "arm64"):
            self.check()
