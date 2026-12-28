# CoCFX 隐私说明依据

核对范围为 `apps/cocfx` 的 Flutter、iOS / iPadOS 和 Android 源码及配套静态网页。下列相对路径从应用根目录起算，Kotlin 文件名均相对于 `android/app/src/main/kotlin/com/cocfx/lite/`。本文供开发者复核隐私政策，未作法律审查，也未代填商店的隐私问卷。

## 已核对的产品行为

| 核对项 | 依据 | 对公开说明的影响 |
| --- | --- | --- |
| 应用范围 | `pubspec.yaml:1-21`、`ios/Runner/Info.plist:9-28,58-79`、`ios/Runner.xcodeproj/project.pbxproj:496-514,626,680-720`、`android/app/build.gradle.kts:7-18,31-34` | Flutter 声明 1.0.0+1。iPhone、iPad 的 Runner 与 Android 主应用标识均为 `com.cocfx.lite`。Android 最低 API 30。需与实际发行包另行核对。 |
| 无需账号与本机存储 | `lib/main.dart:20-39,318-319`、`lib/store.dart:81-119,141-154,188-203`、`lib/settings.dart:520-566` | 应用支持目录下的 `CoCFX/current/ledger.db` 保存数据，图片在独立子目录。可离线录入。应用锁与 SQLite 的删除设置都不足以证明本机数据库已加密。 |
| 数据内容与用途 | `lib/settings.dart:680-684,716-731,755-775`、`lib/points.dart:234-249`、`lib/entry.dart:62-92,103-147,306-376`、`lib/store.dart:305-317` | 场所、可选地址与备注、人员姓名与可选岗位、检查点位置文本、上下限、规则、读数、时间、操作人员、措施、复测、照片和偏好用于巡检、跟进和报告。填写地址和点位位置采用手工输入。未提交内容可写入本地草稿，提交后移除对应草稿，也可自行放弃。 |
| 修正与停用 | `lib/record_page.dart:321-362`、`lib/report_data.dart:339-387`、`lib/settings.dart:780-799` | 修正记录会保留旧值、新值、原因和时间，可能包含姓名与备注。停用人员或场所仍保留历史。 |
| 相机与相册 | `ios/Runner/Info.plist:74-79`、`lib/entry.dart:233-265,294-300,880-913`、`lib/store.dart:361-380`、`pubspec.lock:234-265`、`android/app/src/main/AndroidManifest.xml:1-12` | 用户选择拍摄或选取图片，由 `image_picker` 分平台处理。iOS 声明相机和相册用途，Android 主清单未直接声明相机或广泛读取照片的权限。应用在本机保存 JPEG 和缩略图，照片要求可按检查点调整。处理完成后尝试移除选择器返回的应用临时目录副本，Android 使用 cacheDir。进程意外结束或清理失败可能留下缓存。传入 `requestFullMetadata: false` 不足以证明所有图片元数据均已清除。第三方相机、云相册可能有自己的副本或下载行为。 |
| 巡检和复测提醒 | `lib/reminders.dart:6-34,59-79`、`lib/services.dart:44-63`、`lib/settings.dart:313-321`、`ios/Runner/AppDelegate.swift:129-165` | 用户可关闭本地提醒。应用优先安排最近的 64 项。iOS 的通知标题和正文含检查点名称及时间，应用锁没有改写通知内容。锁屏是否可见取决于系统预览设置。 |
| Android 提醒 | `android/app/src/main/AndroidManifest.xml:2-4,29-34`、`Reminders.kt:44-84,95-106,114-150,167-200,219-293` | Android 13 起按需申请通知权限。非精确闹钟可能延迟。设备重启或覆盖安装后仅恢复未来的提醒。应用在 `noBackupFilesDir/round-reminders.json` 中缓存提醒时间、类型、语言及锁定状态。未开启应用锁时还会保存名称和消息正文。开启应用锁后会移除提醒队列里的名称和正文、尝试清除已显示的提醒，后续通知使用通用提示。 |
| 身份验证 | `ios/Runner/AppDelegate.swift:37-55`、`ios/Runner/SceneDelegate.swift:50-78`、`MainActivity.kt:69-100`、`lib/main.dart:129-149`、`lib/settings.dart:357-393`、`lib/services.dart:231-247` | iOS 用设备所有者验证，Android 使用强生物识别或设备凭据。应用只获取验证结果。当前应用或备份有一方启用应用锁，恢复就需要验证。 |
| 后台预览 | `lib/settings.dart:394-413`、`ios/Runner/SceneDelegate.swift:15-63`、`MainActivity.kt:36-43,59-67,115-117`、`Reports.kt:114-118`、`ReportPreview.kt:82-86` | 开启应用锁会强制启用隐藏预览。Android 13 起可单独关闭最近任务快照。开启应用锁或在更早系统上启用遮罩时，主窗口使用 `FLAG_SECURE`。报告预览窗口也设置该标志。系统打印界面和外部接收方独立处理其内容。 |
| 报告内容 | `lib/report_data.dart:177-258,275-324`、`lib/reports.dart:314-332,395-419`、`ios/Runner/ReportRenderer.swift:148-170`、`Reports.kt:41-79`、`ReportPdf.kt:43-79,126-149` | 文件名可包括场所名与日期。记录可含操作人员、备注、异常处理、复测及可选修正历史。两端均在本机生成报告。启用照片后，PDF 可嵌图，CSV 仅列图片文件名。 |
| 分享及临时副本 | `lib/reports.dart:432-475,544-565,675-692`、`ios/Runner/AppDelegate.swift:77-119`、`ios/Runner/ReportRenderer.swift:73-99`、`ReportPreview.kt:127-195`、`ReportPrint.kt:35-42,78-115`、`lib/main.dart:35-38` | Android 在应用内预览 PDF 与 CSV，调用系统服务打印 PDF。用户选择保存、分享或打印时，文件服务、应用或打印机可能另存或传输副本。导出页销毁时尝试清理临时目录，启动时再次清理。分享组件另存的临时文件未必同期清除。 |
| 系统备份 | `lib/main.dart:29-34`、`lib/services.dart:15-23,38`、`ios/Runner/AppDelegate.swift:56-66`、`MainActivity.kt:50-53`、`android/app/src/main/AndroidManifest.xml:6-12`、`android/app/src/main/res/xml/data_extraction_rules.xml:2-17` | iOS 请求设置 `isExcludedFromBackup`，写入可能失败。Android 声明 `allowBackup=false`、`fullBackupContent=false`，另配置云备份与设备迁移排除规则。未保证设备或厂商服务一定执行。 |
| 手动备份与恢复 | `lib/backup.dart:82-102,229-235,327-378,473-504`、`lib/services.dart:66-90,118-121,153-253`、`lib/store.dart:383-412`、`ios/Runner/AppDelegate.swift:77-119`、`DocumentTransfer.kt:18-46,53-86` | ZIP 包含数据库快照、被引用的照片及已有缩略图，覆盖草稿、最近删除和偏好。文件未加密。哈希用于完整性校验。用户通过文件选择器指定保存位置或导入 ZIP，校验确认后覆盖原数据。Android 的文件选择器仅向应用提供选定的文档，云盘可通过网络收发副本。 |
| 删除和保留 | `lib/store.dart:118-119,152-171,289-303,320-380,406-420`、`lib/main.dart:117-138`、`lib/settings.dart:460-469,815-899`、`lib/services.dart:255-295`、`Reminders.kt:101-105,145-165` | 删除后不再纳入新报告，可在最近删除中恢复或提前永久删除。满 30 天后的下次维护会清理记录及不再引用的附件。清除全部数据会重置应用内资料，并尝试清理临时文件和通知。用户另存的副本、相册原图、外部接收方的文件需另行处理。 |
| 隐私政策链接 | `lib/privacy_policy.dart`、`lib/main.dart`、`lib/settings.dart`、`pubspec.yaml`、`ios/Podfile.lock` | 引导页、设置、关于页均由用户点击后调用 url_launcher，在外部浏览器中打开 HTTPS 页面。仅附加 zh 或 en 语言参数，未拼入记录、照片或设备标识。浏览器和托管方会处理网页请求。应用无法启动浏览器时才显示复制选项，用户点击复制后才写入剪贴板。 |
| 联网、追踪与第三方 | `docs/support/index.html:5-11`、`lib/settings.dart:520-566`、`pubspec.yaml:7-24`、`ios/Podfile.lock:1-25`、`android/app/src/debug/AndroidManifest.xml:1-7`、`android/app/src/profile/AndroidManifest.xml:1-7` | 已有帮助说明无业务接收服务器、广告、追踪、远程配置及行为分析，项目说明无订阅或内购。核对应用源码未见向 AI 服务传输巡检资料的调用。Android Debug 与 Profile 清单为 Flutter 工具请求网络权限。正式发行权限需核对合并后的清单，系统服务、文件提供商、邮件、商店与系统诊断需分别评估。 |

