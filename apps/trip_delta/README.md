# Trip Delta / 旅程差额

离线优先的中英文旅行预算应用。用户可在出发前按类别规划预算，旅行中快速记录当地币种支出，并在结束后比较计划、估算折算和最终入账金额。

## 功能闭环

- 建立带日期、目的地、本位币和当地币种的行程，设置五类预算；首笔支出锁定预算基线。
- 首页分为“当前”和“历史”：当前页突出正在记录的旅程并直达新建表单，历史页按复盘时间排列并可按旅程名或目的地搜索。
- 快速记账并复用手填汇率；行程详情展示预算概览与最近三笔支出，完整预算对照和全部支出进入独立页面；在支出列表按类别、日期或待核对状态筛选。
- 外币支出先按汇率估算，需逐笔填写最终金额或明确确认估算金额，才能完成复盘。
- 对照类别差额、主要支出并记录原因；按最终总支出与原总预算的比例展示七档复盘评语；下次可选择原预算或本次最终支出作为可编辑的新计划。
- 主动导出 JSON 备份，并预览后合并或替换导入。合并时保留本机同 ID 旅程；替换会覆盖全部本机记录。

## 产品边界

- Flutter，iOS / Android
- 本地 Application Support 文件持久化
- 备份文件由用户选择保存位置；无自动云同步
- 无账号、后台、广告或分析 SDK
- 手填汇率可按旅程复用，不依赖在线汇率
- 中文和英文
- 隐私页可加载在线 HTTPS 政策；旅程的规划、记账与复盘仍可离线使用
- iOS、Android 图标共用 [`assets/brand/app_icon.svg`](assets/brand/app_icon.svg)；调整后运行 `bash tool/generate_app_icons.sh` 更新各尺寸资源

## 在线隐私政策地址

