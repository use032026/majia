"""Read a single iOS signing kit. No network, keychain or temporary key files."""

import base64
import hashlib
import os
import plistlib
import re
import shutil
import stat
import subprocess
from contextlib import ExitStack
from dataclasses import dataclass
from datetime import datetime
from functools import lru_cache
from pathlib import Path
from typing import Optional


@dataclass(frozen=True, repr=False)
class Signing:
    variables: dict[str, str]
    secrets: dict[str, bytes]
    app_id: str
    certificate_sha256: str
    profile_sha256: str


_P12 = "IOS_DISTRIBUTION_P12_BASE64"
_PROFILE = "IOS_APPSTORE_PROFILE_BASE64"
_PASSWORD = "IOS_DISTRIBUTION_P12_PASSWORD"
_P8 = "ASC_API_KEY_P8"
_VARIABLES = ("APPLE_TEAM_ID", "IOS_BUNDLE_ID", "IOS_SCHEME")
_ASC = ("ASC_KEY_ID", "ASC_ISSUER_ID")


def _read(root: int, name: str) -> Optional[bytes]:
    """Walk only known relative names, pinning each directory before opening its child."""
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    parts = name.split("/")
    if any(part in ("", ".", "..") for part in parts):
        raise RuntimeError("签名资料路径不安全。")
    try:
        with ExitStack() as stack:
            parent = root
            for part in parts[:-1]:
                parent = os.open(part, flags | os.O_DIRECTORY, dir_fd=parent)
                stack.callback(os.close, parent)
            fd = os.open(parts[-1], flags, dir_fd=parent)
            stack.callback(os.close, fd)
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                raise RuntimeError("签名资料必须是普通文件，禁止链接。")
            if info.st_size > 1024 * 1024:
                raise RuntimeError("单份签名资料超过 1 MiB，请核对文件。")
            with os.fdopen(fd, "rb", closefd=False) as stream:
                return stream.read(1024 * 1024 + 1)
    except FileNotFoundError:
        return None
    except OSError:
        raise RuntimeError("签名资料无法安全读取，请检查权限及目录或文件链接。") from None


def _variables(root: int, bundle: str, scheme: str, upload: bool) -> dict[str, str]:
    raw = _read(root, "ci/variables.env") or b""
    try:
        lines = raw.decode("utf-8-sig").splitlines()
    except UnicodeError:
        raise RuntimeError("ci/variables.env 须为 UTF-8 文本。") from None
    result = {}
    names = _VARIABLES + (_ASC + ("ASC_APP_ID",) if upload else ())
    for line in lines:
        key, sep, value = line.partition("=")
        key = key.strip()
        if key not in names:
            continue
        if not sep or key in result:
            raise RuntimeError(f"ci/variables.env 中的 {key} 重复或格式错误。")
        result[key] = value.strip()
    result["IOS_SCHEME"] = result.get("IOS_SCHEME") or scheme
    patterns = {
        "APPLE_TEAM_ID": r"[A-Z0-9]{10}", "IOS_BUNDLE_ID": r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+",
        "IOS_SCHEME": r"[A-Za-z0-9_.+ -]+", "ASC_APP_ID": r"[1-9][0-9]*",
        "ASC_KEY_ID": r"[A-Z0-9]{10}",
        "ASC_ISSUER_ID": r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}",
    }
    for key, value in result.items():
        if value and not re.fullmatch(patterns[key], value):
            raise RuntimeError(f"ci/variables.env 中的 {key} 格式错误。")
    for key, expected in (("IOS_BUNDLE_ID", bundle), ("IOS_SCHEME", scheme)):
        if result.get(key) and result[key] != expected:
            raise RuntimeError(f"{key} 与发布工程不匹配。")
    return result


@lru_cache(maxsize=1)
def _openssl() -> str:
    for path in (shutil.which("openssl"), "/opt/homebrew/opt/openssl@3/bin/openssl",
                 "/usr/local/opt/openssl@3/bin/openssl"):
        if path:
            try:
                result = subprocess.run([path, "version"], capture_output=True, timeout=5)
            except (OSError, subprocess.TimeoutExpired):
                continue
            if not result.returncode and result.stdout.startswith(b"OpenSSL 3."):
                return path
    raise RuntimeError("签名检查需要 OpenSSL 3，请安装并配置 PATH。")


