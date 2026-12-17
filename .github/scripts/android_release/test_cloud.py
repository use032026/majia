"""Offline checks for repository secrets, dispatch provenance and downloads."""
import hashlib
import io
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import Mock, call, patch

from android_release import cloud


class ActionsTests(unittest.TestCase):
    def setUp(self):
        self.actions = cloud.Actions("sample/repo")
        fake = patch.object(cloud, "gh")
        self.gh = fake.start()
        self.addCleanup(fake.stop)
        quiet = patch.object(cloud, "print", create=True)
        quiet.start()
        self.addCleanup(quiet.stop)

    def test_paginated_secrets_and_fill_only_missing(self):
        keys = sorted(cloud.secret_names("DEMO"))
        first = [{"name": n} for n in keys[:2]] + [{"name": f"OTHER_{n}"} for n in range(98)]
        self.actions.api = Mock(side_effect=[
            {"total_count": 101, "secrets": first},
            {"total_count": 101, "secrets": [{"name": keys[2]}]},
        ])
        missing = self.actions.missing("DEMO")
        self.assertEqual(missing, {keys[3]})
        self.assertEqual(self.actions.api.call_args_list,
                         [call(f"actions/secrets?per_page=100&page={page}") for page in (1, 2)])
        signing = Mock()
        signing.secrets.return_value = {k: b"synthetic" for k in keys}
        self.actions.missing = Mock(side_effect=[set(), missing, set()])
        with self.assertRaises(ValueError):  # A different process already supplied the missing value.
            self.actions.configure("DEMO", signing, missing)
        self.gh.assert_not_called()
        self.actions.configure("DEMO", signing, missing)
        self.gh.assert_called_once_with("secret", "set", keys[3], "--repo", "sample/repo",
                                       "--app", "actions", data=b"synthetic")

    def test_one_signed_dispatch(self):
        self.gh.return_value = (self.actions.url + "42\n").encode()
        self.assertEqual(self.actions.dispatch("demo", "1.2.3", 5), 42)
        self.gh.assert_called_once_with(
            "workflow", "run", "android-package.yml", "--repo", "sample/repo", "--ref", "main",
            "-f", "app=demo", "-f", "artifact=appbundle", "-f", "version_name=1.2.3",
            "-f", "build_number=5", "-f", "sign_release=true")

    def test_ambiguous_dispatch_never_retried(self):
        url = self.actions.url
        for result in (b"", b"https://github.com/other/repo/actions/runs/9",
                       f"{url}42\n{url}43".encode(), subprocess.TimeoutExpired("gh", 60)):
            with self.subTest(result=result):
                self.gh.reset_mock()
                self.gh.side_effect = [result]
                with self.assertRaisesRegex(ValueError, "resume"):
                    self.actions.dispatch("demo", "1.0.0", 1)
                self.gh.assert_called_once()

    def test_run_and_attempt_must_match(self):
        run = dict(id=42, path=".github/workflows/android-package.yml", event="workflow_dispatch",
                   head_branch="main", head_sha="abc", status="completed", conclusion="success",
                   run_number=5, run_attempt=2)
        for change in (dict(id=43), dict(event="push"), dict(path="other.yml"),
                       dict(head_branch="dev"), dict(head_sha="def"), dict(conclusion="failure")):
            with self.subTest(change=change):
                self.actions.api = Mock(return_value={**run, **change})
                with self.assertRaises(ValueError):
                    self.actions.wait(42, "demo", "abc")
                self.actions.api.assert_called_once_with("actions/runs/42")
        steps = [dict(name=s, conclusion="success") for s in (
            "Materialize app-specific signing credentials", "Build release Android App Bundle",
            "Retain Android package")]
        job = dict(name="Package demo", conclusion="success", steps=steps)
        artifact = dict(name="demo-appbundle-5", expired=False, id=99)
        for item, artifacts in ((dict(job, name="Package other"), [artifact]),
                                (dict(job, steps=steps[1:]), [artifact]),
                                (job, [dict(artifact, expired=True)]), (job, [artifact, artifact])):
            self.actions.api = Mock(side_effect=[run, {"jobs": [item]}, {"artifacts": artifacts}])
            with self.assertRaises(ValueError):
                self.actions.wait(42, "demo", "abc")
        self.actions.api = Mock(side_effect=[run, {"jobs": [job]}, {"artifacts": [artifact]}])
        self.assertEqual(self.actions.wait(42, "demo", "abc"), (run, artifact))
        self.actions.api.assert_any_call("actions/runs/42/attempts/2/jobs")

    def test_download_binary_ranges_without_changing_json_requests(self):
        flag = "--allow-escape-sequences"
        endpoint = "repos/sample/repo/actions/artifacts/99/zip"
        chunk = 4 * 1024**2
        payload = b"x" * chunk + b"\x00\xff\x1b[31m"
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, "w") as zipped:
            zipped.writestr("app-release.aab", payload)
        raw = stream.getvalue()
        item = dict(id=99, size_in_bytes=len(raw), digest="sha256:" + hashlib.sha256(raw).hexdigest())

        def respond(*args, timeout=60):
            if args == ("api", "--help"):
                return b"  --allow-escape-sequences   Allow printing terminal escape sequences"
            if args == ("api", "repos/sample/repo/branches/main"):
                return b'{"commit":{"sha":"abc"}}'
            self.assertEqual(args[:2], ("api", endpoint))
            header = args[args.index("-H") + 1]
            start, end = map(int, header.removeprefix("Range: bytes=").split("-"))
            data = raw[start:end + 1]
            if b"\x1b[" in data and flag not in args:
                raise ValueError("the response contains terminal escape sequences")
            return data

        self.gh.side_effect = respond
        with tempfile.TemporaryDirectory() as temp, patch.object(cloud.time, "sleep"):
            output = Path(temp) / "verified.aab"
            self.actions.download(item, output)
            self.assertEqual(output.read_bytes(), payload)
        self.assertEqual(self.actions.main_sha(), "abc")
        self.assertCountEqual(self.gh.call_args_list, [
            call("api", "--help"),
            call("api", endpoint, flag, "-H", f"Range: bytes=0-{chunk - 1}", timeout=240),
            call("api", endpoint, flag, "-H", f"Range: bytes={chunk}-{len(raw) - 1}", timeout=240),
            call("api", "repos/sample/repo/branches/main", timeout=45),
        ])

    def test_truncated_range_never_writes_aab(self):
        self.gh.side_effect = [b"--allow-escape-sequences", b"ab"]
        item = dict(id=99, size_in_bytes=3, digest="sha256:" + hashlib.sha256(b"abc").hexdigest())
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp) / "verified.aab"
            with self.assertRaisesRegex(ValueError, "分段大小"):
                self.actions.download(item, output)
            self.assertFalse(output.exists())

    def test_legacy_gh_checks_digest_and_single_aab(self):
        self.gh.return_value = b"Usage: gh api"

        def archive(*names):
            stream = io.BytesIO()
            with zipfile.ZipFile(stream, "w") as zipped:
                for name in names:
                    zipped.writestr(name, b"payload")
            raw = stream.getvalue()
            self.actions.get = Mock(return_value=raw)
            return dict(id=99, size_in_bytes=len(raw), digest="sha256:" + hashlib.sha256(raw).hexdigest())

        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp) / "verified.aab"
            for names in ((), ("app-release.apk",), ("app-release.aab", "extra.aab")):
                with self.assertRaises(ValueError):
                    self.actions.download(archive(*names), output)
            valid = archive("bundle/release/app-release.aab")
            with self.assertRaises(ValueError):
                self.actions.download(dict(valid, digest="sha256:" + "0" * 64), output)
            self.assertFalse(output.exists())
            self.actions.download(valid, output)
            self.assertEqual(output.read_bytes(), b"payload")
            self.actions.get.assert_called_with("actions/artifacts/99/zip", "-H",
                                                f"Range: bytes=0-{valid['size_in_bytes'] - 1}", timeout=240)
            self.gh.assert_called_once_with("api", "--help")
