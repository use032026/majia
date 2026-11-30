# RhinoSmart 行情联调

该 Flutter 示例有「游客行情」和「离线行情」两个入口。iOS 和 Android 使用独立应用标识，可以与 RhinoSmart 同时安装。

「游客行情」使用 S86 GTS2 公共环境。用 `--dart-define=S86_GUEST_API_BASE_URL=<HTTPS 地址>` 和 `--dart-define=S86_GUEST_PACKAGE_NAME=<S86 公共包名>` 指定另一套 GTS2 环境。宿主在本机保存匿名安装标识和自选，游客令牌随行情会话释放。进入后台、打开资讯或退出行情时停止报价订阅，回到行情后重新连接。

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
