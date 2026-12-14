"""Keep an upload attempt distinct from the App Store version and TestFlight availability."""
from __future__ import annotations

import json
import re
import subprocess
from pathlib import Path


def inventory(signing, version):
    values = signing.variables
    payload = {"bundle": values["IOS_BUNDLE_ID"], "version": version,
               "key_id": values["ASC_KEY_ID"], "issuer_id": values["ASC_ISSUER_ID"],
               "key": signing.secrets["ASC_API_KEY_P8"].decode("ascii")}
    proc = subprocess.run(["ruby", str(Path(__file__).with_name("inventory.rb"))],
                          input=json.dumps(payload).encode(), capture_output=True, timeout=120)
    if proc.returncode:
        status = re.search(rb"ASC HTTP [0-9]{3}", proc.stderr)
        reason = status[0].decode() if status else "请检查网络、应用记录和 API 权限"
        raise RuntimeError("ASC 只读预检失败，" + reason)
    result = json.loads(proc.stdout)
    check_inventory(result, values["IOS_BUNDLE_ID"], version, signing.app_id)
    return result


def check_inventory(data, bundle, version, app_id=""):
    if (data.get("platform") != "IOS" or data["app"]["bundle_id"] != bundle
            or (app_id and data["app"]["id"] != app_id) or data["marketing_version"] != version
            or not isinstance(data["build_uploads"], list) or not isinstance(data["prerelease_builds"], list)):
        raise RuntimeError("ASC 记录与签名资料、应用或版本不匹配")


def check_number(data, build, retry_failed=False):
    for entry in data["prerelease_builds"]:
        if entry["version"] == build:
            raise RuntimeError(f"ASC 已存在构建 {build}，状态 {entry['processing_state']}，不会重复上传")
    uploads = [a for a in data["build_uploads"] if a["version"] == build]
    if any(a["state"] != "FAILED" for a in uploads):
        raise RuntimeError(f"ASC 已接收或正在处理构建 {build}，请先核对原运行")
    if uploads and not retry_failed:
        raise RuntimeError("该构建号已有失败记录，修复原因后可用 --retry-failed 复用原号")
    return {a["id"] for a in uploads}


def confirm(status, version, build, previous=(), app_id="", observed=None):
    if (status["marketing_version"] != version or str(status["build_number"]) != build
            or (app_id and str(status["app_id"]) != app_id)):
        raise RuntimeError("云端 ASC 应用或版本与预期不符")
    upload_id = status.get("build_upload_id")
    if upload_id in previous:
        raise RuntimeError("云端命中了旧上传记录，请核对 ASC 新上传 ID，切勿直接重传")
    errors = status.get("build_upload_errors") or []
    if (not status.get("asc_build_id") or not upload_id or status.get("build_upload_state") != "COMPLETE"
            or status.get("processing_state") != "VALID" or errors):
        codes = [str(e.get("code")) for e in errors if isinstance(e, dict)]
        reason = ", ".join(c for c in codes if re.fullmatch("[0-9A-Z_-]+", c)) or "未确认 COMPLETE 和 VALID"
        raise RuntimeError("ASC 验收失败，" + reason + "，请先回查上传记录")
    if observed:
        matches_upload = any(a["id"] == upload_id and a["version"] == build and a["state"] == "COMPLETE"
                             for a in observed["build_uploads"])
        matches_build = any(b["id"] == status["asc_build_id"] and b["version"] == build
                            and b["processing_state"] == "VALID" for b in observed["prerelease_builds"])
        if not (matches_upload and matches_build and observed["app"]["id"] == str(status["app_id"])):
            raise RuntimeError("ASC 实时上传记录与云端验收结果不一致，请用 --resume 复查")
    return {name: status.get(name) for name in (
        "app_id", "build_upload_id", "asc_build_id", "build_upload_state",
        "processing_state", "testflight_internal_state", "build_upload_warnings")}
