"""Collect an existing, verified Android release bundle for the desktop review kit."""

from __future__ import annotations

from base64 import b64decode
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import sys
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile
from xml.etree import ElementTree as ET
from zlib import error as DecompressionError


def _digest(path: Path) -> str:
    digest = sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _release_record(path: Path) -> dict:
    if path.is_symlink():
        raise ValueError("验收记录是符号链接")
    record = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(record, dict):
        raise ValueError("验收记录格式无效")
    name = record.get("aab")
    if (not isinstance(name, str) or Path(name).name != name
            or Path(name).suffix.lower() != ".aab"):
        raise ValueError("验收记录未指定有效的 AAB 文件名")
    if (not re.fullmatch(r"[0-9a-fA-F]{64}", str(record.get("sha256", "")))
            or not re.fullmatch(r"[0-9a-fA-F]{64}", str(record.get("certificate_sha256", "")))
            or record.get("jarsigner_strict") != "passed"
            or record.get("bundletool_validation") != "passed"
            or any(str(record.get(key)).lower() != "false" for key in ("debuggable", "test_only"))):
        raise ValueError("验收记录缺少正式签名、归档校验或非调试状态")
    return record


def _load_verifier():
    scripts = Path(__file__).resolve().parents[4] / ".github/scripts"
    sys.path.insert(0, str(scripts))
    try:
        from android_release import verify
    finally:
        sys.path.pop(0)
    return verify


def _check_bundle(path: Path, record: dict) -> str | None:
    expected = record["sha256"].lower()
    if _digest(path) != expected:
        raise ValueError("AAB 的 SHA-256 与验收记录不符")
    with ZipFile(path) as archive:
        names = set(archive.namelist())
        signatures = [name.rsplit(".", 1)[0] for name in names if re.fullmatch(
            r"META-INF/[^/]+\.(RSA|DSA|EC)", name, re.I
        )]
        if (not {"BundleConfig.pb", "base/manifest/AndroidManifest.xml", "META-INF/MANIFEST.MF"} <= names
                or not any(name + ".SF" in names for name in signatures)
                or len(names) != len(archive.namelist()) or archive.testzip() is not None):
            raise ValueError("AAB 内容、签名文件或 ZIP 校验失败")

    verify = _load_verifier()
    try:
        bundletool = verify._bundletool()
    except ValueError:
        return "本机无可用 Bundletool，包名和版本沿用与 SHA-256 对应的正式签名验收记录。"
    manifest = verify._run([*bundletool, "dump", "manifest", "--module=base", f"--bundle={path}"])
    verify._identity(manifest, record["package"], record["version_name"], record["version_code"])
    return None


def _verify_legacy(path: Path, package: str, expected_version: str | None) -> str:
    """Verify the existing bundle against the public certificate inside it."""
    verify = _load_verifier()
    bundletool = verify._bundletool()
    xml = verify._run([*bundletool, "dump", "manifest", "--module=base", f"--bundle={path}"])
    root = ET.fromstring(xml)
    namespace = "{http://schemas.android.com/apk/res/android}"
    version = root.get(namespace + "versionName")
    number = root.get(namespace + "versionCode", "")
    if not version or not re.fullmatch(r"[1-9][0-9]*", number):
        raise ValueError("AAB 清单缺少可核对的版本")
    if expected_version and expected_version not in (version, f"{version}+{number}"):
        raise ValueError(f"AAB 清单实际版本为 {version}+{number}")
    verify._identity(xml, package, version, number)

    details = verify._run([verify.jdk_tool("keytool"), "-J-Duser.language=en", "-J-Duser.country=US",
                           "-printcert", "-rfc", "-jarfile", str(path)])
    owners = re.findall(r"^Certificate owner: (.*)$", details, re.M)
    certificates = re.findall(r"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----", details, re.S)
    if len(owners) != 1 or len(certificates) != 1:
        raise ValueError("AAB 缺少可核对的单一签名证书")
    if re.search(r'\bCN\s*=\s*"?Android Debug\b', owners[0], re.I):
        raise ValueError("AAB 使用 Android 调试签名")
    result = verify.verify_aab(path, package=package, version=version, number=int(number),
                               certificate=b64decode(certificates[0]))
    return result["sha256"]


