#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
fvm flutter build ios --config-only --simulator --debug --no-pub --target "${2:-lib/main.dart}"
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug -sdk iphonesimulator -destination "platform=iOS Simulator,id=$1" -derivedDataPath "$PWD/.codex-build/DerivedData" COMPILER_INDEX_STORE_ENABLE=NO ONLY_ACTIVE_ARCH=YES build
