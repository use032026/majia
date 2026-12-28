"""Publish changes to the majia inventory from a clean, detached worktree."""

import argparse
import fcntl
import re
import subprocess
from pathlib import Path

WORKTREE = Path(__file__).resolve().parents[2]
DOCUMENT = "docs/available-apps.md"
REMOTE = "refs/heads/main"
TRACKING = "refs/remotes/origin/main"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=WORKTREE, text=True).strip()


def fetch():
    git("fetch", "--no-tags", "origin", f"{REMOTE}:{TRACKING}")
    return git("rev-parse", TRACKING)


def inventory(content):
    status = content.partition("| App | 可使用状态 | 可上架状态 |")[2].partition("\n\n")[0]
    evidence = content.partition("<!-- app-evidence:start -->")[2].partition("<!-- app-evidence:end -->")[0]
    if not status or not evidence or "<!-- app-evidence:end -->" not in content:
        raise RuntimeError("状态表或版本明细缺失，停止发布")
    return tuple(
        line.strip() for line in (status + "\n" + evidence).splitlines()
        if line.startswith("| ") and not line.startswith(("| ---", "| App |"))
    )


def sync(upstream, pending_file):
    head = git("rev-parse", "HEAD")
    if git("status", "--porcelain=v1", "--untracked-files=all"):
        raise RuntimeError("独立工作树有本地改动，已保留")
    if pending_file.exists():
        pending = pending_file.read_text().strip()
        if pending != head or git("diff-tree", "--no-commit-id", "--name-only", "-r", head) != DOCUMENT:
            raise RuntimeError("待推送提交与工作树不一致")
        if head != upstream:
            parent = git("rev-parse", "HEAD^")
            if parent == upstream:
                return True
            # Another push won the race. Recompute against its table instead of
            # replaying an old snapshot over the newer one.
            git("merge-base", "--is-ancestor", parent, upstream)
            git("switch", "--detach", upstream)
        pending_file.unlink()
    if git("rev-parse", "HEAD") != upstream:
        git("merge", "--ff-only", "--no-stat", upstream)
    if git("rev-parse", "HEAD") != upstream:
        raise RuntimeError("工作树基线与远程 main 不一致")
    return False


def check(pending_file, preview=False):
    path = WORKTREE / DOCUMENT
    before = path.read_text()
    old = inventory(before)
    subprocess.run(["ruby", ".github/scripts/update-available-apps.rb"], cwd=WORKTREE, check=True)
    after = path.read_text()
    try:
        git("diff", "--check", "--", DOCUMENT)
        new = inventory(after)
        if git("status", "--porcelain=v1", "--untracked-files=all") not in ("", "M " + DOCUMENT):
            raise RuntimeError("检测期间出现额外改动，停止发布")
        if old == new:
            date = r"^核对日期为 .*（北京时间）。$"
            if re.sub(date, "", before, flags=re.M) != re.sub(date, "", after, flags=re.M):
                raise RuntimeError("状态表存在意外差异")
            print("状态、版本及项目提交均无变化")
            return False
        print(git("diff", "--", DOCUMENT))
        if preview:
            return True
        date = re.search(r"^核对日期为 (.+?)（北京时间）", after, re.M).group(1)
        git("commit", "--only", "-m", f"更新 {date} App 状态、商店版本与项目提交", "--", DOCUMENT)
        pending_file.write_text(git("rev-parse", "HEAD") + "\n")
        return True
    finally:
        if before != after and path.read_text() == after and git("diff", "--name-only", "--", DOCUMENT) == DOCUMENT:
            git("restore", "--worktree", "--", DOCUMENT)


def publish(preview=False):
    origin = git("remote", "get-url", "--push", "origin").removesuffix(".git")
    if origin not in ("https://github.com/use032026/majia", "git@github.com:use032026/majia"):
        raise RuntimeError("origin 推送地址与 majia 仓库不符")
    if git("branch", "--show-current") or Path(git("rev-parse", "--show-toplevel")) != WORKTREE:
        raise RuntimeError("需要独立工作树")
    git_dir = Path(git("rev-parse", "--absolute-git-dir"))
    pending_file = git_dir / "available-apps.pending"
    with (git_dir / "available-apps.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for attempt in range(2):
            upstream = fetch()
            pending = sync(upstream, pending_file)
            if not pending and not check(pending_file, preview):
                return
            if preview:
                print("预览完成，存在待发布的状态表变化")
                return
            head = git("rev-parse", "HEAD")
            if git("rev-parse", "HEAD^") != upstream or git("diff-tree", "--no-commit-id", "--name-only", "-r", head) != DOCUMENT:
                raise RuntimeError("提交范围超出状态表")
            try:
                git("push", "origin", f"HEAD:{REMOTE}")
            except subprocess.CalledProcessError:
                if attempt == 0 and fetch() != upstream:
                    continue
                raise
            remote = git("ls-remote", "--heads", "origin", REMOTE).split()
            if remote != [head, REMOTE]:
                if attempt == 0 and fetch() != upstream:
                    continue
                raise RuntimeError("远程 main 未确认本次提交")
            pending_file.unlink()
            print(f"远程 main 已核验 {head}")
            return


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="在独立工作树核对并发布 majia App 状态表")
    parser.add_argument("--dry-run", action="store_true", help="预览变化，不提交或推送")
    publish(preview=parser.parse_args().dry_run)
