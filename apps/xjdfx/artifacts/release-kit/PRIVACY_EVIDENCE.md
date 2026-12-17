# XJDFX 隐私政策证据

对应 XJDFX 1.0.0（1）的源码和配置，路径均相对 `apps/xjdfx/`。本说明用于核对双语草案。`app-facts.json` 是静态线索，以下结论以实际调用、配置及应用内说明为依据。未据此填写两家商店的数据披露表。

## 信息与用途

| 草案内容 | 代码依据 | 核对结果 |
| --- | --- | --- |
| 使用人群和账号 | `README.md:1-5`、`pubspec.yaml:1-4`、`lib/settings.dart:210-230` | 面向个人维修师，无需注册。应用内列明无广告、购买和订阅。 |
| 客户与设备资料 | `lib/editor.dart:475-558,632-645`、`lib/directory.dart:164-181`、`lib/store.dart:298-314,497-515,545-605` | 称呼、电话、型号、编号、IMEI、故障和备注用于建单、档案关联和本地回查。编号由用户填写或扫码录入，指送修设备。应用会尝试按电话或设备编号关联档案。 |
| 金额、进度与保修 | `lib/detail/edit.dart:240-325`、`lib/detail/ledger.dart:129-145`、`lib/media/slip.dart:121-172` | 将报价、成本、订金、收款方式、付款时间和保修说明作为记录保存。应用不代收款。表单提示勿记录密码、银行卡号或支付凭证。 |
| 数据库与文件 | `lib/main.dart:14-30`、`lib/store.dart:25-39,128-154,175-238`、`lib/editor.dart:672-676`、`lib/settings.dart:60-123` | 在应用支持目录的 XJDFX 子目录中保存 SQLite 数据库和媒体文件，含设置、模板、草稿、工单编号及时间线。应用锁不代表数据库或导出文件已加密。 |
| 本机查询 | `lib/home.dart:565-595`、`lib/store.dart:298-314,347-404,445-488` | 工单搜索、筛选、归档和客户、设备查询使用本地资料。 |
| 相机与相册 | `ios/Runner/Info.plist:36-41`、`android/app/src/main/AndroidManifest.xml:2-8,42-51`、`lib/editor.dart:485-495,713-737`、`lib/media.dart:92-176,226-249` | 拍照、选图、扫码填入序列号或 IMEI，也可手动填入。保存所选文件副本、缩略图、标注及附件文件名。未要求完整照片元数据，不据此断言所有元数据均被剥离。 |
| 中断恢复与临时文件 | `lib/media/recovered_photo.dart:9-47,51-99`、`lib/media/files.dart:35-121,138-198,201-220`、`lib/main.dart:25-29` | Android 可让用户核对中断的图片选择结果。应用会尝试清理已识别的临时副本。Android 常规启动清理会保留近一天的部分文件供分享读取。清理依赖后续启动及文件状态，不承诺固定清除时刻。 |
| 应用锁与遮挡 | `lib/storage.dart:17-49`、`lib/main.dart:160-196`、`ios/Runner/AppDelegate.swift:29-36`、`ios/Runner/SceneDelegate.swift:7-22`、`android/app/src/main/kotlin/com/xdjfx/lite/MainActivity.kt:48-67,137-201,209-224` | 设备负责验证，Flutter 收到成功或失败结果。应用切换到后台时设置遮挡。未承诺防止所有截屏或访问。 |
| 本地通知 | `lib/ui.dart:287-307`、`lib/storage.dart:51-97`、`ios/Runner/AppDelegate.swift:37-63`、`android/app/src/main/AndroidManifest.xml:33-39`、`android/app/src/main/kotlin/com/xdjfx/lite/ReminderReceiver.kt:25-66,107-124,138-170` | 通知使用工单标识、时间和通用文案。Android 队列存储标识、时间和语言标记，可在重启后重新调度。未承诺准时送达。 |

## 数据流向与保留

