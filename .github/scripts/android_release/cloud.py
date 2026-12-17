"""GitHub Actions adapter for the shared Android Package workflow."""
from __future__ import annotations

import concurrent.futures
import hashlib
import io
import json
import os
import re
import subprocess
import time
import zipfile
from functools import cached_property
from pathlib import Path

WORKFLOW = "android-package.yml"
SECRET_FIELDS = ("KEYSTORE_BASE64", "KEYSTORE_PASSWORD", "KEY_ALIAS", "KEY_PASSWORD")


def secret_names(prefix):
    return {f"{prefix}_ANDROID_{field}" for field in SECRET_FIELDS}


def gh(*args, data=b"", timeout=60):
    # Never pass signing values in argv or return raw CLI diagnostics containing request data.
    env = dict(os.environ, GH_HOST="github.com", GH_PROMPT_DISABLED="1", GH_NO_UPDATE_NOTIFIER="1")
    env.pop("GH_DEBUG", None)
    result = subprocess.run(["gh", *args], env=env, input=data, capture_output=True, timeout=timeout)
    if result.returncode:
        status = re.search(rb"HTTP (\d{3})", result.stderr)
        reason = status[0].decode() if status else "检查 gh 登录、网络及权限"
        raise ValueError(f"gh {args[0]} 失败，{reason}")
    return result.stdout


class Actions:
    def __init__(self, repo):
        self.repo = repo
        self.url = f"https://github.com/{repo}/actions/runs/"

    def get(self, endpoint, *headers, timeout=45):
        for attempt in range(4):
            try:
                return gh("api", f"repos/{self.repo}/{endpoint}", *headers, timeout=timeout)
            except (ValueError, subprocess.TimeoutExpired) as error:
                if attempt == 3 or any(code in str(error) for code in ("HTTP 401", "HTTP 403", "HTTP 404")):
                    raise
                time.sleep(2 ** attempt)

    def api(self, endpoint):
        return json.loads(self.get(endpoint))

    def main_sha(self):
        return self.api("branches/main")["commit"]["sha"]

    def missing(self, prefix):
        expected = secret_names(prefix)
        page = 1
        while True:
            result = self.api(f"actions/secrets?per_page=100&page={page}")
            expected.difference_update(item["name"] for item in result["secrets"])
            if page * 100 >= result["total_count"] or not expected:
                return expected
            page += 1

    def configure(self, prefix, signing, missing):
        values = signing.secrets(prefix)
        # A retry may follow a partial setup. Only supply names that are still absent.
        if set(values) != secret_names(prefix) or self.missing(prefix) != missing:
            raise ValueError("Secrets 状态发生变化，请重新检查")
        for name in sorted(missing):
            try:
                gh("secret", "set", name, "--repo", self.repo, "--app", "actions", data=values[name])
            except (ValueError, subprocess.TimeoutExpired):
                raise ValueError(f"{name} 写入结果不确定。重新检查后可继续补齐缺项") from None
            print(f"已配置 {name}")
        if self.missing(prefix):
            raise ValueError("远端签名配置不完整，已停止构建")

    def dispatch(self, key, version, number):
        # A failed response does not prove the dispatch failed. Never POST twice.
        try:
            reply = gh("workflow", "run", WORKFLOW, "--repo", self.repo, "--ref", "main",
                       "-f", f"app={key}", "-f", "artifact=appbundle", "-f", f"version_name={version}",
                       "-f", f"build_number={number}", "-f", "sign_release=true")
            matches = set(re.findall(re.escape(self.url) + r"([1-9]\d*)\b", reply.decode()))
            if len(matches) == 1:
                return int(matches.pop())
        except (ValueError, subprocess.TimeoutExpired):
            pass
        raise ValueError("未收到唯一的运行链接，请在 Actions 确认后用 --resume RUN_ID 继续，避免重复触发")

    def wait(self, run_id, key, sha=None):
        print(self.url + str(run_id), flush=True)
        endpoint = f"actions/runs/{run_id}"
        deadline = time.monotonic() + 60 * 60
        previous = None
        while time.monotonic() < deadline:
            run = self.api(endpoint)
            if (run["id"] != run_id or run["event"] != "workflow_dispatch" or run["head_branch"] != "main"
                    or run["path"] != f".github/workflows/{WORKFLOW}" or (sha and run["head_sha"] != sha)):
                raise ValueError("运行的工作流、分支或提交与预期不一致")
            if run["status"] == "completed":
                if run["conclusion"] != "success":
                    raise ValueError(f"云构建未成功，结果为 {run['conclusion']}")
                break
            if previous != run["status"]:
                print("云构建", run["status"], flush=True)
                previous = run["status"]
            time.sleep(20)
        else:
            raise ValueError("等待超过一小时，云端可能仍在构建")
        jobs = self.api(f"{endpoint}/attempts/{run['run_attempt']}/jobs")["jobs"]
        steps = {s["name"]: s["conclusion"] for job in jobs
                 if job["name"] == f"Package {key}" and job["conclusion"] == "success" for s in job["steps"]}
        required = ("Materialize app-specific signing credentials", "Build release Android App Bundle",
                    "Retain Android package")
        if not all(steps.get(name) == "success" for name in required):
            raise ValueError("找不到该应用成功完成的正式签名、AAB 构建和归档步骤")
        name = f"{key}-appbundle-{run['run_number']}"
        artifacts = self.api(f"{endpoint}/artifacts?per_page=100")["artifacts"]
        matches = [a for a in artifacts if a["name"] == name and not a["expired"]]
        if len(matches) != 1:
            raise ValueError(f"找不到唯一有效的产物 {name}")
        return run, matches[0]

    @cached_property
    def _archive_flags(self):
        # gh can reject escape bytes even on a pipe. Only opt in for captured ZIPs.
        flag = "--allow-escape-sequences"
        return (flag,) if flag.encode() in gh("api", "--help").split() else ()

    def download(self, artifact, output: Path):
        size, digest = artifact["size_in_bytes"], artifact.get("digest") or ""
        if not (0 < size <= 512 * 1024**2 and re.fullmatch("sha256:[0-9a-f]{64}", digest)):
            raise ValueError("归档缺少可核验的 SHA-256 或超出大小限制")
        endpoint = f"actions/artifacts/{int(artifact['id'])}/zip"
        flags = self._archive_flags
        chunk = 4 * 1024**2

        def section(start):
            end = min(size, start + chunk) - 1
            data = self.get(endpoint, *flags, "-H", f"Range: bytes={start}-{end}", timeout=240)
            if len(data) != end - start + 1:
                raise ValueError("归档分段大小不正确，请用 --resume 重试")
            return data

        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            archive = b"".join(pool.map(section, range(0, size, chunk)))
        if "sha256:" + hashlib.sha256(archive).hexdigest() != digest:
            raise ValueError("归档与 GitHub 的 SHA-256 不匹配")
        with zipfile.ZipFile(io.BytesIO(archive)) as z:
            files = [entry for entry in z.infolist() if not entry.is_dir()]
            if (len(files) != 1 or Path(files[0].filename).name != "app-release.aab"
                    or not 0 < files[0].file_size <= 1024**3):
                raise ValueError("归档中应只有一个 app-release.aab")
            # Use a fixed local path regardless of the archive member name.
            with output.open("xb") as target:
                target.write(z.read(files[0]))
