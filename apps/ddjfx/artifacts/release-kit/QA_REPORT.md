# Store Release Kit QA

Target: `apps/ddjfx`

Result: PASS — 0 error(s), 0 warning(s), 18 passed check(s)

## Findings

- **PASS** `description.limit`: Shared description is 1045/4000 characters — `apps/ddjfx/artifacts/app-store-listing/description-en.txt`
- **PASS** `keywords.limit`: Apple keywords use 99/100 UTF-8 bytes — `apps/ddjfx/artifacts/app-store-listing/keywords-en.txt`
- **PASS** `play_short_description.limit`: Google Play short description is 74/80 characters — `apps/ddjfx/artifacts/google-play-listing/short-description-en.txt`
- **PASS** `website.locale_content`: index.html contains complete en content — `apps/ddjfx/website/index.html`
- **PASS** `website.locale_content`: index.html contains complete zh content — `apps/ddjfx/website/index.html`
- **PASS** `website.locale_content`: privacy.html contains complete en content — `apps/ddjfx/website/privacy.html`
- **PASS** `website.locale_content`: privacy.html contains complete zh content — `apps/ddjfx/website/privacy.html`
- **PASS** `app_store_screenshots.iphone_required`: Found 10 accepted iPhone screenshot(s)
- **PASS** `app_store_screenshots.ipad_required`: Found 5 accepted iPad screenshot(s)
- **PASS** `app_store_screenshots.group`: 5 App Store screenshot(s) at 1206x2622
- **PASS** `app_store_screenshots.group`: 5 App Store screenshot(s) at 1320x2868
- **PASS** `app_store_screenshots.group`: 5 App Store screenshot(s) at 2064x2752
- **PASS** `play_feature.valid`: Feature graphic is 1024x500 RGB — `apps/ddjfx/artifacts/google-play-listing/final/feature-graphic-en.png`
- **PASS** `play_feature.valid`: Feature graphic is 1024x500 RGB — `apps/ddjfx/artifacts/google-play-listing/final/feature-graphic-zh.png`
- **PASS** `play_screenshots.group_count`: en-US/phone has 5/8 screenshots
- **PASS** `play_screenshots.recommended`: en-US/phone meets the four high-resolution 9:16 or 16:9 recommendation
- **PASS** `play_screenshots.group_count`: zh-CN/phone has 5/8 screenshots
- **PASS** `play_screenshots.recommended`: zh-CN/phone meets the four high-resolution 9:16 or 16:9 recommendation

Passing this report does not prove runtime capture platform or authenticity, visual quality, public hosting, legal review, App Store Connect or Play Console upload, processing, TestFlight or Play testing availability, submission, review, or device behavior.

## 本地素材复核

目标版本为 DDJFX 1.0.0（1），iOS 和 Android 标识均为 `com.ddjfx.lite`。运营者按用户确认填写为独立运营者。正式官网与中英文隐私政策均已通过 HTTPS 可达性和语言显示验证，发布清单已登记正式地址。两页沿用原政策的支持邮箱和 2026-12-07 生效日期。[发布待确认项](OPEN_ITEMS.md)

| 素材 | 语言及数量 | 尺寸与格式 |
| --- | --- | --- |
| App Store iPhone 17 Pro | en-US，5 张 | 1206 × 2622，RGB PNG |
| App Store iPhone 17 Pro Max | en-US，5 张 | 1320 × 2868，RGB PNG |
| App Store iPad Pro 13 英寸 | en-US，5 张 | 2064 × 2752，RGB PNG |
| Google Play 手机截图 | en-US、zh-CN 各 5 张 | 1080 × 1920，RGB PNG |
| Google Play 特色横幅 | en-US、zh-CN 各 1 张 | 1024 × 500，RGB PNG |
| Google Play 商店图标 | 共 1 张 | 512 × 512，sRGB RGBA PNG，27,789 字节 |

- 逐组检查成品联系表与原始画面，核对裁切、安全区、文字可读性、图文对应、场景顺序和测试数据暴露。程序逐张解码 27 张成品，核对尺寸、色彩模式、透明度、文件大小和导出路径。25 张来源截图哈希互异。Google Play 的 UI 区和 Apple 图片中避开圆角边缘的 UI 区与按相同尺寸缩放的原图逐像素一致。
- 场景为结果、重定向、快照对比、历史、检测入口。Apple 使用 iOS 26.5 模拟器的回环 HTTPS 测试。Google Play 使用 Android 15 模拟器的回环 HTTP 测试。品牌横幅只使用文字及背景图形。Play 图标由本 App 现有方形发行图标生成。[iOS 来源](../app-store-previews/qa/IOS_CAPTURE.md) · [Android 来源](ANDROID_CAPTURE.md)
- 双语产品和隐私页面在本地 Chromium 的 320、390、500、640、740、880、1024、1280 CSS 像素宽度通过验证。确认浏览器语言回退、查询参数优先、偏好持久化、跨页传递、标题、描述元数据、根语言、支持邮箱、生效日期和真实 iPhone 预览图显示。复核桌面与移动端中英文页面，无横向溢出、缺失资源、JS 错误或第三方资源请求。
- 事实收集器原版把 Dart 插值形式的 IPv6 URL 当作静态地址并抛出解析错误。本轮以局部解析适配跳过两个 `$input` 模板匹配，继续采集事实。应用和技能文件保持原样。[采集结果](app-facts.json)
- 素材生成与本轮隐私入口接入均在本地完成。法律审阅、分发签名构建、IPA/AAB 上传和处理、App Store Connect、Play Console、TestFlight、Play 内部测试、商店送审和真机验证均不在本轮实证范围。

