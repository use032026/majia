"""Dry-run and bootstrap end-to-end tests using disposable Git and simulated remote services."""
from pathlib import Path
import io
import shutil
import subprocess
import tempfile
import unittest
from contextlib import ExitStack, redirect_stdout
from unittest.mock import patch, Mock

from ios_release import asc, cli, delivery, repository
from ios_release.cloud import Environment
from ios_release.signing import Signing

ROOT = Path(__file__).resolve().parents[3]
KIT = Signing({"APPLE_TEAM_ID": "ABCDE12345", "IOS_SCHEME": "Runner", "IOS_BUNDLE_ID": "org.test.newapp",
               "ASC_KEY_ID": "1234567890", "ASC_ISSUER_ID": "00000000-0000-0000-0000-000000000000"},
              {k: b"synthetic" for k in ("IOS_APPSTORE_PROFILE_BASE64", "IOS_DISTRIBUTION_P12_PASSWORD",
                                        "IOS_DISTRIBUTION_P12_BASE64", "ASC_API_KEY_P8")}, "123", "", "")
READY = Environment(True, "main", KIT.variables, frozenset(KIT.secrets))
EMPTY = Environment(False, "new", {}, frozenset())


def inventory(uploads=(), builds=()):
    return dict(app={"bundle_id": "org.test.newapp", "id": "123"}, marketing_version="1.0.0",
                platform="IOS", build_uploads=list(uploads), prerelease_builds=list(builds))


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.output = stack.enter_context(redirect_stdout(io.StringIO()))
        self.root = Path(stack.enter_context(tempfile.TemporaryDirectory())).resolve()
        self.app = self.root / "apps/newapp"
        self.workflow = self.root / ".github/workflows/newapp-ios-release.yml"
        self.workflow.parent.mkdir(parents=True)
        template = ".github/workflows/langpack-ios-release.yml"
        shutil.copy(ROOT / template, self.root / template)
        for name in repository.REQUIRED + ("ios/Podfile", "ios/Podfile.lock",
                                           "ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme"):
            source = ROOT / "apps/langpack" / name
            path = self.app / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(source.read_bytes().replace(b"com.trafx.lite", b"org.test.newapp").replace(b"TRAFX", b"NewApp"))
        self.git("init", "-b", "main")
        self.git("config", "user.name", "Isolated test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "commit.gpgsign", "false")
        self.git("config", "core.hooksPath", "/dev/null")
        self.git("add", "-f", "--", "apps", ".github")
        self.git("commit", "-m", "fixture")
        self.remote = self.git("rev-parse", "HEAD")
        self.cloud = Mock()
        self.cloud.main_sha.side_effect = lambda: self.remote
        self.state = EMPTY
        self.cloud.environment.side_effect = lambda _: self.state
        self.cloud.configure.side_effect = self.configure
        self.cloud.dispatch.return_value = 12345
        self.pushes = []
        real_git = repository.git

        def safe_git(root, *args):
            if args[0] == "push":
                self.pushes.append(args)
                self.remote = args[2].split(":")[0]
                return ""
            return real_git(root, *args)

        stack.enter_context(patch.object(repository, "check_origin"))
        stack.enter_context(patch.object(repository, "git", safe_git))
        stack.enter_context(patch.object(cli, "Cloud", return_value=self.cloud))
        stack.enter_context(patch.object(cli, "kit", return_value=KIT))
        self.live = stack.enter_context(patch.object(asc, "inventory", return_value=inventory()))
        self.deliver = stack.enter_context(patch.object(cli, "deliver"))

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root, stderr=subprocess.PIPE).decode().strip()

    def configure(self, app, plan, signing, upload):
        self.assertEqual(app.environment, "newapp-production")
        self.assertEqual(plan, self.state)
        self.assertTrue(upload)
        self.state = READY
        return READY

    def invoke(self, *args):
        return cli.run(self.root, cli.arguments(["newapp", *args]))

    def test_preview_is_read_only(self):
        self.assertEqual(self.invoke("--upload"), 2)
        self.assertIn("IOS_BUNDLE_ID", self.output.getvalue())
        self.assertIn("ASC_API_KEY_P8", self.output.getvalue())
        self.cloud.configure.assert_not_called()
        self.cloud.dispatch.assert_not_called()
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertFalse(self.workflow.exists())
        self.assertFalse(self.pushes)

    def test_only_configure(self):
        self.assertEqual(self.invoke("--configure", "--upload"), 0)
        self.cloud.configure.assert_called_once()
        self.cloud.dispatch.assert_not_called()
        self.assertFalse(self.workflow.exists())
        self.assertFalse(self.pushes)

    def test_bootstrap_and_repeat_build_with_unrelated_index(self):
        (self.root / "unrelated").write_text("keep")
        (self.app / "approved.txt").write_text("approved")
        self.git("add", "--", "unrelated", "apps/newapp/approved.txt")
        self.assertEqual(self.invoke("--bootstrap", "--upload", "--version", "1.2.3+7"), 0)
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "unrelated")
        self.assertEqual(set(self.git("diff", "--name-only", "HEAD^", "HEAD").splitlines()),
                         {".github/workflows/newapp-ios-release.yml", "apps/newapp/app-store/metadata.yml",
                          "apps/newapp/approved.txt"})
        self.assertEqual(self.remote, self.git("rev-parse", "HEAD"))
        self.assertEqual(len(self.pushes), 1)
        self.cloud.dispatch.assert_called_once_with("newapp-ios-release.yml", {
            "marketing_version": "1.2.3", "build_number": "7", "upload_to_asc": "true", "expected_sha": self.remote})
        self.assertIn("inputs.expected_sha == github.sha", self.workflow.read_text())
        self.assertEqual(self.deliver.call_args.kwargs["sha"], self.remote)
        self.assertEqual(self.invoke("--build"), 0)
        self.assertEqual(self.cloud.dispatch.call_args.args[1]["upload_to_asc"], "false")
        self.assertEqual(len(self.pushes), 1)

    def test_duplicate_stops_before_mutation(self):
        self.live.return_value = inventory(builds=[{"version": "1", "processing_state": "VALID"}])
        with self.assertRaisesRegex(RuntimeError, "VALID"):
            self.invoke("--bootstrap", "--upload", "--retry-failed")
        self.cloud.configure.assert_not_called()
        self.cloud.dispatch.assert_not_called()
        self.assertFalse(self.pushes)
        self.assertFalse(self.workflow.exists())

    def test_pending_credentials_or_unstaged_changes_block(self):
        (self.app / "private.p8").write_text("dummy")
        self.git("add", "-f", "--", "apps/newapp/private.p8")
        (self.app / "unreviewed.dart").write_text("another task")
        self.assertEqual(self.invoke("--bootstrap", "--upload"), 2)
        self.assertFalse(self.pushes)
        self.assertFalse(self.workflow.exists())
        self.assertIn("禁止自动发布", self.output.getvalue())

    def test_no_push_of_unrelated_history(self):
        (self.root / "other").write_text("other")
        self.git("add", "--", "other")
        self.git("commit", "-m", "unrelated")
        self.assertEqual(self.invoke("--bootstrap", "--upload"), 2)
        self.assertFalse(self.pushes)
        self.cloud.dispatch.assert_not_called()

    def test_store_materials_are_outside_release_commit(self):
        listing = self.app / "artifacts/app-store-listing/description.txt"
        listing.parent.mkdir(parents=True)
        listing.write_text("listing")
        self.git("add", "-f", "--", "apps/newapp/artifacts")
        self.git("commit", "-m", "existing listing")
        self.remote = self.git("rev-parse", "HEAD")
        listing.write_text("work in progress")
        self.git("add", "--", "apps/newapp/artifacts")
        self.assertEqual(self.invoke("--bootstrap", "--upload"), 0)
        self.assertEqual(self.git("diff", "--cached", "--name-only"), str(listing.relative_to(self.root)))

    def test_resume_never_dispatches(self):
        self.assertEqual(self.invoke("--resume", "900"), 0)
        self.cloud.dispatch.assert_not_called()
        self.live.assert_not_called()
        self.assertEqual(self.deliver.call_args.args[4], 900)

    def test_configure_rejects_dirty_workflow_or_wrong_branch(self):
        self.invoke("--bootstrap", "--upload")
        self.cloud.configure.reset_mock()
        original = self.workflow.read_text()
        self.workflow.write_text(original.replace("newapp-production", "other-production"))
        self.assertEqual(self.invoke("--configure", "--upload"), 2)
        self.workflow.write_text(original)
        self.git("checkout", "-b", "another")
        self.assertEqual(self.invoke("--configure", "--upload"), 2)
        self.cloud.configure.assert_not_called()

    def test_never_dispatch_if_main_advances_during_environment_readback(self):
        self.invoke("--bootstrap", "--upload")
        self.cloud.dispatch.reset_mock()
        changes = iter([False, True])

        def environment(_):
            if next(changes):
                self.remote = "f" * 40
            return READY

        self.cloud.environment.side_effect = environment
        with self.assertRaisesRegex(RuntimeError, "变化"):
            self.invoke("--build")
        self.cloud.dispatch.assert_not_called()

    def test_active_run_blocks_push(self):
        self.invoke("--bootstrap", "--upload")
        (self.app / "new.dart").write_text("pending")
        self.git("add", "--", "apps/newapp/new.dart")
        self.cloud.available.side_effect = RuntimeError("运行未结束")
        with self.assertRaisesRegex(RuntimeError, "运行未结束"):
            self.invoke("--bootstrap", "--upload")
        self.assertEqual(self.git("diff", "--cached", "--name-only"), "apps/newapp/new.dart")
        self.assertEqual(len(self.pushes), 1)


