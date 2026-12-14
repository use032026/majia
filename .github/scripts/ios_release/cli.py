"""Operator entry point. With no mode, only read local configuration, GitHub and ASC."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import zipfile

from . import asc, repository
from .cloud import Cloud
from .delivery import cloud_inventory, deliver, signature
from .project import discover
from .signing import load_signing
from .verify import verify_ipa


def arguments(argv):
    p = argparse.ArgumentParser(description="majia iOS 签名与验收。默认只读，只有 --bootstrap 或 --build 配合 --upload 才上传，不提审。")
    p.add_argument("app", help="工程目录名或 apps/... 路径")
    modes = p.add_mutually_exclusive_group()
    modes.add_argument("--bootstrap", action="store_true", help="首次接入，生成缺失工作流、提交并推送、补齐环境、云构建和验收")
    modes.add_argument("--configure", action="store_true", help="仅补齐本应用的 GitHub Environment，不推送也不构建")
    modes.add_argument("--build", action="store_true", help="使用 main 和已有云端配置签名打包")
    modes.add_argument("--resume", type=int, metavar="RUN_ID", help="继续等待、下载及验收已有运行，不触发构建")
    modes.add_argument("--verify", metavar="IPA", type=Path, help="仅离线复验 IPA")
    p.add_argument("--version", metavar="1.0.0+1", help="覆盖本次版本与构建号，默认取 pubspec.yaml")
    p.add_argument("--signing-dir", type=Path, help="仓库外的 Apple 签名资料根目录")
    p.add_argument("--upload", action="store_true", help="包含 ASC 凭据与预检。仅在构建模式执行上传")
    p.add_argument("--retry-failed", action="store_true", help="已修复失败原因时允许复用只有 FAILED 记录的构建号")
    p.add_argument("--push", action="store_true", help="配合 --build 发布目标应用已暂存的改动，--bootstrap 已包含此步骤")
    p.add_argument("--dsym", type=Path, help="配合 --verify 校验 dSYMs.zip")
    args = p.parse_args(argv)
    if args.push and not args.build:
        p.error("--push 只与 --build 搭配")
    if args.retry_failed and (not args.upload or args.resume is not None or args.configure):
        p.error("--retry-failed 仅用于上传预检或上传构建")
    if args.resume is not None and args.resume < 1:
        p.error("RUN_ID 必须为正整数")
    if (args.dsym and not args.verify) or (args.verify and args.upload):
        p.error("--dsym 仅用于 --verify，离线验证不使用 --upload")
    return args


def target_version(value):
    m = re.fullmatch(r"((?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2})\+([1-9][0-9]*)", value)
    if not m:
        raise RuntimeError("请指定 1.0.0+1 格式的版本和构建号")
    return m[1], m[2]


def kit(root, app, args):
    directory = args.signing_dir
    if not directory and app.targets == 1 and not (args.verify or args.resume or (args.build and not args.upload)):
        matches = [p for p in (Path.home() / "Desktop").glob("*_" + app.bundle) if p.is_dir()]
        if len(matches) > 1:
            raise RuntimeError("桌面上有多套相同包名的资料，请用 --signing-dir 指定")
        directory = matches[0] if matches else None
    if not directory:
        if args.configure or args.bootstrap:
            raise RuntimeError("未定位本应用 Apple 签名资料，请用 --signing-dir 指定")
        return None
    directory = directory.expanduser().absolute()
    if directory.resolve().is_relative_to(root):
        raise RuntimeError("签名资料必须在仓库外")
    if app.targets != 1:
        raise RuntimeError("单份资料不能配置多 Target，请为扩展独立准备描述文件，已有配置可用 --build")
    return load_signing(directory, app.bundle, app.scheme, args.upload)


def run(root, args):
    app = discover(root, args.app)
    version, build = target_version(args.version or app.version)
    configuring = args.bootstrap or args.configure
    pushing = args.bootstrap or args.push
    preview = not (configuring or args.build or args.verify or args.resume)
    issues = []

    def probe(fn):
        try:
            return fn()
        except (RuntimeError, OSError, subprocess.TimeoutExpired) as exc:
            if not preview:
                raise
            issues.append(str(exc))

    print(f"{app.path.relative_to(root)} · {app.bundle} · {app.scheme} · {version} ({build})")
    print(app.workflow.name, "·", app.environment, flush=True)
    for warning in app.warnings:
        print("注意", warning)
    signing = probe(lambda: kit(root, app, args))
    if signing:
        print("本地签名资料已核验")
    if args.verify:
        result = verify_ipa(args.verify, app.bundle, version, build, dsym=args.dsym, **signature(signing))
        print("IPA 验证通过", result["ipa_sha256"])
        return 0

    repository.check_origin(root)
    cloud = Cloud()
    run_id = args.resume
    sha = None
    previous = set()
    app_id = signing.app_id if signing else ""
    team = ""
    if not run_id:
        if app.bundle.lower().startswith("com.example."):
            issues.append("请先确认真实的生产 Bundle ID")
        remote = probe(cloud.main_sha)
        plan = repository.inspect(root, app, remote)
        print("main 本地", plan.head, "远端", remote or "未核验")
        issues.extend(plan.issues)
        if plan.staged:
            print("本次应用已暂存文件", *plan.staged, sep="\n  ")
        if not pushing and (plan.staged or plan.head != remote):
            issues.append("存在未发布提交或暂存改动，请先同步，或在授权后使用推送模式")
        if not configuring and (not app.workflow.exists() or not (app.path / "app-store/metadata.yml").exists()):
            issues.append("尚缺应用工作流或元数据模板，可通过 --bootstrap 生成")
        env = probe(lambda: cloud.environment(app.environment))
        if env:
            probe(lambda: env.check(app, signing, args.upload))
            variables, secrets = env.missing(args.upload)
            print("环境分支策略", env.policy)
            for label, names in (("Variables", variables), ("Secrets", secrets)):
                print(label, "缺少 " + ", ".join(names) if names else "已齐全")
            if not configuring and (variables or secrets):
                issues.append("需先补齐本应用 Environment")
            if configuring and env.policy == "custom":
                issues.append("已有自定义环境保护规则，不自动改写")
            if env.policy != "main" and not configuring:
                print("注意，当前环境没有仅限 main 的部署规则，本工具只从 main 触发")
            if configuring and app.targets != 1:
                issues.append("多 Target 应用需要覆盖所有扩展的描述文件归档")
        registered = app.workflow.exists() and remote and plan.head == remote
        if registered and not args.configure and not plan.issues:
            probe(lambda: cloud.available(app.workflow.name))
        if args.upload and signing:
            data = probe(lambda: asc.inventory(signing, version))
            if data:
                app_id = data["app"]["id"]
                print("ASC 应用与 Bundle ID 已核对")
                if not args.configure:
                    previous = probe(lambda: asc.check_number(data, build, args.retry_failed))
        elif args.upload and preview:
            issues.append("未找到可在本机只读查询 ASC 的签名资料，无法确认构建号")
        if issues:
            for item in issues:
                print("需处理", item)
            return 2
        if preview:
            print("只读预检通过，未写入配置、推送或触发运行")
            return 0
        if args.configure:
            if (repository.inspect(root, app, remote) != plan or discover(root, args.app) != app
                    or cloud.main_sha() != remote):
                raise RuntimeError("当前分支、发布配置或远端 main 已变化，未写入凭据")
            cloud.configure(app, env, signing, args.upload)
            print("环境回读通过，未触发构建")
            return 0
        if args.upload and not signing:
            data = cloud_inventory(cloud, app, version, remote)
            app_id = data["app"]["id"]
            previous = asc.check_number(data, build, args.retry_failed)
        new_workflow = not app.workflow.exists()
        sha = repository.publish(root, app, remote, plan, cloud, args.bootstrap) if pushing else remote
        if new_workflow:
            cloud.wait_registration(app.workflow.name)
        if not registered or pushing:
            cloud.available(app.workflow.name)
        if configuring:
            if cloud.main_sha() != sha or discover(root, args.app) != app:
                raise RuntimeError("项目或远端 main 已变化，未写入凭据")
            env = cloud.configure(app, env, signing, args.upload)
        if cloud.environment(app.environment) != env or cloud.main_sha() != sha:
            raise RuntimeError("main 或签名环境在触发前已变化")
        team = env.variables["APPLE_TEAM_ID"]
        fields = dict(app.inputs, marketing_version=version, build_number=build,
                      upload_to_asc=str(args.upload).lower())
        if app.sha_guard:
            fields["expected_sha"] = sha
        print("云构建 main", sha, "上传 ASC" if args.upload else "仅签名", flush=True)
        run_id = cloud.dispatch(app.workflow.name, fields)

    try:
        deliver(cloud, app, version, build, run_id, sha=sha, signing=signing, team=team,
                upload=None if args.resume and not args.upload else args.upload, previous=previous, app_id=app_id)
    except (Exception, KeyboardInterrupt):
        print(f"请保留运行编号 {run_id}，中断时用 --resume {run_id} --version {version}+{build} 继续，勿重复触发",
              file=sys.stderr)
        raise
    return 0


def main(root, argv=None):
    args = arguments(argv)
    old = os.umask(0o077)
    try:
        return run(root, args)
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as exc:
        print("已停止", exc, file=sys.stderr)
    except (KeyError, TypeError, ValueError, zipfile.BadZipFile):
        print("已停止，配置或服务响应不符合预期", file=sys.stderr)
    except KeyboardInterrupt:
        return 130
    finally:
        os.umask(old)
    return 1