def collect_aab(
    app_root: Path,
    android_output: Path,
    package_id: str | None,
    explicit: Path | None,
    expected_version: str | None = None,
    *,
    fallback_dir: Path | None = None,
) -> tuple[Path | None, list[str]]:
    """Copy a unique verified release bundle or report why material is missing."""
    if not package_id:
        return None, ["当前应用的 Android 包名未确认，无法核对 AAB。"]

    artifacts = app_root / "artifacts"
    scoped_records = [] if artifacts.is_symlink() else sorted(
        directory / "verification.json" for directory in artifacts.glob("android-release-*")
        if directory.is_dir() and not directory.is_symlink()
    )
    if explicit is not None:
        try:
            explicit = explicit.expanduser().resolve(strict=True)
            if not explicit.is_file() or explicit.suffix.lower() != ".aab":
                raise ValueError("路径未指向 AAB 文件")
            explicit_digest = _digest(explicit)
        except (OSError, ValueError) as error:
            return None, [f"指定的 Android AAB 无法读取。{error}"]
    verified = {}
    reasons = []
    for sidecar in scoped_records:
        if not sidecar.is_file():
            continue
        try:
            record = _release_record(sidecar)
            version = record.get("version_name")
            number = str(record.get("version_code", ""))
            if (record.get("package") != package_id or not isinstance(version, str) or not version
                    or not re.fullmatch(r"[1-9][0-9]*", number)):
                raise ValueError("验收记录的包名或版本与目标不符")
            if expected_version and expected_version not in (version, f"{version}+{number}"):
                continue
            digest = record["sha256"].lower()
            if digest in verified or (explicit is not None and explicit_digest != digest):
                continue
            source = explicit if explicit is not None else sidecar.parent / record["aab"]
            if source.is_symlink() or not source.is_file():
                raise ValueError("没有对应的本地 AAB 文件")
            manifest_note = _check_bundle(source.resolve(), record)
            verified[digest] = (source, manifest_note)
        except (OSError, ValueError, BadZipFile, RuntimeError, ET.ParseError, DecompressionError) as error:
            reasons.append(f"{sidecar.parent.name} 的 Android AAB 未通过核对。{error}")

    if not verified:
        candidates = []
        if explicit is not None:
            candidates = [explicit]
        elif fallback_dir is not None and fallback_dir.is_dir() and not fallback_dir.is_symlink():
            candidates = sorted(path for path in fallback_dir.iterdir()
                                if path.suffix.lower() == ".aab" and path.is_file() and not path.is_symlink())
        for source in candidates:
            try:
                digest = _verify_legacy(source.resolve(), package_id, expected_version)
                verified.setdefault(digest, (source, "已有 AAB 的签名已通过本地校验，Google Play Console 登记的上传证书待核对。"))
            except (OSError, ValueError, BadZipFile, RuntimeError, ET.ParseError, DecompressionError) as error:
                reasons.append(f"{source.name} 的 Android AAB 未通过核对。{error}")

    if not verified:
        target = f"{package_id} {expected_version or ''}".rstrip()
        return None, [f"未找到与 {target} 匹配的已验证正式 AAB。", *reasons[:3]]
    if len(verified) != 1:
        return None, ["找到多份不同的已验证 Android AAB，请用明确路径选定本次审核包。"]

    digest, (source, manifest_note) = next(iter(verified.items()))
    destination = android_output / source.name
    try:
        android_output.mkdir(parents=True, exist_ok=True)
        if destination.is_symlink():
            raise ValueError("目标 AAB 路径是符号链接")
        if destination.exists():
            if not destination.is_file() or _digest(destination) != digest:
                raise ValueError("目标已有内容不同的同名 AAB")
        else:
            with TemporaryDirectory(prefix=".aab-", dir=android_output) as temp:
                staged = Path(temp) / source.name
                shutil.copyfile(source, staged)
                if _digest(staged) != digest:
                    raise ValueError("复制后的 AAB SHA-256 与原包不符")
                os.link(staged, destination)
    except (OSError, ValueError) as error:
        return None, [f"Android AAB 无法归档。{error}"]
    return destination, [manifest_note] if manifest_note else []
