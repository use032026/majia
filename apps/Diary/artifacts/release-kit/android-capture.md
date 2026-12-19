# DIAFX Android 运行截图记录

采集于 2026-12-19。代码版本为 `0b4a8daf64e19e147bd9d7084450bfb17acca8dd`，包名为 `com.diafx.lite`，版本为 1.0.0（1）。

## 运行环境

- 在独立副本中使用 Android 打包配置对应的 Flutter 3.35.7、Gradle 8.12、JDK 21，按该 SDK 离线解析测试副本的依赖。原工程的源代码与锁文件未改动。
- 通过 `flutter build apk --debug --target-platform android-arm64 --no-pub` 构建本地调试包，仅使用 Android 默认调试签名。APK 的 SHA-256 为 `931dd78551169fa20af511070525a9d257cea764eb9597b8adbc1fc848bb69ee`。
- 使用一次性 Pixel 7 模拟器，Android 15（API 35），arm64，1080 × 1920，显示密度 316 dpi，时区 Asia/Shanghai。系统演示模式固定状态栏时间为 09:41 并隐藏通知。
- 仅用模拟器运行，没有在实体设备验证，也未进行正式签名、发布或上传。

## 复现步骤

1. 在空白模拟器安装调试应用。使用 `adb shell run-as com.diafx.lite`，把 [英语](fixtures/en.json) 或 [简体中文](fixtures/zh.json) 示例保存到 `app_flutter/echo_page_data_v1.json`。每次更换语言前先停止应用。示例为虚构的日记，采集时一个回看日期已过，另一个尚未到期。
2. 打开 `com.diafx.lite/.MainActivity`，等到界面稳定。通过底部导航依次进入“此刻”“回看”“线索”。从列表进入“沿河走去上班”查看原文、未来问题及两条回声。
3. 使用 `adb exec-out screencap -p` 逐屏采集。原始截图保留在 [source](../google-play-listing/source/)，英文文件无语言前缀，中文文件以 `zh-` 开头。
4. 原图检查覆盖两种语言共八张。均为 1080 × 1920 不透明 RGBA PNG。没有调试横幅、软键盘或过渡动画。商店成品由独立渲染步骤输出。

| 序号 | 场景 | 内容 |
| --- | --- | --- |
| 01 | Now / 此刻 | 到期数、待回看的日记和最近记录 |
| 02 | Revisit / 回看 | 分组呈现已经到期与之后回看的日记 |
| 03 | The riverside walk / 沿河走去上班 | 已结束的线索和两条回声 |
| 04 | Threads / 线索 | 搜索框、筛选条件与日记列表 |
