# RhinoSmart 行情联调

该 Flutter 示例有「游客行情」「离线行情」「S86 账户」和「模拟交易」入口。iOS 和 Android 使用独立应用标识，可以与 RhinoSmart 同时安装。

「游客行情」使用 S86 GTS2 公共环境。用 `--dart-define=S86_GUEST_API_BASE_URL=<HTTPS 地址>` 和 `--dart-define=S86_GUEST_PACKAGE_NAME=<S86 公共包名>` 指定另一套 GTS2 环境。宿主在本机保存匿名安装标识和自选，游客令牌随行情会话释放。进入后台、打开资讯或退出行情时停止报价订阅，回到行情后重新连接。

「S86 账户」使用同一环境的独立认证客户端。密码登录前需从已授权的 S86 环境配置提供 `S86_ACCOUNT_PASSWORD_SECRET`（可通过仓库外的 `--dart-define-from-file` 文件设置）。在 iOS 或 Android 内测宿主选择记住会话后，令牌保存在该应用的系统安全存储，偏好单独保存。退出会清除已保存的会话，订单页只提供读取和分页。

iOS 宿主用 SwiftPM 加载安全存储插件。如果本机全局关闭了 Flutter 的 SwiftPM，可以用 `FLUTTER_SWIFT_PACKAGE_MANAGER=true flutter pub get` 为当前命令启用。

「模拟交易」在本地保存 GTS2 和 MT5 测试数据。选择「模拟确认超时」后提交一笔模拟市价单或平仓，页面会在确认查询超时时锁定新的交易操作，再用「查询结果」核对订单及持仓。两个模拟账户的数据和待确认记录分别保存。

在当前目录用 Flutter 3.41.9 运行测试并生成 Web 产物。

```sh
flutter pub get
flutter test
flutter build web --no-web-resources-cdn
python3 -m http.server 8000 --directory build/web
```

验证 V2 样例时，在本地页面加载后切换浏览器开发者工具到 Offline。输入测试备注，打开「离线行情」，选择 EURUSD 并切换周期，再返回查看原有备注。验证 V3 时使用允许访问对应 S86 环境的网络，打开「游客行情」，检查目录、实时连接、自选和资讯。

浏览器初始化需要访问本地静态服务。画布引擎和中文字体随 Web 产物分发。RhinoMarketSans 的字形来自 S86 的 Source Han Sans，许可证位于 `assets/fonts/SourceHanSans-LICENSE.txt`。

移动端可用 `flutter run` 选择模拟器或测试设备。iOS 真机运行需在本机配置示例应用的开发签名。

「实名与资金演练」在 Android 和 iOS 独立宿主上使用内存里的合成资料。可提交样例护照、模拟审核通过、查看入金报价、通过系统 WebView 模拟回跳、查看银行卡出金报价，并查询模拟流水确认结果。演练中的待核对记录在本次应用运行期间有效。

S86 测试服务联调入口目前仅在 iOS 独立宿主启用。接入方须将 `S86_ACCOUNT_API_BASE_URL` 和 `S86_ACCOUNT_PACKAGE_NAME` 显式指向获准的独立沙箱，并分别与 `S86_FUNDING_SANDBOX_URL` 和 `S86_FUNDING_SANDBOX_PACKAGE` 一致。还需配置测试登录所需的 `S86_ACCOUNT_PASSWORD_SECRET`、支付页 HTTPS 源 `S86_FUNDING_CHECKOUT_ORIGIN` 和返回地址 `S86_FUNDING_RETURN_URL`。默认游客服务不会获得资金入口。收银台回跳只接受配置地址上的单一 `state` 参数，且值必须与本次发起的支付地址一致。支付服务仍需确认回跳格式和浏览器会话隔离要求。真实端到端和正式签名的验收单独执行。

联调覆盖首次护照提交、支持的 HTTPS 入金渠道和已认证启用的银行卡出金。护照图片由系统相册选择器提供，宿主没有加入相机权限。资金密码只用于当前请求的散列计算。待核对记录按环境、客户和资金账户隔离，通过设备安全存储只保存操作类型和服务返回的订单号。缺少可对账订单号或已知终态时，宿主保留记录并限制重复提交。
