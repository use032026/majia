require 'xcodeproj'
project = Xcodeproj::Project.new('.codex-build/LaunchTests.xcodeproj')
target = project.new_target(:ui_test_bundle, 'CoCFXLaunch', :ios, '16.0')
target.add_file_references([project.main_group.new_file('../tool/launch/LaunchTests.swift')])
target.build_configurations.each do |config|
 config.build_settings.merge!('PRODUCT_BUNDLE_IDENTIFIER'=>'local.rounds.cocfx.uitests','SWIFT_VERSION'=>'5.0','GENERATE_INFOPLIST_FILE'=>'YES','TARGETED_DEVICE_FAMILY'=>'1,2','PRODUCT_NAME'=>'$(TARGET_NAME)')
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(target)
scheme.add_test_target(target)
scheme.save_as(project.path, 'CoCFXLaunch')
