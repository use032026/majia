"""Offline acceptance checks for the signed Flutter app bundle."""
import base64
import hashlib
import os
import re
import shutil
import stat
import subprocess
import tempfile
import zipfile
import zlib
from pathlib import Path
from xml.etree import ElementTree as ET

from .signing import jdk_tool


def _run(args, data=None):
    try:
        result = subprocess.run(args, input=data, capture_output=True, timeout=180)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise ValueError(f"无法运行 {Path(args[0]).name}，请检查工具路径和运行时间") from exc
    if result.returncode:
        detail = (result.stderr or result.stdout).decode("utf-8", "replace")[:400]
        raise ValueError(f"{Path(args[0]).name} 校验失败（退出码 {result.returncode}） {detail}")
    return result.stdout.decode("utf-8", "replace")


def _bundletool():
    jar = os.environ.get("BUNDLETOOL_JAR")
    if jar:
        path = Path(jar).expanduser()
        if not path.is_file():
            raise ValueError("BUNDLETOOL_JAR 指向的文件不存在")
        return [jdk_tool("java"), "-jar", str(path)]
    tool = shutil.which("bundletool")
    if tool:
        return [tool]

    # Android Gradle Plugin caches a thin JAR. Only use the tested offline set.
    root = Path(os.environ.get("GRADLE_USER_HOME", Path.home() / ".gradle"))
    cache = root / "caches/modules-2/files-2.1"
    bt = next(cache.glob("com.android.tools.build/bundletool/1.18.1/*/bundletool-1.18.1.jar"), None)
    if bt:
        with zipfile.ZipFile(bt) as z:
            manifest = z.read("META-INF/MANIFEST.MF").decode().replace("\r\n ", "")
        names = manifest.partition("Class-Path: ")[2].partition("\r\n")[0].split()
        jars = {p.name: p for p in cache.glob("*/*/*/*/*.jar")}
        names = ["aapt2-proto-8.9.1-12782657.jar" if n.startswith("aapt2-proto-") else n for n in names]
        if names and all(n in jars for n in names):
            classpath = os.pathsep.join(map(str, [bt] + [jars[n] for n in names]))
            return [jdk_tool("java"), "-cp", classpath, "com.android.tools.build.bundletool.BundleToolMain"]
    raise ValueError("找不到 bundletool，请安装命令行工具或设置 BUNDLETOOL_JAR 指向完整的 bundletool-all.jar")


def check_tools() -> str:
    """Check local prerequisites before making any remote changes."""
    for name in ("jarsigner", "keytool"):
        _run([jdk_tool(name), "-help"])
    return _run(_bundletool() + ["version"]).strip()


def _signature(aab, certificate):
    # An explicit DER pin avoids accepting an unrelated signer and avoids
    # suppressing strict verification errors for self-signed Android certificates.
    lang = ["-J-Duser.language=en", "-J-Duser.country=US"]
    keytool = [jdk_tool("keytool"), *lang]
    pem = _run(keytool + ["-printcert", "-rfc", "-jarfile", str(aab)])
    certs = re.findall(r"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----", pem, re.S)
    if len(certs) != 1 or base64.b64decode(certs[0]) != certificate:
        raise ValueError("AAB 签名证书与本地签名不一致，或存在多个证书")
    with tempfile.TemporaryDirectory() as temp:
        # Public trust anchor only. No private keystore or secret is used here.
        trust = ["-keystore", str(Path(temp) / "trust.jks"), "-storetype", "JKS", "-storepass", "changeit"]
        _run(keytool + ["-importcert", "-noprompt", "-alias", "expected", *trust], certificate)
        report = _run([jdk_tool("jarsigner"), *lang, "-verify", "-strict", *trust, str(aab), "expected"])
    if "jar verified." not in report:
        raise ValueError("jarsigner 未确认签名有效")
    # Signflinger may place MANIFEST.MF last. Retain the streaming warning,
    # without repeating one line for every entry. Coverage is checked below.
    lines = report.partition("Warning:")[2].splitlines()
    return [s for s in lines if s.strip() and not s.startswith(("- Entry ", "Re-run "))][:8]


def _sha256(stream):
    digest = hashlib.sha256()
    for block in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(block)
    return digest


