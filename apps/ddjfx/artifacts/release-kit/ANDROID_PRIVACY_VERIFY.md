# DDJFX Android 隐私入口复验

2026-12-07，Asia/Shanghai。应用为 `com.ddjfx.lite` 1.0.0（1）。使用 Flutter 3.35.7、Gradle 8.12、AGP 8.9.1 和锁定的 `url_launcher_android` 6.3.29 构建 arm64 调试 APK。离线依赖解析按锁文件通过，`assembleDebug` 用时 53.7 秒。APK 成功安装并运行在任务独立的 Pixel 7 Android 15（API 35）模拟器。

| 操作 | Chrome 实际地址 | 页面标题 |
| --- | --- | --- |
| 使用默认英文界面，点击 Settings → Privacy Policy | [英文隐私政策](https://ddjfx1.com/privacy.html?lang=en) | Privacy Policy \| DDJFX |
| 在设置内选择简体中文，再点击设置 → 隐私政策 | [简体中文隐私政策](https://ddjfx1.com/privacy.html?lang=zh) | 隐私政策 \| DDJFX |

Android ActivityTaskManager 记录 DDJFX 进程在 15:32:08 和 15:32:43 两次发出 `ACTION_VIEW`，目标为 Chrome，两次启动结果均为 0。Chrome 接管前台后，通过调试协议确认实际地址保留了正确的 `lang` 参数，并检查两页可见标题和语言选择状态。

本次验证范围为 Android 调试构建和模拟器浏览器跳转。物理设备、没有浏览器时的失败提示、发布签名与分发流程均未测试。
