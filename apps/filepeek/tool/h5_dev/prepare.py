#!/usr/bin/env python3
"""Stage an independent iOS development copy of Fylto and print its path."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile


OVERLAY = Path(__file__).resolve().parent
APP = OVERLAY.parent.parent
STMINI = APP / "packages" / "stmini_flutter"
STMINI_PIN = "6be4f3a50bfcada509f72f6b6d94391303d4bcfb"
PRODUCTION_ID = "com.fylto.lite"
DEVELOPMENT_ID = "com.fylto.lite.h5dev"
DEVELOPMENT_NAME = "PTDFX H5 Dev"
APP_INPUTS = (
    ".metadata", "analysis_options.yaml", "pubspec.yaml", "pubspec.lock",
    "assets", "ios", "lib", "test",
)


def source_file(root, name):
    relative = Path(name)
    if relative.is_absolute() or ".." in relative.parts:
        raise ValueError(f"Invalid source path: {name}")
    path = root / relative
    if path.resolve() != path or not path.is_file():
        raise ValueError(f"Expected a regular source file: {path}")
    return path


def copy_file(root, target, name):
    source = source_file(root, name)
    destination = target / name
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)


def copy_app(stage):
    paths = subprocess.check_output(
        ["git", "ls-files", "-z", "--", *APP_INPUTS], cwd=APP,
    )
    for name in paths.split(b"\0"):
        if name:
            copy_file(APP, stage, os.fsdecode(name))

    source_file(OVERLAY, "lib/main.dart")
    for folder in ("lib", "test"):
        inputs = OVERLAY / folder
        for path in sorted(inputs.rglob("*.dart")):
            copy_file(inputs, stage / folder / "h5_dev", path.relative_to(inputs))

    native_test = Path("ios/RunnerTests/RunnerTests.swift")
    copy_file(OVERLAY, stage, native_test)


def copy_stmini(stage):
    manifest_file = source_file(STMINI, "UPSTREAM.json")
    manifest_text = manifest_file.read_text(encoding="utf-8")
    manifest = json.loads(manifest_text)
    if not isinstance(manifest, dict) or manifest.get("commit") != STMINI_PIN:
        raise ValueError(f"STMini snapshot must be pinned to {STMINI_PIN}")
    files = manifest.get("files")
    if not isinstance(files, dict) or "pubspec.yaml" not in files:
        raise ValueError("STMini snapshot file manifest is missing")

    target = stage / "packages" / "stmini_flutter"
    for name, expected_hash in files.items():
        data = source_file(STMINI, name).read_bytes()
        if hashlib.sha256(data).hexdigest() != expected_hash:
            raise ValueError(f"STMini checksum mismatch: {name}")
        destination = target / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(data)
    (target / "UPSTREAM.json").write_text(manifest_text, encoding="utf-8")


def configure_development_copy(stage):
    pubspec = stage / "pubspec.yaml"
    text = pubspec.read_text(encoding="utf-8")
    dependency_heading = "\ndependencies:\n"
    if text.count(dependency_heading) != 1 or re.search(r"(?m)^  stmini_flutter:", text):
        raise ValueError("Unexpected Fylto pubspec dependency layout")
    pubspec.write_text(
        text.replace(dependency_heading,
                     dependency_heading + "  stmini_flutter:\n    path: packages/stmini_flutter\n"),
        encoding="utf-8",
    )

    plist = stage / "ios" / "Runner" / "Info.plist"
    ios_info = plistlib.loads(plist.read_bytes())
    ios_info["CFBundleDisplayName"] = DEVELOPMENT_NAME
    ios_info["CFBundleName"] = DEVELOPMENT_NAME
    plist.write_bytes(plistlib.dumps(ios_info, sort_keys=False))

    project = stage / "ios" / "Runner.xcodeproj" / "project.pbxproj"
    text = project.read_text(encoding="utf-8")
    setting = re.compile(r"(?m)^([ \t]*PRODUCT_BUNDLE_IDENTIFIER[ \t]*=[ \t]*)([^;\r\n]+);")
    expected_ids = {PRODUCTION_ID, f"{PRODUCTION_ID}.RunnerTests"}
    if {value.strip() for _, value in setting.findall(text)} != expected_ids:
        raise ValueError("Unexpected bundle identifiers in the Fylto iOS project")
    updated = setting.sub(
        lambda match: f"{match[1]}{DEVELOPMENT_ID}{match[2].strip()[len(PRODUCTION_ID):]};",
        text,
    )
    project.write_text(updated, encoding="utf-8")


def main():
    if sys.argv[1:]:
        raise ValueError(f"Usage: python3 {Path(__file__).name}")
    parent = APP / ".codex-build"
    if parent.is_symlink():
        raise ValueError(f"Stage parent must be a real directory: {parent}")
    parent.mkdir(exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix="h5-dev-", dir=parent))
    try:
        copy_app(stage)
        copy_stmini(stage)
        configure_development_copy(stage)
    except BaseException:
        shutil.rmtree(stage)
        raise
    print(stage)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Could not prepare Fylto H5 Dev: {error}")
