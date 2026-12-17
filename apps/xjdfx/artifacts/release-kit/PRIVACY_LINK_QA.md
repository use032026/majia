# XJDFX 隐私政策链接校验

2026-12-17 · 1.0.0（1） · `com.xdjfx.lite`

| 应用语言 | 公开链接 | iOS 18.6 模拟器 | Android 15 模拟器 |
| --- | --- | --- | --- |
| 简体中文 | [隐私政策](https://xdjfx1.com/privacy.html?lang=zh) | [引导页](privacy-qa/ios-zh-welcome.png) · [Safari 页面](privacy-qa/ios-zh-web.png) | [引导页](privacy-qa/android-zh-welcome.png) · [无浏览器提示](privacy-qa/android-zh-no-browser.png) |
| English | [Privacy policy](https://xdjfx1.com/privacy.html?lang=en) | [Introduction](privacy-qa/ios-en-welcome.png) · [Safari](privacy-qa/ios-en-web.png) | [Introduction](privacy-qa/android-en-welcome.png) · [No browser](privacy-qa/android-en-no-browser.png) |

应用在引导页、「设置 → 关于 XJDFX」和「免费与隐私说明」中提供入口。点按时使用当前应用语言，未支持的系统语言沿用英文。两端仅允许打开表内两个地址。无法启动浏览器时可复制网址。原有说明仍可离线阅读。

- Flutter 静态分析通过，44 项测试通过。新增测试核对三个入口、切换语言后的完整网址和浏览器不可用时的提示。查看政策不会完成引导。
- iPhone 16 Pro 模拟器分别从中英文引导页进入 Safari，实际显示对应语言的标题、正文和生效日期。
- Android 15 模拟器两次点击均触发系统 ACTION_VIEW，Chrome 启动成功。系统日志隐藏了查询参数，Chrome 停在首次使用条款页，未验证其网页渲染。禁用该临时模拟器的浏览器后，两次弹窗均显示正确完整网址。Android Release 合并清单未新增联网权限。
- 两个 HTTPS 链接分别两轮返回 HTTP 200，HTML、脚本及样式与本地网站相同。[本地 Chrome 检查](WEB_QA.txt)通过。桌面无头 Chrome 访问公网时出现 ERR_HTTP2_PROTOCOL_ERROR，仍需复核该环境的连通性。
- 上架配置、Flutter、Swift 和 Kotlin 的地址一致。截图仅用于验证。未在真机上测试，未部署网站或上传商店。
