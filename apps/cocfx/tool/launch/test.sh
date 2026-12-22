#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
device="${1:?Use a dedicated, booted simulator with a fresh standard CoCFX installation}"
out="${2:-docs/release/evidence/launch}"
mkdir -p "$out"
xcodebuild test-without-building -project .codex-build/LaunchTests.xcodeproj -scheme CoCFXLaunch -derivedDataPath "$PWD/.codex-build/LaunchDD" -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO -resultBundlePath "$PWD/$out/check.xcresult" >"$out/xctest.log" 2>&1 || { tail -24 "$out/xctest.log"; exit 1; }
xcrun xcresulttool export attachments --path "$out/check.xcresult" --output-path "$out/shots"
tail -10 "$out/xctest.log"
