# DDJFX iOS 隐私入口验证

2026-12-07 使用 Xcode 27.2、Flutter 3.35.7，在独立源码副本构建 arm64 iOS 模拟器 Debug 版本。构建退出码为 0，应用包含 `url_launcher_ios` 6.3.6 的 arm64 框架。验证使用任务专用 iPhone 17 Pro（iOS 26.5）。

| 应用语言 | 点击位置 | Safari 页面和证据 |
| --- | --- | --- |
| English | Settings → Privacy Policy | 英文 Privacy Policy [设置截图](en-settings.png)、[Safari 截图](en-safari.png) |
| 简体中文 | 设置 → 隐私政策 | 简体中文隐私政策 [设置截图](zh-settings.png)、[Safari 截图](zh-safari.png) |

两次验证都从应用内设置页点击入口。Safari 的顶部返回入口显示 DDJFX。Safari 历史的只读查询记录了两条实际 URL 和成功加载标记，见 [Safari 访问记录](safari-visits.tsv)。

首次英文点击已将 Safari 切到前台，并显示正在加载 `ddjfx1.com`。前两张浏览器截图采集时网页正文尚未显示。完成中文验证后，再次从英文设置入口点击，英文正文成功显示，作为上表的截图证据。实体设备及分发构建未验证。
