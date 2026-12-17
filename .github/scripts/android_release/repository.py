"""Restrict publication to reviewed application files and generated registration edits."""
from __future__ import annotations

import re
import hashlib
import subprocess
from dataclasses import dataclass
from pathlib import Path

from .project import REGISTRY, WORKFLOW, inspect_project

SHARED = (REGISTRY, WORKFLOW, ".github/scripts/android-release-config.py")
PRIVATE = re.compile(
    r"(^|/)(key\.properties|local\.properties|\.env(?:\..*)?|google-play.*\.json|"
    r".*service[-_]?account.*\.json|.*\.(?:jks|keystore|p12|pfx|pem|p8|key|mobileprovision))$", re.I)


def git(root, *args):
    result = subprocess.run(["git", "--literal-pathspecs", *args], cwd=root, capture_output=True, timeout=150)
    if result.returncode:
        raise ValueError(f"git {args[0]} 失败，请检查 main 分支、权限及工作区状态")
    return result.stdout.decode().rstrip("\n")


def repository(root):
    """Require a single GitHub destination, even if pushurl or insteadOf is configured."""
    if Path(git(root, "rev-parse", "--show-toplevel")).resolve() != root:
        raise ValueError("请在 majia 仓库执行")
    urls = [git(root, "remote", "get-url", *opts, "--all", "origin")
            for opts in [(), ("--push",)]]
    repo = "use032026/majia"
    allowed = {p + repo + suffix for p in ("https://github.com/", "git@github.com:", "ssh://git@github.com/")
               for suffix in ("", ".git")}
    if any(url not in allowed for url in urls):
        raise ValueError(f"请确认 origin 唯一指向 github.com/{repo}，已停止远端操作")
    return repo


@dataclass(frozen=True)
class State:
    head: str
    staged: list[str]
    index_digest: str
    issues: list[str]


def inspect_git(root, app, remote):
    def files(*args):
        return set(filter(None, git(root, *args).split("\0")))

    def relevant(path):
        return path.startswith(app.path + "/") and not path.startswith(tuple(
            f"{app.path}/{d}/" for d in ("ios", "macos", "windows", "linux", "web", "website", "app-store")))

    head = git(root, "rev-parse", "HEAD")
    issues = []
    if git(root, "branch", "--show-current") != "main":
        issues.append("本地分支须为 main")
    if git(root, "status", "--porcelain", "--", *SHARED):
        issues.append("共享 Android 配置存在人工改动，请先单独核对并提交")
    if remote and head != remote:
        try:
            git(root, "merge-base", "--is-ancestor", remote, head)
            ahead = files("log", "--format=", "--name-only", "--no-renames", "-z", f"{remote}..{head}")
            if not ahead or any(not relevant(f) or PRIVATE.search(f) for f in ahead):
                issues.append("待推送提交包含应用范围外的文件或签名材料")
        except ValueError:
            issues.append("远端 main 已前进或分叉，请先同步")

    pending = files("diff", "--no-renames", "--name-only", "-z", "--", app.path)
    pending |= files("ls-files", "--others", "--exclude-standard", "-z", "--", app.path)
    pending = set(filter(relevant, pending))
    if pending:
        issues.append("有未暂存文件，请先核对并仅暂存待发布的改动 " + ", ".join(sorted(pending)[:5]))
    staged = set(filter(relevant, files("diff", "--cached", "--no-renames", "--name-only", "-z", "--", app.path)))
    tracked = set(filter(relevant, files("ls-files", "-z", "--", app.path)))
    # The release kit tracks screenshot layout metadata under a google-play-* directory.
    # Only exempt the existing spec. Staged files and outgoing commits still use all checks.
    preview_spec = f"{app.path}/artifacts/google-play-listing/preview-spec.json"
    if any(PRIVATE.search(f) for f in (tracked - {preview_spec}) | staged):
        issues.append("应用 Git 文件中含签名、环境或本机配置，请先移除敏感文件")
    if any(f.startswith(f"{app.path}/{d}/") for f in staged for d in ("artifacts", ".codex-build", "build")):
        issues.append("禁止自动提交构建输出")
    for path in ("pubspec.yaml", "android/app/build.gradle.kts", "android/app/src/main/AndroidManifest.xml"):
        if f"{app.path}/{path}" not in tracked:
            issues.append(f"Git 缺少项目文件 {path}")
    index = git(root, "ls-files", "--stage", "-z", "--", *sorted(staged)) if staged else ""
    return State(head, sorted(staged), hashlib.sha256(index.encode()).hexdigest(), issues)


def publish(root: Path, app, state, remote, actions):
    """Commit exactly selected paths. Git's normal non-fast-forward protection remains in force."""
    if state.issues or inspect_git(root, app, remote) != state or actions.main_sha() != remote:
        raise ValueError("发布前工作区或远端 main 已变化，请重新检查")
    if inspect_project(root, app.path, name=app.name, prefix=app.prefix) != app:
        raise ValueError("应用配置在检查后发生变化")
    paths = sorted(set(state.staged) | set(app.edits))
    for path, content in app.edits.items():
        (root / path).write_text(content, encoding="utf-8")
    if paths:
        if app.edits:
            git(root, "add", "--", *app.edits)
        if git(root, "diff", "--name-only", "--", *paths) or git(root, "rev-parse", "HEAD") != state.head:
            raise ValueError("提交前检测到并发修改，已保留现场")
        git(root, "commit", "--only", "-m", f"准备 {app.key} Android 正式签名云构建", "--", *paths)
    target = git(root, "rev-parse", "HEAD")
    if paths:
        changed = git(root, "diff", "--name-only", "--no-renames", "-z", state.head, target)
        if (git(root, "rev-parse", target + "^") != state.head
                or set(changed.strip("\0").split("\0")) != set(paths)):
            raise ValueError("提交路径或父提交与计划不符，未推送")
    elif target != state.head:
        raise ValueError("本地提交在检查后发生变化，已停止")
    if target != remote:
        repository(root)
        try:
            git(root, "push", "origin", f"{target}:refs/heads/main")
        except (ValueError, subprocess.TimeoutExpired):
            # A transport failure can occur after GitHub accepted the push.
            pass
        try:
            if actions.main_sha() == target:
                return target
        except (ValueError, subprocess.TimeoutExpired):
            pass
        raise ValueError(f"未确认 main 收到 {target}。请核对远端和 git show {target}，"
                         f"若确认该提交尚未推送，可执行 git push origin {target}:refs/heads/main 后继续")
    return target
