"""Tie a local signed app to the exact remote run, upload and Apple build."""
from __future__ import annotations

import hashlib
import io
import json
from pathlib import Path
import re
import tempfile
import zipfile

from . import asc
from .repository import REPO
from .verify import extract_artifact, verify_ipa


def signature(signing, team=""):
    if not signing:
        return dict(team=team)
    return dict(team=signing.variables["APPLE_TEAM_ID"], certificate_sha256=signing.certificate_sha256,
                profile_sha256=signing.profile_sha256)


def cloud_inventory(cloud, app, version, sha):
    """For previously configured apps, only run the repo's read-only ASC inventory."""
    name = "asc-review-status.yml"
    text = (app.workflow.parent / name).read_text()
    if not re.search(r"(?m)^ +- " + re.escape(app.environment) + r" *$", text):
        raise RuntimeError("该环境未接入云端只读清单，请传 --signing-dir 使用本地 ASC 资料预检")
    run_id = cloud.dispatch(name, {"app_environment": app.environment, "build_inventory_version": version,
                                   "include_store_metadata": "false"})
    run = cloud.wait(name, run_id, sha)
    if run["conclusion"] != "success":
        raise RuntimeError("只读构建清单查询未通过，未触发签名打包")
    item = cloud.artifact(run, "asc-review-status-" + app.environment)
    with tempfile.TemporaryDirectory() as stage:
        path = Path(stage) / "inventory.zip"
        cloud.download(item, path)
        with zipfile.ZipFile(path) as z:
            if z.namelist() != ["asc-build-inventory.json"] or z.infolist()[0].file_size > 8 * 1024**2:
                raise RuntimeError("ASC 只读清单归档异常")
            data = json.loads(z.read(z.infolist()[0]))
    asc.check_inventory(data, app.bundle, version)
    return data


def check_metadata(meta, run, version, build, upload):
    expected = {"repository": REPO, "run_id": str(run["id"]), "run_attempt": str(run["run_attempt"]),
                "source_sha": run["head_sha"], "source_ref": "refs/heads/main", "event_name": "workflow_dispatch",
                "marketing_version": version, "build_number": build}
    if any(meta.get(k) != v for k, v in expected.items()):
        raise RuntimeError("产物提交、运行编号或版本与预期不一致")
    if any(meta.get(k) is not False for k in ("app_store_enabled", "submit_to_review",
                                              "update_asc_text_metadata", "replace_asc_media")):
        raise RuntimeError("本工具只验收单纯签名或上传运行，产物含其他商店操作")
    if not isinstance(meta.get("upload_to_asc"), bool) or (upload is not None and meta["upload_to_asc"] != upload):
        raise RuntimeError("运行的 ASC 上传开关与预期不一致")
    return meta["upload_to_asc"]


def log_digest(cloud, run):
    raw = cloud.download_logs(run)
    with zipfile.ZipFile(io.BytesIO(raw)) as logs:
        if sum(f.file_size for f in logs.infolist()) > 256 * 1024**2:
            raise RuntimeError("云端日志过大，无法核对导出摘要")
        hashes = set()
        for member in logs.infolist():
            if member.filename.endswith(".txt"):
                hashes.update(re.findall(rb"Exported IPA SHA-256: *([a-fA-F0-9]{64})\b", logs.read(member)))
    if len(hashes) != 1:
        raise RuntimeError("缺少唯一的云端 IPA SHA-256")
    return hashes.pop().decode().lower()


