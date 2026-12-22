#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
SIM=${1:?Dedicated iOS 18.6 iPhone 16 Simulator UDID}
xcrun simctl list devices | grep -F "FrameFerry-Native ($SIM) (Booted)" >/dev/null
ruby - <<'RUBY'
require 'xcodeproj'
proj = Xcodeproj::Project.new('NativeUI.xcodeproj')
ui = proj.new_target(:ui_test_bundle,'NativeUI',:ios,'16.0')
ui.add_file_references([proj.main_group.new_reference('NativeUI.swift')])
ui.frameworks_build_phase.files_references.each do |ref|
  ref.path = "System/Library/Frameworks/#{ref.name}"
  ref.source_tree = 'SDKROOT'
end
ui.build_configurations.each do |c|
 s=c.build_settings
 s['PRODUCT_BUNDLE_IDENTIFIER']='com.vtrfx.lite.NativeUI'
 s['GENERATE_INFOPLIST_FILE']='YES'
 s['SWIFT_VERSION']='5.0'
 s['TARGETED_DEVICE_FAMILY']='1'
end
proj.save
scheme=Xcodeproj::XCScheme.new
scheme.add_test_target(ui)
scheme.add_build_target(ui)
scheme.save_as(proj.path, 'NativeUI', true)
RUBY
xcodebuild test -project NativeUI.xcodeproj -scheme NativeUI -destination "id=$SIM" -derivedDataPath "$PWD/../../.codex-build/native-ui" -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 COMPILER_INDEX_STORE_ENABLE=NO