class AcceptanceTests(unittest.TestCase):
    def test_version(self):
        self.assertEqual(cli.target_version("1.2.10+1"), ("1.2.10", "1"))
        for value in ("1.0", "1.0.0+0", "1.0.0+1;ls", "01.0.0+1", "1.0.0+02"):
            with self.assertRaises(RuntimeError):
                cli.target_version(value)

    def test_retry_failed_only_and_do_not_accept_stale_upload(self):
        old = {"id": "old", "version": "1", "state": "FAILED"}
        for state in ["AWAITING_UPLOAD", "PROCESSING", "COMPLETE"]:
            with self.assertRaises(RuntimeError):
                asc.check_number(inventory([old, dict(old, state=state)]), "1", True)
        with self.assertRaises(RuntimeError):
            asc.check_number(inventory([old]), "1")
        prior = asc.check_number(inventory([old]), "1", True)
        report = dict(marketing_version="1.0.0", build_number="1", app_id="123", asc_build_id="b1",
                      build_upload_id="new", build_upload_state="COMPLETE", processing_state="VALID")
        live = inventory([old, dict(old, state="COMPLETE", id="new")],
                         [{"id": "b1", "version": "1", "processing_state": "VALID"}])
        self.assertEqual(asc.confirm(report, "1.0.0", "1", prior, "123", live)["asc_build_id"], "b1")
        for change in [dict(build_upload_id="old"), dict(processing_state="PROCESSING"), dict(app_id="124"),
                       dict(asc_build_id="other"), dict(build_upload_errors=[{"code": "90683"}])]:
            with self.assertRaises(RuntimeError):
                asc.confirm(dict(report, **change), "1.0.0", "1", prior, "123", live)

    def test_run_metadata_and_side_effects(self):
        run = dict(id=1, run_attempt=2, head_sha="deadbeef")
        meta = dict(repository=repository.REPO, run_id="1", run_attempt="2", source_ref="refs/heads/main",
                    source_sha="deadbeef", event_name="workflow_dispatch", marketing_version="2.3.4", build_number="5",
                    upload_to_asc=True, submit_to_review=False, app_store_enabled=False,
                    replace_asc_media=False, update_asc_text_metadata=False)
        self.assertTrue(delivery.check_metadata(meta, run, "2.3.4", "5", True))
        for change in [dict(run_attempt="1"), dict(submit_to_review=True), dict(source_sha="different"),
                       dict(app_store_enabled=True), dict(build_number="6"), dict(upload_to_asc=False)]:
            with self.assertRaises(RuntimeError):
                delivery.check_metadata(dict(meta, **change), run, "2.3.4", "5", True)
