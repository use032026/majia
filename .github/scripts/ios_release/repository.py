"""Publish only the reviewed app snapshot and its own generated release files."""
from __future__ import annotations

import hashlib
from pathlib import Path
import re
import subprocess
from dataclasses import dataclass

REPO = "use032026/majia"
PRIVATE = re.compile(
    r"(^|/)(?:artifacts|build|\.codex-build|Pods|\.dart_tool|\.symlinks|\.git|signing|keys|profiles|"
    r"\.env(?:\..*)?|.*\.env|key\.properties|local\.properties|(?:IOS_DISTRIBUTION|IOS_APPSTORE|ASC_API_KEY).*|"
    r".*\.(?:p8|key|p12|pfx|cer|pem|mobileprovision|provisionprofile|jks|keystore|ipa|aab|apk))(/|$)", re.I)
REQUIRED = ("pubspec.yaml", "pubspec.lock", "ios/Runner.xcodeproj/project.pbxproj",
            "ios/Runner.xcworkspace/contents.xcworkspacedata", "ios/Runner/Info.plist")


def git(root, *args):
    p = subprocess.run(["git", "--literal-pathspecs", *args], cwd=root, capture_output=True, timeout=150)
    if p.returncode:
        raise RuntimeError(f"git {args[0]} 失败，请核对分支、权限和工作区")
    return p.stdout.decode().rstrip("\n")


def check_origin(root):
    if Path(git(root, "rev-parse", "--show-toplevel")).resolve() != root:
        raise RuntimeError("请从 majia 仓库执行")
    allowed = {p + REPO + s for p in ("https://github.com/", "git@github.com:", "ssh://git@github.com/")
               for s in ("", ".git")}
    for flags in ((), ("--push",)):
        if git(root, "remote", "get-url", *flags, "--all", "origin") not in allowed:
            raise RuntimeError(f"origin 必须唯一指向 github.com/{REPO}")


@dataclass(frozen=True)
class Plan:
    head: str
    staged: tuple
    tree: str
    issues: tuple


def inspect(root, app, remote):
    base = app.path.relative_to(root).as_posix()
    workflow = app.workflow.relative_to(root).as_posix()
    issues = []
    head = git(root, "rev-parse", "HEAD")
    if git(root, "branch", "--show-current") != "main":
        issues.append("当前分支不是 main")
    if git(root, "status", "--porcelain", "--", workflow, ".github/scripts/prepare-environment-ios-release.rb",
           ".github/scripts/lib", ".github/workflows/langpack-ios-release.yml"):
        issues.append("构建脚本、模板或专属工作流有本地修改，请单独审阅")

    def files(*args):
        return set(filter(None, git(root, *args).split("\0")))

    def related(path):
        return path.startswith(base + "/") and not path.startswith(tuple(
            f"{base}/{d}/" for d in ("android", "macos", "windows", "linux", "web", "website", "artifacts", "docs")))

    def allowed(path):
        return path == workflow or (related(path) and not PRIVATE.search(path))

    if remote and head != remote:
        try:
            git(root, "merge-base", "--is-ancestor", remote, head)
            for row in git(root, "rev-list", "--parents", remote + ".." + head).splitlines():
                if len(row.split()) != 2:
                    issues.append("待推送历史含合并提交，请先单独核对")
                    break
                paths = files("diff-tree", "--no-commit-id", "--name-only", "-z", "--no-renames", "-r", row.split()[0])
                if not paths or not all(map(allowed, paths)):
                    issues.append("待推送历史包含应用外文件、签名或产物")
                    break
        except RuntimeError:
            issues.append("远端 main 已更新或分叉，请先同步")
    pending = files("diff", "--name-only", "--no-renames", "-z", "--", base)
    pending |= files("ls-files", "--others", "--exclude-standard", "-z", "--", base)
    pending = sorted(filter(related, pending))
    if pending:
        issues.append("需要先审阅并精确暂存应用改动 " + ", ".join(pending[:5]))
    staged = tuple(sorted(filter(related, files("diff", "--cached", "--name-only", "-z",
                                                "--no-renames", "--", base))))
    tracked = files("ls-files", "-z", "--", base, workflow)
    if any(not allowed(p) for p in set(staged) | set(filter(related, tracked))):
        issues.append("应用的 Git 清单含凭据、签名或构建输出，禁止自动发布")
    expected = {base + "/" + name for name in REQUIRED}
    if (app.path / "ios/Podfile").exists():
        expected.update({base + "/ios/Podfile", base + "/ios/Podfile.lock"})
    if app.workflow.exists():
        expected.add(workflow)
    if (app.path / "app-store/metadata.yml").exists():
        expected.add(base + "/app-store/metadata.yml")
    if expected - tracked:
        issues.append("Git 缺少项目文件 " + ", ".join(sorted(expected - tracked)))
    if not any(p.endswith("/xcshareddata/xcschemes/" + app.scheme + ".xcscheme") for p in tracked):
        issues.append("共享 Scheme 未纳入 Git")
    index = git(root, "ls-files", "--stage", "-z", "--", base, workflow)
    return Plan(head, staged, hashlib.sha256(index.encode()).hexdigest(), tuple(issues))


def publish(root, app, remote, plan, cloud, generate):
    from .project import discover, scaffold

    check_origin(root)
    if (plan.issues or inspect(root, app, remote) != plan or
            discover(root, str(app.path.relative_to(root))) != app or cloud.main_sha() != remote):
        raise RuntimeError("项目或 main 在检查后已变化，请重新预检")
    created = scaffold(root, app) if generate else []
    if not set(created) <= {app.workflow, app.path / "app-store/metadata.yml"}:
        raise RuntimeError("生成文件超出接入范围")
    extra = [str(p.relative_to(root)) for p in created]
    paths = sorted(set(plan.staged) | set(extra))
    if extra:
        git(root, "add", "--", *extra)
    if paths:
        if (git(root, "diff", "--name-only", "--", *paths) or git(root, "rev-parse", "HEAD") != plan.head
                or git(root, "branch", "--show-current") != "main"):
            raise RuntimeError("生成后检测到并发改动，已保留现场")
        git(root, "commit", "--only", "-m", f"准备 {app.path.name} iOS 签名云构建", "--", *paths)
    target = git(root, "rev-parse", "HEAD")
    if paths:
        actual = git(root, "diff", "--name-only", "--no-renames", "-z", plan.head, target)
        if (git(root, "rev-parse", target + "^") != plan.head or set(actual.rstrip("\0").split("\0")) != set(paths)):
            raise RuntimeError("提交内容与计划不符，未推送")
    elif target != plan.head:
        raise RuntimeError("本地提交已变化")
    if target != remote:
        check_origin(root)
        if cloud.main_sha() != remote:
            raise RuntimeError("远端 main 在提交后已前进，未推送")
        try:
            git(root, "push", "origin", target + ":refs/heads/main")
        except (RuntimeError, subprocess.TimeoutExpired):
            pass  # A lost response does not establish failure. Check the actual ref.
        if cloud.main_sha() != target:
            raise RuntimeError(f"未确认推送 {target}，已停止构建，请核对远端 main")
        print("main 推送已核验", target, flush=True)
    return target
