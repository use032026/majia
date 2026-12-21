#!/usr/bin/env python3
"""Prepare a separate TripCost iOS H5 development project and print its path."""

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
PLUGIN = APP / "packages/stmini_flutter"
APP_INPUTS = (
    ".metadata", "analysis_options.yaml", "assets", "ios", "l10n.yaml", "lib",
    "pubspec.yaml", "pubspec.lock", "test",
)
DEVELOPMENT_ID = "com.tripcost.lite.h5dev"
DEVELOPMENT_NAME = "TripCost H5 Dev"
IDENTIFIERS = {
    "APP_RUNNER_BUNDLE_ID": "com.tripcost.lite",
    "APP_WIDGET_BUNDLE_ID": "com.tripcost.lite.widget",
    "APP_GROUP_ID": "group.com.tripcost.lite",
    "APP_CLOUDKIT_CONTAINER_ID": "iCloud.com.tripcost.lite",
    "APP_WIDGET_DISPLAY_NAME": "TripCost",
}
DEVELOPMENT_IDENTIFIERS = {
    "APP_RUNNER_BUNDLE_ID": DEVELOPMENT_ID,
    "APP_WIDGET_BUNDLE_ID": f"{DEVELOPMENT_ID}.widget",
    "APP_GROUP_ID": f"group.{DEVELOPMENT_ID}",
    "APP_CLOUDKIT_CONTAINER_ID": f"iCloud.{DEVELOPMENT_ID}",
    "APP_WIDGET_DISPLAY_NAME": DEVELOPMENT_NAME,
}
ISOLATED_ENTITLEMENTS = {
    "com.apple.developer.icloud-container-identifiers",
    "com.apple.developer.icloud-services",
    "com.apple.security.application-groups",
}

DEVELOPMENT_INPUTS = {
    "lib/main.dart": "lib/h5_dev/main.dart",
    "lib/stmini_web_host.dart": "lib/h5_dev/stmini_web_host.dart",
    "test/stmini_web_host_test.dart": "test/stmini_web_host_test.dart",
    "test/webkit_frame.cjs": "test/webkit_frame.cjs",
}
STMINI_COMMIT = "6be4f3a50bfcada509f72f6b6d94391303d4bcfb"


def source_file(root, name):
    relative = Path(name)
    if relative.is_absolute() or ".." in relative.parts:
        raise ValueError(f"Invalid source path: {name}")
    path = root / relative
    if path.resolve() != path or not path.is_file():
        raise ValueError(f"Expected a regular source file: {path}")
    return path


def read_verified(root, name, expected_hash):
    contents = source_file(root, name).read_bytes()
    if hashlib.sha256(contents).hexdigest() != expected_hash:
        raise ValueError(f"STMini checksum mismatch: {root / name}")
    return contents


def write_file(destination, contents):
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(contents)


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Expected exactly one configuration entry: {old!r}")
    return text.replace(old, new)


def copy_app(stage):
    paths = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard",
         "--", *APP_INPUTS],
        cwd=APP,
    )
    for raw_name in set(paths.split(b"\0")) - {b""}:
        name = os.fsdecode(raw_name)
        destination = stage / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source_file(APP, name), destination)


def copy_development_sources(stage):
    for source, destination in DEVELOPMENT_INPUTS.items():
        write_file(stage / destination, source_file(OVERLAY, source).read_bytes())

    manifest_data = source_file(PLUGIN, "UPSTREAM.json").read_bytes()
    manifest = json.loads(manifest_data)
    if manifest["commit"] != STMINI_COMMIT:
        raise ValueError(f"Expected STMini upstream commit {STMINI_COMMIT}")
    target = stage / "packages/stmini_flutter"
    for name, expected_hash in manifest["files"].items():
        write_file(target / name, read_verified(PLUGIN, name, expected_hash))
    write_file(target / "UPSTREAM.json", manifest_data)


def configure_ios(stage):
    identifiers = stage / "ios/Config/Identifiers.xcconfig"
    configuration = identifiers.read_text(encoding="utf-8")
    for name, production in IDENTIFIERS.items():
        pattern = rf"(?m)^({name}\s*=\s*)([^\r\n]+)$"
        if [value.strip() for _, value in re.findall(pattern, configuration)] != [production]:
            raise ValueError(f"Unexpected production iOS identifier: {name}")
        configuration = re.sub(
            pattern, lambda match: f"{match[1]}{DEVELOPMENT_IDENTIFIERS[name]}",
            configuration,
        )
    identifiers.write_text(configuration, encoding="utf-8")

    app_info = stage / "ios/Runner/Info.plist"
    info = plistlib.loads(app_info.read_bytes())
    info["CFBundleDisplayName"] = DEVELOPMENT_NAME
    info["CFBundleName"] = DEVELOPMENT_NAME
    app_info.write_bytes(plistlib.dumps(info, sort_keys=False))

    for name in (
        "Runner/Runner.entitlements", "Runner/RunnerProfile.entitlements",
        "Runner/RunnerRelease.entitlements", "TripCostWidget/TripCostWidget.entitlements",
    ):
        path = stage / "ios" / name
        settings = plistlib.loads(path.read_bytes())
        if settings.keys() - ISOLATED_ENTITLEMENTS:
            raise ValueError(f"Unexpected iOS entitlements in {name}")
        path.write_bytes(plistlib.dumps({}))

    pubspec = stage / "pubspec.yaml"
    text = pubspec.read_text(encoding="utf-8")
    if re.search(r"(?m)^\s+stmini_flutter:", text):
        raise ValueError("TripCost's production pubspec already declares STMini")
    pubspec.write_text(
        replace_once(
            text, "\ndependencies:\n",
            "\ndependencies:\n  stmini_flutter:\n    path: packages/stmini_flutter\n",
        ),
        encoding="utf-8",
    )


def main():
    parent = APP / "build/h5-dev"
    if parent.resolve() != parent:
        raise ValueError(f"Stage parent must be a real directory: {parent}")
    parent.mkdir(parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix="tripcost-", dir=parent))
    try:
        copy_app(stage)
        copy_development_sources(stage)
        configure_ios(stage)
    except BaseException:
        shutil.rmtree(stage)
        raise
    print(stage)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"Could not prepare TripCost H5 Dev: {error}")
