# CoCFX 上架素材

适用版本为 1.0.0（1），更新日期为 2026-12-28。iOS Bundle ID 和 Android applicationId 均为 `com.cocfx.lite`，详见[配置核对记录](verification/identifiers.txt)。运营主体为独立开发者，支持及联系邮箱为 [giangmisinh9022@icloud.com](mailto:giangmisinh9022@icloud.com)。本地素材包未上传或提交审核。网站由运营方提供，本次只读核验。

## 取用素材

| 用途 | 文件 | 说明 |
| --- | --- | --- |
| 双平台完整描述 | [英文](../app-store-listing/description-en.txt) · [简体中文](../app-store-listing/description-zh-Hans.txt) | 两个商店共用同一套正文 |
| Apple 文案 | [名称](../app-store-listing/name-en.txt) · [英文副标题](../app-store-listing/subtitle-en.txt) · [中文副标题](../app-store-listing/subtitle-zh-Hans.txt) · [英文关键词](../app-store-listing/keywords-en.txt) · [中文关键词](../app-store-listing/keywords-zh-Hans.txt) | 商店名建议沿用 CoCFX，尚未查询可用性 |
| 审核说明 | [英文操作步骤](../app-store-listing/review-notes-en.txt) | 无需测试账号。样例温度只用于演示 |
| Google Play 简介 | [英文](../google-play-listing/short-description-en.txt) · [简体中文](../google-play-listing/short-description-zh-CN.txt) | 各一行 |
| 图标 | [原始 1024 图标](../../website/assets/app-icon.png) · [Google Play 512 图标](../google-play-listing/icon-512.png) | 源自 CoCFX 自有图标 |
| App Store 截图 | [英文](../app-store-previews/final/en-US/) · [简体中文](../app-store-previews/final/zh-Hans/) | 按 iphone / ipad 分组，每组按数字排序 |
| Google Play 截图 | [英文](../google-play-listing/final/en-US/phone/) · [简体中文](../google-play-listing/final/zh-CN/phone/) | Android 手机实跑界面 |
| Google Play 宣传图 | [英文](../google-play-listing/final/feature-graphic-en.png) · [简体中文](../google-play-listing/final/feature-graphic-zh.png) | 1024 × 500，与手机截图分开使用 |
| 商店隐私政策网址 | [简体中文](https://cocfx.com/privacy.html?lang=zh) · [English](https://cocfx.com/privacy.html?lang=en) | App Store 和 Google Play 按语言使用对应链接 |
| 产品、帮助与网站源文件 | [线上支持](https://cocfx.com/#support) · [本地支持页](../../website/index.html) · [本地隐私页](../../website/privacy.html) | [应用内跳转验证](verification/privacy-links.md) |

`source/` 保存未经排版的模拟器截图，`final/` 保存商店成品，`qa/` 仅用于对照检查。商店提交时不要混用不同设备、语言或联系表。网站只使用本地资源，语言由链接参数、已保存偏好和浏览器语言依次确定。

## 证据与边界

- [项目配置](../../release-kit.yml) · [采集事实](app-facts.json) · [隐私说明依据](PRIVACY_EVIDENCE.md) · [发布前事项](OPEN_ITEMS.md)
- [自动校验结果](QA_REPORT.md) · [运行与目检记录](VERIFICATION.md) · [文件校验清单](SHA256SUMS.txt)
- 核对 [Apple 截图规范](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) 和 [审核指南 2.3.3](https://developer.apple.com/app-store/review/guidelines/#accurate-metadata) 后，选择 1206 × 2622 的 iPhone 和 2064 × 2752 的 13 英寸 iPad 画幅。另见 [Apple 版本资料规范](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information/)。
- Google Play 图片按 [Google Play 素材规范](https://support.google.com/googleplay/android-developer/answer/9866151?hl=en) 采用 1080 × 1920 竖图，叠加文字限定在顶部区域。正文与简介参照 [商店资料说明](https://support.google.com/googleplay/android-developer/answer/9859152?hl=en)。

## 复现

`capture/scenes.dart` 使用当前应用的 Flutter 组件和真实本地数据库，在独立临时目录复现 `integration_test/rounds_test.dart` 的咖啡店样例。中英文分别使用南岸咖啡与 South Bank Café。三个点位依次覆盖冷藏、冷冻和保温。原始值 3.6 与 −8、复测值 −16.2 均为测试数据，非用户资料。

在应用的独立测试副本内，把脚本复制为 `integration_test/kit_test.dart`，使用无个人数据的 iOS 模拟器或 Android 模拟器执行。运行期间从应用支持目录 `RoundEvidence/` 复制截图，保留原图。Android 可使用该应用 Debug 包的 `run-as` 读取 `files/RoundEvidence/`。参照两个 `preview-spec.json` 的设备和语言目录保存 pending、entry、point、reports 四个场景。截图中的日期由模拟器时钟决定。

从仓库根执行以下本地步骤。若另一台 Mac 的苹方字体位置不同，请先替换两个规格文件中的字体路径。

```sh
KIT=.codex/skills/app-store-release-kit/scripts
APP=apps/cocfx
python3 "$KIT/render_previews.py" --spec "$APP/artifacts/app-store-previews/preview-spec.json"
python3 "$KIT/render_previews.py" --spec "$APP/artifacts/google-play-listing/preview-spec.json"
python3 "$KIT/validate_release_kit.py" "$APP" --report "$APP/artifacts/release-kit/QA_REPORT.md"
```
