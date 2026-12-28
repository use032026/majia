"""Discover a Flutter iOS release from the shared scheme and repository workflows."""
from __future__ import annotations

from dataclasses import dataclass
import json
from pathlib import Path
import plistlib
import re
import subprocess
from xml.etree import ElementTree


@dataclass(frozen=True)
class Project:
    path: Path
    workflow: Path
    environment: str
    bundle: str
    scheme: str
    version: str
    targets: int
    inputs: dict[str, str]
    warnings: list[str]
    sha_guard: bool = False


WORKFLOWS = ".github/workflows"
TEMPLATE = "langpack-ios-release.yml"
METADATA = "app-store/metadata.yml"
OPTIONAL = {"auto_create_store_version", "submit", "update_asc_text_metadata", "replace_asc_media"}
MAIN_GUARD = "${{ github.ref == 'refs/heads/main' }}"
SHA_GUARD = "${{ github.ref == 'refs/heads/main' && (inputs.expected_sha == '' || inputs.expected_sha == github.sha) }}"


def _safe(path: Path) -> Path:
    if path.resolve() != path or path.is_symlink():
        raise RuntimeError(f"项目配置不能经过符号链接或越界路径：{path}")
    return path


def _read(path: Path) -> str:
    if not _safe(path).is_file():
        raise RuntimeError(f"缺少项目文件：{path}")
    return path.read_text(encoding="utf-8")


def _directory(root, app):
    app = app.rstrip("/")
    rel = app if "/" in app else "apps/" + app
    if not re.fullmatch(r"apps(?:/[a-zA-Z0-9][a-zA-Z0-9_-]*)+", rel):
        raise RuntimeError("请指定应用目录名或 apps/ 下的 Flutter 项目路径")
    path = _safe(root / rel)
    if not (path / "pubspec.yaml").exists():
        children = [p for p in path.glob("*/pubspec.yaml") if (p.parent / "ios").is_dir()]
        if len(children) != 1:
            raise RuntimeError("找不到唯一 Flutter iOS 工程，请传入包含 pubspec.yaml 的 apps/... 路径")
        return _directory(root, str(children[0].parent.relative_to(root)))
    return path


def _xcode(path):
    ios = path / "ios"
    xcode = ios / "Runner.xcodeproj"
    project = _safe(xcode / "project.pbxproj")
    workspace = ElementTree.fromstring(_read(ios / "Runner.xcworkspace/contents.xcworkspacedata"))
    if not workspace.findall(".//FileRef[@location='group:Runner.xcodeproj']"):
        raise RuntimeError("Runner.xcworkspace 未引用 Runner.xcodeproj")
    scheme = ElementTree.fromstring(_read(xcode / "xcshareddata/xcschemes/Runner.xcscheme"))
    entries = scheme.findall(".//BuildActionEntry[@buildForArchiving='YES']/BuildableReference")
    identifiers = [node.get("BlueprintIdentifier") for node in entries if node.get("BlueprintName") == "Runner"]
    if not scheme.findall("ArchiveAction[@buildConfiguration='Release']") or len(identifiers) != 1:
        raise RuntimeError("共享 Runner scheme 需要用 Release 归档 Runner")

    # plutil reads Xcode's OpenStep syntax without running build phases or resolving packages.
    result = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(project)], capture_output=True)
    if result.returncode:
        raise RuntimeError("无法解析 Runner.xcodeproj/project.pbxproj")
    doc = json.loads(result.stdout)
    objects = doc["objects"]
    targets = {k: objects[k] for k in objects[doc["rootObject"]]["targets"]
               if objects[k]["isa"] == "PBXNativeTarget" and not objects[k]["productType"].endswith("-test")}
    runner = targets.get(identifiers[0], {})
    if runner.get("name") != "Runner" or runner.get("productType") != "com.apple.product-type.application":
        raise RuntimeError("Runner scheme 与 Xcode 应用 Target 不匹配")
    bundles = {}
    for target in targets.values():
        configurations = objects[target["buildConfigurationList"]]["buildConfigurations"]
        settings, = [objects[k]["buildSettings"] for k in configurations if objects[k]["name"] == "Release"]
        bundle = settings["PRODUCT_BUNDLE_IDENTIFIER"]
        variable = re.fullmatch(r"\$\((\w+)\)", bundle)
        if variable:
            key = variable[1]
            if key in settings:
                bundle = settings[key]
            else:
                config = _read(ios / "Config/Identifiers.xcconfig")
                bundle, = re.findall(rf"(?m)^{key}\s*=\s*([\w.-]+)\s*$", config)
        if not re.fullmatch(r"[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+", bundle):
            raise RuntimeError("无法确定 Release Bundle ID，请检查自定义构建配置")
        bundles[target["name"]] = bundle
    if len(bundles) != len(targets):
        raise RuntimeError("Xcode 存在重名签名 Target")
    return bundles


