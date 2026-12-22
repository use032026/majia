# CoCFX

餐饮小店的离线温度巡检簿。适配 iPhone 和 iPad，最低 iOS 16。支持简体中文、英文、系统深浅色和本地备份。不需要账号、联网或专用温度计。

[使用帮助与隐私说明](docs/support/index.html)

## 运行应用

版本为 1.0.0（1），开发标识为 `local.rounds.cocfx`，未配置发行团队。工程支持 iOS 模拟器，真机运行前需在 Xcode 中配置签名。

使用 Flutter 3.47.7、Dart 3.13.5、Xcode 27.2、CocoaPods 1.17.0。在 `apps/cocfx/` 中执行以下命令，将 `SIMULATOR_UDID` 替换为目标模拟器的标识。iOS 原生工程入口为 `ios/Runner.xcworkspace`。

```sh
fvm flutter pub get
fvm flutter devices
fvm flutter run -d SIMULATOR_UDID
```

## 完成一次巡检

1. 建立第一个检查点，填写门店和点位名称，按门店规定选择单位和上下限。默认全天巡检，可编辑、添加或跳过计划。提醒默认未开启。
2. 点击今日任务，输入实测值并保存。底部加号用于临时记录，临时读数不会代替计划任务。未设限时只标记已记录。漏检可补录真实时间或说明无法检查的原因。
3. 超出自定范围时核对读数。可先保存，稍后从今日页继续处理。填写措施或原因后确认关闭。复测单独保留。
4. 历史页支持筛选、趋势和带原因的修正。删除的记录默认保留 30 天。报告页可按计划起始日汇总，临时记录按实测日汇总。导出页中的文件为临时副本，离开前请通过系统存储或分享。
5. 在设置中定期创建 ZIP 备份。备份含照片、人员、已删除记录、草稿和设置，未加密，请妥善保管。恢复会覆盖当前数据，先备份现有记录。导出的文件由使用人管理。

范围与处理办法由门店自行决定。CoCFX 只记录与比较数值，不评估食品能否使用，不提供认证或合规证明。

## 测试和复现

```sh
fvm dart format --output=none --set-exit-if-changed lib test integration_test
fvm flutter analyze
fvm flutter test
fvm flutter test integration_test/rounds_test.dart -d TEST_SIMULATOR_UDID
fvm flutter test integration_test/volume_test.dart -d TEST_SIMULATOR_UDID
```

将 `TEST_SIMULATOR_UDID` 替换为独立测试模拟器的标识。请使用无个人数据的模拟器，Flutter 测试运行器可能卸载同标识应用。测试入口使用隔离数据，不向正式入口注入样本。tool/check_simulator.sh 可在运行时保存画面和示例文件，需确保 PATH 中的 Flutter 版本正确。tool/brand.swift 可从源码生成原始图标。tool/launch 下的原生测试使用已安装的应用及本地 Xcode 测试目标，只适用于空白测试环境。

## 结构

- lib/store.dart 管理摄氏度换算、规则、时间窗口、SQLite 事务、快照、草稿和最近删除。
- lib/main.dart、ui.dart、today.dart 和 entry.dart 实现启动、导航、巡检、拍照、异常和复测。
- lib/points.dart 与 settings.dart 管理场所、人员、计划、系统偏好和隐私。
- lib/history.dart、record_page.dart、report_data.dart 和 reports.dart 负责趋势、修正与导出。
- lib/services.dart、backup.dart 与 reminders.dart 实现本地服务、备份校验和提醒调度。iOS 文件选择、PDF、预览、打印、认证和后台遮罩位于 ios/Runner。
