# CoCFX 1.0.0（1）本地验证记录

2026-12-28 在 `apps/cocfx` 执行。iOS 标识更新后重新构建、安装并采集 iPhone 和 iPad 界面。保留同版本的 Google Play 素材，按上轮散列核对 Android 图片和验证文件。运营主体、联系方式及政策日期见[配置](../../release-kit.yml)。

## 在线隐私政策

已在[简体中文](https://cocfx.com/privacy.html?lang=zh)与[英文](https://cocfx.com/privacy.html?lang=en)间按应用语言切换。iPhone 模拟器的 Safari 和 Android 15 模拟器的 Chrome 均已显示两种语言的页面。Android 另已验证从英文切换到中文再返回英文的流程。可查看[实际页面与测试范围](verification/privacy-links.md)。商店截图里的巡检、读数、检查点和报告未改动。

## 商店图与文字

| 平台 | 语言 | 每种语言的成品 | 预览 |
| --- | --- | --- | --- |
| iPhone | en-US、zh-Hans | 4 张 1206 × 2622 RGB | [对照图](../app-store-previews/qa/contact-sheet-1206x2622.jpg) |
| iPad 13 英寸 | en-US、zh-Hans | 4 张 2064 × 2752 RGB | [对照图](../app-store-previews/qa/contact-sheet-2064x2752.jpg) |
| Android 手机 | en-US、zh-CN | 4 张 1080 × 1920 RGB | [对照图](../google-play-listing/qa/contact-sheet-1080x1920.jpg) |
| Google Play 宣传图 | en-US、zh-CN | 1 张 1024 × 500 RGB | [对照图](../google-play-listing/qa/contact-sheet-1024x500.jpg) |

- 24 张界面图按今日待处理、读数录入、检查点设置、巡检报告排序。本次核对 16 份 iOS 排版输入与新模拟器原图逐字节相同。另对照上轮校验清单复核 8 份 Android 排版输入及其成品。Google Play 使用 Android 运行画面，宣传图单独制作。图标为原有 1024 × 1024 RGB 及其 512 × 512 RGBA 版本。
- 本轮复核两组 iOS 对照图，并以原始分辨率检查唯一发生变化的中文 iPhone 检查点设置图。其余 15 张 iOS 成品与此前逐张检查过的版本散列一致。已逐张检查成品和各组对照图，核对语言、样例数据、标题、顺序和边界。部分手机截图下缘显示滚动列表的下一项，报告页露出下一按钮的上边缘。平板留白较多。关键读数和主要控件可读。样例中没有真实顾客资料。
- [长度与图片检查](verification/assets.txt)按去除末尾换行后的文本计量。英文和简体中文的完整描述分别为 1431 和 481 个字符，Apple 关键词为 99 和 88 个 UTF-8 字节，Play 简介为 69 和 36 个字符。[素材脚本](QA_REPORT.md)通过 17 项，错误和警告均为 0。这个计数仅适用于素材脚本。

## 模拟器与应用验证

1. iOS 与 Android 主应用均使用 `com.cocfx.lite`。在独立副本中核对工程文件一致，用 Xcode 的 iphoneos 构建设置检查 Debug、Profile、Release。同步验证 RunnerTests 的独立标识、三套共享 Scheme 的启动配置与 Android Gradle 声明，见[标识核对](verification/identifiers.txt)。
   - 用 Flutter 3.47.7 和禁用签名的 Debug 配置构建标准入口，读取[实际应用包信息](verification/ios-simulator.txt)，核对版本和出口合规声明。新建 iPhone 17 Pro 模拟器，安装后比对 Info.plist。重新生成并编译 UI 测试目标，使用新标识启动应用，验证跳过引导、重启、草稿恢复及保存后的记录持久性。[启动回归](verification/ios-launch.txt)通过，无失败。未测试旧应用的数据迁移。
   - 使用相同的 Runner 和[独立截图入口](capture/scenes.dart)，在 iPhone 17 Pro 与 13 英寸 iPad Pro（M5）的 26.5 模拟系统上重新安装。两台模拟器均按新标识查找应用和数据容器，完成[双语采集](verification/ios-captures.txt)。新素材直接来自应用的实际组件和隔离数据库。
   - [构建与运行提示](verification/ios-warnings.txt)涉及 share_plus 过时接口、本机附加 Swift 工具链、CocoaPods 的 Profile 基础配置、测试框架链接版本、状态恢复标记和 iPad 字体回退。保留原依赖和签名设置。Profile、Release 仅检查了生效设置，未构建对应发行包。
2. 下列 Android 业务流程及商店图为同版本前次实跑记录。隐私入口已另行重新构建和测试。使用 [Pixel 7 配置的 API 35 模拟器](verification/android-emulator.txt)，原始画面 1080 × 2400，逻辑密度设置为 380 dpi。先用调试测试入口完成[中英文采集](verification/android-captures.txt)，再独立验证业务流程。最终以 lib/main.dart 构建本机 Debug 包，确认 [Android Debug 证书、包名、版本、冷启动及本地库](verification/android-main.txt)和[实际引导画面](verification/android-onboarding.png)。仅验证 arm64 模拟器，最低系统设置为 Android 11（API 30），目标 API 36。
3. 在首次组合运行中，双语截图完成后，业务测试的[导出断言失败](verification/android-first-export.txt)。测试曾使用 Android 的 code_cache 目录，超出原生报告模块允许的路径。将测试改为应用支持目录下的独立临时目录，保留原生路径检查并在用例结束清除测试库。复跑通过。另用临时文件验证选图缓存副本会被删除，缓存外的源文件保留。
4. [Android 集成测试](verification/android-rounds.txt)覆盖初次设置、正常读数、异常与复测、历史、PDF 和 CSV 生成、设置及深色界面、备份校验与重建。恢复后检查 2 条记录和 1 个照片条目。测试照片取自应用图标。经 [PDFKit、CSV、ZIP 独立检查](verification/android-exports.txt)，[报告预览](verification/android-report.png)内中文、温度和配图正常。CSV 共 28 列、2 条记录，照片名和备份匹配。ZIP 的 CRC、清单散列、SQLite 完整性、JPEG 和缩略图均通过。样例二进制保存在本地测试目录，未混入商店图片。
5. 接入隐私政策后，[Flutter 测试](verification/flutter-tests.txt)通过 42 项。[静态分析](verification/flutter-analyze.txt)未发现问题。Dart 格式检查覆盖 lib、test、integration_test 和截图脚本，共 24 个文件。Android 构建有 [Gradle、Android Gradle Plugin 与 Kotlin 的后续兼容性提示](verification/android-toolchain.txt)。
6. [Chrome 本地测试](verification/website.txt)在 1440、390 和 320 像素宽度下检查产品页和隐私页的中英文切换、语言参数与记忆、元数据、导航、图片资源、三组预览及横向溢出。未对外发布或发送邮件。

## 复核范围

实际系统相机、相册、认证、通知到达、文件选择器与外部提供方、打印、分享、后台进程回收等仍需设备验证。未进行法律审查、多地区访问测试或商店名称预留。未创建发行签名包，未上传 IPA、AAB、图文或元数据，未更改任何商店后台记录，未发起处理、TestFlight、Play 内测或提审。参见[发布前事项](OPEN_ITEMS.md)。

在应用目录或解压后的根目录执行 `shasum -a 256 -c artifacts/release-kit/SHA256SUMS.txt`，可核对配置、网页及整套素材。清单自身不计入散列。
