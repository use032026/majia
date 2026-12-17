"""Exercise the release driver with an isolated Git repository and fake external writes."""
import contextlib
import io
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from android_release import cli, repository
from android_release.project import REGISTRY, WORKFLOW, inspect_project
from android_release.test_project import APP, BUILD, FLOW, GRADLE, MANIFEST


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.git("init", "-b", "main", "-q")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "user.name", "Test")
        self.git("config", "commit.gpgsign", "false")
        self.git("remote", "add", "origin", "https://github.com/use032026/majia.git")
        self.put(REGISTRY, '{"schema_version":1,"apps":{}}')
        self.put(WORKFLOW, FLOW)
        self.put(APP + "/pubspec.yaml", "version: 1.0.0+1\n")
        self.put(MANIFEST, '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
                           '<application android:label="Brand" /></manifest>')
        self.put(GRADLE, BUILD)
        self.git("add", "--", APP, REGISTRY, WORKFLOW)
        self.git("commit", "-qm", "initial")
        self.before = self.git("rev-parse", "HEAD")
        self.remote = self.before
        self.cloud = Mock()
        self.cloud.repo = "use032026/majia"
        self.cloud.main_sha.side_effect = lambda: self.remote
        self.cloud.api.return_value = {"state": "active"}
        self.cloud.missing.return_value = cli.secret_names("BRAND_APP")
        self.cloud.dispatch.return_value = 17
        self.signing = Mock(fingerprint="demo", certificate=b"public")
        self.output = io.StringIO()
        for target, value in [("Actions", self.cloud), ("load_signing", None), ("create_signing", self.signing),
                              ("check_tools", "1.18.1"), ("deliver", None)]:
            mock = patch.object(cli, target, return_value=value)
            mock.start()
            self.addCleanup(mock.stop)
        # Never open a network connection, even if a test publishes a commit.
        def fake_git(root, *args):
            if args[0] == "push":
                self.assertEqual(args[1:], ("origin", self.git("rev-parse", "HEAD") + ":refs/heads/main"))
                self.remote = args[2].split(":")[0]
                return ""
            return self.git(*args)
        git_patch = patch.object(repository, "git", side_effect=fake_git)
        git_patch.start()
        self.addCleanup(git_patch.stop)

    def put(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(data)

    def git(self, *args):
        return subprocess.check_output(["git", "--literal-pathspecs", *args], cwd=self.root).decode().rstrip("\n")

    def invoke(self, *args):
        with contextlib.redirect_stdout(self.output), contextlib.redirect_stderr(self.output):
            return cli.main(self.root, [APP, *args])

    def test_dry_run_never_writes_and_bootstrap_preserves_other_edits(self):
        self.put(APP + "/ios/README.md", "private draft")
        self.put(APP + "/lib/main.dart", "main() {}")
        self.put("other", "external")
        self.git("add", "--", APP + "/lib/main.dart", APP + "/ios/README.md", "other")
        initial = self.git("status", "--porcelain")
        self.assertEqual(self.invoke(), 2)
        self.assertEqual(self.git("status", "--porcelain"), initial)
        self.assertEqual(self.git("rev-parse", "HEAD"), self.before)
        cli.create_signing.assert_not_called()
        self.cloud.configure.assert_not_called()
        self.cloud.dispatch.assert_not_called()
        self.assertEqual(self.invoke("--bootstrap", "--version", "1.2.3+9"), 0, self.output.getvalue())
        self.assertNotEqual(self.remote, self.before)
        self.assertEqual(self.git("diff", "--cached", "--name-only").splitlines(), [APP + "/ios/README.md", "other"])
        self.assertEqual(self.git("show", "HEAD:" + APP + "/lib/main.dart"), "main() {}")
        self.assertFalse(inspect_project(self.root, APP).edits)
        cli.create_signing.assert_called_once()
        self.cloud.configure.assert_called_once_with("BRAND_APP", self.signing, self.cloud.missing.return_value)
        self.cloud.dispatch.assert_called_once_with("brand_app", "1.2.3", 9)
        self.assertEqual(cli.deliver.call_args.args[-1], self.remote)
        # An already configured app never rotates signing or makes an empty commit.
        cli.load_signing.return_value = self.signing
        self.cloud.missing.return_value = set()
        head = self.remote
        self.assertEqual(self.invoke("--build"), 0, self.output.getvalue())
        self.assertEqual(self.git("rev-parse", "HEAD"), head)
        cli.create_signing.assert_called_once()
        self.cloud.configure.assert_called_once()

    def test_partial_remote_credentials_never_generate_a_replacement(self):
        self.cloud.missing.return_value = {"BRAND_APP_ANDROID_KEY_PASSWORD"}
        self.assertEqual(self.invoke("--bootstrap"), 1)
        cli.create_signing.assert_not_called()
        self.cloud.configure.assert_not_called()
        self.cloud.dispatch.assert_not_called()
        self.assertEqual(self.git("rev-parse", "HEAD"), self.before)

    def test_new_app_does_not_implicitly_reuse_same_named_directory(self):
        cli.load_signing.return_value = self.signing
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.assertIn("--signing-dir", self.output.getvalue())
        self.cloud.configure.assert_not_called()
        self.cloud.dispatch.assert_not_called()
        self.assertEqual(self.git("rev-parse", "HEAD"), self.before)

    def test_read_only_probe_reports_other_issues_if_one_probe_fails(self):
        cli.load_signing.side_effect = ValueError("签名不完整")
        self.cloud.main_sha.side_effect = ValueError("无法读取远端")
        self.cloud.api.return_value = {"state": "disabled_manually"}
        self.assertEqual(self.invoke(), 2)
        for issue in ("签名不完整", "无法读取远端", "工作流未启用", "BRAND_APP_ANDROID_KEY_ALIAS"):
            self.assertIn(issue, self.output.getvalue())
        self.cloud.configure.assert_not_called()

    def test_ambiguous_push_requires_remote_sha(self):
        self.cloud.main_sha.side_effect = lambda: self.before
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.assertIn(self.git("rev-parse", "HEAD"), self.output.getvalue())
        self.cloud.configure.assert_not_called()
        cli.create_signing.assert_not_called()
        self.cloud.dispatch.assert_not_called()

    def test_refuses_unstaged_or_private_files_and_unrelated_commits(self):
        self.put(APP + "/lib/main.dart", "draft")
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.put(APP + "/android/key.properties", "test fixture")
        self.git("add", "--", APP)
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.git("rm", "-qf", "--", APP + "/android/key.properties")
        self.put("other", "unrelated")
        self.git("add", "--", "other")
        self.git("commit", "-qm", "another task")
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.assertEqual(self.remote, self.before)
        self.cloud.dispatch.assert_not_called()
        cli.create_signing.assert_not_called()

    def test_tracked_play_preview_does_not_exempt_outgoing_files_or_credentials(self):
        directory = APP + "/artifacts/google-play-listing/"
        preview = directory + "preview-spec.json"
        self.put(preview, '{"items":[]}')
        self.git("add", "--", preview)
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.git("commit", "-qm", "listing metadata")
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.remote = self.git("rev-parse", "HEAD")
        app = inspect_project(self.root, APP)
        self.assertEqual(repository.inspect_git(self.root, app, self.remote).issues, [])
        self.put(directory + "credentials.json", "{}")
        self.git("add", "--", directory)
        self.git("commit", "-qm", "unsafe credentials")
        self.remote = self.git("rev-parse", "HEAD")
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.cloud.configure.assert_not_called()
        self.cloud.dispatch.assert_not_called()

    def test_wrong_push_remote_never_reaches_secrets(self):
        self.git("remote", "set-url", "--push", "origin", "https://github.com/another/repo.git")
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.cloud.missing.assert_not_called()

    def test_resume_never_dispatches_or_writes_credentials(self):
        cli.load_signing.return_value = self.signing
        self.assertEqual(self.invoke("--resume", "3"), 0)
        self.cloud.dispatch.assert_not_called()
        self.cloud.configure.assert_not_called()
        self.assertEqual(cli.deliver.call_args.args[1], 3)

    def test_version_and_ref_drift_stop_before_writes(self):
        self.assertEqual(self.invoke("--bootstrap", "--version", "1.0.0+0"), 1)
        self.cloud.main_sha.side_effect = [self.before, "a" * 40]
        self.assertEqual(self.invoke("--bootstrap"), 1)
        self.assertEqual(self.git("rev-parse", "HEAD"), self.before)
        cli.create_signing.assert_not_called()
        self.cloud.dispatch.assert_not_called()
