# DDJFX iOS 截图来源

2026-12-07 通过 Flutter 3.35.7 的本地无分发签名 Debug 构建运行 DDJFX 1.0.0+1（`com.ddjfx.lite`，源码提交 `8a4d4ec0`）。Xcode 27.2 编译 arm64 模拟器产物。截图均来自 iOS 26.5（23F77）的实际模拟器画面，应用为英文浅色主题。通过 `xcrun simctl io screenshot` 捕获原始 PNG，系统时钟设为 9:41，iPad 状态栏日期以英语显示。

| 目录 | 模拟器 | 原始尺寸 | 场景 |
| --- | --- | --- | --- |
| `source/iphone/` | iPhone 17 Pro | 1206 × 2622 | 检测、结果、重定向、历史、对比 |
| `source/iphone-large/` | iPhone 17 Pro Max | 1320 × 2868 | 检测、结果、重定向、历史、对比 |
| `source/ipad/` | iPad Pro 13-inch (M5) | 2064 × 2752 | 检测、结果、重定向及该跳响应头、历史、对比 |

截图驱动操作本应用界面，使用一次性应用数据库和本机回环 HTTPS 测试端点。DDJFX 的实际探测返回 IPv4、IPv6、证书颁发者和到期时间，以及从 `/start` 的 301 到 `/service` 的 200 响应。对同一端点运行两次后，本地记录展示 `cache-control` 从 `public, max-age=300` 变为 `public, max-age=600`。测试 CA 由截图驱动提供给该次探测。画面中的域名、IP、证书、路径和头信息均来自回环测试端点。截图对应已渲染的模拟器显示内容。

原始 PNG 全部像素不透明。模拟器验证覆盖上述截图和记录差异。实体设备及分发签名构建未验证。
