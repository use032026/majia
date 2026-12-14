"""Local, per-app Android upload keys. No GitHub access or credential logging."""

import base64
import hashlib
import os
import re
import secrets
import shutil
import stat
import subprocess
import tempfile
from contextlib import ExitStack
from dataclasses import dataclass
from pathlib import Path
from typing import Optional


def signing_dir(name: str) -> Path:
    if (not name or name != name.strip() or name.startswith(".")
            or not name.isprintable() or any(c in name for c in "/\\:")):
        raise ValueError("应用显示名不能作为签名目录名，请核对名称。")
    return Path.home() / "Documents" / "AppSigning" / name


def jdk_tool(name: str) -> str:
    homes = [os.environ.get("JAVA_HOME"), "/Applications/Android Studio.app/Contents/jbr/Contents/Home",
             "/opt/homebrew/opt/openjdk"]
    for home in filter(None, homes):
        exe = Path(home) / "bin" / name
        if exe.is_file() and os.access(exe, os.X_OK):
            return str(exe)
    exe = shutil.which(name)
    if not exe:
        raise ValueError(f"找不到 {name}，请安装 JDK 或设置 JAVA_HOME。")
    return exe


@dataclass(frozen=True, repr=False)
class Signing:
    directory: Path
    store: Path
    alias: str
    store_password: str
    key_password: str
    certificate: bytes
    _keystore: bytes

    @property
    def fingerprint(self) -> str:
        return hashlib.sha256(self.certificate).hexdigest().upper()

    def secrets(self, prefix: str) -> dict[str, bytes]:
        if not re.fullmatch(r"[A-Z][A-Z0-9_]*", prefix):
            raise ValueError("签名 Secret 前缀无效。")
        base = f"{prefix}_ANDROID_"
        return {
            base + "KEYSTORE_BASE64": base64.b64encode(self._keystore),
            base + "KEYSTORE_PASSWORD": self.store_password.encode(),
            base + "KEY_ALIAS": self.alias.encode(),
            base + "KEY_PASSWORD": self.key_password.encode(),
        }


def _directory(path: Path) -> Path:
    path = path.expanduser().absolute()
    if ".." in path.parts:
        raise ValueError("签名路径不能含上级目录引用。")
    for part in (path, *path.parents):
        if part.is_symlink():
            raise ValueError("签名路径不能经过符号链接。")
        if not part.exists():
            continue
        if (part / ".git").exists():
            raise ValueError("签名资料必须存放在 Git 仓库外。")
        st = part.stat()
        sticky_parent = part != path and st.st_mode & stat.S_ISVTX
        if (not stat.S_ISDIR(st.st_mode) or st.st_uid not in (os.getuid(), 0)
                or (part == path and st.st_uid != os.getuid())
                or (st.st_mode & 0o022 and not sticky_parent)):
            raise ValueError("签名目录或上级目录的所有者或权限不安全。")
    return path


def _read_private(path: Path) -> bytes:
    st = path.lstat()
    if (not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid()
            or st.st_mode & 0o077 or st.st_nlink != 1):
        raise ValueError("签名文件须由本人持有、仅本人可读且不能是链接，请核对权限（600）。")
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as handle:
        if not os.path.samestat(st, os.fstat(handle.fileno())):
            raise ValueError("读取期间签名文件已更换。")
        return handle.read()


def _keytool(store: Path, alias: str, passwords: tuple, command: str, *args: str) -> bytes:
    # Dedicated pipes force keytool to check both passwords even when the key
    # could be opened with the store password. Never put passwords in argv/env.
    cmd = [jdk_tool("keytool"), command, "-keystore", str(store), "-alias", alias, *args]
    with ExitStack() as stack:
        fds = []
        for option, password in zip(("-storepass:file", "-keypass:file"), passwords):
            r, w = os.pipe()
            stack.callback(os.close, r)
            with os.fdopen(w, "wb") as writer:
                writer.write(password.encode() + b"\n")
            fds.append(r)
            cmd.extend((option, f"/dev/fd/{r}"))
        try:
            result = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True,
                                    pass_fds=fds, timeout=90)
        except (OSError, subprocess.TimeoutExpired):
            raise ValueError("keytool 无法运行或超时，请检查 JDK。") from None
    if result.returncode:
        raise ValueError(f"keytool {command} 失败，请检查 JDK、签名文件、别名和两项密码。")
    return result.stdout