| 草案内容 | 代码依据 | 核对结果 |
| --- | --- | --- |
| 网络与第三方 | `lib/settings.dart:210-230`、`pubspec.yaml:7-25`、`ios/Podfile.lock:1-60`、`android/app/src/release/AndroidManifest.xml:1-6`、`README.md:25` | 工单业务无自动跨端同步，应用内明确提示不主动上传客户资料。未见将维修记录送往统计、广告、云端 AI 服务的业务流程。Android release 对 INTERNET、ACCESS_NETWORK_STATE 和 AD_ID 使用移除指令。采集器只列出权限名，调试和性能配置另有联网权限。系统诊断、外部文件服务等按实际选择和配置另行处理。 |
| 隐私政策链接 | `lib/privacy_policy.dart`、`lib/welcome.dart:315`、`lib/settings.dart:231,239-243`、`ios/Runner/AppDelegate.swift:70-78`、`android/app/src/main/kotlin/com/xdjfx/lite/MainActivity.kt:80-83,102-114` | 只有用户点击才调用系统浏览器。两端仅接受指定的两个 HTTPS 地址，查询参数仅为语言，不包含工单、客户或设备信息。网站访问由浏览器和托管方处理。 |
| 系统备份 | `lib/main.dart:17-24`、`ios/Runner/AppDelegate.swift:64-69`、`android/app/src/main/AndroidManifest.xml:12-15`、`android/app/src/main/res/xml/data_extraction_rules.xml:1-24` | iOS 对应用维修资料目录设置排除备份标记。Android 配置关闭备份并声明云备份与设备迁移排除项。上述配置不控制另存文件或外部服务。 |
| 单据与分享 | `lib/settings.dart:269-289`、`lib/receipt.dart:29-36,49-111,356-367`、`lib/media/slip.dart:88-188`、`lib/media/files.dart:47-77,201-220`、`android/app/src/main/kotlin/com/xdjfx/lite/DocumentExporter.kt:82-108` | 店铺信息会随单据输出。默认选中客户称呼，初始不含客户电话、设备编号或照片，可由用户选择。支持保存或分享 PDF、长图及系统打印。成功导出后会尝试在工单中记录所用照片。 |
| CSV 和 ZIP | `lib/storage.dart:118-147,149-221`、`lib/store.dart:706-802,848-925`、`lib/data/backup.dart:16-48,63-136`、`lib/data/validation.dart:9-41` | CSV 导出未删除工单的完整电话、设备标识和金额等，含归档工单。未加密 ZIP 可含内部备注、草稿、原图、标注图、附件、偏好和最近删除资料。校验备份内容后可合并或覆盖，覆盖保留本机应用锁设置。 |
| 删除与保留 | `lib/settings.dart:142-187,217-223`、`lib/storage.dart:276-332`、`lib/store.dart:25-39,607-704,924-925` | 删除档案不会抹除已存工单快照。最近删除可恢复或永久删除，满 30 天后在下一次开库或导入时清理。删除全部数据需要两次确认。外部副本另行管理。 |

## 发布前复核

- 静态采集器识别出隐私政策主机 xdjfx1.com。本次 Android Release 合并清单未包含 INTERNET、ACCESS_NETWORK_STATE 或 AD_ID。未对正式分发包做网络流量检查。仍需复核最终 SDK 行为、iOS 归档的依赖隐私清单及诊断设置。
- 儿童部分依据维修师这一使用人群给出减少录入和联系资料保管人的建议。未推定年龄门槛、监护人验证或运营方可远程删除工单。儿童相关表述、政策变更方式与生效时间需运营方审定。
- 网站语言偏好、托管日志、支持邮箱来信处理方式、运营主体与联系资料须按实际站点和运营安排核对。应用源码无法证明这些外部服务的保存期限或公开可达性。
- 公开发布前应对照最终商店披露、支持流程与适用地区要求审核。本文不构成法律意见。
