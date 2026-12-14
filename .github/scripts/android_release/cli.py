"""Local driver. No write or workflow dispatch unless an execution mode is selected."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

from .cloud import Actions, WORKFLOW, secret_names
from .project import inspect_project
from .repository import inspect_git, publish, repository
from .signing import create_signing, load_signing, signing_dir
from .verify import check_tools, verify_aab


def arguments(argv):
    parser = argparse.ArgumentParser(description="Android 签名 AAB 自动化。默认只读检查，所有模式均不上传 Google Play。")
    parser.add_argument("app", help="登记键或项目路径，如 langpack 或 apps/langpack")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--bootstrap", action="store_true",
                       help="首次接入，登记并推送 main、生成或复用签名、补齐 Secrets、构建和验收")
    modes.add_argument("--build", action="store_true", help="使用已配置的签名从 main 云构建并验收")
    modes.add_argument("--resume", type=int, metavar="RUN_ID", help="继续等待、下载及验收已有运行，不重新触发")
    modes.add_argument("--verify", type=Path, metavar="AAB", help="仅离线验证已有 AAB")
    parser.add_argument("--version", metavar="1.0.0+1", help="覆盖本次版本，默认取 pubspec.yaml")
    parser.add_argument("--push", action="store_true", help="随 --build 提交该应用已暂存改动并推送 main")
    parser.add_argument("--signing-dir", type=Path, help="指定仓库外的原签名目录")
    parser.add_argument("--name", help="不能从 Android 标签识别时指定应用名")
    parser.add_argument("--prefix", help="新登记的 Repository Secret 前缀")
    args = parser.parse_args(argv)
    if args.push and not args.build:
        parser.error("--push 配合 --build 使用，--bootstrap 已包含推送")
    if args.resume is not None and args.resume <= 0:
        parser.error("RUN_ID 应为正整数")
    return args


def target_version(app, override):
    if override is None:
        return app.version, app.number
    m = re.fullmatch(r"([0-9]+\.[0-9]+\.[0-9]+)\+([1-9][0-9]{0,9})", override)
    if not m or int(m[2]) > 2100000000:
        raise ValueError("请使用 1.0.0+1 格式的版本，构建号范围 1 至 2100000000")
    return m[1], int(m[2])


def deliver(actions, run_id, app, root, expected, sha):
    """Publish the directory only after the downloaded AAB passes every check."""
    run, artifact = actions.wait(run_id, app.key, sha)
    base = root / app.path / "artifacts"
    if base.resolve() != base:
        raise ValueError("产物目录不可经过符号链接")
    base.mkdir(exist_ok=True)
    version, number = expected["version"], expected["number"]
    dest = base / f"android-release-{version}-{number}-run{run_id}-{run['run_attempt']}"
    if dest.exists() or dest.is_symlink():
        raise ValueError(f"不覆盖已有产物，使用 --verify 检查 {dest}")
    print(f"下载并核验 {artifact['name']}，共 {artifact['size_in_bytes']} 字节", flush=True)
    with tempfile.TemporaryDirectory(dir=base, prefix=".verify-") as temp:
        aab = Path(temp) / f"{app.name}-{version}-{number}-release.aab"
        actions.download(artifact, aab)
        result = verify_aab(aab, **expected)
        result.update(workflow={k: run[k] for k in ("id", "run_number", "run_attempt", "html_url",
                                                    "head_branch", "head_sha", "conclusion")},
                      artifact={k: artifact[k] for k in ("id", "name", "digest", "expires_at")},
                      archive_digest_verified=True, google_play_upload=False, aab=aab.name, size_bytes=aab.stat().st_size)
        (aab.parent / "verification.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
        (aab.parent / "SHA256SUMS.txt").write_text(f"{result['sha256']}  {aab.name}\n")
        aab.parent.rename(dest)
    print("验收通过", dest / aab.name, "\nSHA-256", result["sha256"])
    if result.get("warnings"):
        print("验签工具有提示，详见", dest / "verification.json")


def run(root, args):
    app = inspect_project(root, args.app, name=args.name, prefix=args.prefix)
    version, number = target_version(app, args.version)
    directory = args.signing_dir or signing_dir(app.name)
    checking = not (args.verify or args.resume or args.build or args.bootstrap)
    issues = []

    def probe(label, fn):
        try:
            return fn()
        except (ValueError, OSError, subprocess.TimeoutExpired) as error:
            if not checking:
                raise
            issues.append(f"{label}未核验，{error}")
            return None

    print(f"{app.key} · {app.name} · {app.package} · {version} ({number})")
    print("项目", app.path)
    print("签名目录", directory)
    signing = probe("本地签名", lambda: load_signing(directory))
    print("证书 SHA-256", signing.fingerprint if signing else "无可用本地签名")
    tools = probe("验收工具", check_tools)
    if tools:
        print("bundletool", tools)
    if not signing and (args.verify or args.resume or args.build):
        raise ValueError("请找回该应用的原签名目录，可用 --signing-dir 指定")
    if args.verify:
        result = verify_aab(args.verify, package=app.package, version=version, number=number,
                            certificate=signing.certificate)
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return 0

    actions = Actions(repository(root))
    run_id, sha = args.resume, None
    if not run_id:
        print("仓库", actions.repo, flush=True)
        remote = probe("远端 main", actions.main_sha)
        state = inspect_git(root, app, remote)
        print("main 本地", state.head, "远端", remote or "未核验")
        if app.edits:
            print("待自动接入", ", ".join(app.edits))
        if state.staged:
            print("应用已暂存", *state.staged, sep="\n  ")
        workflow = probe("工作流", lambda: actions.api(f"actions/workflows/{WORKFLOW}"))
        if workflow and workflow["state"] != "active":
            issues.append("Android Package 工作流未启用")
        missing = probe("签名 Secrets", lambda: actions.missing(app.prefix))
        if missing is not None:
            print("缺少 Secrets " + ", ".join(sorted(missing)) if missing else "签名 Secrets 已齐全")
        has_remote_key = missing is not None and missing != secret_names(app.prefix)
        issues.extend(state.issues)
        if not app.registered and signing and not args.signing_dir:
            issues.append("新项目已有同名签名目录，请先核对归属，再用 --signing-dir 明确指定原签名")
        if args.signing_dir and not signing:
            issues.append("--signing-dir 指定的原签名不存在，禁止在此创建新密钥")
        if has_remote_key and not signing:
            issues.append("远端已有部分或全部签名配置，请找回原签名，禁止重新生成")
        if has_remote_key and not app.registered:
            issues.append("新应用的 Secret 前缀已被使用，请先核实身份")
        if checking:
            for issue in issues:
                print("需处理", issue)
            ready = not (issues or app.edits or state.staged or state.head != remote or not signing or missing)
            print("只读检查完成，" + ("可直接 --build" if ready else "尚不能直接 --build"))
            return 0 if ready else 2
        if args.build and (missing or app.edits):
            issues.append("首次接入或补齐 Secrets 需要 --bootstrap")
        if not (args.bootstrap or args.push) and (state.head != remote or state.staged):
            issues.append("存在待发布代码，请核对后加 --push")
        if issues:
            raise ValueError("\n".join(issues))
        sha = publish(root, app, state, remote, actions) if args.bootstrap or args.push else remote
        if not signing:
            signing = create_signing(directory, app.name)
            print("已创建签名，证书 SHA-256", signing.fingerprint)
        if missing:
            actions.configure(app.prefix, signing, missing)
        if actions.main_sha() != sha:
            raise ValueError("main 已发生变化，未触发工作流")
        print("云构建 main", sha, flush=True)
        run_id = actions.dispatch(app.key, version, number)

    expected = dict(package=app.package, version=version, number=number, certificate=signing.certificate)
    try:
        deliver(actions, run_id, app, root, expected, sha)
    except (Exception, KeyboardInterrupt):
        print(f"已保留云端运行编号，可用 --resume {run_id} --version {version}+{number} 继续", file=sys.stderr)
        raise
    return 0


def main(root, argv=None):
    args = arguments(argv)
    try:
        return run(root, args)
    except (ValueError, OSError, subprocess.TimeoutExpired, zipfile.BadZipFile) as error:
        print("已停止", error, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130