## 外部事实与发布前复核

- 用户提供运营主体「独立开发者」、支持及联系邮箱 `giangmisinh9022@icloud.com`、隐私政策生效日期 2026-12-28，正式域名为 `cocfx.com`。政策链接为 [简体中文](https://cocfx.com/privacy.html?lang=zh) · [English](https://cocfx.com/privacy.html?lang=en)。原有 `docs/support/index.html:2` 记录的是早先帮助页日期，本次网站使用用户指定日期。
- `website/site.js:1-11,30-39` 在浏览器本地存储中仅以 `cocfx-language` 记忆所选语言，清除站点数据可移除偏好。仍需与托管商核实访问日志、第三方资源、保留期与删除渠道，必要时更新网站说明。
- 邮件由用户主动发出。需由开发者核实收件能力、邮箱访问范围与保留和删除安排。正文未虚构处理时限、儿童年龄门槛或监护人同意机制。餐饮从业者这一使用场景来自 `pubspec.yaml:2` 和 `README.md:1-5`，仍应由运营者确认目标年龄与上架地区要求。
- 核对期间的 Android Debug 合并清单显示图片选取与系统分享的文件提供程序均未导出，允许授予 URI 访问权限，未见相机或广泛读取照片权限。该清单属于临时构建输出，仅作开发阶段佐证。iOS 应用源码中未见独立的 `PrivacyInfo.xcprivacy`。需基于实际发行包复查原生权限、依赖及隐私清单、系统诊断与网络行为，再分别核实 App Store 隐私披露和 Google Play 数据安全。
- 以上核对未使用用户真实数据，也未验证真机权限、系统备份、第三方分享目的地或其他地区的可用性。隐私政策仍需运营者结合实际运维和发布地区复核。