def _workflow(text, rel, bundles):
    # Ruby/Psych is already required by the repo. Normalize its YAML 1.1 'on' key.
    result = subprocess.run(["ruby", "-rjson", "-ryaml", "-e",
                             "w=YAML.safe_load(STDIN.read); w['on'] ||= w.delete(true); puts JSON.generate(w)"],
                            input=text, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError("iOS 发布工作流 YAML 无效")
    workflow = json.loads(result.stdout)
    inputs = workflow["on"]["workflow_dispatch"]["inputs"]
    job, = workflow["jobs"].values()
    steps = {s["id"]: s for s in job["steps"] if "id" in s}
    prepare = steps["prepare"]
    run = prepare["run"]
    action = steps["release"]["with"]
    environment = job["environment"]
    project_dir = rel
    if rel == "apps/filepeek":
        project_dir = rel + "/tool/ios_release"
        upload = steps["upload"]
        phases = job["steps"]
        check = steps["inspect_ipa"]
        if (action["upload_to_asc"] != "false"
                or upload.get("if") != "${{ inputs.upload_to_asc }}"
                or not phases.index(steps["release"]) < phases.index(check) < phases.index(upload)
                or check.get("if") or check.get("continue-on-error")
                or "tool/ios_release/check_ipa.py" not in check["run"]
                or check.get("env", {}).get("IPA_SHA256") != "${{ steps.release.outputs.ipa_sha256 }}"
                or 'bash "$scripts/upload.sh"' not in upload["run"]):
            raise RuntimeError("PTDFX 必须先核验签名 IPA 再上传")
    if not re.fullmatch(r"[a-z0-9][a-z0-9_-]*-production", environment):
        raise RuntimeError("工作流必须使用明确的生产 Environment")
    basic = {"marketing_version", "build_number", "upload_to_asc"}
    sha_guard = "expected_sha" in inputs
    if sha_guard and (inputs["expected_sha"]["type"] != "string" or job.get("if") != SHA_GUARD):
        raise RuntimeError("工作流未校验 expected_sha")
    engine = steps["release"]["uses"]
    pinned = re.fullmatch(r"CherryIce/ios-multi-app-cloud-build-system/\.github/actions/build-upload@[0-9a-f]{40}", engine)
    if engine == "./.github/runtime-ios-engine/.github/actions/build-upload":
        pinned = any(s.get("with", {}).get("repository") == "CherryIce/ios-multi-app-cloud-build-system"
                     and s["with"].get("path") == ".github/runtime-ios-engine"
                     and re.fullmatch(r"[0-9a-f]{40}", s["with"].get("ref", "")) for s in job["steps"])
    if (set(workflow["on"]) != {"workflow_dispatch"} or not pinned
            or "ruby .github/scripts/prepare-environment-ios-release.rb" not in run
            or not basic <= inputs.keys() or inputs.keys() - basic - OPTIONAL - {"release_notes_json", "expected_sha"}
            or inputs["upload_to_asc"]["type"] != "boolean"
            or any(action.get(k) != "${{ inputs." + k + " }}" for k in basic
                   if k != "upload_to_asc" or project_dir == rel)
            or action["submit_to_review"] != "false"
            or any("submit-asc-review.rb" in s.get("run", "") and s.get("if") != "${{ inputs.submit }}"
                   for s in job["steps"])):
        raise RuntimeError("工作流不是可指定版本、构建号、上传开关且关闭提审的标准入口")
    for key in OPTIONAL:
        argument = '"$' + key.upper() + '"' if key in inputs else "false"
        if (re.findall(rf"--{key.replace('_', '-')}\s+(\S+)", run) != [argument]
                or (key in inputs and (inputs[key]["type"] != "boolean"
                                       or prepare["env"][key.upper()] != "${{ inputs." + key + " }}"))):
            raise RuntimeError(f"不能确保关闭工作流开关 {key}")
    if (action["replace_asc_media"] not in ("false", "${{ inputs.replace_asc_media }}")
            or action["update_asc_text_metadata"] not in ("false", "${{ steps.prepare.outputs.external_update_text_metadata }}")
            or prepare["env"]["IOS_SCHEME"] not in ("Runner", "${{ vars.IOS_SCHEME }}")
            or prepare["env"]["UPLOAD_TO_ASC"] != "${{ inputs.upload_to_asc }}"
            or prepare["env"]["MARKETING_VERSION"] != "${{ inputs.marketing_version }}"
            or prepare["env"]["IOS_BUNDLE_ID"] != "${{ vars.IOS_BUNDLE_ID }}"):
        raise RuntimeError("工作流签名身份或商店写入开关异常")
    for flag, expected in (("upload-to-asc", '"$UPLOAD_TO_ASC"'), ("marketing-version", '"$MARKETING_VERSION"'),
                           ("project-directory", project_dir), ("container-path", project_dir + "/ios/Runner.xcworkspace"),
                           ("metadata-template", rel + "/" + METADATA)):
        if re.findall(rf"--{flag}\s+(\S+)", run) != [expected]:
            raise RuntimeError(f"工作流 {flag} 与目标工程不匹配")
    targets, = re.findall(r"--targets-json\s+'([^']+)'", run)
    entries = json.loads(targets)
    if (len(entries) != len(bundles)
            or {t["target"]: bundles["Runner"] + t["suffix"] for t in entries} != bundles):
        raise RuntimeError("工作流签名 Targets 与 Release 工程不匹配")
    options = {k: "false" for k in inputs if k in OPTIONAL}
    if "release_notes_json" in inputs:
        options["release_notes_json"] = "{}"
    return environment, options, sha_guard


def _discover(root, app):
    path = _directory(root, app)
    rel = path.relative_to(root).as_posix()
    manifest_dir = path / "tool/ios_release" if rel == "apps/filepeek" else path
    versions = re.findall(r"(?m)^version:(.*)$", _read(manifest_dir / "pubspec.yaml"))
    version = re.fullmatch(r"""(['"]?)((?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}\+[1-9][0-9]*)\1(?:\s+#.*)?""",
                           versions[0].strip()) if len(versions) == 1 else None
    if not version:
        raise RuntimeError("pubspec.yaml 需要唯一的三段版本号和正整数构建号，例如 1.0.0+1")
    bundles = _xcode(path)
    bundle = bundles["Runner"]
    info = plistlib.loads(_safe(path / "ios/Runner/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") not in (bundle, "$(PRODUCT_BUNDLE_IDENTIFIER)"):
        raise RuntimeError("Info.plist 与 Release Bundle ID 不一致")
    if (info.get("CFBundleShortVersionString") != "$(FLUTTER_BUILD_NAME)"
            or info.get("CFBundleVersion") != "$(FLUTTER_BUILD_NUMBER)"):
        raise RuntimeError("请确保 Info.plist 从 Flutter 构建参数读取版本和构建号")
    if _safe(path / METADATA).exists() and not (path / METADATA).is_file():
        raise RuntimeError(f"{METADATA} 必须是文件")
    warnings = []
    if bundle.lower().startswith("com.example."):
        warnings.append("Release Bundle ID 仍为 com.example.* 占位值，请先确认正式身份")
    podfile = _read(path / "ios/Podfile")
    pod_lock = _read(manifest_dir / "ios/Podfile.lock")
    if ("file_picker:" in _read(manifest_dir / "pubspec.lock")
            and not info.get("NSPhotoLibraryUsageDescription")
            and ("DKImagePickerController" in pod_lock
                 or not re.search(r"(?m)^\s*Pod::PICKER_MEDIA\s*=\s*false\b", podfile))):
        warnings.append("ASC 90683 风险，请确认 file_picker 是否需要相册。仅处理文档时可关闭 PICKER_MEDIA 并更新 Podfile.lock")

    catalog = {}
    directory = _safe(root / WORKFLOWS)
    for file in directory.glob("*.y*ml"):
        text = _read(file)
        if "--project-directory" in text:
            catalog[file] = text
    matches = [file for file, text in catalog.items() if re.search(
        rf"(?m)^\s*--project-directory\s+{re.escape(manifest_dir.relative_to(root).as_posix())}(?=\s|$)", text)]
    if len(matches) > 1:
        raise RuntimeError(f"多个 iOS 发布工作流引用 {rel}")
    if matches:
        workflow = matches[0]
        environment, inputs, sha_guard = _workflow(catalog[workflow], rel, bundles)
    else:
        if len(bundles) != 1:
            raise RuntimeError("含 Widget 或其他 Target 的新工程需要独立签名配置")
        slug = path.relative_to(root).parts[1].lower().replace("_", "-")
        workflow = _safe(directory / (slug + "-ios-release.yml"))
        if workflow.exists():
            raise RuntimeError(f"工作流路径已占用：{workflow.name}")
        environment, inputs, sha_guard = slug + "-production", {}, True
    if any(f != workflow and re.search(rf"(?m)^\s*environment:\s*{environment}\s*$", text)
           for f, text in catalog.items()):
        raise RuntimeError(f"Environment 已用于其他工程：{environment}")
    return Project(path, workflow, environment, bundle, "Runner", version[2], len(bundles), inputs, warnings, sha_guard)


def discover(root: Path, app: str) -> Project:
    try:
        return _discover(root.resolve(), app)
    except (OSError, ValueError, KeyError, TypeError, AttributeError, ElementTree.ParseError,
            plistlib.InvalidFileException) as exc:
        raise RuntimeError(f"无法解析 iOS 工程或发布工作流，请检查版本、配置和工具链：{exc}") from exc


def scaffold(root: Path, project: Project) -> list[Path]:
    """Add only absent files after validating identity and the generated workflow."""
    root = root.resolve()
    rel = project.path.relative_to(root).as_posix()
    if discover(root, rel) != project or project.bundle.lower().startswith("com.example."):
        raise RuntimeError("工程身份已变更或仍使用占位 Bundle ID，请重新检查")
    files = {}
    if not project.workflow.exists():
        slug = project.environment.removesuffix("-production")
        info = plistlib.loads((project.path / "ios/Runner/Info.plist").read_bytes())
        name = info.get("CFBundleDisplayName", "")
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9.+_ -]{0,79}", name):
            name = slug
        source = _read(root / WORKFLOWS / TEMPLATE)
        replacements = {"apps/langpack": rel, "langpack": slug, "LangPack": name, "TRAFX": name}
        text = re.sub("|".join(map(re.escape, replacements)), lambda m: replacements[m[0]], source)
        # The template app's own release version changes independently of new apps.
        text, count = re.subn(
            r'(?m)(^      marketing_version:\n(?:^        [^\n]*\n)*?^        default: )"\d+\.\d+\.\d+"$',
            lambda m: m[1] + '"' + project.version.split("+")[0] + '"', text)
        if count != 1:
            raise RuntimeError("无法唯一识别工作流模板的默认版本")
        text = text.replace(MAIN_GUARD, SHA_GUARD).replace(
            "      marketing_version:\n",
            "      expected_sha:\n"
            "        description: Only build this exact main commit when provided\n"
            "        required: false\n"
            "        type: string\n"
            "      marketing_version:\n", 1)
        if _workflow(text, rel, {"Runner": project.bundle}) != (project.environment, {}, True):
            raise RuntimeError("生成工作流未通过接入检查")
        files[project.workflow] = text
    metadata = project.path / METADATA
    if not metadata.exists():
        files[metadata] = "{}\n"
    for file, text in files.items():
        _safe(file).parent.mkdir(parents=True, exist_ok=True)
        with file.open("x", encoding="utf-8") as out:
            out.write(text)
    return list(files)
