# DDJFX Android 截图采集

2026-12-07，Asia/Shanghai。源码版本 `8a4d4ec02971`，应用 `com.ddjfx.lite` 1.0.0（1）。使用仓库指定的 Flutter 3.35.7，从原始 Dart、Android 源码和依赖锁文件构建调试 APK，安装到任务独立的 Pixel 7 Android 15（API 35、arm64）模拟器。通过应用的检测、结果、对比、历史与设置入口操作。简体中文使用 App 内语言选项切换，沿用同一组本机快照。

检测端点为 `http://localhost:18765/start`，经 ADB reverse 连接本机回环 HTTP 测试服务。每次执行的响应序列为 `/start → 301`、`/status → 302`、`/health → 200`。两次请求的 `Cache-Control` 分别为 `public, max-age=300` 和 `public, max-age=600`，同时返回 `X-Content-Type-Options: nosniff` 和 `Referrer-Policy: strict-origin-when-cross-origin`。地址、时长、状态、头字段、与历史快照的对比都由应用在模拟器上实际采集。素材只含测试端点与合成响应，不含用户业务数据。

使用 `adb exec-out screencap -p` 保存 1080 × 2400 RGBA 原图。通过系统演示模式统一状态栏时间。首次软件渲染模式下输入触发过一次 Android ANR，切换模拟器宿主 GPU 后完成两次检测。录制前重启应用恢复触控状态，去除硬件键盘输入触发的 Android 原生焦点边框。两种语言均使用重启后应用界面的直接截图。

## 画面

| 文件 | 应用界面 |
| --- | --- |
| `01-check.png` | 检测入口与两次近期检测 |
| `02-result.png` | HTTP 200、响应头耗时与 DNS 结果 |
| `03-redirects.png` | 301、302、200 三跳及最终缓存和安全响应头 |
| `04-compare.png` | 同一端点快照的耗时与缓存头差异 |
| `05-history.png` | 按端点分组的两条本机快照 |

PNG 源图位于 `artifacts/google-play-listing/source/en-US/` 和 `artifacts/google-play-listing/source/zh-CN/`。此次采集的 HTTP 测试端点无 TLS；HTTPS 路径、证书到期提醒、发布签名与物理设备验证均未包含在此轮 Android 采集中。
