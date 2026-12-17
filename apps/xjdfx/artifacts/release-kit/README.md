# XJDFX 1.0.0（1）双语上架素材

适用于 iPhone、iPad 和 Android 手机。生成日期为 2026-12-17。iOS Bundle ID 和 Android 应用 ID 均为 `com.xdjfx.lite`，详见[标识校验](IDENTITY_QA.md)。上线准备见[待核对事项](OPEN_ITEMS.md)。本包不包含安装包、签名或上传配置。

隐私政策可直接查看[中文版](https://xdjfx1.com/privacy.html?lang=zh)和[英文版](https://xdjfx1.com/privacy.html?lang=en)。[上架配置](../../release-kit.yml)的 `privacy.policy_urls` 中，`zh-Hans` 对应简体中文（Google Play 为 `zh-CN`），`en` 对应英文。应用内的语言选择和跳转结果见[链接校验](PRIVACY_LINK_QA.md)。

## 素材索引

| 用途 | 文件 | 说明 |
| --- | --- | --- |
| 商店名称、副标题、推广文本 | [listing-fields.json](../app-store-listing/listing-fields.json) | Apple 英文副标题 30 字符，推广文本 131 字符。中文 14 和 48 字符 |
| 两店共用完整描述 | [英文](../app-store-listing/description-en.txt) · [简中](../app-store-listing/description-zh-Hans.txt) | 1567 和 505 字符 |
| App Store 关键词 | [英文](../app-store-listing/keywords-en.txt) · [简中](../app-store-listing/keywords-zh-Hans.txt) | UTF-8 分别为 100 和 91 字节 |
| Google Play 短描述 | [英文](../google-play-listing/short-description-en.txt) · [简中](../google-play-listing/short-description-zh-CN.txt) | 65 和 30 字符 |
| App Store 截图 | [en-US](../app-store-previews/final/en-US/) · [zh-Hans](../app-store-previews/final/zh-Hans/) | 各语言每类 5 张，合计 30 张 RGB PNG |
| Google Play 手机截图 | [en-US](../google-play-listing/final/en-US/phone/) · [zh-CN](../google-play-listing/final/zh-CN/phone/) | 各语言 5 张，合计 10 张 1080 × 1920 RGB PNG |
| Google Play 置顶大图 | [英文](../google-play-listing/final/feature-graphic-en.png) · [简中](../google-play-listing/final/feature-graphic-zh.png) | 1024 × 500 RGB PNG，无 UI 或设备框 |
| 应用图标 | [iOS 原图](../../website/assets/app-icon.png) · [Google Play](../google-play-listing/icon-512.png) | 项目已有图标，分别为 1024 × 1024 RGB 和 512 × 512 RGBA |
| 产品与支持网站 | [首页](../../website/index.html) · [隐私政策草案](../../website/privacy.html) | 保持 website 目录完整。支持 ?lang=en 与 ?lang=zh、浏览器语言和切换记忆 |
| 证据 | [静态报告](QA_REPORT.md) · [逐图检查](ASSET_QA.txt) · [浏览器检查](WEB_QA.txt) · [隐私依据](PRIVACY_EVIDENCE.md) | 两店截图的 source 为原始取证，final 为成图，qa 为预览拼图 |

## 运行截图和审阅

商店原图在标识变更和新增隐私政策入口前采集，使用代码版本 6d02f4778d4d403dccb55b1dbd10a37623bcfd9a 和 Flutter 3.47.7。保留原图和采集日志，未重新录制商店截图。两端使用相同的 [采集入口](capture_test.dart)，将临时 SQLite 示例工单交给应用原有的 Workshop 和 Store 显示。数据只用于演示，没有真实客户或联系方式。新安装的普通应用从空工作台开始。每台模拟器采集两种语言各 7 个场景，共 56 张原始图。界面分别来自对应平台，保留了可滚动列表在视口边缘的自然截断。

| 设备 | 系统 | 原图与成图像素 | 预览 |
| --- | --- | --- | --- |
| iPhone 16 Pro | iOS 18.6 Simulator | 1206 × 2622 | [中屏](../app-store-previews/qa/contact-sheet-1206x2622.jpg) |
| iPhone 16 Pro Max | iOS 18.6 Simulator | 1320 × 2868 | [大屏](../app-store-previews/qa/contact-sheet-1320x2868.jpg) |
| iPad Pro 13 英寸 M4 | iPadOS 18.6 Simulator | 2064 × 2752 | [iPad](../app-store-previews/qa/contact-sheet-2064x2752.jpg) |
| Android 手机 | Android 15 模拟器，API 35 | 1080 × 1920 | [手机](../google-play-listing/qa/contact-sheet-1080x1920.jpg) · [置顶大图](../google-play-listing/qa/contact-sheet-1024x500.jpg) |

iOS 模拟器 Debug 构建关闭代码签名，三个设备分别完成中英文抓图流程。日志保留到最后一个场景完成信号。Android 运行本地 Debug 集成测试，两项测试通过。未使用商店分发签名。没有发布站点、修改商店记录、上传构建、处理分发、TestFlight 或内部测试、提交审核或真机验证。

逐张查看成图拼图，核对场景、标题、语言、安全区域、对比度和示例资料。全尺寸逐张解码并将画面区域与对应原图等比缩小后的像素比对，排除 Apple 装饰圆角。另抽看全尺寸版面、置顶大图和图标。第二张 iOS 展示详情，Android 改用维修记录，避免详情页滚动区域的提醒按钮被导航栏遮挡。网站桌面和手机两种语言的首页和隐私页首屏保存在 [web-qa](web-qa/)。

尺寸与文案依据见 [Apple 截图](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)、[Apple 版本信息](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information)、[Google Play 预览素材](https://support.google.com/googleplay/android-developer/answer/9866151?hl=en) 和 [Google Play 商品详情](https://support.google.com/googleplay/android-developer/answer/9859152?hl=en)。本地静态检查未验证域名上线或商店接收结果。
