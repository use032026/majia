# DIAFX iOS 截图记录

2026-12-19，代码版本 `0b4a8daf64e19e147bd9d7084450bfb17acca8dd`，应用标识 `com.diafx.lite`，版本 1.0.0（1）。

| 设备 | 竖屏原图尺寸 | 英文 | 简体中文 |
| --- | --- | --- | --- |
| iPhone 16 Pro | 1206 × 2622 | 4 | 4 |
| iPhone 16 Pro Max | 1320 × 2868 | 4 | 4 |
| iPad Pro 13 英寸 M4 | 2064 × 2752 | 4 | 4 |

## 采集过程

1. 在独立工作副本中用 Flutter 3.47.7 按锁文件离线解析依赖。把[采集入口](capture/ios-entrypoint.dart.txt)放在该副本的 `lib/capture.dart`。它启动原应用，等渲染完成后调用实际底部导航或日记卡片的回调。应用界面、存储逻辑与项目入口均保留原样。
2. 以此入口生成 Flutter 模拟器配置。Xcode 以 Runner 的 Debug 配置、arm64、iphonesimulator SDK 和禁用代码签名的方式编译，安装到全新 iOS 18.6 模拟器。使用浅色外观及模拟器状态栏时间 9:41。
3. 在应用关闭时，将[英文](fixtures/en.json)或[简体中文](fixtures/zh.json)虚构日记写入测试容器的 `Documents/echo_page_data_v1.json`。示例回看日期为 2026-12-17 和 2026-12-26。若日后重拍，需按采集日调整示例日期以保留一条到期、一条待回看的状态。iPad 的系统语言与日期区域也需匹配，英文组已在更改系统语言后重拍。
4. 启动后默认显示「此刻」。按顺序把 `revisit`、`archive`、`thread` 写入文档目录下的 `scene.txt`。每次等到 `shown.txt` 返回本次场景并且画面稳定，使用 `xcrun simctl io <设备标识> screenshot --type=png <文件名>` 逐屏采集。详情为“沿河走去上班”及其两条回声。
5. [24 张原图](../app-store-previews/source/)中的序号 01 至 04 依次标记此刻、回看、详情、列表。英文无前缀，中文用 `zh-`。面向商店的[成品](../app-store-previews/final/)按照详情、此刻、回看、列表排列，使用[渲染配置](../app-store-previews/preview-spec.json)叠加本地化标题与背景。

仅在模拟器采集。未使用用户日记，未制作签名发行包或在实体设备上验证。