def _properties(data: bytes) -> dict[str, str]:
    values = {}
    for line in data.decode("ascii", errors="replace").splitlines():
        if not line.strip() or line.lstrip().startswith(("#", "!")):
            continue
        key, sep, value = line.partition("=")
        key = key.strip()
        # The workflow writes these values verbatim into Java Properties.
        if (not sep or key in values or not value or value != value.strip()
                or "\\" in value or not value.isascii() or not value.isprintable()
                or len(value) > 1024):
            raise ValueError("key.properties 存在重复、空值或不支持的转义和字符。")
        values[key] = value
    if not {"keyAlias", "storeFile", "storePassword", "keyPassword"} <= values.keys():
        raise ValueError("key.properties 缺少签名文件名、别名或密码。")
    return values


def load_signing(directory: Path) -> Optional[Signing]:
    try:
        directory = _directory(directory)
        if not directory.exists() or not any(p.name != ".DS_Store" for p in directory.iterdir()):
            return None
        conf = _properties(_read_private(directory / "key.properties"))
        store = directory / conf["storeFile"]
        if store.parent != directory or store.suffix.lower() not in (".jks", ".keystore", ".p12", ".pfx"):
            raise ValueError("storeFile 必须指向同目录的 Android 签名文件。")
        raw = _read_private(store)
        alias = conf["keyAlias"]
        if alias.startswith("-"):
            raise ValueError("签名别名不能以连字符开头。")
        passwords = (conf["storePassword"], conf["keyPassword"])
        if raw.startswith(bytes.fromhex("feedfeed")):
            kind = "JKS"
        else:
            kind = "PKCS12"
            if passwords[0] != passwords[1]:
                raise ValueError("PKCS12 签名的两项密码必须一致。")
        cert = _keytool(store, alias, passwords[:1], "-exportcert", "-storetype", kind)
        csr = _keytool(store, alias, passwords, "-certreq", "-storetype", kind)
        if not cert or not csr or raw != _read_private(store):
            raise ValueError("签名文件已变化或私钥不可用。")
        return Signing(directory, store, alias, *passwords, cert, raw)
    except OSError:
        raise ValueError("本地签名资料不完整或无法读取，请核对原签名，禁止自动重建。") from None


def create_signing(directory: Path, name: str) -> Signing:
    signing_dir(name)  # Also validate names when a custom directory is used.
    try:
        directory = _directory(directory)
        directory.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        directory.mkdir(mode=0o700, exist_ok=True)
        _directory(directory)
        if any(p.name != ".DS_Store" for p in directory.iterdir()):
            raise ValueError("签名目录非空，禁止覆盖已有资料。")
        passwords = (secrets.token_hex(24), secrets.token_hex(24))
        alias = "upload"
        common_name = re.sub(r'([,+"<>#;=])', r'\\\1', name)
        with tempfile.TemporaryDirectory(dir=directory) as tmp:
            store = Path(tmp) / "upload-keystore.jks"
            _keytool(store, alias, passwords, "-genkeypair", "-storetype", "JKS",
                     "-keyalg", "RSA", "-keysize", "4096", "-sigalg", "SHA256withRSA",
                     "-validity", "10000", "-dname", f"CN={common_name}")
            store.chmod(0o600)
            # Exclusive creation and link both fail on collisions. A partial
            # pair is never treated as a request for a replacement key.
            fd = os.open(directory / "key.properties", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w", encoding="ascii") as props:
                props.write(f"storePassword={passwords[0]}\nkeyPassword={passwords[1]}\n"
                            f"keyAlias={alias}\nstoreFile={store.name}\n")
                props.flush()
                os.fsync(props.fileno())
            os.link(store, directory / store.name)
        result = load_signing(directory)
        if result is None:
            raise ValueError("创建后找不到签名资料。")
        return result
    except OSError:
        raise ValueError("无法安全创建签名，请核对目录权限和已有文件。") from None
