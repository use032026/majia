"""Check the signed distribution archive before handing it to altool."""

import hashlib
import json
from pathlib import Path
import plistlib
import re
import sys
from zipfile import ZipFile


MARKERS = (
    "stmini", "futureinvest", "futrenapp", "package_info_plus",
    "PackageInfoPlusPlugin", "_zt/check-update", "PtdfxStartup",
    "FyltoH5WebHost", "web_notifySessionChanged", "__mini_route_child",
    "STOnlineWeb", "OnlineWebViewController", "web_startup.dart",
    "site_update.dart", "stmini_web_host.dart",
)
PATTERNS = [
    re.compile(b"|".join(re.escape(value.encode(encoding)) for value in MARKERS), re.I)
    for encoding in ("utf-8", "utf-16le", "utf-16be")
]


def inspect(ipa, expected_hash, version, build, upload_requested):
    if upload_requested not in ("true", "false"):
        raise ValueError("Invalid upload request")
    digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
    if digest != expected_hash:
        raise ValueError("IPA differs from the signed export")
    with ZipFile(ipa) as archive:
        entries = archive.namelist()
        info_files = [name for name in entries if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        if len(info_files) != 1 or len(set(entries)) != len(entries):
            raise ValueError("Unexpected application layout or duplicate entries")
        info = plistlib.loads(archive.read(info_files[0]))
        expected = {
            "CFBundleIdentifier": "com.fylto.lite",
            "CFBundleDisplayName": "PTDFX",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build,
        }
        if any(info.get(key) != value for key, value in expected.items()):
            raise ValueError("Unexpected PTDFX identity or version")
        root = info_files[0].removesuffix("Info.plist")
        for required in (info["CFBundleExecutable"], "Frameworks/App.framework/App"):
            if not archive.getinfo(root + required).file_size:
                raise ValueError(f"Empty executable: {required}")
        for name in entries:
            content = archive.read(name)
            if any(pattern.search(name.encode()) or pattern.search(content) for pattern in PATTERNS):
                raise ValueError(f"Unexpected startup or web component in {name}")
        return {**expected, "sha256": digest, "upload_requested": upload_requested == "true",
                "entries_checked": len(entries),
                "markers": MARKERS, "matches": 0}


if __name__ == "__main__":
    print(json.dumps(inspect(Path(sys.argv[1]), *sys.argv[2:]), indent=2))