应用默认按当前语言加载已发布的[中文隐私政策](https://gotripdelta.com/privacy.html?lang=zh)或[英文隐私政策](https://gotripdelta.com/privacy.html?lang=en)。构建时仍可用 `--dart-define=TRIP_DELTA_PRIVACY_URL=<HTTPS 地址>` 覆盖共同网址，或用 `TRIP_DELTA_PRIVACY_URL_ZH`、`TRIP_DELTA_PRIVACY_URL_EN` 分别覆盖；只接受 HTTPS。在线加载失败会显示本地数据摘要，并提供重试；回到应用时也会再试一次。

## iOS 首页启动分流

iOS 每次冷启动先调用站点的 `POST /_zt/check-update`，请求体包含实际安装版本。
`side: B` 进入原来的旅程首页或首次引导，`side: A` 直接打开
`stmini_flutter/mini_web` 网页首页。请求失败、响应无效或等待满 8 秒时进入原来的页面。

默认在线地址与参考工程 Verdant Frame 相同：`https://h5.globalsmartchoose.com/polymer/h5app/#/`。

```dart
final webHost = TripDeltaWebHost();
// Web 根在 Flutter 首帧后初始化，并明确隐藏首页的原生导航栏。
await webHost.initialize();
await webHost.openHome(showNavigationBar: false);
// 宿主销毁时释放 Bridge handler。
webHost.dispose();
```

Web 根负责服务实例和原生事件订阅的生命周期，旅程根不会提前释放 Web 根的服务。
Web Bridge 的 `getPackageName` 返回 Android S86 正式客户端标识 `com.globalsmartchoose.app`。
Trip Delta 的 iOS Bundle ID 为 `com.tripdelta.lite.app`。
Android 本批不接入：依赖不注册 Android 插件、不包含 Android 原生源码，
宿主在 Android 不初始化或调用 STMini channel；显式打开会报告平台不支持。
Android 原有旅程业务和工程配置保持原样。
与参考相同，原生承载为全屏 Web 导航栈，首页隐藏导航栏；这不是替换 UIWindow 根控制器。
子页继续按现有 H5 `/web` 参数和内部路由协议导航、返回及侧滑，不猜测 Dart 栈深。
普通 Bridge 的 `close` 在子页 pop、在根页可 dismiss 原生栈；根关闭后仍只显示 Web 重试页，
不返回旅程，也不循环自动重开。Web 准备失败可在该页显式重试。
该页覆盖初始化、原生呈现、事件流错误和根关闭状态；`openHome` 完成只证明原生呈现完成，
不等于 H5 文档加载成功。现有组件未向 Dart 提供 WKWebView 加载失败事件，
真实网页网络错误由容器原生加载层显示失败和重试，不能据 mock 声称已验证断网或线上 H5 业务。
内部路由仍仅允许同首页 origin 请求，每次显式 H5 导航独立，不按 URL 去重。
仅接受 HTTPS，不放开 ATS/Android cleartext，不复制参考工程的包名、账号或认证快照。
普通 Bridge 支持打开、关闭、无凭据会话变化通知及诊断应答，未知方法返回失败。
H5 登录会话与用户资料通过原生存储供 App 内的 HTTPS `/web` 子页读取。
Trip Delta 在 `webSecurity.sessionDomainSubstring` 配置 `globalsmartchoose`；
`getToken`、`getUserInfo` 要求当前页面的主机名或路径包含这段字符串，不再要求与首页完全同域。
匹配使用原生确认的当前页面主机名与解码后的路径，不检查查询参数或 fragment；不限制域名以 `.com` 结尾。
IP 主机加包含该字符串的路径同样支持，例如 `https://192.0.2.1/h5.globalsmartchoose/polymer/common/#/alipay`。
当前文档来源必须与原生验证的消息来源一致，不采用 H5 参数中提供的页面地址。
STMini 不内置业务域名；其他宿主未配置该字段时，保留 `bridgeOrigins` 的精确来源匹配。
存储映射由 STMini 初始化入口统一提供默认值：认证使用 `futrenapp:auth-storage:v1`，
用户资料使用 `futrenapp:cache-storage:v1` 下的 `user.userInfo`，App 无需重复指定。
宿主仍可通过同名 `bridgeContext` 字段覆盖，显式传 `null` 可停用对应映射；原生存储接口的网页来源白名单仍由 App 配置。
`setStorage`、`getStorage`、`removeStorage` 仍仅允许与当前配置的 Web 首页完全同源的 HTTPS 主文档调用。
主 frame、当前页面来源及生命周期由原生 Web Core 处理；未接入 Mini 下载、离线包或 `openMini`。

为使干净 checkout 与 CI 可复现，依赖使用应用内 `packages/stmini_flutter` 的发行源码快照，
不依赖本机相邻目录。来源固定为 `mini_web` 的
`b598753a881717f698ce97902fd477186368fa8a`，逐文件 SHA-256 和升级步骤见
[`UPSTREAM.json`](packages/stmini_flutter/UPSTREAM.json)。快照仅保留 Dart/iOS 所需文件，
插件 pubspec 裁掉 Android 注册，iOS 会话读取校验 HTTPS 及宿主配置的主机名与路径子串，
原生存储仍校验配置的精确来源；来源及适配差异在清单中明确。
LICENSE 当前未声明开源许可，
不将其描述为某种开源许可证。后续升级需更新来源清单并重新核对 Dart、iOS 及 Android 未接入边界。

iOS 继续使用工程原有的 15.0，满足插件最低 13.0。
本次底层接入测试不等于线上 H5 登录、实际 WebView 或真机验收；相关限制以交付记录为准。

### 网页首页冷启动画面

网页模式的 Flutter 准备页和原生 WebView 使用安卓 `newsclient/dev/dev_s86` 的中英文全屏启动图，
不叠加转圈。中文（含简繁体）使用中文图，其余语言使用英文图。H5 手动语言优先；
没有手动选择时跟随当前系统语言。容器只观察 H5 现有的 `language` / `language_user_set`，
独立保存手动语言供下次启动使用，不修改 H5 源码或复制账号数据。
iOS 最初的系统 LaunchScreen 仍为原生旅程品牌；读取到网页偏好后进入上述网页启动画面。
首页复用 H5 现有的 `futrenapp:startup-complete` 事件，
在事件后的两次动画帧回调后移除原生遮罩；不以原生呈现完成或 `didFinish` 替代 H5 就绪。
H5 的 `futrenapp:startup-failed`、主文档网络失败或 25 秒超时会显示原生重试入口。
首页重试重新加载首页并显示启动图，保持网页模式与原旅程数据。普通网页失败后重试原网页，加载时显示系统背景色。
WebKit 内容进程退出后，当前页面在前台可见时自动恢复一次。宿主或网页链接提交的无请求体 GET 经确认且当前历史项地址匹配时原位重新加载，
保留 SPA 路由和网页返回历史。其他请求使用新的 GET，表单 POST 不会自动重发。恢复失败时显示「页面暂时无法打开，请重试。」并保留手动重试入口。
已就绪的缓存文档通过网页历史返回时复用原就绪状态。新文档继续等待配置的 H5 就绪事件。
本次没有调整活动 iframe 的 Bridge 调用方式。

图片来源固定为 `newsclient/dev/dev_s86@77aec95ba8471293688ed4d54f77a6343220e3ad`：
`app/src/main/res/drawable-xxxhdpi/ic_splash_logo_full.png` 与 `ic_splash_logo_full_en.png`。
App 配置只提供 Flutter asset 路径；STMini 不包含 s86 图片或业务品牌。

内置组件已同步到上述上游提交，逐文件哈希记录在 `UPSTREAM.json.files`。

## 本地验证命令

```bash
fvm flutter pub get
fvm flutter analyze
fvm flutter test
bash tool/test_native_session_bridge.sh
(
  recovery_test_dir="$(mktemp -d "${TMPDIR:-/tmp}/tripdelta-web-recovery.XXXXXX")"
  trap 'rm -rf "$recovery_test_dir"' EXIT
  xcrun swiftc -module-cache-path "$recovery_test_dir/modules" \
    packages/stmini_flutter/ios/Classes/Web/STOnlineWebLoading.swift \
    test/native/web_process_recovery_test.swift -o "$recovery_test_dir/check" &&
    "$recovery_test_dir/check"
)
fvm flutter build ios --release --no-codesign
# Android 本批不接入 STMini，不以 Android 构建作为本批 Web 验收项。
```

当前 iOS Bundle ID 为 `com.tripdelta.lite.app`，Android 包名为 `com.tripdelta.lite`。隐私政策已公开并接入应用；支持 URL、品牌权利核验、iOS 签名和真机验证等上架事项仍待处理。历史预检报告针对旧工件，需对最终签名构建重跑。详见 [`docs/release/APP_STORE_PREFLIGHT.md`](docs/release/APP_STORE_PREFLIGHT.md)。
