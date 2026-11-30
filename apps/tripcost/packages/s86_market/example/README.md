# RhinoSmart 行情联调

该 Flutter 示例从本地 `s86_market` 包加载离线行情。iOS 和 Android 使用独立应用标识，可以与 RhinoSmart 同时安装。

在当前目录用 Flutter 3.41.9 运行测试并生成 Web 产物。

```sh
flutter pub get
flutter test
flutter build web --no-web-resources-cdn
python3 -m http.server 8000 --directory build/web
```

打开本地页面后，在浏览器开发者工具中切换到 Offline。输入测试备注，打开「离线行情」，选择 EURUSD 并切换周期，再返回查看原有备注。

浏览器初始化需要访问本地静态服务。画布引擎和中文字体随 Web 产物分发。RhinoMarketSans 的字形来自 S86 的 Source Han Sans，许可证位于 `assets/fonts/SourceHanSans-LICENSE.txt`。

移动端可用 `flutter run` 选择模拟器或测试设备。iOS 真机运行需在本机配置示例应用的开发签名。