def deliver(cloud, app, version, build, run_id, *, sha=None, signing=None, team="", upload=None,
            previous=(), app_id=""):
    run = cloud.wait(app.workflow.name, run_id, sha)
    base = app.path / "artifacts"
    if base.resolve() != base:
        raise RuntimeError("交付目录不能经过符号链接")
    base.mkdir(mode=0o700, exist_ok=True)
    dest = base / f"ios-release-{version}-{build}-run{run_id}-{int(run['run_attempt'])}"
    if dest.exists() or dest.is_symlink():
        raise RuntimeError(f"不覆盖既有交付目录，请用 --verify 复验其中的 IPA，{dest}")
    with tempfile.TemporaryDirectory(dir=base, prefix=".ios-verify-") as stage:
        work = Path(stage)
        output = work / "verified"
        receipts = {}

        def extract(prefix, status=False, *, ptdfx_check=False):
            item = cloud.artifact(run, prefix)
            print("下载并核验", item["name"], item["size_in_bytes"], "字节", flush=True)
            archive = work / (prefix + ".zip")
            if prefix not in receipts:
                cloud.download(item, archive)
            elif receipts[prefix]["id"] != item["id"]:
                raise RuntimeError("构建产物在核验期间发生变化")
            receipts[prefix] = {k: item[k] for k in ("name", "id", "digest")}
            return extract_artifact(archive, output, status, ptdfx_check=ptdfx_check)

        if run["conclusion"] != "success":
            # Even a failed run can have sent bytes to Apple. Never dispatch to recover it.
            if upload is not False and run["conclusion"] == "failure":
                try:
                    report = json.loads(extract("ios-upload-status", True)["asc"].read_bytes())
                except RuntimeError:
                    report = None
                if report:
                    asc.confirm(report, version, build, previous, app_id)
            raise RuntimeError(f"Actions 未成功（{run['conclusion']}），请先核对构建日志及 ASC 记录")

        files = extract("ios-build")
        meta = json.loads(files["metadata"].read_bytes())
        gated = app.environment == "filepeek-production" and meta.get("upload_to_asc") is False
        uploaded = check_metadata(meta, run, version, build, False if gated else upload)
        result = verify_ipa(files["ipa"], app.bundle, version, build, dsym=files.get("dsym"),
                            **signature(signing, team))
        inspection = json.loads(files["inspection"].read_bytes())
        if (inspection["primary_bundle_id"] != app.bundle or inspection["marketing_version"] != version
                or str(inspection["build_number"]) != build or len(result["bundles"]) != app.targets
                or {entry["bundle_id"] for entry in inspection["bundles"]} != set(result["bundles"])
                or any(entry["team_id"] != result["team_id"] for entry in inspection["bundles"])):
            raise RuntimeError("云端 IPA 检查记录与本地验签不一致")
        if log_digest(cloud, run) != result["ipa_sha256"]:
            raise RuntimeError("本地 IPA 与云端导出 SHA-256 不同")

        if gated:
            check_path = extract("ios-upload-status", ptdfx_check=True)["check"]
            check = json.loads(check_path.read_bytes())
            uploaded = check.get("upload_requested")
            if (check.get("sha256") != result["ipa_sha256"] or check.get("matches") != 0
                    or not isinstance(uploaded, bool) or (upload is not None and upload != uploaded)):
                raise RuntimeError("PTDFX 的 IPA 检查或上传请求与构建不符")

        result.update(run_id=run_id, run_attempt=run["run_attempt"], source_sha=run["head_sha"],
                      workflow_url=run["html_url"], ipa=files["ipa"].name, archives=receipts,
                      upload_to_asc=uploaded, submitted_to_review=False)
        if uploaded:
            status = json.loads(extract("ios-upload-status", True)["asc"].read_bytes())
            live = asc.inventory(signing, version) if signing and "ASC_API_KEY_P8" in signing.secrets else None
            result["asc"] = asc.confirm(status, version, build, previous, app_id, live)
            result["live_inventory_verified"] = live is not None
        sums = f"{result['ipa_sha256']}  {files['ipa'].name}\n"
        if files.get("dsym"):
            sums += hashlib.sha256(files["dsym"].read_bytes()).hexdigest() + "  dSYMs.zip\n"
        (output / "SHA256SUMS.txt").write_text(sums)
        (output / "verification.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
        output.rename(dest)
    print("验收通过", dest / result["ipa"], "\nSHA-256", result["ipa_sha256"], "\n报告", dest / "verification.json")
    if uploaded:
        state = result["asc"]
        print("ASC COMPLETE · VALID", state["asc_build_id"], "TestFlight", state.get("testflight_internal_state"))
        if state.get("build_upload_warnings"):
            print("ASC 有警告，详见验收报告")
    return dest
