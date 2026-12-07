# DDJFX

DDJFX 是一款 iOS 和 Android 网站端点诊断 App。输入 URL 或域名可查看设备端 DNS、IPv4/IPv6、HTTPS 证书、逐跳重定向、HTTP 状态、响应头耗时以及缓存和安全响应头。快照保存在本机，可对比变化、安排证书到期提醒，或分享 JSON 和中文 PDF 报告。

## 官网与隐私政策

官网提供中英文产品介绍、应用截图和支持邮箱。[正式官网](https://ddjfx1.com/) · [本地官网预览](website/index.html)

App 中的「设置 → 隐私政策」会按当前界面语言在系统浏览器打开对应页面。[简体中文](https://ddjfx1.com/privacy.html?lang=zh) · [English](https://ddjfx1.com/privacy.html?lang=en) · [本地隐私政策预览](website/privacy.html)

## 本地试用

当前源码的 iOS Bundle ID 和 Android Application ID 均为 `com.ddjfx.lite`，支持 iOS 15.0 及以上与 Android 7.0 及以上。本地 FVM 和 Android 云构建使用 Flutter 3.35.7、Dart 3.9.2。iOS 云构建使用 Flutter 3.47.7、Dart 3.13.5，仓库中的 `pubspec.lock` 由此版本生成。Flutter 3.35.7 执行 `flutter pub get` 时会重新选择与该 SDK 兼容的依赖版本。安装依赖后，用 `flutter run -d <device-id>` 在指定设备运行。

```sh
flutter pub get
flutter run -d <device-id>
```

## 检测口径

- DNS 是当前设备的解析结果，可能随网络、系统 DNS 和缓存变化。
- 每一跳记录从该请求发起到收到响应头的用时。单次探测最多跟随 10 次 HTTP 跳转，超时或中途出错会保留已观测的数据。
- 提醒以最近实测的证书到期时间为依据。证书续期后可重新检测并更新提醒。
- 历史、对比和导出可离线使用。报告保存主机、路径与 IP，隐藏 URL 查询值并排除请求凭据、Cookie 和响应正文。
- 含非 ASCII 字符的域名可使用对应的 Punycode 拼写输入。

[首版方案](docs/product/PRODUCT_BRIEF.md) · [交互原型](prototype/index.html) · [独立隐私政策预览](privacy-policy/dist/index.html)
