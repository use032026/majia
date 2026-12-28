"""Local, offline checks for iOS build artifacts. Never execute code from an IPA."""
import hashlib
import os
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import unicodedata
import zipfile
import zlib
from contextlib import contextmanager
from pathlib import Path
from typing import Optional

from .signing import validate_profile


def _sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


@contextmanager
def _archive(path):
    """Validate every member, including ignored files, before extracting anything."""
    try:
        with zipfile.ZipFile(path) as archive:
            members = archive.infolist()
            if len(members) > 100000 or sum(m.file_size for m in members) > 8 * 1024**3:
                raise RuntimeError("ZIP 解压大小或文件数量超出上限")
            seen = set()
            files = {}
            for entry in members:
                name = entry.filename
                parts = name.removesuffix("/").split("/")
                if (entry.orig_filename != name or re.search(r"[\\:\x00-\x1f\x7f]", name)
                        or any(p in ("", ".", "..") for p in parts) or len(parts) > 128):
                    raise RuntimeError("ZIP 包含不安全的路径")
                key = unicodedata.normalize("NFD", "/".join(parts)).casefold()
                if key in seen:
                    raise RuntimeError("ZIP 包含重复或大小写冲突的路径")
                seen.add(key)
                expected = stat.S_IFDIR if entry.is_dir() else stat.S_IFREG
                if stat.S_IFMT(entry.external_attr >> 16) not in (0, expected) or entry.flag_bits & 1:
                    raise RuntimeError("ZIP 包含链接、特殊文件或加密文件")
                if entry.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED):
                    raise RuntimeError("ZIP 压缩格式不受支持")
                if not entry.is_dir():
                    files[name] = entry
            yield archive, files
    except (zipfile.BadZipFile, zipfile.LargeZipFile, EOFError, OSError,
            NotImplementedError, ValueError, zlib.error) as exc:
        raise RuntimeError("ZIP 无法安全读取或写入，请检查文件完整性和输出路径") from exc


def _extract(archive, entry, path):
    # All writes are exclusive and take place inside a private temporary directory.
    path.parent.mkdir(parents=True, exist_ok=True)
    with archive.open(entry) as source, path.open("xb") as target:
        shutil.copyfileobj(source, target, length=1024 * 1024)
        if target.tell() != entry.file_size:
            raise RuntimeError("ZIP 解压文件长度与目录记录不符")
    path.chmod(0o700 if (entry.external_attr >> 16) & 0o111 else 0o600)


def extract_artifact(archive: Path, dest: Path, upload_status: bool = False, *, ptdfx_check=False) -> dict[str, Path]:
    """Export only the pinned action's IPA, inspection, metadata, symbols or ASC report."""
    with _archive(archive) as (source, files):
        if ptdfx_check:
            selected = {"check": "ptdfx-ipa-check.json"}
        elif upload_status:
            selected = {"asc": "asc-status.json"}
        else:
            ipas = [n for n in files if re.fullmatch(r"export/[^/]+\.ipa", n)]
            if len(ipas) != 1:
                raise RuntimeError("构建产物必须在 export 下包含唯一的 IPA")
            selected = {"ipa": ipas[0], "metadata": "build-metadata.json", "inspection": "ipa-inspection.json"}
            if "dSYMs.zip" in files:
                selected["dsym"] = "dSYMs.zip"
        if any(n not in files or not files[n].file_size for n in selected.values()):
            raise RuntimeError("上传结果缺少有效的 asc-status.json" if upload_status else "构建产物缺失或为空")
        if dest.is_symlink():
            raise RuntimeError("产物输出目录不能是符号链接")
        dest.mkdir(mode=0o700, parents=True, exist_ok=True)
        targets = {key: dest / Path(name).name for key, name in selected.items()}
        with tempfile.TemporaryDirectory(dir=dest) as stage:
            pending = {}
            for key, name in selected.items():
                target = targets[key]
                candidate = Path(stage) / key
                _extract(source, files[name], candidate)
                if target.is_symlink() or (target.exists() and (
                        not target.is_file() or _sha256(target) != _sha256(candidate))):
                    raise RuntimeError("输出路径已有不同内容或符号链接，拒绝覆盖")
                if not target.exists():
                    pending[target] = candidate
            for target, candidate in pending.items():
                os.link(candidate, target)  # Atomic, including when another download races us.
        return targets


