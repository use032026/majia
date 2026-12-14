"""No network or system credentials are used."""
import hashlib
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from ios_release.cloud import Cloud, Environment, GitHubError, POLICY, REPO, RUN_URL, SECRETS, gh


class CloudTests(unittest.TestCase):
    def setUp(self):
        self.cloud = Cloud()
        self.app = SimpleNamespace(environment="new-production", scheme="Runner", bundle="org.demo.app")
        self.signing = SimpleNamespace(
            variables=dict(APPLE_TEAM_ID="ABCDEF1234", IOS_BUNDLE_ID=self.app.bundle, IOS_SCHEME="Runner",
                           ASC_KEY_ID="1234567890", ASC_ISSUER_ID="00000000-0000-0000-0000-000000000000"),
            secrets={k: b"synthetic-payload" for k in SECRETS | {"ASC_API_KEY_P8"}})

    def test_missing_environment_only_if_admin(self):
        for admin in [True, False]:
            with patch.object(self.cloud, "api", side_effect=[GitHubError("HTTP 404"), {"permissions": {"admin": admin}}]):
                if admin:
                    result = self.cloud.environment(self.app.environment)
                    self.assertFalse(result.exists)
                    self.assertEqual(tuple(map(len, result.missing(True))), (5, 4))
                else:
                    with self.assertRaises(RuntimeError):
                        self.cloud.environment(self.app.environment)

    def test_main_only_before_any_secrets_and_idempotent(self):
        env = "environments/new-production"
        policy, values, names = [], {}, set()
        operations = []

        def api(path):
            if path == env:
                if not operations:
                    raise GitHubError("HTTP 404")
                return {"name": self.app.environment, "deployment_branch_policy": POLICY}
            if not path:
                return {"permissions": {"admin": True}}
            if path == env + "/deployment-branch-policies":
                return {"total_count": len(policy), "branch_policies": list(policy)}
            if path == env + "/variables?per_page=100":
                return {"total_count": len(values), "variables": [{"name": k, "value": v} for k, v in values.items()]}
            self.assertEqual(path, env + "/secrets?per_page=100")
            return {"total_count": len(names), "secrets": [{"name": k} for k in names]}

        def change(method, path, body):
            operations.append((method, path))
            if path == env:
                self.assertEqual((method, body), ("PUT", {"deployment_branch_policy": POLICY}))
            elif path == env + "/deployment-branch-policies":
                policy.append(body)
            else:
                self.assertEqual((method, path), ("POST", env + "/variables"))
                self.assertEqual(policy, [{"type": "branch", "name": "main"}])
                self.assertNotIn(body["name"], values)
                values[body["name"]] = body["value"]

        def write(*args, data):
            self.assertEqual(args, ("secret", "set", args[2], "--repo", REPO, "--env", "new-production"))
            self.assertEqual(policy, [{"type": "branch", "name": "main"}])
            self.assertNotIn(args[2], names)
            self.assertEqual(data, b"synthetic-payload")
            names.add(args[2])
            operations.append(("secret", args[2]))

        with patch.object(self.cloud, "api", api), patch.object(self.cloud, "change", change), \
                patch("ios_release.cloud.gh", write):
            for upload, total in [(False, 8), (True, 11), (True, 11)]:
                state = self.cloud.environment(self.app.environment)
                self.cloud.configure(self.app, state, self.signing, upload)
                self.assertEqual(len(operations), total)
            self.assertEqual(values, self.signing.variables)
            self.assertEqual(names, set(self.signing.secrets))

    def test_conflicts_and_concurrent_writes_cannot_overwrite(self):
        state = Environment(True, "main", {}, frozenset())
        conflict = Environment(True, "main", {"IOS_BUNDLE_ID": "org.foreign.app"}, frozenset())
        custom = Environment(True, "custom", {}, frozenset())
        with patch.object(self.cloud, "environment", return_value=conflict), patch("ios_release.cloud.gh") as command:
            for plan in [state, conflict, custom]:
                with self.assertRaises(RuntimeError):
                    self.cloud.configure(self.app, plan, self.signing, True)
            command.assert_not_called()

    def test_no_credential_in_argv_or_failure(self):
        result = subprocess.CompletedProcess([], 1, b"", b"secret details SHOULD_NOT_LEAK HTTP 409")
        with patch("ios_release.cloud.subprocess.run", return_value=result) as call:
            with self.assertRaises(GitHubError) as err:
                gh("secret", "set", "KEY", data=b"SHOULD_NOT_LEAK")
            self.assertNotIn("SHOULD_NOT_LEAK", str(err.exception))
            self.assertNotIn("SHOULD_NOT_LEAK", str(call.call_args.args))
            self.assertEqual(call.call_args.kwargs["input"], b"SHOULD_NOT_LEAK")

    def test_unknown_dispatch_never_replayed(self):
        for reply in (b"", (RUN_URL + "123\n" + RUN_URL + "234").encode(), subprocess.TimeoutExpired("gh", 60)):
            with patch("ios_release.cloud.gh", side_effect=[reply]) as call:
                with self.assertRaises(RuntimeError):
                    self.cloud.dispatch("new-ios-release.yml", {"upload_to_asc": "true"})
                self.assertEqual(call.call_count, 1)

    def test_wait_pins_remote_identity(self):
        run = dict(id=50, event="workflow_dispatch", head_branch="main", path=".github/workflows/new.yml",
                   head_sha="abc", status="completed", repository={"full_name": REPO}, head_repository={"full_name": REPO})
        for change in [dict(head_sha="def"), dict(id=51), dict(event="push"), dict(path="other.yml"),
                       dict(head_branch="alt"), dict(head_repository={"full_name": "fork/repo"})]:
            with patch.object(self.cloud, "api", return_value=dict(run, **change)), self.assertRaises(RuntimeError):
                self.cloud.wait("new.yml", 50, "abc")

    def test_archive_digest(self):
        item = {"id": 5, "size_in_bytes": 3, "digest": "sha256:" + hashlib.sha256(b"abc").hexdigest()}
        with tempfile.TemporaryDirectory() as tmp, patch.object(self.cloud, "get", side_effect=[b"abc", b"xyz"]):
            self.cloud.download(item, Path(tmp) / "ok")
            with self.assertRaisesRegex(RuntimeError, "SHA-256"):
                self.cloud.download(item, Path(tmp) / "bad")
