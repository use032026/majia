# PTDFX 三版修改流程

项目位于 `apps/filepeek`，Dart 包名为 `filerecheck`，正式安装标识为 `com.fylto.lite`。A 面是富腾 H5，B 面是原生文件工具。第一版的显示名为 Fylto，第二版起为 PTDFX。

## 提交与版本

| 阶段 | 日期 | 交付范围 | 提交 |
| --- | --- | --- | --- |
| 第一版 · iOS 接入富腾 H5 | 2026-12-03 | 独立 iOS 开发包可运行 A 面，正式包只包含 B 面 | [`5d3b4ef3`](https://github.com/use032026/majia/commit/5d3b4ef392f295b8286c71c3b1652606751bba58) |
| 第二版 · PTDFX 品牌更新 | 2026-12-04 | 双端更名、图标、启动页、配色、商店素材和双语网站 | [`be369a99`](https://github.com/use032026/majia/commit/be369a991d1b133fb73e3636c8fe9b103bfc9058) |
| 第二版 · App Store 资料 | 2026-12-04 | PTDFX 1.1.0 的英文商店名称、描述、关键词和截图清单 | [`94d19c6d`](https://github.com/use032026/majia/commit/94d19c6ddf6b46455a4ce3f33f1d00faef856f03) |
| 第三版 · iOS 1.1.1 分流 | 2026-12-05 | iOS 正式启动入口使用线上接口选择 A 或 B | [`96c06f31`](https://github.com/use032026/majia/commit/96c06f3143ad1b3ed3fa1c267dc3bea754f4df4f) |
| 第三版 · Android 1.1.1 分流 | 2026-12-05 | Android 接入同一分流逻辑及 STMini WebView | [`2c60b591`](https://github.com/use032026/majia/commit/2c60b591ac1098f81fed2662eed49e5211b07934) |
| 第一阶段补做 · A 面子页会话与返回 | 2026-12-14 | 支付宝、身份认证、银行卡通过主站获取 V2 会话和语言，返回时保留原页面 | [`6fe9236d`](https://github.com/use032026/majia/commit/6fe9236d39ab1ca2471466ed25596c2997869179) |
| 第一阶段补做 · iOS WebKit 通信 | 2026-12-14 | 防止 WebKit 回收消息对象后子页选错通信通道，补充回归测试 | [`39c809c9`](https://github.com/use032026/majia/commit/39c809c9a9945cd16d3ea1c1e08dfbf454aa8fd9) |

第一、二版最初交付时的源码版本均为 `1.0.8+1`。第二版 iOS 云构建通过版本参数生成 `1.1.0` Build 1。第三版把源码版本更新为 `1.1.1+1`，并将 iOS 手动构建的默认版本更新为 `1.1.1`。12 月 14 日的两笔修复沿用 `1.1.1+1`。表中七笔提交均已合入 `main`。

## 第一版 · 把富腾 H5 接进 iOS 开发包

### 实现流程

1. 以 Trip Delta 1.0.13 的 STMini 在线网页容器为基线，把 Swift 容器、Dart Bridge 和插件描述纳入项目的 `packages/stmini_flutter`。上游固定到 `mini_web` 提交 `6be4f3a50bfcada509f72f6b6d94391303d4bcfb`，在生成开发工程时按清单校验源码。A 面首页固定为 `https://h5.futureinvest.id/polymer/h5app/#/`。 [STMini 来源及校验清单](../packages/stmini_flutter/UPSTREAM.json)
2. 通过 STMini 承接 Bridge、子页导航和系统返回。`open` 打开业务子页，`/web` 可承载 HTTPS 子页，登录页带返回参数。登录和退出通过 `web_notifySessionChanged` 通知上层网页刷新。登录会话和原生存储按当前 HTTPS 网页来源校验，异步回执也会检查所属页面。 [第一版宿主实现](https://github.com/use032026/majia/blob/5d3b4ef392f295b8286c71c3b1652606751bba58/apps/filepeek/tool/h5_dev/lib/web_host.dart)
3. H5 首页容器等待网页就绪信号，加载失败时提供重试。WebKit 内容进程退出后，容器在页面可见时尝试恢复，确认可以安全重载时沿用返回记录，表单 `POST` 不会自动重发。
4. `prepare.py` 生成独立开发工程，安装标识为 `com.fylto.lite.h5dev`。开发包默认进入 B，Debug 构建传入 `FYLTO_H5_STARTUP=true` 时打开 A。该阶段的正式构建使用原有入口，直接打开原生文件工具。 [第一版开发构建说明](https://github.com/use032026/majia/blob/5d3b4ef392f295b8286c71c3b1652606751bba58/apps/filepeek/README.md#L21)

### 验证结果

- Flutter 静态分析和 56 项测试通过，iOS 原生会话回执测试通过。
- iOS 模拟器验证了开发包的 A、B 两种启动路径。A 面加载真实 H5，模拟 WebKit 内容进程终止后再次收到首屏就绪信号。
- 正式入口的 iOS 无签名 Release 构建通过，产物检查确认当时正式包未链接 STMini。登录会话验证覆盖回执，真实账号登录和退出缺少直接运行记录。

原始记录保存在本机 `~/.codex-artifacts/fylto-h5-phase1.Ql1r48/`，包括 `dart-test.log`、`dev-native-test.log`、`public-package-check.txt`、`dev-A.png`、`dev-B.png` 和 `webkit-recovery.txt`。

### 第一阶段应完成的子页验收

**支付宝、身份认证和银行卡的会话传递、语言同步和返回操作，在第一阶段接入富腾 H5 时就应该做好并验收。** 当时验证了首页加载和会话通知回执，遗漏了从“我的”进入业务子页、停留后继续操作和返回的完整流程。这些问题到 2026-12-14 才补做，详见文末的修复与复测记录。

第一阶段的验收应覆盖以下场景，后续平台接入同一宿主时也应逐项复测。

1. 分别用未登录和已登录账号打开三个入口。未登录时应显示当前语言的登录提示，已登录时应能读取当前账号的绑定或认证状态。
2. 分别验证主站直连和动态 IP 线路。子页应通过可信主站获取会话，代理地址不能直接读取原生会话或存储。
3. 分别在页面刚打开和停留一段时间后操作，覆盖 WebKit 回收消息对象后的通信。点击左上角返回或使用系统返回后，应回到原来的“我的”页面并保留滚动位置，再次进入仍可正常使用。

### 首次接入 A 面的验收标准 · TripCost iOS 对照

后续应用首次接入 A 面时，应同时验证**正式包包含 H5 容器和宿主、默认启动 B 面、iOS Debug 传参可打开 A 面**。独立开发包可以提前验证网页交互。PTDFX 第一版在独立开发包内接入 H5，第三版才把宿主接入正式工程并启用线上分流。TripCost 在首次接入阶段就完成了主工程集成，线上分流留待后续。

| TripCost 提交日期 | 接入步骤 | 验证结果 |
| --- | --- | --- |
| 2026-12-21 | 独立开发包 `com.tripcost.lite.h5dev` 复用 PTDFX 的 V2 会话、同源子页和 WebKit 消息对象回收修复。[`8125c263`](https://github.com/use032026/majia/commit/8125c2635e51a2325217ccf467c2fb1b8db62df2) | iOS 26.5 模拟器登录后，支付宝显示已有审核记录，身份认证显示已保存资料，银行卡显示空列表。切换主站语言后，三个子页均跟随切换。点击左上角返回均保留“我的”滚动位置。 |
| 2026-12-21 | 修复子页侧滑结束后偶尔取消返回的问题。从屏幕边缘向内滑动至少四分之一屏宽，松手后关闭当前子页。[`8fc75f67`](https://github.com/use032026/majia/commit/8fc75f6760d91f59b3779825431831508c13ee3d) | 独立开发包在 iOS 26.5 模拟器上从已滚动的“我的”依次打开三个入口，侧滑返回后，页面标签位置的测量偏差均为 0 点。 |
| 2026-12-25 | 将 H5 宿主移入主工程，注册 STMini 并更新 Flutter 和 CocoaPods 锁文件。主工程与独立开发包共用启动逻辑。[`f89409b9`](https://github.com/use032026/majia/commit/f89409b90aa3859750c391649b02b28f6b63b454) | 主工程 `com.tripcost.lite` 在 iOS 18.6 模拟器默认打开原生引导页，传参后加载真实 H5。23 项启动和 Bridge 测试通过，相关文件静态分析通过。 |

TripCost 在 `lib/main.dart` 初始化原生数据库前判断启动路径。仅 iOS Debug 构建显式传入 `TRIPCOST_H5_STARTUP=true` 时启动 A 面。Profile 和 Release 始终启动原生 TripCost。无签名 Release 构建通过，检查到 Runner 链接并内嵌 `stmini_flutter.framework`，Dart AOT 产物包含 `TripCostH5WebHost`、H5 首页地址和子页脚本。Release 启动路径通过源码核对，真机启动仍待验证。 [主工程入口](../../tripcost/lib/main.dart) · [H5 启动页](../../tripcost/lib/features/startup/presentation/h5_startup.dart) · [Bridge 回归测试](../../tripcost/test/stmini_web_host_test.dart)

## 第二版 · 从 Fylto 更名为 PTDFX

### 实现流程

1. iOS 改用 PTDFX 的应用显示名和包显示名，Android 改用 PTDFX 应用标签，Flutter 同步更新启动页、引导页、页面标题、导出报告和隐私说明。正式安装标识、Dart 包名、本机存储键和原生文件检查流程沿用原有配置。
2. 用同一张 PTDFX 图标源图生成 iOS AppIcon、Android 各密度图标和双端启动图。原生与 Flutter 的启动背景为 `#17191D`，Flutter 与网站使用品牌红 `#D92432`。Flutter 同步调整浅色和深色主题的按钮、卡片、文字与状态栏。 [图标生成脚本](../tool/generate_icons.py) · [Flutter 主题](../lib/main.dart#L516) · [Flutter 启动画面](../lib/src/presentation/intro.dart)
3. 重新采集 App Store 的 5 张 iPhone 和 2 张 iPad 截图，以及 Google Play 的中英文各 4 张手机截图，同时更新商店英文文案、宣传图和图标。双语网站换用 PTDFX 名称、配色和截图，英文和中文隐私政策的生效日期均更新为 **2026-12-04**。 [素材采集说明](../artifacts/release-kit/CAPTURE_NOTES.md) · [产品页](../website/index.html) · [双语隐私页](../website/privacy.html)
4. 使用品牌提交 `be369a99` 云构建 iOS `1.1.0` Build 1。随后以 `94d19c6d` 的清单写入 App Store 的 `en-US` 名称、描述、关键词及 7 张截图，更新说明为 `update app theme`，再提交审核。 [App Store 元数据](../app-store/metadata.yml) · [云构建](https://github.com/use032026/majia/actions/runs/47263593829) · [资料与审核提交记录](https://github.com/use032026/majia/actions/runs/47265002723)

### 验证结果

- Flutter 静态分析和 52 项测试通过。Android Debug APK 已在模拟器安装运行。17 项素材校验通过，复核覆盖商店截图尺寸、格式和品牌名称。测试日志和双端引导截图保存在本机 `~/.codex-artifacts/ptdfx-release-kit.pUeQx6/`。 [素材校验报告](../artifacts/release-kit/QA_REPORT.md)
- 2026-12-04 的 App Store Connect 回读确认 `1.1.0` Build 1 为 `VALID`，版本为 `WAITING_FOR_REVIEW`，公开商店当时仍显示 Fylto 1.0.9。2026-12-05 的后续核验确认 PTDFX 1.1.0 已公开分发。 [12 月 4 日审核状态回读](https://github.com/use032026/majia/actions/runs/47265224791) · [12 月 5 日状态核验](https://github.com/use032026/majia/actions/runs/47464671546)

## 第三版 · 用同一接口控制 iOS 和 Android 首页

### 冷启动分流

1. iOS 和 Android 的正式入口创建 `PtdfxStartup`，展示 PTDFX 启动画面。应用读取实际安装的营销版本，对 `https://fylto1.com/_zt/check-update` 发出 HTTPS `POST`。对于 `1.1.1+1`，请求体是 `{"version":"1.1.1"}`。两端只发送 `version`，构建号和平台都不在请求体内。 [正式入口](../lib/main.dart#L17) · [版本请求与响应校验](../lib/site_update.dart)
2. 请求阶段最多等待 8 秒。应用仅接受 HTTP 200、可解析的 JSON 和精确的 `side` 值 `A` 或 `B`，并限制响应体大小。选中 A 后将打开、返回和重试交给 H5 宿主和原生容器。 [启动状态和重试](../lib/web_startup.dart) · [H5 宿主](../lib/stmini_web_host.dart)

| 结果 | 应用行为 |
| --- | --- |
| `{"side":"A"}` | 打开固定的富腾 H5 首页，按需初始化 STMini 和 Bridge |
| `{"side":"B"}` | 进入 PTDFX 原生文件工具，首次进入时显示三步引导 |
| 断网、版本读取失败、接口错误、非 200、无效响应或超时 | 进入 B 面 |
| 已选 A，随后网页加载失败 | 在 A 面提供重试，沿用本次分流结果 |
| 进程存活并从后台恢复 | 保留本次首页，下一次冷启动再查询分流 |

### 平台实现

- **iOS。** 在 `96c06f31` 将第一版开发包的 H5 宿主接到正式入口，纳入正式 Flutter 依赖及 iOS Pod 锁文件。继续使用 WKWebView 的会话回执、子页导航、加载重试与 WebKit 进程恢复。 [iOS 提交](https://github.com/use032026/majia/commit/96c06f3143ad1b3ed3fa1c267dc3bea754f4df4f) · [iOS 网页控制器](../packages/stmini_flutter/ios/Classes/Web/OnlineWebViewController.swift)
- **Android。** 在 `2c60b591` 补入同一 STMini 快照的 Android WebView 容器及插件注册，复用 iOS 先接入的 Dart 分流。容器处理返回、子页关闭、会话回执和网页重试，整个网页栈关闭时才向 Flutter 发送关闭事件。主 Activity 从 `singleTask` 调整为 `singleTop`，从桌面重新打开时保留已有 A 面。Android WebView 渲染进程退出时，前台容器可重建 WebView 并从原始网页入口恢复，页内历史随重建重新建立。 [Android 提交](https://github.com/use032026/majia/commit/2c60b591ac1098f81fed2662eed49e5211b07934) · [Android WebView 容器](../packages/stmini_flutter/android/src/main/kotlin/com/fsst/stmini_flutter/web/OnlineWebActivity.kt)
- **开发验收。** 独立 Debug 包继续使用 `com.fylto.lite.h5dev`，可用 `FYLTO_H5_STARTUP=true` 固定进入 A。生成工具默认准备 iOS 项目，使用 `--platform android` 准备 Android 项目。正式入口仍按服务端响应启动。 [独立开发包用法](../README.md#固定-a-面开发验收)

### 验证与交付

| 验证项 | 结果 |
| --- | --- |
| iOS Debug 模拟器 | 正式入口以 `1.1.1` 收到线上 B 并显示原生引导。独立 Debug 包打开真实 H5，验证 A 面。 |
| iOS Release | `Runner-Release` 在模拟器上被 Flutter 拒绝，iOS 运行记录来自 Debug 模拟器。 |
| Android API 35 模拟器 | 正式入口收到线上 B，断网时进入 B。独立测试包向隔离接口实际提交 `1.1.1`，收到 A 后加载真实 H5。验证了网页返回、从桌面恢复、进程停止后重新分流及 A 面断网重试。重试时分流请求计数保持不变。 |
| 自动化与 Android 构建 | iOS 分流提交通过 65 项 Flutter 测试，补齐 Android 后通过 67 项。Flutter 静态分析通过，Android 原生 Debug 和 Release 各通过 26 项，本地 Debug 和 Release APK 构建成功。Android 交互记录来自 Debug 模拟器，登录页面与返回已验证。 |
| Git 交付 | iOS 与 Android 两笔提交均已推送并核验到 `origin/main`。 |

本机证据目录与文件名如下。GitHub 构建记录与仓库内素材可通过前面的链接查阅。

| 证据 | 目录，相对本机 `~/.codex-artifacts/` | 文件 |
| --- | --- | --- |
| iOS A 面真实 H5 和 Flutter 测试 | `ptdfx-111-routing.BsxWlT/` | `dev-A-settled-preview.png`、`flutter-test.log` |
| iOS B 面分流与 Release 构建探测 | `ptdfx-run-release.x9dZ4K/` | `route.log`、`release-simulator-probe.log` |
| Android B 面线上分流与离线回退 | `ptdfx-android-qa.ymXYEw/` | `b-latest-artifact-online.log`、`b-final-offline.log` |
| Android A 面截图、桌面恢复和断网重试 | `ptdfx-android-qa.ymXYEw/` | `a-final-contrast-preview.png`、`a-final-launcher.log`、`a-final-native-recovered.log` |
| Flutter 测试、Android 原生测试及 Release 构建 | `ptdfx-android-ab.2Md8XU/` | `flutter-android-tests.log`、`native-tests/`、`build-android-release.log` |

### 后续 iOS 上传记录

2026-12-05 的 iOS `1.1.1` Build 1 云构建使用 iOS 分流提交 `96c06f31`。App Store Connect 接收并处理为 `VALID`。该次操作仅上传构建，审核提交没有执行。Android 分流通过独立提交交付，Android 验证结果见上表。 [iOS 1.1.1 云构建及上传记录](https://github.com/use032026/majia/actions/runs/47469871108)

### 2026-12-14 · A 面子页修复与复测

两笔修复均晚于 12 月 5 日上传的 iOS `1.1.1` Build 1，该构建不含以下改动。

- **会话与返回（`6fe9236d`）。** Android 从“我的”打开支付宝时提示“无法连接”，身份认证提示“请求错误，请联系客服”。动态 IP 子页直接调用原生 `getUserInfo` 时未通过来源校验，旧登录快照也缺少子页需要的 V2 令牌。修复后，三个入口都在独立 WebView 中由主站 `#/webview` 加载同源 `common` 子页。子页沿用父页面的语言，通过 `getCustomerPageSession` 获取 CAPI V2 会话。容器保留原生存储的来源限制，并补上带 `__mini_route_child` 标记的返回记录，让网页返回键关闭当前子窗口。 [宿主实现](../lib/stmini_web_host.dart)
- **iOS 消息对象生命周期（`39c809c9`）。** 首次修复后，iOS 仍能复现上述两种报错，返回键也会失效。WebKit 回收并重建消息对象后，子页再次看到仅限顶层页面使用的原生通道，主站收不到子页请求。修复后，受信任的子页在自身存续期间保留已隐藏该通道的消息对象，继续通过父页面通信。 [回归测试](../test/stmini_web_host_test.dart) · [对象回收测试脚本](../test/webkit_frame.cjs)

两端普通版冷启动时站点均返回 B，以下 A 面结果来自调试入口。

| 验证环境 | 结果 |
| --- | --- |
| Android API 35 模拟器，已登录 | 三个页面均显示中文内容，收款方式、认证状态和证件接口返回 HTTP 200。页面返回键和系统返回键均可回到原页面，重复打开支付宝正常。 |
| iOS 26.5 模拟器，未登录 | 三个页面均收到主站回复并显示中文登录提示。各停留超过 21 秒后点击返回，均回到原页面。**iOS 登录后的绑定和认证数据仍待验证。** |
| 自动化测试 | 新增的消息对象回收测试在旧代码上复现故障，修复后 72 项 Flutter 测试全部通过，相关文件静态分析通过。 |
