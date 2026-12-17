# XJDFX

个人维修师的本地工单应用。无需注册，免费使用。支持 Android 手机和 iPhone 竖屏，iPad 采用居中自适应布局。支持中文、英文和系统深浅色。

版本 1.0.0（1）。从仓库根目录进入 `apps/xjdfx/` 后执行以下命令。iOS Bundle ID 和 Android 应用 ID 均为 `com.xdjfx.lite`。Flutter 包名保留 `xjdfx`。密钥和安装包不纳入版本控制。

如果设备上有使用旧开发标识的版本，请先在旧版中导出 ZIP，再在新应用中恢复。两个标识对应独立的本机数据目录，原有工单不会自动迁移。

## Android 版

支持 Android 7.0 及以上版本。在仓库根目录运行 `./android-release apps/xjdfx --build --version 1.0.0+1` 可从远端 main 构建并验收签名 AAB。云构建读取本项目的 `.fvmrc`，通过四项 `XJDFX_ANDROID_*` 仓库 Secrets 写入临时签名配置，产物保存在本地 `artifacts/android-release-*/`。详见 [Android 打包说明](../../docs/android-packaging.md)。该流程不会上传 Google Play。

以下 APK 命令仅在没有 `android/key.properties` 时使用本机调试密钥。若旧安装的签名不同，卸载前请先在应用设置中导出备份。

从源码运行可使用 Flutter 3.47.7、Android SDK 36、JDK 21 和随项目提供的 Gradle Wrapper。首次解析插件需要正常访问 Gradle、Google Maven、Maven Central 和 Flutter 下载源。在工程根目录执行以下命令。

```sh
fvm flutter pub get
fvm flutter devices
fvm flutter run -d emulator-5554
# 生成供本地验证的安装包，输出 build/app/outputs/flutter-apk/app-release.apk
ORG_GRADLE_PROJECT_xjdfxLocalApk=true fvm flutter build apk --release
# 用 adb devices 查询并替换模拟器序列号
adb -s emulator-5554 install -r build/app/outputs/flutter-apk/app-release.apk
```

Android 的应用锁需要系统设置安全锁屏。通知由用户主动启用，系统节电可能延后提醒。文件保存使用系统文档选择器。中断的拍照或选图若能从系统找回，再次点击拍照或相册即可核对照片、工单和阶段。选择稍后会在当前应用进程中保留待处理结果。系统备份已关闭，换机前请主动导出 ZIP。Android 与 iOS 没有自动同步。

## iOS 版

开发环境为 Flutter 3.47.7、Dart 3.13.5、Xcode 27.2 和 CocoaPods 1.17.0。仓库的 .fvmrc 指向已验证的 Flutter 版本。工程通过 CocoaPods 集成 iOS 插件。使用已安装的 iOS 15 及以上模拟器，将 IOS_SIMULATOR_ID 设为对应设备 ID。

```sh
fvm flutter pub get
fvm flutter devices
fvm flutter run -d "$IOS_SIMULATOR_ID" -t lib/main.dart
```

工程未指定签名团队。模拟器版仅用于 Apple Silicon Mac 的 iOS Simulator，不能在实体 iPhone 安装。独立模拟器构建可将 Flutter 3.47.7 加入 PATH 后运行 `tool/sim-build.sh <模拟器ID>`。请使用 ios/Runner.xcworkspace 打开 iOS 工程。

## 使用
1. 点「新建接机单」，选择设备类型并点选或填写故障。其他资料可稍后补录。设备里的编号栏可以扫码。
2. 点「开始检测」或当前状态直接更改进度。照片可按阶段标记，费用页记录明细、收款和最终金额。订金计入已收，确认交付不会自动收款。
3. 右上角导出菜单提供接机单、报价单、交付单。检查客户称呼、电话、设备编号和照片后，选择 PDF、长图、系统分享或打印。
4. 在记录页按工单、客户、设备回查。已交付或取消的工单可归档。最近删除保留 30 天，在启动和导入时清理过期数据。
5. 在设置中保存完整 ZIP 备份。备份包含原图、附件、内部备注及最近删除的记录，未加密，请保存在受控位置。恢复先校验内容，合并按工单 ID 或编号跳过冲突，覆盖沿用本机应用锁。单据和 CSV 无法用于恢复。
6. 设置可重看引导，亦可调整店铺、模板、语言、字号、外观、应用锁与提醒。默认隐藏部分联系方式。客户或设备档案删除后，工单会保留历史快照。
7. 在引导页或「设置 → 关于 XJDFX」点「隐私政策」，系统浏览器会按应用当前语言打开[中文版](https://xdjfx1.com/privacy.html?lang=zh)或[英文版](https://xdjfx1.com/privacy.html?lang=en)。若无法启动浏览器，可复制弹窗中的链接。「免费与隐私说明」仍可离线阅读。

## 复验

将 TEST_DEVICE_ID 设为专用的空闲 Android 模拟器 ID，或替换为 iOS 测试模拟器 ID。集成测试会在目标设备上安装测试入口。

```sh
fvm flutter pub get
fvm flutter analyze --no-pub
fvm flutter test --no-pub
fvm flutter test integration_test/repair_test.dart -d "$TEST_DEVICE_ID"
```

集成测试使用独立临时数据库和合成工单，正常应用首次进入为空。Android 录制请使用空闲的专用模拟器，先将匹配的 Flutter SDK 与 ADB 加入 PATH，运行 `python3 tool/check-android.py emulator-5554`。该命令会安装集成测试入口并更新工程中的截图和单据样例。测试结束后重新安装普通 APK。

iOS 需要录制界面时，先把对应 Flutter SDK 加入 PATH，运行 `tool/sim-build.sh <模拟器ID> integration_test/repair_test.dart`，再用 `python3 tool/check-simulator.py <模拟器ID>`。仅在专用测试模拟器运行，该命令会安装测试入口并刷新本地证据。结束后用默认入口重新构建并安装应用。

## 源码入口
- lib/main.dart 和 lib/welcome.dart 管理系统偏好、应用锁、引导与启动。
- lib/home.dart、lib/directory.dart、lib/editor.dart 管理工作台、档案、搜索和草稿。
- lib/detail.dart 和 lib/detail/ 管理进度、费用、交付与历史记录。
- lib/model.dart、lib/store.dart 和 lib/data/ 管理金额、SQLite 迁移、事务与备份校验。
- lib/media.dart、lib/media/、lib/receipt.dart 管理照片、附件、绘制与单据输出。
- lib/settings.dart、lib/storage.dart 与 ios/Runner、android/app/src/main/kotlin 的平台代码管理设置、备份、锁和系统提醒。
- tool/mark.svg 为原创图标源。macOS 上用 python3 tool/icons.py 重新生成图标和启动图，依赖 Quick Look 与 ImageMagick。