def _run(data: bytes, error: str, *args: str, password: Optional[bytes] = None) -> bytes:
    # Private data, including the P12 password, never goes in argv, env or stderr.
    cmd = [_openssl(), *args]
    try:
        with ExitStack() as stack:
            fds = ()
            if password is not None:
                reader, writer = os.pipe()
                stack.callback(os.close, reader)
                with os.fdopen(writer, "wb") as pipe:
                    pipe.write(password + b"\n")
                fds = (reader,)
                cmd.extend(("-passin", f"fd:{reader}"))
            result = subprocess.run(cmd, input=data, pass_fds=fds, timeout=20,
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        raise RuntimeError("OpenSSL 无法运行或超时。") from None
    if result.returncode:
        raise RuntimeError(error)
    return result.stdout


def _distribution(p12: bytes, password: bytes, team: str, cer: Optional[bytes]) -> bytes:
    error = "分发 P12 或口令无效，需要一组匹配的 Apple Distribution 证书与私钥。"
    if len(password) > 1023 or any(ch in password for ch in (b"\r", b"\n", b"\0")):
        raise RuntimeError("P12 口令必须为非空单行，不能含空字符。")
    pem = _run(p12, error, "pkcs12", "-legacy", "-clcerts", "-noenc", password=password)
    if pem.count(b"-----BEGIN CERTIFICATE-----") != 1 or pem.count(b"-----BEGIN PRIVATE KEY-----") != 1:
        raise RuntimeError(error)
    cert = _run(pem, error, "x509", "-outform", "DER")
    if cer is not None and cert != _run(cer, "分发 CER 无效。", "x509", "-outform", "DER"):
        raise RuntimeError("分发 CER 与 P12 证书不一致。")
    public = _run(pem, error, "pkey", "-passin", "pass:", "-check", "-pubout")
    fields = _run(cert, error, "x509", "-inform", "DER", "-noout", "-pubkey", "-subject",
                  "-nameopt", "sep_multiline,sname,utf8,esc_ctrl", "-dates", "-dateopt", "iso_8601")
    # x509 and pkey insert subject/date/check messages before or after the PEM.
    block = re.compile(rb"-----BEGIN PUBLIC KEY-----[A-Za-z0-9+/=\r\n]+-----END PUBLIC KEY-----")
    keys = block.findall(public)
    if len(keys) != 1 or keys != block.findall(fields):
        raise RuntimeError(error)
    if (re.findall(rb"^ +OU=(.+)$", fields, re.M) != [team.encode()]
            or not re.search(rb"^ +CN=(?:Apple|iPhone) Distribution: ", fields, re.M)):
        raise RuntimeError("P12 证书不是指定 APPLE_TEAM_ID 的分发证书。")
    dates = re.findall(rb"^not(?:Before|After)=(.+)Z$", fields, re.M)
    if len(dates) != 2:
        raise RuntimeError("无法解析分发证书有效期。")
    try:
        start, end = (datetime.fromisoformat(value.decode("ascii")) for value in dates)
    except ValueError:
        raise RuntimeError("无法解析分发证书有效期。") from None
    if not start <= datetime.utcnow() < end:
        raise RuntimeError("分发证书已过期或尚未生效。")
    return cert


def _profile(data: bytes, cert: bytes, team: str, bundle: str) -> None:
    # Verify the CMS content signature offline. Apple trust/revocation is checked at signing/upload.
    error = "App Store 描述文件无效或 CMS 签名不匹配。"
    content = _run(data, error, "cms", "-verify", "-binary", "-inform", "DER", "-noverify")
    try:
        profile = plistlib.loads(content)
    except Exception:
        raise RuntimeError(error) from None
    validate_profile(profile, cert, team, bundle)


def validate_profile(profile: dict, cert: bytes, team: str, bundle: str) -> str:
    """Apply the same profile constraints before publication and to the exported IPA."""
    if not isinstance(profile, dict) or not isinstance(profile.get("Entitlements"), dict):
        raise RuntimeError("App Store 描述文件格式无效。")
    ent = profile["Entitlements"]
    if profile.get("TeamIdentifier") != [team] or ent.get("com.apple.developer.team-identifier") != team:
        raise RuntimeError("描述文件与 APPLE_TEAM_ID 不匹配。")
    prefixes = profile.get("ApplicationIdentifierPrefix", [team])
    if (not isinstance(prefixes, list) or len(prefixes) != 1 or not isinstance(prefixes[0], str)
            or not re.fullmatch(r"[A-Z0-9]{10}", prefixes[0])
            or ent.get("application-identifier") != f"{prefixes[0]}.{bundle}"):
        raise RuntimeError("描述文件与 IOS_BUNDLE_ID 不匹配。")
    platforms = profile.get("Platform")
    if (not isinstance(platforms, list) or "iOS" not in platforms
            or "ProvisionedDevices" in profile or profile.get("ProvisionsAllDevices", False) is not False
            or ent.get("get-task-allow") is not False or ent.get("beta-reports-active") is not True):
        raise RuntimeError("需要 iOS App Store 分发描述文件。")
    start, end = profile.get("CreationDate"), profile.get("ExpirationDate")
    if (not isinstance(start, datetime) or not isinstance(end, datetime)
            or not start <= datetime.utcnow() < end):
        raise RuntimeError("描述文件已过期、尚未生效或缺少有效期。")
    certs = profile.get("DeveloperCertificates")
    if not isinstance(certs, list) or cert not in certs:
        raise RuntimeError("描述文件未包含 P12 对应的分发证书。")
    return ent["application-identifier"]


def _encoded(root: int, key: str, data: bytes) -> bytes:
    encoded = base64.b64encode(data)
    copy = _read(root, f"ci/{key}.txt")
    if copy is not None and b"".join(copy.split()) != encoded:
        raise RuntimeError(f"ci/{key}.txt 不是与原件一致的 Base64。")
    return encoded


def _load(root: int, bundle: str, scheme: str, upload: bool) -> Signing:
    variables = _variables(root, bundle, scheme, upload)
    app_id = variables.pop("ASC_APP_ID", "")
    p12 = _read(root, "signing/distribution.p12")
    profile = _read(root, "profiles/appstore.mobileprovision")
    password = (_read(root, f"ci/{_PASSWORD}.txt") or b"").rstrip(b"\r\n")
    required = _VARIABLES + (_ASC if upload else ())
    missing = [key for key in required if not variables.get(key)]
    for item, name in ((p12, "signing/distribution.p12"), (profile, "profiles/appstore.mobileprovision"),
                       (password, f"ci/{_PASSWORD}.txt")):
        if not item:
            missing.append(name)
    if upload:
        key_id = variables.get("ASC_KEY_ID")
        p8 = _read(root, f"keys/asc/AuthKey_{key_id}.p8") if key_id else None
        if not p8:
            missing.append("ASC_API_KEY_P8 (keys/asc/AuthKey_<ASC_KEY_ID>.p8)")
    if missing:
        raise RuntimeError("签名资料缺少以下项目，请核对 ci/variables.env 及文件："
                           + "、".join(missing))
    secrets = {_P12: _encoded(root, _P12, p12), _PASSWORD: password,
               _PROFILE: _encoded(root, _PROFILE, profile)}
    team = variables["APPLE_TEAM_ID"]
    cert = _distribution(p12, password, team, _read(root, "signing/distribution.cer"))
    _profile(profile, cert, team, bundle)
    if upload:
        error = "ASC_API_KEY_P8 必须为有效的 P-256 私钥。"
        if not re.fullmatch(rb"-----BEGIN PRIVATE KEY-----[A-Za-z0-9+/=\r\n]+-----END PRIVATE KEY-----\s*", p8):
            raise RuntimeError(error)
        public = _run(p8, error, "pkey", "-passin", "pass:", "-check", "-noout", "-text_pub")
        if b"ASN1 OID: prime256v1" not in public.splitlines():
            raise RuntimeError(error)
        secrets[_P8] = p8
    for key, data in secrets.items():
        if len(data) > 48 * 1024:
            raise RuntimeError(f"{key} 超过 GitHub Secret 的 48 KiB 上限。")
    return Signing(variables, secrets, app_id, hashlib.sha256(cert).hexdigest(),
                   hashlib.sha256(profile).hexdigest())


def load_signing(directory: Path, bundle: str, scheme: str, upload: bool) -> Signing:
    """Validate exactly one app's signing directory without reading unrelated keys."""
    path = directory.expanduser().absolute()
    if ".." in path.parts:
        raise RuntimeError("签名目录禁止包含上级目录引用。")
    try:
        root = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    except OSError:
        raise RuntimeError("签名目录不存在、是链接或无法读取。") from None
    try:
        return _load(root, bundle, scheme, upload)
    finally:
        os.close(root)
