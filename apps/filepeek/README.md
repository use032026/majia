# PTDFX

PTDFX 的原生文件工具支持 iOS 和 Android。首次进入文件工具会显示三页本机引导，完成或跳过后在设备上记录进度。通过应用内系统文件选择器读取 JSON、CSV、TXT、LOG，查看格式诊断、搜索内容、修正工作副本和比较 JSON。文件和检查报告只有在用户主动使用系统分享时才会导出。iOS 正式包直接启动文件工具。Android 保留站点配置分流。

## 本地运行

iOS 构建使用 Flutter 3.47.7、Dart 3.13.5 和 Xcode 27 或更新版本。原 FilePeek 工程曾在 Xcode 26.5 验证。Android 使用与发布工作流一致的 Flutter 3.35.7，以及 compile/target SDK 36。

```sh
flutter pub get
flutter test
flutter run
```

核心逻辑位于 `lib/src/domain/filerecheck_document.dart`；系统文件选择与主动导出位于 `lib/src/data/file_gateway.dart`；启动与引导位于 `lib/src/presentation/intro.dart`，隐私说明及政策入口位于 `lib/src/presentation/privacy_note.dart`，文件工具界面位于 `lib/file_app.dart`。测试覆盖引导进度、格式边界、工作副本、错误与撤销、比较、分页及编辑草稿保护。

## 更名说明

应用显示名已更新为 PTDFX，桌面图标和启动页标志从 `assets/branding/ptdfx_icon_source.png` 生成。重新导出图标和启动页标志时，从此目录运行 `python3 tool/generate_icons.py`（需要 Pillow）。安装标识仍为 `com.fylto.lite`，现有用户可沿用原升级路径。

2026-10-21 将产品显示名统一为 Fylto；`apps/filepeek` 目录、Dart 包名、Bundle ID、Android applicationId、存储键与资源路径保持不变。同日已用 Fylto 调试构建重采 iPhone、iPad 和 Android 中英文截图，更新网站展示图、商店成图及英文描述/关键词/简介。截图通过调试接口载入仓库示例并由原应用界面渲染，不代表系统文件选择器或真机流程的验证；采集说明见 `artifacts/release-kit/CAPTURE_NOTES.md`，历史验证记录保留原样。

## iOS 正式构建

在干净的检出目录中，从 `apps/filepeek` 执行 `python3 tool/ios_release/prepare.py`，再进入 `tool/ios_release` 执行 `flutter pub get` 和 iOS 构建。这个工程独立锁定 Flutter 和 CocoaPods 依赖，只复制文件工具、iOS 工程及品牌素材。云构建会检查签名 IPA 的身份、版本、校验和、文件名及内容，全部通过后才允许上传。

## Android 首页分流

Android 每次冷启动向 `https://fylto1.com/_zt/check-update` 发送 POST，JSON 请求体只包含实际安装的营销版本 `version`。当前项目版本为 `1.1.1`。返回 `A` 时打开固定的富腾 H5，返回 `B` 时进入原生文件工具。断网、请求失败、响应无效或等待达到 8 秒时进入 B。已经选中 A 后，网页错误由容器展示重试。

富腾 H5 通过 [`packages/stmini_flutter`](packages/stmini_flutter) 加载。Android 使用 STMini 快照中的 Android WebView。日常冷启动可用普通入口 `lib/main.dart` 验收。

“我的”中的支付宝、身份认证和银行卡各自打开独立 WebView。直连和动态 IP 线路都由主站的 `#/webview` 加载同源 `common` 页面。子页通过 H5 父页面取得当前 CAPI V2 会话和语言，只有主站顶层页面能读写原生会话存储。返回时沿用 H5 的 `__mini_route_child` 标记关闭子窗口，保留“我的”原位置。Android 需使用支持 `DOCUMENT_START_SCRIPT` 的系统 WebView。

### 固定 A 面开发验收

用安装标识为 `com.fylto.lite.h5dev` 的独立 Debug 构建验证网页。生成工具按包内清单校验容器源码并复制到 `.codex-build` 下。默认生成 iOS 开发工程，Android 使用 `--platform android`。未指定开发启动参数时，该入口直接打开文件工具。

```sh
FYLTO_H5_DEV_DIR="$(python3 apps/filepeek/tool/h5_dev/prepare.py --platform android)"
cd "$FYLTO_H5_DEV_DIR"
flutter run --debug -t lib/h5_dev/main.dart --dart-define=FYLTO_H5_STARTUP=true
```

验收项包括首页就绪、测试账号登录和退出、子页返回、断网重试及后台恢复。

## 发布资料

PTDFX 的上架文案、双平台截图和 Google Play 宣传图位于 `artifacts/`。中英文产品页和完整隐私政策位于 `website/`。采集设备、素材规格和验收范围见 [素材采集说明](artifacts/release-kit/CAPTURE_NOTES.md) 和 [素材校验报告](artifacts/release-kit/QA_REPORT.md)。

- 运营主体：独立开发者。
- 支持与隐私联系邮箱：ashcar1986@icloud.com。
- 隐私政策生效日期：2026-10-21。
- 正式官网：https://fylto1.com；支持页：https://fylto1.com/#support。
- 中文隐私政策：https://fylto1.com/privacy.html?lang=zh。
- 英文隐私政策：https://fylto1.com/privacy.html?lang=en。
- 应用内从“设置与隐私 → 隐私说明 → 完整隐私政策”（英文为“Privacy policy”）进入，按当前应用语言打开对应网页。iOS 在点击入口后，由 App 的 URLSession 获取在线协议，再通过 App 自己的 WKWebView 展示，保留原网址和语言参数；系统在需要时显示该 App 的联网授权提示，是否弹出由设备和既有授权状态决定。Android 保持系统浏览器视图。关闭网页后返回本地说明；加载失败时可重试或复制网址。本地隐私说明可离线阅读，打开网页不会附带所选文件或报告。
- 上述包名是在截图采集之后确认并更新的；旧截图的构建身份记录保留在采集说明中。

## 范围和限制

- 单文件最多 5 MiB、10,000 个实际文本行；CSV 最多 200 列。原文副本编辑最多 128 KiB，长内容分页显示。
- 读取 UTF-8（含 BOM）；其他编码和二进制会报错。源文件只读，导出由用户主动通过系统分享完成。
- iOS Bundle ID 与 Android applicationId/namespace 均已按用户确认更新为 `com.fylto.lite`；Dart 包名、存储键与业务逻辑保持不变。签名、开发者账户中的身份配置及公开隐私/支持页面仍需核对。
- 本仓库的本地质量门禁和预检在 `docs/release`。通过测试或无签名 Archive 不代表商店已接收或审核；本次没有上传商店。