def _run(tool, *args):
    try:
        result = subprocess.run(
            ["/usr/bin/" + tool, *args], capture_output=True, timeout=180, stdin=subprocess.DEVNULL
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise RuntimeError(f"无法运行 {tool} 或校验超时，请检查 macOS 和 Xcode 工具链") from exc
    if result.returncode:
        # Diagnostics can include identities, entitlements and profile contents.
        raise RuntimeError(f"{tool} 校验失败，退出码 {result.returncode}")
    return result


def _plist(data, label):
    try:
        value = plistlib.loads(data)
    except Exception as exc:
        raise RuntimeError(f"无法解析{label}") from exc
    if not isinstance(value, dict):
        raise RuntimeError(f"{label}格式无效")
    return value


def _signature(app, prefix, bundle_id, team, certificate_sha256, profile_sha256):
    details = _run("codesign", "-d", "--verbose=4", "--extract-certificates=" + str(prefix),
                   "--entitlements", "-", "--xml", app)
    found = re.search(rb"^TeamIdentifier=([A-Z0-9]{10})$", details.stderr, re.M)
    if not found or (team and found[1].decode() != team):
        raise RuntimeError("IPA 签名团队与预期不符")
    team = found[1].decode()
    leaf = Path(str(prefix) + "0").read_bytes()
    fingerprint = hashlib.sha256(leaf).hexdigest()
    if not leaf or (certificate_sha256 and fingerprint != certificate_sha256.lower()):
        raise RuntimeError("IPA 签名证书与预期不符")
    path = app / "embedded.mobileprovision"
    if not path.is_file():
        raise RuntimeError("IPA 缺少嵌入描述文件")
    digest = _sha256(path)
    if profile_sha256 and digest != profile_sha256.lower():
        raise RuntimeError("IPA 描述文件摘要与预期不符")
    profile = _plist(_run("security", "cms", "-D", "-i", path).stdout, "嵌入描述文件")
    app_id = validate_profile(profile, leaf, team, bundle_id)
    signed = _plist(details.stdout, "代码签名权限")
    if (signed.get("get-task-allow") or signed.get("application-identifier") != app_id
            or signed.get("com.apple.developer.team-identifier") != team):
        raise RuntimeError("代码签名、描述文件与应用标识或团队不一致")
    return {"team_id": team, "certificate_sha256": fingerprint, "profile_sha256": digest}


def _arm64_uuid(binary):
    output = _run("dwarfdump", "--uuid", binary).stdout
    matches = re.findall(rb"^UUID: ([A-Fa-f0-9-]{36}) \(arm64\)", output, re.M)
    if len(matches) != 1:
        raise RuntimeError("无法读取唯一的 arm64 UUID")
    return matches[0].decode().upper()


def _verify_symbols(dsym, app, binary, temp):
    with _archive(dsym) as (archive, files):
        name = f"dSYMs/{app.name}.dSYM/Contents/Resources/DWARF/{binary.name}"
        if name not in files:
            raise RuntimeError("dSYMs.zip 缺少主应用符号文件")
        symbol = temp / "symbols"
        _extract(archive, files[name], symbol)
    uuid = _arm64_uuid(binary)
    if uuid != _arm64_uuid(symbol):
        raise RuntimeError("主应用与 dSYM 的 arm64 UUID 不一致")
    return uuid


def verify_ipa(ipa: Path, bundle: str, version: str, build: str, *, team: str = "",
               certificate_sha256: str = "", profile_sha256: str = "",
               dsym: Optional[Path] = None) -> dict:
    """Verify the main app and any signed extensions. The profile pin applies to the main app only."""
    try:
        with tempfile.TemporaryDirectory() as workspace:
            temp = Path(workspace)
            with _archive(ipa) as (archive, files):
                if any(Path(name).suffix.lower() in {".p8", ".p12", ".pfx", ".jks", ".keystore"}
                       for name in files):
                    raise RuntimeError("IPA 含有疑似签名私钥文件，已停止验收")
                for name, entry in files.items():
                    if name.startswith("Payload/"):
                        _extract(archive, entry, temp / name)
            payload = temp / "Payload"
            apps = list(payload.glob("*.app"))
            if len(apps) != 1 or not apps[0].is_dir():
                raise RuntimeError("IPA 的 Payload 必须包含唯一主应用")
            main = apps[0]
            _run("codesign", "--verify", "--deep", "--strict", "-R=anchor apple generic", main)
            targets = [main] + sorted(p for p in main.rglob("*") if p.suffix in (".app", ".appex"))
            bundles = []
            for index, app in enumerate(targets):
                info = _plist((app / "Info.plist").read_bytes(), "应用 Info.plist")
                identifier = info.get("CFBundleIdentifier")
                if (not isinstance(identifier, str) or identifier in bundles
                        or (app == main and identifier != bundle)
                        or (app != main and not identifier.startswith(bundle + "."))):
                    raise RuntimeError("IPA 的应用或扩展 Bundle ID 与预期不符")
                if (info.get("CFBundleShortVersionString") != version or info.get("CFBundleVersion") != str(build)):
                    raise RuntimeError("IPA 的版本或构建号与预期不符")
                bundles.append(identifier)
                identity = _signature(app, temp / f"cert-{index}-", identifier, team,
                                      certificate_sha256, profile_sha256 if app == main else "")
                if app == main:
                    main_info, signer = info, identity
                    team, certificate_sha256 = signer["team_id"], signer["certificate_sha256"]
            executable = main_info.get("CFBundleExecutable")
            if not isinstance(executable, str) or not executable or Path(executable).name != executable:
                raise RuntimeError("主应用可执行文件名称无效")
            binary = main / executable
            if not binary.is_file():
                raise RuntimeError("IPA 缺少主应用可执行文件")
            architectures = _run("lipo", "-archs", binary).stdout.decode().split()
            if ("arm64" not in architectures or "x86_64" in architectures
                    or main_info.get("DTPlatformName") != "iphoneos"):
                raise RuntimeError("IPA 主应用必须为 arm64 iPhoneOS 真机包")
            report = {
                "ipa_sha256": _sha256(ipa), "bundle_id": bundle, "marketing_version": version,
                "build_number": str(build), "architectures": architectures, "bundles": bundles,
                "sdk": main_info.get("DTSDKName"), "minimum_os_version": main_info.get("MinimumOSVersion"),
                **signer,
            }
            if dsym is not None:
                report["dsym_uuid"] = _verify_symbols(dsym, main, binary, temp)
            return report
    except (OSError, ValueError) as exc:
        raise RuntimeError("无法读取 IPA、签名或符号文件，请确认产物完整") from exc
