"""Populate a clean, file-only Flutter project for PTDFX iOS distribution."""

from pathlib import Path
import shutil
import subprocess


RELEASE = Path(__file__).resolve().parent
APP = RELEASE.parents[1]


def prepare():
    # The release project owns its manifests and lockfiles. Copy only the
    # tracked native project, shared file tools and declared branding asset.
    inputs = (
        ".metadata", "ios", "lib/src", "lib/file_app.dart",
        "assets/branding/filerecheck_icon_1024.png",
    )
    paths = subprocess.check_output(
        ["git", "ls-files", "-z", "--", *inputs], cwd=APP
    ).decode().split("\0")
    for name in paths:
        if not name or name == "ios/Podfile.lock":
            continue
        source = APP / name
        target = RELEASE / ("lib/main.dart" if name == "lib/file_app.dart" else name)
        if source.is_symlink() or target.exists():
            raise ValueError(f"Expected clean iOS release inputs: {name}")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)


if __name__ == "__main__":
    prepare()
