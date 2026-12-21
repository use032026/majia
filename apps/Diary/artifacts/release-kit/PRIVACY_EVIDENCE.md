# DIAFX 隐私说明核对记录

核对日期为 2026 年 12 月 19 日。范围为 `apps/Diary` 中版本 1.0.0（1）的业务代码和平台配置，iOS 与 Android 的应用标识均为 `com.diafx.lite`。运营主体为独立开发者，支持及隐私联系邮箱为 `tranthidong9905@icloud.com`，隐私政策生效日为 2026 年 12 月 19 日。以上运营信息由开发者提供，正式域名为 `www.diafx1.com`。

以下路径相对于应用目录。自动扫描结果见 [app-facts.json](app-facts.json)。本记录说明源码支持的表述及待核验事项，不能替代正式发行包核验、商店隐私表单或法律审阅。

## 一篇日记的保存与删除

| 用户操作 | 已核实的行为 | 主要证据 |
| --- | --- | --- |
| 写下此刻、补写回声 | 保存标题、正文、色调、可选问题、回看时间、回声及变化标记。还保存本地生成的记录 ID、时间戳、关闭和删除状态，以及语言、主题和首次引导状态。 | `lib/domain/diary_entry.dart` 的 `DiaryEcho`、`DiaryEntry` 和 `DiarySnapshot`，`lib/state/diary_controller.dart` 第 96–181 行 |
| 保存或再次打开 | 通过 `path_provider` 取得应用文档目录。程序把数据编码为 JSON，先写入待保存文件，正常情况下保留一份可读旧版，再替换当前文件。从备份恢复后的第一次保存会保护已有备份。主文件读失败时尝试备份，两者均不可读时锁定编辑，允许重试。不能保证恢复最后一次输入，代码中未见应用层文件加密。 | `lib/main.dart`，`lib/data/diary_repository.dart` 第 35–120 行，`lib/state/diary_controller.dart` 第 68–84、238–257 行，`lib/app.dart` |
| 搜索和回看 | 搜索在本地匹配标题、正文、问题和回声，未见将搜索词写入日记快照。程序按本地时间和回看时间区分到期与待回看条目，通过页面和角标展示，未见系统通知调度。 | `lib/domain/diary_entry.dart` 第 66–85 行，`lib/state/diary_controller.dart` 第 43–59 行，`lib/ui/home_shell.dart` 的 `_RevisitScreen` 和 `_ArchiveScreenState` |
| 移到最近删除 | 记录仍在快照中，增加删除时间并从正常列表隐藏。用户可以恢复。当前代码未设置按天自动清空期限。 | `lib/state/diary_controller.dart` 第 29–40、184–196 行，`lib/ui/trash_page.dart` |
| 永久删除、清空最近删除或清空全部本地数据 | 操作经确认且保存成功后，主文件和应用内备份都改写为不含相应日记的快照，应用内无法撤销。清空全部日记会保留语言、外观及引导状态。该操作无法撤回剪贴板或其他应用中的副本，也不能清理过去的系统备份。 | `lib/state/diary_controller.dart` 第 198–217 行，`lib/data/diary_repository.dart` 第 122–146 行，`lib/ui/settings_page.dart`，`lib/ui/trash_page.dart` |

## 哪些内容可能离开应用

- **复制。** 详情菜单中的“复制前后记录”将应用名、标题、日期、色调、正文、可选问题、回声日期、变化标记和回声正文写入系统剪贴板。原文和回声也支持选中文字，用户可通过系统提供的文本操作处理选区。未见自动发送整条记录、后台读取剪贴板或应用内上传文件的业务逻辑。系统及接收应用对复制内容的后续处理受其设置和规则影响。见 `lib/ui/entry_detail_page.dart` 第 48–84、140–162、210、361 行。
- **设备备份与迁移。** 当前数据文件位于应用文档目录，未见主动实现开发者云同步或排除所有系统备份的逻辑。操作系统可能根据平台和用户设置在备份、还原、迁移时处理副本。此处未验证具体设备是否产生或保留副本。见 `lib/data/diary_repository.dart` 第 39–58 行和 `android/app/src/main/AndroidManifest.xml`。
- **账户和联网。** 核心流程从本地仓库启动。检查 `lib/`、`ios/Runner/AppDelegate.swift`、`android/app/src/main/kotlin/com/diafx/lite/MainActivity.kt`、`pubspec.yaml` 和 `pubspec.lock`，未发现登录服务、开发者日记后台、广告、行为分析、归因、远程配置、AI 服务或内购接入。未发现业务代码主动将日记发送给开发者的路径。以上为源码观察，未据此推断所有系统组件或未来发行包均无网络流量。
- **支持与官网。** 用户主动发邮件时，收件方将收到寄件地址和用户选择提供的内容。无需向支持邮箱发送私人日记。网页的语言选择、可能的托管访问日志和往来邮件需要分别核对，不能从移动端的本地存储方式推断网站及邮箱的处理细节。

## 平台权限与发布前复核

1. **iOS。** `ios/Runner/Info.plist` 未见敏感权限用途说明。`ios/Runner/PrivacyInfo.xcprivacy` 声明不跟踪，跟踪域名、收集类型和需说明理由的 API 列表为空，资源已加入 `ios/Runner.xcodeproj/project.pbxproj`。提交前结合实际归档核对嵌入框架、第三方清单、权限用途和隐私报告。
2. **Android。** `android/app/src/main/AndroidManifest.xml` 未显式申请权限，`PROCESS_TEXT` 是文本处理应用查询。`debug` 和 `profile` 的清单另有开发工具使用的 `INTERNET` 权限。提交前检查最终发行包合并后的权限、依赖和备份规则，按实际行为核对数据安全表。
3. **隐私政策。** 首次引导和「设置 → 数据与隐私」均提供入口，设置页保留离线摘要。`lib/ui/privacy_policy.dart` 仅在点击时通过 `url_launcher` 请求外部浏览器打开政策，链接只带 `lang=zh` 或 `lang=en`，不含日记或设备标识。浏览器无法启动时显示可选取的链接。已核对两条公开链接的网页语言，平台调用由 `test/privacy_policy_test.dart` 模拟验证。提交前仍需在最终发行包验证跳转，核实托管、邮件处理和商店披露。
