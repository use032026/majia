"""Inspect a Flutter Android project and plan its registration without writing files."""
from __future__ import annotations

from dataclasses import dataclass
import json
from pathlib import Path
import re
from xml.etree import ElementTree


REGISTRY = ".github/android-packages.json"
WORKFLOW = ".github/workflows/android-package.yml"


@dataclass(frozen=True)
class Project:
    key: str
    path: str
    name: str
    prefix: str
    package: str
    version: str
    number: int
    edits: dict[str, str]
    registered: bool = True


def _read(root, relative, *, optional=False):
    path = root / relative
    if path.resolve() != path:
        raise ValueError(f"项目配置不能使用符号链接或越界路径：{relative}")
    if optional and not path.exists():
        return ""
    if not path.is_file():
        raise ValueError(f"找不到项目文件：{relative}")
    return path.read_text(encoding="utf-8")


def _unique(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError(f"Android 登记表含重复字段：{key}")
        result[key] = value
    return result


def _select(apps, selector):
    selector = selector.rstrip("/")
    if selector in apps:
        path = apps[selector]["path"]
    else:
        path = selector if "/" in selector else f"apps/{selector}"
    if not re.fullmatch(r"apps(?:/[a-zA-Z0-9_][a-zA-Z0-9._-]*)+", path):
        raise ValueError("请指定登记表中的应用键或 apps/ 下的项目路径")
    matches = [k for k, v in apps.items() if path.casefold() == v["path"].casefold()]
    if len(matches) > 1:
        raise ValueError(f"同一 Android 项目路径重复登记：{path}")
    key = matches[0] if matches else Path(path).name.lower().replace("-", "_")
    if not re.fullmatch(r"[a-z][a-z0-9_]*", key) or key in {"yes", "no", "on", "off", "null", "true", "false"}:
        raise ValueError(f"应用键不适合作为工作流选项：{key}")
    if not matches and key in {k.casefold() for k in apps}:
        raise ValueError(f"应用键 {key} 已登记为不同路径")
    return key, apps[key]["path"] if matches else path


def _name(root, main, override):
    manifest = ElementTree.fromstring(_read(root, f"{main}/AndroidManifest.xml"))
    app = manifest.find("application")
    if app is None:
        raise ValueError("AndroidManifest.xml 中缺少 application")
    name = override if override is not None else app.get("{http://schemas.android.com/apk/res/android}label", "")
    match = re.fullmatch(r"@string/(\w+)", name)
    if match and override is None:
        resources = ElementTree.fromstring(_read(root, f"{main}/res/values/strings.xml"))
        name = resources.findtext(f"./string[@name='{match[1]}']") or ""
    if (not name or not name.isprintable() or name != name.strip() or name[0] in ".@?"
            or re.search(r"[/\\:$]", name) or len(name.encode()) > 180):
        raise ValueError("无法从 Android 标签确定安全的应用名，请用 --name 指定")
    return name


def _version(pubspec):
    versions = re.findall(r"(?m)^version:(.*)$", pubspec)
    match = re.fullmatch(r"""(['"]?)([0-9]+\.[0-9]+\.[0-9]+)\+([1-9][0-9]{0,9})\1(?:\s+#.*)?""",
                         versions[0].strip()) if len(versions) == 1 else None
    if not match or int(match[3]) > 2100000000:
        raise ValueError("pubspec.yaml 版本格式应为 1.0.0+1，构建号须在 1 至 2100000000 之间")
    return match[2], int(match[3])


# Only replace Flutter's stock debug-key release block. Other signing schemes
# must be integrated explicitly to preserve custom variants and credentials.
_DEBUG_TEMPLATE = re.compile(
    r'(?m)^    buildTypes \{\s*release \{\s*(?://[^\n]*\n\s*)*'
    r'signingConfig = signingConfigs\.getByName\("debug"\)\s*\}\s*\}[ \t]*$'
)
_SIGNING = '''    val signingPropertiesFile = rootProject.file("key.properties")
    val releaseSigning = if (signingPropertiesFile.exists()) {
        val properties = Properties().apply {
            signingPropertiesFile.inputStream().use { load(it) }
        }
        signingConfigs.create("release") {
            keyAlias = properties.getProperty("keyAlias")
            keyPassword = properties.getProperty("keyPassword")
            storeFile = file(properties.getProperty("storeFile"))
            storePassword = properties.getProperty("storePassword")
        }
    } else null

    buildTypes {
        release {
            // The debug fallback is for internal builds without credentials.
            signingConfig = releaseSigning ?: signingConfigs.getByName("debug")
        }
    }'''


def _gradle(text):
    code = re.sub(r"(?s)/\*.*?\*/|//[^\n]*", "", text)
    ids = re.findall(r'(?m)^\s*applicationId\s*=\s*"([a-zA-Z][\w]*(?:\.[a-zA-Z][\w]*)+)"\s*$', code, re.ASCII)
    if (len(ids) != 1 or len(re.findall(r"\bapplicationId\s*=", code)) != 1
            or re.search(r"\b(applicationIdSuffix|productFlavors|versionNameSuffix)\b", code)):
        raise ValueError("需要可唯一确定 applicationId 的单版本 Android 工程")
    if ids[0].lower().startswith("com.example."):
        raise ValueError("请先将 com.example.* 占位包名改为应用的正式包名")
    for field in ("versionName", "versionCode"):
        if not re.search(rf"(?m)^\s*{field}\s*=\s*flutter\.{field}\s*$", code):
            raise ValueError(f"需要 Gradle 从 flutter.{field} 获取云构建版本")
    if (len(re.findall(r"\bsigningConfig\s*=", code)) == 1 and 'rootProject.file("key.properties")' in code
            and 'create("release")' in code and all(f'"{k}"' in code for k in (
                "storeFile", "storePassword", "keyAlias", "keyPassword"))
            and re.search(r'\bsigningConfig\s*=\s*(?:releaseSigning\b|(?:if\s*\([^{}]*?\)\s*\{?\s*)?signingConfigs\.getByName\("release"\))', code)):
        return ids[0], text
    if (len(_DEBUG_TEMPLATE.findall(text)) != 1 or len(_DEBUG_TEMPLATE.findall(code)) != 1
            or code.count("signingConfig") != 2
            or "key.properties" in code or "releaseSigning" in code or "signingPropertiesFile" in code):
        raise ValueError("无法安全自动修改自定义 Gradle 签名，请先按仓库约定接入 android/key.properties")
    if "import java.util.Properties" not in code:
        text = "import java.util.Properties\n\n" + text
    return ids[0], _DEBUG_TEMPLATE.sub(_SIGNING, text)


def _workflow(text, key):
    blocks = list(re.finditer(
        r"(?m)^      app:\n(?:        [^\n]+\n)*?        options:\n"
        r"((?:          - [a-z0-9_]+\n)+)(?=      \w+:)", text))
    if len(blocks) != 1:
        raise ValueError("无法识别 Android Package 工作流的 app 选项")
    block = blocks[0]
    options = [line.split()[-1] for line in block.group(1).splitlines()]
    if options.count(key) > 1:
        raise ValueError(f"Android Package 工作流选项重复：{key}")
    if key in options:
        return text
    return text[:block.end()] + f"          - {key}\n" + text[block.end():]


def _ignore(root, edits, path, patterns):
    ignore = _read(root, path, optional=True)
    missing = [pattern for pattern in patterns if pattern not in ignore.splitlines()]
    if missing:
        edits[path] = ignore.rstrip("\n") + ("\n" if ignore else "") + "\n".join(missing) + "\n"


def inspect_project(root: Path, selector: str, *, name=None, prefix=None) -> Project:
    """Return a validated build identity and only the edits needed to onboard it."""
    root = root.resolve()
    try:
        config = json.loads(_read(root, REGISTRY), object_pairs_hook=_unique)
        apps = config["apps"]
        fields = ("path", "display_name", "secret_prefix", "application_id")
        if config.get("schema_version") != 1 or not all(
            isinstance(v[f], str) and v[f] for v in apps.values() for f in fields
        ):
            raise ValueError(f"{REGISTRY} 登记格式错误")
    except (KeyError, TypeError, AttributeError, json.JSONDecodeError) as exc:
        raise ValueError(f"{REGISTRY} 登记格式错误") from exc
    key, path = _select(apps, selector)
    current = apps.get(key)
    if prefix is None:
        prefix = current["secret_prefix"] if current else key.upper()
    if not re.fullmatch(r"[A-Z][A-Z0-9_]*", prefix) or (current and prefix != current["secret_prefix"]):
        raise ValueError("Secret 前缀需为大写字母开头的大写字母、数字或下划线，且与已有登记一致")
    version, number = _version(_read(root, f"{path}/pubspec.yaml"))
    android = f"{path}/android"
    try:
        name = _name(root, f"{android}/app/src/main", name)
    except ElementTree.ParseError as exc:
        raise ValueError("AndroidManifest.xml 或字符串资源 XML 无效") from exc
    gradle_path = f"{android}/app/build.gradle.kts"
    text = _read(root, gradle_path)
    package, gradle = _gradle(text)
    if current and current["application_id"] != package:
        raise ValueError(f"包名 {package} 与登记表 {current['application_id']} 不一致，请先确认身份")
    for other, record in apps.items():
        if other == key:
            continue
        if (record["application_id"].casefold() == package.casefold()
                or record["secret_prefix"].upper() == prefix
                or record["display_name"].casefold() == name.casefold()):
            raise ValueError(f"应用名、包名或 Secret 前缀与 {other} 冲突")

    edits = {}
    if not current:
        apps[key] = dict(display_name=name, path=path, secret_prefix=prefix, application_id=package)
        edits[REGISTRY] = json.dumps(config, ensure_ascii=False, indent=2) + "\n"
        _ignore(root, edits, f"{path}/.gitignore", ["/artifacts/"])
    workflow = _read(root, WORKFLOW)
    updated = _workflow(workflow, key)
    if updated != workflow:
        edits[WORKFLOW] = updated
    if gradle != text:
        edits[gradle_path] = gradle
    _ignore(root, edits, f"{android}/.gitignore", ["key.properties", "**/*.jks", "**/*.keystore"])
    return Project(key, path, name, prefix, package, version, number, edits, bool(current))
