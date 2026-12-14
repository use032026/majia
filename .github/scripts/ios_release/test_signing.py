"""Synthetic PKCS#12 and CMS fixtures. Never access a developer account or keychain."""

import base64
import copy
import hashlib
import os
import plistlib
import subprocess
import tempfile
import unittest
from datetime import datetime, timedelta
from pathlib import Path
from unittest.mock import patch

from ios_release import signing


TEAM = "XY12345678"
BUNDLE = "org.example.launch"
KEY_ID = "KEY1234567"
ISSUER = "abcdefab-1234-1234-1234-123456789abc"
PASSWORD = b" example=pass! "
VARIABLES = (f"APPLE_TEAM_ID={TEAM}\nIOS_BUNDLE_ID={BUNDLE}\nIOS_SCHEME=\n"
             f"ASC_KEY_ID={KEY_ID}\nASC_ISSUER_ID={ISSUER}\nASC_APP_ID=1234567890\n"
             "APP_NAME=Example\nIGNORED=ignored\n")


def openssl(*args, data=b""):
    return subprocess.run([signing._openssl(), *args], input=data, capture_output=True,
                          check=True, timeout=20).stdout


class SigningTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        base = Path(temp.name).resolve()
        cls.key, cls.cert = str(base / "fake.key"), str(base / "fake.crt")
        openssl("req", "-newkey", "rsa:2048",
                "-noenc", "-x509", "-days", "7", "-keyout", cls.key, "-out", cls.cert,
                "-subj", f"/CN=Apple Distribution: Example ({TEAM})/OU={TEAM}/O=Example")
        cls.der = openssl("x509", "-in", cls.cert, "-outform", "DER")
        cls.p12 = openssl("pkcs12", "-export", "-legacy", "-in", cls.cert, "-inkey", cls.key,
                          "-passout", "stdin", data=PASSWORD + b"\n")
        cls.p8 = openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256")
        cls.profile = {
            "TeamIdentifier": [TEAM], "ApplicationIdentifierPrefix": [TEAM],
            "Platform": ["iOS"], "DeveloperCertificates": [cls.der],
            "CreationDate": datetime.utcnow() - timedelta(hours=1),
            "ExpirationDate": datetime.utcnow() + timedelta(days=1),
            "Entitlements": {"application-identifier": f"{TEAM}.{BUNDLE}",
                             "com.apple.developer.team-identifier": TEAM,
                             "get-task-allow": False, "beta-reports-active": True},
        }
        cls.cms = cls.sign_profile(cls.profile)

    @classmethod
    def sign_profile(cls, profile):
        return openssl("cms", "-sign", "-binary", "-nodetach", "-outform", "DER",
                       "-signer", cls.cert, "-inkey", cls.key, data=plistlib.dumps(profile))

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.root = self.base / "Example"
        for name in ("ci", "keys/asc", "profiles", "signing"):
            (self.root / name).mkdir(parents=True)
        self.env = self.root / "ci/variables.env"
        self.env.write_text(VARIABLES)
        self.password = self.root / "ci/IOS_DISTRIBUTION_P12_PASSWORD.txt"
        self.password.write_bytes(PASSWORD + b"\r\n")
        self.p12file = self.root / "signing/distribution.p12"
        self.p12file.write_bytes(self.p12)
        self.provision = self.root / "profiles/appstore.mobileprovision"
        self.provision.write_bytes(self.cms)
        self.asc = self.root / f"keys/asc/AuthKey_{KEY_ID}.p8"
        self.asc.write_bytes(self.p8)

    def load(self, upload=True):
        return signing.load_signing(self.root, BUNDLE, "Runner", upload)

    def test_originals_only_and_checked_copies(self):
        result = self.load()
        self.assertEqual(result.variables, {
            "APPLE_TEAM_ID": TEAM, "IOS_BUNDLE_ID": BUNDLE, "IOS_SCHEME": "Runner",
            "ASC_KEY_ID": KEY_ID, "ASC_ISSUER_ID": ISSUER,
        })
        self.assertEqual(result.app_id, "1234567890")
        self.assertEqual(result.certificate_sha256, hashlib.sha256(self.der).hexdigest())
        self.assertEqual(result.profile_sha256, hashlib.sha256(self.cms).hexdigest())
        self.assertEqual(result.secrets, {
            "IOS_DISTRIBUTION_P12_BASE64": base64.b64encode(self.p12),
            "IOS_DISTRIBUTION_P12_PASSWORD": PASSWORD,
            "IOS_APPSTORE_PROFILE_BASE64": base64.b64encode(self.cms), "ASC_API_KEY_P8": self.p8,
        })
        self.assertNotIn(PASSWORD.decode(), repr(result))
        self.assertNotIn(KEY_ID, repr(result))
        (self.root / "signing/distribution.cer").write_bytes(self.der)
        for key, data in (("IOS_DISTRIBUTION_P12_BASE64", self.p12),
                          ("IOS_APPSTORE_PROFILE_BASE64", self.cms)):
            (self.root / f"ci/{key}.txt").write_bytes(base64.encodebytes(data))
        self.assertEqual(self.load(), result)

    def test_no_upload_only_reads_signing_material(self):
        self.env.write_text(f"APPLE_TEAM_ID={TEAM}\nIOS_BUNDLE_ID={BUNDLE}\nASC_KEY_ID=invalid\n")
        self.asc.unlink()
        self.asc.symlink_to(self.base / "missing")
        result = self.load(False)
        self.assertEqual(len(result.variables), 3)
        self.assertEqual(len(result.secrets), 3)
        self.assertEqual(result.app_id, "")
        self.assertNotIn("ASC_API_KEY_P8", result.secrets)

    def test_app_id_optional_and_legacy_prefix_bound_to_profile(self):
        self.env.write_text(VARIABLES.replace("ASC_APP_ID=1234567890", ""))
        profile = copy.deepcopy(self.profile)
        app_identifier = f"OLDTEAM123.{BUNDLE}"
        profile["Entitlements"]["application-identifier"] = app_identifier
        with self.assertRaisesRegex(RuntimeError, "IOS_BUNDLE_ID"):
            signing.validate_profile(profile, self.der, TEAM, BUNDLE)
        profile["ApplicationIdentifierPrefix"] = ["OLDTEAM123"]
        self.assertEqual(signing.validate_profile(profile, self.der, TEAM, BUNDLE), app_identifier)
        self.provision.write_bytes(self.sign_profile(profile))
        self.assertEqual(self.load().app_id, "")

    def test_missing_items_together_without_apns_fallback(self):
        (self.root / "keys/apns").mkdir()
        self.asc.rename(self.root / "keys/apns" / self.asc.name)
        self.password.unlink()
        self.provision.unlink()
        self.p12file.unlink()
        self.env.write_text(f"ASC_KEY_ID={KEY_ID}\n")
        with self.assertRaises(RuntimeError) as exc:
            self.load()
        for field in ("APPLE_TEAM_ID", "IOS_BUNDLE_ID", "ASC_ISSUER_ID", "ASC_API_KEY_P8",
                      "IOS_DISTRIBUTION_P12_PASSWORD", "distribution.p12", "appstore.mobileprovision"):
            self.assertIn(field, str(exc.exception))
        self.assertNotIn(KEY_ID, str(exc.exception))

    def test_env_rejects_wrong_identity_invalid_id_and_duplicate_values(self):
        for original, changed in ((BUNDLE, "com.other.app"), (TEAM, "ZX12345678"),
                                  ("IOS_SCHEME=", "IOS_SCHEME=Different"),
                                  (KEY_ID, "../../../../outside"), (ISSUER, "bad-id"),
                                  ("1234567890", "not-a-number"),
                                  ("IGNORED=ignored", f"ASC_KEY_ID={KEY_ID}")):
            with self.subTest(original=original), self.assertRaises(RuntimeError):
                self.env.write_text(VARIABLES.replace(original, changed))
                self.load()

    def test_rejects_symlinked_directory_files_and_hard_links(self):
        old = self.root / "keys/asc"
        old.rename(self.base / "outside")
        old.symlink_to(self.base / "outside")
        with self.assertRaisesRegex(RuntimeError, "链接"):
            self.load()
        self.password.rename(self.base / "outside.txt")
        self.password.symlink_to(self.base / "outside.txt")
        with self.assertRaisesRegex(RuntimeError, "链接"):
            self.load(False)
        self.password.unlink()
        os.link(self.base / "outside.txt", self.password)
        with self.assertRaisesRegex(RuntimeError, "链接"):
            self.load(False)
        alias = self.base / "alias"
        alias.symlink_to(self.root)
        with self.assertRaisesRegex(RuntimeError, "链接"):
            signing.load_signing(alias, BUNDLE, "Runner", False)

    def test_wrong_password_is_redacted_and_never_passed_as_an_argument(self):
        bad = b"do-not-log-this-secret"
        self.password.write_bytes(bad)
        with patch.object(subprocess, "run", wraps=subprocess.run) as run:
            with self.assertRaisesRegex(RuntimeError, "口令") as exc:
                self.load()
        self.assertNotIn(bad.decode(), str(exc.exception))
        for call in run.call_args_list:
            self.assertNotIn(bad.decode(), str(call.args))
            self.assertNotIn("env", call.kwargs)

    def test_invalid_base64_copies_or_cer(self):
        for name in ("ci/IOS_DISTRIBUTION_P12_BASE64.txt", "ci/IOS_APPSTORE_PROFILE_BASE64.txt",
                     "signing/distribution.cer"):
            path = self.root / name
            path.write_bytes(b"YWJj")
            with self.subTest(name=name), self.assertRaises(RuntimeError):
                self.load()
            path.unlink()

    def test_private_key_must_match_distribution_certificate(self):
        # pkcs12 -export refuses to create this malformed pair. Substitute its unpacked form.
        run = signing._run

        def unpack(data, error, *args, **kwargs):
            if args[0] == "pkcs12":
                return Path(self.cert).read_bytes() + self.p8
            return run(data, error, *args, **kwargs)

        with patch.object(signing, "_run", side_effect=unpack):
            with self.assertRaisesRegex(RuntimeError, "证书与私钥"):
                self.load()

    def test_rejects_wrong_or_malformed_asc_key(self):
        for key in (b"not-a-key", self.p8 * 2,
                    openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-384")):
            self.asc.write_bytes(key)
            with self.assertRaisesRegex(RuntimeError, "P-256"):
                self.load()
        self.asc.rename(self.asc.with_name("AuthKey_OTHER12345.p8"))
        with self.assertRaisesRegex(RuntimeError, "ASC_API_KEY_P8"):
            self.load()

    def test_profile_signature_and_eligibility(self):
        self.provision.write_bytes(self.cms.replace(BUNDLE.encode(), b"net.example.launch"))
        with self.assertRaisesRegex(RuntimeError, "CMS"):
            self.load()
        for key, value in (("TeamIdentifier", ["ZX12345678"]), ("Platform", ["macOS"]),
                           ("DeveloperCertificates", [b"other"]), ("ProvisionedDevices", []),
                           ("ProvisionsAllDevices", True), ("beta-reports-active", False),
                           ("get-task-allow", True), ("application-identifier", f"{TEAM}.*"),
                           ("ExpirationDate", datetime.utcnow() - timedelta(days=1)),
                           ("CreationDate", datetime.utcnow() + timedelta(hours=1))):
            profile = copy.deepcopy(self.profile)
            container = profile["Entitlements"] if key in profile["Entitlements"] else profile
            container[key] = value
            self.provision.write_bytes(self.sign_profile(profile))
            with self.subTest(key=key), self.assertRaises(RuntimeError):
                self.load()

    def test_certificate_expiry(self):
        with patch.object(signing, "datetime", wraps=datetime) as clock:
            clock.utcnow.return_value = datetime.utcnow() + timedelta(days=10)
            with self.assertRaisesRegex(RuntimeError, "分发证书已过期"):
                self.load()


if __name__ == "__main__":
    unittest.main()