## Google Play 图片替代文字

| 文件 | English | 简体中文 |
| --- | --- | --- |
| `app-icon-512.png` | The white DDJFX mark on a red square. | 红色方形背景上的 DDJFX 白色标志。 |
| `feature-graphic-en.png`／`feature-graphic-zh.png` | DDJFX on a red background with the line “See how sites respond.” | 红色背景上的 DDJFX 品牌字样和「看清网站如何响应」。 |
| `01-result.png` | A local test result showing HTTP 200, response header timing, and a resolved IPv4 address. | 本地测试结果显示 HTTP 200、响应头耗时和解析得到的 IPv4 地址。 |
| `02-redirects.png` | Three HTTP hops, from two redirects to a 200 response, with cache and security headers. | 两次重定向和最终 HTTP 200，共三跳，并显示缓存和安全响应头。 |
| `03-compare.png` | Two checks of the same endpoint show changes in response header timing and cache control. | 同一端点的两次检测对比，显示响应头耗时和缓存指令的变化。 |
| `04-history.png` | Two saved checks for one endpoint grouped in History. | 同一端点的两条已保存检测记录在历史中分组显示。 |
| `05-check.png` | The website check form with a URL field and two recent checks. | 网址检测页，显示网址输入框和两条最近检测记录。 |

## 构建验证清理

- 移除本轮 Android AVD、Android 项目级 Gradle/Flutter 缓存和编译中间目录、iOS 专用 Xcode 中间数据和重复截图暂存，共约 2.11 GiB。另移除仅用于验证网站的临时 Chromium 数据约 10 MiB。
- 删除前确认对应任务结束、所选目录无文件占用。删除后校验跟踪文件、Git 暂存与交付素材。按清理保护规则保留调试构建产物、含本机库和归档的混合目录、日志、依赖和截图证据。停用本轮专用模拟器。

## 商店规范

- 本轮对照 Apple 的 iPhone/iPad 尺寸与文案限制。[Apple 截图规范](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) · [Apple 版本资料](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information)
- 手机截图采用 Google Play 推荐的 1080 × 1920 纵向尺寸，标题和副文案位于画面顶部 20% 以内。图标采用 Play 遮罩前的方形版本。[Google Play 素材规范](https://support.google.com/googleplay/android-developer/answer/9866151?hl=en) · [Google Play 图标规范](https://developer.android.com/distribute/google-play/resources/icon-design-specifications)

## App 中英文隐私政策入口复验

2026-12-07，DDJFX 设置中的隐私政策入口使用系统浏览器，随 App 当前显示语言打开对应的正式政策。系统语言和 App 显式语言选项均纳入验证。浏览器启动失败时，App 显示当前语言的提示。[简体中文政策](https://ddjfx1.com/privacy.html?lang=zh) · [英文政策](https://ddjfx1.com/privacy.html?lang=en)

- 正式官网和两条隐私政策链接均通过 TLS 校验并返回 HTTP 200，浏览器确认两个查询参数分别显示正确的标题与正文。[正式官网](https://ddjfx1.com/)
- Flutter 3.35.7 静态分析无问题，16 项测试通过。隐私入口测试覆盖跟随系统语言、显式中英文设置覆盖系统语言、完整目标地址和浏览器启动失败提示。
- iPhone 17 Pro（iOS 26.5）调试构建与 Safari 跳转通过，Safari 历史确认两个完整地址均成功加载。首次英文点击已打开 Safari，正文在首次采集窗口仍在加载，复测显示完整英文页面。[iOS 验证记录](ios-privacy-handoff/README.md)
- Pixel 7（Android 15）调试构建与 Chrome 跳转通过，浏览器确认中英文页面和完整地址。[Android 验证记录](ANDROID_PRIVACY_VERIFY.md)
- 已清理约 2.42 GiB 本轮测试缓存、构建中间数据、临时截图副本和专用 Android 模拟器数据。保留源码、Git 暂存状态、依赖、锁文件、受保护调试产物和验证证据。
