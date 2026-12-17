"""GitHub environment, single-dispatch Actions and integrity-checked downloads."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from functools import cached_property
import hashlib
import json
import os
import re
import subprocess
import time

from .repository import REPO

VARIABLES = {"APPLE_TEAM_ID", "IOS_BUNDLE_ID", "IOS_SCHEME"}
SECRETS = {"IOS_DISTRIBUTION_P12_BASE64", "IOS_DISTRIBUTION_P12_PASSWORD", "IOS_APPSTORE_PROFILE_BASE64"}
ASC_VARS = {"ASC_ISSUER_ID", "ASC_KEY_ID"}
ASC_SECRETS = {"ASC_API_KEY_P8"}
POLICY = {"protected_branches": False, "custom_branch_policies": True}
RUN_URL = f"https://github.com/{REPO}/actions/runs/"


class GitHubError(RuntimeError):
    def __init__(self, reason):
        self.reason = reason
        super().__init__("GitHub 请求失败，" + reason)


def gh(*args, data=b"", timeout=60):
    """Only pass secret and variable values on stdin. Never relay raw HTTP or CLI output."""
    env = dict(os.environ, GH_HOST="github.com", GH_NO_UPDATE_NOTIFIER="1", GH_PROMPT_DISABLED="1")
    env.pop("GH_DEBUG", None)
    p = subprocess.run(["gh", *args], env=env, input=data, capture_output=True, timeout=timeout)
    if p.returncode:
        code = re.search(rb"HTTP [0-9]{3}", p.stderr)
        raise GitHubError(code[0].decode() if code else "请核对 gh 登录、权限和网络")
    return p.stdout


@dataclass(frozen=True, repr=False)
class Environment:
    exists: bool
    policy: str
    variables: dict
    secrets: frozenset

    def missing(self, upload):
        keys = VARIABLES | (ASC_VARS if upload else set())
        names = SECRETS | (ASC_SECRETS if upload else set())
        return sorted(keys - self.variables.keys()), sorted(names - self.secrets)

    def check(self, app, signing, upload):
        expected = dict(IOS_BUNDLE_ID=app.bundle, IOS_SCHEME=app.scheme)
        if signing:
            expected.update(signing.variables)
        patterns = {"APPLE_TEAM_ID": r"[A-Z0-9]{10}"}
        if upload:
            patterns.update(ASC_KEY_ID=r"[A-Z0-9]{10}", ASC_ISSUER_ID=r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
        conflicts = {k for k in expected.keys() & self.variables.keys() if expected[k] != self.variables[k]}
        conflicts.update(k for k in patterns.keys() & self.variables.keys()
                         if not re.fullmatch(patterns[k], self.variables[k]))
        if conflicts:
            raise RuntimeError("Environment 身份不符或值无效，未覆盖 " + ", ".join(sorted(conflicts)))


class Cloud:
    def get(self, path, *args, timeout=60):
        for attempt in range(4):
            try:
                return gh("api", f"repos/{REPO}/{path}".rstrip("/"), *args, timeout=timeout)
            except (GitHubError, subprocess.TimeoutExpired) as exc:
                if attempt == 3 or (isinstance(exc, GitHubError) and exc.reason.startswith("HTTP 4")):
                    raise
                time.sleep(2 ** attempt)

    def api(self, path):
        return json.loads(self.get(path))

    def change(self, method, path, payload):
        gh("api", "--method", method, f"repos/{REPO}/{path}", "--input", "-", data=json.dumps(payload).encode())

    def main_sha(self):
        sha = self.api("branches/main")["commit"]["sha"]
        if not re.fullmatch("[a-f0-9]{40}", sha):
            raise RuntimeError("main 提交身份异常")
        return sha

    def environment(self, name):
        if not re.fullmatch("[a-z0-9_-]+-production", name):
            raise RuntimeError("Environment 名格式异常")
        path = "environments/" + name
        try:
            info = self.api(path)
        except GitHubError as exc:
            if exc.reason != "HTTP 404":
                raise
            # Do not treat an inaccessible environment as an empty one.
            if not self.api("")["permissions"].get("admin"):
                raise RuntimeError("无权确认 Environment 是否存在") from None
            return Environment(False, "new", {}, frozenset())
        if info["name"] != name:
            raise RuntimeError("Environment 返回身份不一致")
        policy = "custom"
        if not info["deployment_branch_policy"]:
            policy = "unrestricted" if not info["protection_rules"] else "custom"
        elif info["deployment_branch_policy"] == POLICY:
            rules = self.api(path + "/deployment-branch-policies")
            if not rules["total_count"]:
                policy = "empty"
            elif rules["total_count"] == 1:
                rule = rules["branch_policies"][0]
                if rule["name"] == "main" and rule.get("type", "branch") == "branch":
                    policy = "main"

        def entries(key):
            result = self.api(f"{path}/{key}?per_page=100")
            if len(result[key]) != result["total_count"]:
                raise RuntimeError("Environment 配置清单不完整，未写入")
            return result[key]

        values = {item["name"]: item["value"] for item in entries("variables")}
        names = frozenset(item["name"] for item in entries("secrets"))
        return Environment(True, policy, values, names)

    def configure(self, app, plan, signing, upload):
        name = app.environment
        path = "environments/" + name
        plan.check(app, signing, upload)
        if plan.policy == "custom" or self.environment(name) != plan:
            raise RuntimeError("Environment 有其他保护规则或已变化，未改动")
        if plan.policy in ("new", "unrestricted"):
            self.change("PUT", path, {"deployment_branch_policy": POLICY})
        if plan.policy != "main":
            if self.environment(name).policy != "empty":
                raise RuntimeError("无法确认部署分支策略，未写入凭据")
            self.change("POST", path + "/deployment-branch-policies", {"name": "main", "type": "branch"})
        ready = self.environment(name)
        if ready != Environment(True, "main", plan.variables, plan.secrets):
            raise RuntimeError("主分支保护或环境配置已变化，未写入凭据")
        variables, secrets = ready.missing(upload)
        for key in variables:
            self.change("POST", path + "/variables", {"name": key, "value": signing.variables[key]})
            print("已补齐变量", key)
        for key in secrets:
            current = self.environment(name)
            current.check(app, signing, upload)
            if current.policy != "main" or key in current.secrets:
                raise RuntimeError(f"分支策略或 {key} 已由其他操作修改，未覆盖")
            gh("secret", "set", key, "--repo", REPO, "--env", name, data=signing.secrets[key])
            print("已补齐密钥", key)
        result = self.environment(name)
        result.check(app, signing, upload)
        if result.policy != "main" or any(result.missing(upload)):
            raise RuntimeError("环境回读不完整，未触发构建。可重新预检缺项")
        return result

    def wait_registration(self, workflow):
        # GitHub may publish the workflow endpoint shortly after the ref changes.
        for count in range(10):
            try:
                self.api(f"actions/workflows/{workflow}")
                return
            except GitHubError as exc:
                if exc.reason != "HTTP 404" or count == 9:
                    raise
                time.sleep(5)

    def available(self, workflow):
        info = self.api(f"actions/workflows/{workflow}")
        if info["state"] != "active" or info["path"] != ".github/workflows/" + workflow:
            raise RuntimeError("远端工作流路径或启用状态不符")
        runs = self.api(f"actions/workflows/{workflow}/runs?branch=main&event=workflow_dispatch&per_page=20")
        for run in runs["workflow_runs"]:
            if run["status"] != "completed":
                raise RuntimeError(f"已有运行未结束，请核对并用 --resume {run['id']} 继续")

    def dispatch(self, workflow, fields):
        params = [a for key, value in fields.items() for a in ("-f", f"{key}={value}")]
        try:
            body = gh("workflow", "run", workflow, "--repo", REPO, "--ref", "main", *params)
            ids = set(re.findall(re.escape(RUN_URL) + r"([1-9]\d*)\b", body.decode()))
            if len(ids) == 1:
                return int(ids.pop())
        except (GitHubError, subprocess.TimeoutExpired):
            pass
        raise RuntimeError(f"触发结果不确定，请查看 {workflow} 的 Actions 记录，勿重复触发")

    def wait(self, workflow, run_id, sha=None):
        print(RUN_URL + str(run_id), flush=True)
        deadline = time.monotonic() + 3.5 * 3600
        previous = None
        while time.monotonic() < deadline:
            run = self.api(f"actions/runs/{run_id}")
            if (run["id"] != run_id or run["event"] != "workflow_dispatch" or run["head_branch"] != "main"
                    or run["path"] != ".github/workflows/" + workflow or (sha and run["head_sha"] != sha)
                    or run["repository"]["full_name"] != REPO or run["head_repository"]["full_name"] != REPO):
                raise RuntimeError("运行项目、工作流、主分支或提交不匹配")
            if run["status"] == "completed":
                return run
            if run["status"] != previous:
                print("Actions", run["status"], flush=True)
                previous = run["status"]
            time.sleep(25)
        raise RuntimeError("等待超时，云端可能仍在运行")

    def artifact(self, run, prefix):
        endpoint = f"actions/runs/{run['id']}/artifacts?per_page=100"
        name = f"{prefix}-{run['id']}-{run['run_attempt']}"
        matches = [a for a in self.api(endpoint)["artifacts"] if a["name"] == name and not a["expired"]]
        if len(matches) != 1:
            raise RuntimeError(f"未找到唯一有效的 {name}，请核对 Actions 记录")
        return matches[0]

    @cached_property
    def _archive_flags(self):
        # gh can reject escape bytes even on a pipe. Only opt in for captured ZIPs.
        flag = "--allow-escape-sequences"
        return (flag,) if flag.encode() in gh("api", "--help").split() else ()

    def download_logs(self, run):
        path = f"actions/runs/{run['id']}/attempts/{run['run_attempt']}/logs"
        return self.get(path, *self._archive_flags, timeout=150)

    def download(self, item, output):
        """Verify the GitHub archive digest before opening any ZIP member."""
        size = item["size_in_bytes"]
        if not (0 < size <= 2 * 1024**3 and re.fullmatch("sha256:[0-9a-f]{64}", item.get("digest") or "")):
            raise RuntimeError("归档大小异常或无 SHA-256")
        path = f"actions/artifacts/{int(item['id'])}/zip"
        flags = self._archive_flags
        chunk = 2 * 1024**2

        def section(start):
            end = min(size, start + chunk) - 1
            data = self.get(path, *flags, "-H", f"Range: bytes={start}-{end}", timeout=180)
            if len(data) != end - start + 1:
                raise RuntimeError("下载分段大小不符")
            return data

        digest = hashlib.sha256()
        with output.open("xb") as target, ThreadPoolExecutor(max_workers=6) as pool:
            for offset in range(0, size, chunk * 12):
                for data in pool.map(section, range(offset, min(offset + chunk * 12, size), chunk)):
                    digest.update(data)
                    target.write(data)
        if "sha256:" + digest.hexdigest() != item["digest"]:
            raise RuntimeError("下载的归档 SHA-256 与 GitHub 不符")
