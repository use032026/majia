# XJDFX 应用标识校验

2026-12-17 · 1.0.0（1） · 本地验证通过

应用显示名保留 XJDFX，Flutter 包名为 `xjdfx`。iOS 主应用 Bundle ID 和 Android 应用 ID 均为 `com.xdjfx.lite`。新标识对应独立安装和数据目录，旧开发版本的本机工单需通过应用的 ZIP 备份功能迁移。

| 核对内容 | 结果 |
| --- | --- |
| iOS 主应用 | Xcode 的 Debug、Profile、Release 构建设置均解析为 `com.xdjfx.lite`。RunnerTests 三套配置使用 `com.xdjfx.lite.RunnerTests` |
| iOS 模拟器 | 以普通入口 lib/main.dart 完成无签名 Debug 构建。成品 Info.plist 的 CFBundleIdentifier 与目标一致，ITSAppUsesNonExemptEncryption 为布尔值 false。在 iPhone 16 Pro 模拟器上按新标识安装并启动，已查看引导页 |
| Android 工程 | namespace、applicationId 和三个 Kotlin 文件的包声明及目录一致。提醒广播动作使用 `com.xdjfx.lite.CHECK_DUE` |
| Android 清单 | Debug 和 Release 主清单均已合并。包名、启动 Activity、提醒接收器和各 5 个 provider 的 authorities 均匹配新标识 |
| Android 编译 | Gradle compileDebugKotlin 通过，三份主类字节码均在 com/xdjfx/lite 下。离线环境通过临时 Maven 目录引用本机同版本 Flutter 引擎缓存，未改仓库依赖配置 |
| 配套工具 | 两个工程检查脚本及两个素材采集脚本均已改为新标识，Python 语法检查通过 |
| 发布配置 | release-kit.yml 的 bundle_id 和 android_package 与工程一致。app-facts.json 已重新采集。Android 源清单未显式填写 package，实际包名由 Gradle 和合并清单交叉验证 |
| 素材 | [静态校验](QA_REPORT.md) 通过 18 项，0 错误、0 警告。[图文复检](ASSET_QA.txt) 通过。上轮截图、文案和网站内容保持不变，原采集日志保留原始版本信息 |

未对新标识进行 Android 安装运行或实体设备验证。未构建正式分发包、核验商店可用性、上传、发布或提交审核。