def _check_files(z):
    names = {i.filename for i in z.infolist() if not i.is_dir()}
    if (len(z.namelist()) != len(set(z.namelist()))
            or any(stat.S_ISLNK(i.external_attr >> 16) for i in z.infolist())):
        raise ValueError("AAB 含重复文件或符号链接")
    blocks = [n for n in names if re.fullmatch(r"META-INF/[^/]+\.(RSA|EC|DSA)", n, re.I)]
    if len(blocks) != 1:
        raise ValueError("AAB 必须包含且仅包含一份签名")
    sf = blocks[0].rsplit(".", 1)[0] + ".SF"
    mf = "META-INF/MANIFEST.MF"
    payloads = names - {sf, blocks[0], mf}
    if not {"BundleConfig.pb", "base/manifest/AndroidManifest.xml", "base/dex/classes.dex"} <= payloads:
        raise ValueError("AAB 缺少 Flutter 应用的必要文件")
    abis = sorted(n.split("/")[2] for n in payloads if re.fullmatch(r"base/lib/[^/]+/libapp.so", n))
    if not abis or any(f"base/lib/{abi}/libflutter.so" not in payloads for abi in abis):
        raise ValueError("AAB 缺少 Flutter 运行库或应用代码")

    # JAR lines may wrap in the middle of a UTF-8 filename. Unfold bytes first.
    manifest = z.read(mf)
    expected = base64.b64encode(hashlib.sha256(manifest).digest())
    if b"SHA-256-Digest-Manifest: " + expected not in z.read(sf).replace(b"\r\n ", b"").splitlines():
        raise ValueError("AAB 签名清单摘要不一致")
    sections = manifest.replace(b"\r\n ", b"").split(b"\r\n\r\n")
    remaining = payloads.copy()
    for section in filter(None, sections[1:]):
        lines = section.splitlines()
        fields = {key: value for key, _, value in (line.partition(b": ") for line in lines)}
        if len(fields) != len(lines):
            raise ValueError("AAB 签名清单存在重复字段")
        name = fields[b"Name"].decode("utf-8")
        if name not in remaining:
            raise ValueError("AAB 签名清单含多余或重复文件")
        remaining.remove(name)
        with z.open(name) as stream:
            if base64.b64encode(_sha256(stream).digest()) != fields[b"SHA-256-Digest"]:
                raise ValueError("AAB 内容与签名清单摘要不一致")
    if remaining:
        raise ValueError("AAB 中存在未被签名清单覆盖的文件")
    return {"abis": abis, "verified_payloads": len(payloads)}


def _identity(xml, package, version, number):
    root = ET.fromstring(xml)
    ns = "{http://schemas.android.com/apk/res/android}"
    actual = root.get("package"), root.get(ns + "versionName"), root.get(ns + "versionCode")
    if actual != (package, version, str(number)) or root.get(ns + "versionCodeMajor", "0") != "0":
        raise ValueError(f"AAB 包名或版本不匹配，实际为 {actual}")
    app = root.find("application")
    if app is None or any(app.get(ns + key, "false") != "false" for key in ("debuggable", "testOnly")):
        raise ValueError("无法确认 AAB 为非调试、非测试的正式包")
    sdk = root.find("uses-sdk")
    return {"package": package, "version_name": version, "version_code": number,
            "min_sdk": sdk.get(ns + "minSdkVersion") if sdk is not None else None,
            "target_sdk": sdk.get(ns + "targetSdkVersion") if sdk is not None else None,
            "application_label": app.get(ns + "label"), "debuggable": False, "test_only": False}


def verify_aab(aab: Path, *, package: str, version: str, number: int, certificate: bytes) -> dict:
    """Verify the artifact itself, independent of the workflow status."""
    try:
        aab = aab.resolve(strict=True)
        with aab.open("rb") as stream:
            checksum = _sha256(stream).hexdigest()
        with zipfile.ZipFile(aab) as z:
            files = _check_files(z)
        warnings = _signature(aab, certificate)
        tool = _bundletool()
        _run(tool + ["validate", f"--bundle={aab}"])
        xml = _run(tool + ["dump", "manifest", "--module=base", f"--bundle={aab}"])
        identity = _identity(xml, package, version, number)
    except (OSError, KeyError, UnicodeError, zipfile.BadZipFile, zlib.error, RuntimeError, ET.ParseError) as exc:
        raise ValueError("无法读取或验证 AAB，请检查归档、签名清单及工具文件") from exc
    return {**identity, **files, "sha256": checksum, "certificate_sha256": hashlib.sha256(certificate).hexdigest().upper(),
            "bundletool_validation": "passed", "jarsigner_strict": "passed", "warnings": warnings}
