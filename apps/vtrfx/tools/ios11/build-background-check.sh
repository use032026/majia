#!/bin/bash
# Run from VTRFX root. No installations or launches in this script.
set -euo pipefail
work="$PWD/.codex-build/ios11"
bundle="$PWD/.codex-build/ios11-products/PlaylistCheck.app"
mkdir -p "$work" "$bundle"
{
  printf "import BackgroundTasks\nimport UIKit\n"
  sed -n '/^\/\/\/ The Flutter coordinator owns the transfer/,$p' ios/Runner/AppDelegate.swift
  cat tools/ios11/BackgroundChecks.swift
} > "$work/PlaylistHost.swift"
python3 -B - "$bundle" <<'PY'
from pathlib import Path
import plistlib,sys
inputPlist=plistlib.loads(Path('ios/Runner/Info.plist').read_bytes())
bid='com.vtrfx.lite.check'
data = dict(CFBundleExecutable='PlaylistCheck', CFBundleIdentifier=bid, CFBundleVersion='1',
            CFBundleShortVersionString='1.0', CFBundlePackageType='APPL', CFBundleName='PlaylistCheck',
            LSRequiresIPhoneOS=True, MinimumOSVersion='16.0', UILaunchScreen={}, UIDeviceFamily=[1],
            UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes':False},
            UIBackgroundModes=inputPlist['UIBackgroundModes'],
            BGTaskSchedulerPermittedIdentifiers=[key.replace('$(PRODUCT_BUNDLE_IDENTIFIER)',bid)
              for key in inputPlist['BGTaskSchedulerPermittedIdentifiers']])
(Path(sys.argv[1])/'Info.plist').write_bytes(plistlib.dumps(data))
PY
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -target arm64-apple-ios16.0-simulator \
  -module-cache-path "$work/modules-sim" -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  "$work/PlaylistHost.swift" -o "$bundle/PlaylistCheck"
