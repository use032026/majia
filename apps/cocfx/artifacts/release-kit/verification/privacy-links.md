# 隐私政策接入验证

2026-12-28 核对 CoCFX 1.0.0（1），主应用标识为 `com.cocfx.lite`。

| 界面语言 | 政策地址 | Safari 渲染 | Android Chrome 渲染 |
| --- | --- | --- | --- |
| 简体中文 | [https://cocfx.com/privacy.html?lang=zh](https://cocfx.com/privacy.html?lang=zh) | [中文页面](privacy-ios-zh.png) | [中文页面](privacy-android-zh.png) · [正文](privacy-android-zh-body.png) |
| English | [https://cocfx.com/privacy.html?lang=en](https://cocfx.com/privacy.html?lang=en) | [英文页面](privacy-ios-en.png) | [英文页面](privacy-android-en.png) · [正文](privacy-android-en-body.png) |

- 入口位于初次和重播引导页、设置页「帮助与说明」及关于页「隐私与权限」。仅点击时启动外部浏览器。设备无法启动浏览器时可查看并复制链接，浏览器接手后的网络错误由浏览器显示。
- HTTPS 请求均通过证书校验，两个隐私网址与首页返回 200，页面和语言脚本分别与本地文件逐字节一致。桌面无头 Chrome 单独加载网址时出现 HTTP/2 协议错误，切换 HTTP/1.1 后出现空响应，未确认原因。
- iPhone 17 Pro 模拟器在 iOS 26.5 下通过未签名 Debug 包的[双语 UI 测试](privacy-ios-ui.txt)。从英文及简体中文引导页点击链接，前台切换到 Safari，核对标题、语言和生效日期，再返回应用。
- Android 15（API 35）独立模拟器使用已保存的 CoCFX 1.0.0（1）Debug APK 和 Chrome 124.0.6367.219。已获授权接受 Chrome 首次使用条款，选择不登录账号，关闭可选的使用情况及崩溃数据发送。
- 在同一浏览器中依次从英文引导页、简体中文设置页、切回英文后的关于页打开政策。地址栏的查询参数依次为 `lang=en`、`lang=zh`、`lang=en`。每次都显示连接安全，页面语言与应用一致。已核对标题、生效日期、九个章节标题和支持邮箱，滚动查看双语正文，并确认三次都能返回原应用页面。可查看[关于页跳转结果](privacy-android-about-result.png)。
- [浏览器界面核对记录](privacy-android-chrome.txt)来自 Chrome 的地址栏和页面无障碍信息。[系统跳转日志](privacy-android-intents.txt)仅显示域名，隐藏了路径和参数。Android Chrome 模拟器已通过验证，桌面无头 Chrome 的先前异常及真机、多地区表现仍需单独复核。
- [Flutter 测试](flutter-tests.txt)验证最终 URL、跟随系统和应用语言覆盖、三处入口、外部启动模式、打开失败及复制链接。在应用启动时没有自动打开网页。未部署网站、修改商店后台或执行真机验证。
