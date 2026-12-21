# DIAFX · 双平台上架素材

版本 1.0.0（1） · iOS 和 Android 均为 `com.diafx.lite` · 2026-12-19

[本地校验报告](QA_REPORT.md) · [发布前待确认事项](OPEN_ITEMS.md) · [隐私依据](PRIVACY_EVIDENCE.md) · [项目清单](../../release-kit.yml)

运营主体为独立开发者。支持及隐私联系邮箱为 tranthidong9905@icloud.com。[支持页](https://www.diafx1.com/#support) · [中文隐私政策](https://www.diafx1.com/privacy.html?lang=zh) · [英文隐私政策](https://www.diafx1.com/privacy.html?lang=en)。压缩包中的检验报告和事实清单将本机项目根路径简写为 `apps/Diary`。

## 商店文案

| 字段 | 英文 | 简体中文 |
| --- | --- | --- |
| 两端名称 | [DIAFX](../app-store-listing/name.txt) | 同英文 |
| 两端完整介绍 | [1,861 字符](../app-store-listing/description-en.txt) | [580 字符](../app-store-listing/description-zh-Hans.txt) |
| Apple 副标题 | [30 字符](../app-store-listing/subtitle-en.txt) | [9 字符](../app-store-listing/subtitle-zh-Hans.txt) |
| Apple 关键词 | [96 字节](../app-store-listing/keywords-en.txt) | [100 字节](../app-store-listing/keywords-zh-Hans.txt) |
| Google Play 简短说明 | [67 字符](../google-play-listing/short-description-en.txt) | [32 字符](../google-play-listing/short-description-zh-CN.txt) |

计数不含文件末尾换行，关键词按 UTF-8 计。两端共用同一份对应语言的完整介绍。另附[英文审核说明与复现路径](review-notes-en.txt)和 [Play 中英文图像替代文本](../google-play-listing/alt-text.tsv)。文案长度参照 [Apple 版本资料](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information) 和 [Google Play 商店资料](https://support.google.com/googleplay/android-developer/answer/9859152?hl=en)。

## 可用成品

每个语言、每档设备各有 4 张 RGB PNG，按“线索详情 → 此刻 → 回看 → 线索列表”排列。先展示同一问题的几次回答，再说明如何记录、回看和查找。下表中的总览图仅供选图。

| 设备和尺寸 | 英文 | 简体中文 | 总览 |
| --- | --- | --- | --- |
| iPhone 1320 × 2868 | [en-US](../app-store-previews/final/en-US/iphone-large/) | [zh-Hans](../app-store-previews/final/zh-Hans/iphone-large/) | [8 张](../app-store-previews/qa/contact-sheet-1320x2868.jpg) |
| iPhone 1206 × 2622 | [en-US](../app-store-previews/final/en-US/iphone/) | [zh-Hans](../app-store-previews/final/zh-Hans/iphone/) | [8 张](../app-store-previews/qa/contact-sheet-1206x2622.jpg) |
| 13 英寸 iPad 2064 × 2752 | [en-US](../app-store-previews/final/en-US/ipad/) | [zh-Hans](../app-store-previews/final/zh-Hans/ipad/) | [8 张](../app-store-previews/qa/contact-sheet-2064x2752.jpg) |
| Android 手机 1080 × 1920 | [en-US](../google-play-listing/final/en-US/phone/) | [zh-CN](../google-play-listing/final/zh-CN/phone/) | [8 张](../google-play-listing/qa/contact-sheet-1080x1920.jpg) |

- Play 另有 [英文宣传图](../google-play-listing/final/feature-graphic-en.png) 和 [中文宣传图](../google-play-listing/final/feature-graphic-zh.png)，均为 1024 × 500 RGB PNG，使用品牌文字与装饰弧线。另附 [512 × 512 RGBA 图标](../google-play-listing/icon-512.png)，由[应用原图标](../../website/assets/app-icon.png)缩放导出。
- 已对照 [Apple 截图规格](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) 和 [Google Play 预览素材规格](https://support.google.com/googleplay/android-developer/answer/9866151?hl=en)核对尺寸、分组和透明通道。成品位于各自的 `final` 目录，图标单列，原始画面和总览图分别位于 `source` 和 `qa`。
- [逐图清单](image-inventory.tsv)包含成品、对应原图、尺寸、色彩模式及 SHA-256。平台和取景依据见 [iOS 采集记录](ios-capture.md) 和 [Android 采集记录](android-capture.md)。两端使用同一组虚构样例，没有使用真实用户日记。
- 已查阅总览并按原尺寸逐张检查 32 张截图及两张宣传图。未见额外文案裁切、调试标记或隐私信息。部分手机的「此刻」悬浮按钮覆盖下方次要卡片一角，英文 iPhone 线索页的搜索提示有省略号，均保留应用原貌。iPad 英文组已按英文系统日期重拍。

## 网站与校验

打开[产品与支持页](../../website/index.html)或[隐私政策](../../website/privacy.html)，可在英文与简体中文之间切换。政策生效日为 2026-12-19。网页所用的 6 张截图与相应语言的 iPhone 原图逐字节一致。

本地 Chrome 在 390 和 1440 像素宽度下完成 [21 项状态检查](web-qa/checks.json)，涵盖语言参数、手动切换、记忆偏好、浏览器语言回退、跨页跳转、菜单、文档元数据、图片加载与横向溢出。可查看[桌面产品页](web-qa/index-en.png)、[手机产品页](web-qa/index-zh.png)、[桌面政策页](web-qa/privacy-en.png)和[手机政策页](web-qa/privacy-zh.png)。手机预览的灰色边缘为浏览器测试框。

已在浏览器中核对两个公开政策链接的标题和正文语言。此次链接接入未部署网站、重新打包、验证实体设备或操作商店后台。
