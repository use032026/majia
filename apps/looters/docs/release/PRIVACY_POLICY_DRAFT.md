# PJRFX 隐私政策草案

生效日期为 2026-12-04。内容须结合最终签名构建、SDK 清单和首发地区复核。 [正式中文地址](https://pgrfx1.com/privacy.html?lang=zh)

## 我们处理什么

PJRFX 不要求账号。你输入的目标名称、币种符号、目标金额、已存金额、日期、储蓄或取出事件、跳过记录、计划版本和备注会保存在设备上的应用沙盒中。金额与备注可能反映个人财务情况，但应用不要求银行账号、支付卡、身份证明、精确位置、通讯录、健康或生物识别数据。

## 数据如何使用与传输

这些本地数据只用于计算和展示计划进度、恢复方案、时间线与复盘摘要。当前版本没有应用自有服务器，不连接银行，不创建账号，不集成广告或分析 SDK，也不把这些数据发送给开发者或第三方。

在设置中主动打开隐私政策时，应用会按当前语言请求外部浏览器打开官方网页。无法启动浏览器时，应用显示同语言的内置政策。打开政策时，应用不会附带本地储蓄记录。

当你主动点击“复制摘要”时，应用会把可见的纯文本摘要写入系统剪贴板。之后的粘贴、同步或共享由操作系统及你选择的其他应用处理；请不要把剪贴板当作加密备份。操作系统级设备备份或迁移也受你的设备和云服务设置控制，不由 PJRFX 管理。

## 权限、跟踪与第三方组件

当前版本不请求相机、照片、麦克风、位置、通讯录、蓝牙或通知等敏感系统权限，不包含跨 App/网站跟踪，也不出售或分享个人数据。归档中嵌入 Flutter 与 `shared_preferences_foundation`；它们用于界面运行和本地偏好存储，不改变上述数据流。最终发布前仍须用 Xcode Privacy Report 和 App Store Connect 隐私问卷复核这一描述。

## 保留、删除与导出

储蓄记录会保留在应用沙盒中，直到你在设置中选择“删除全部数据”、卸载应用，或由操作系统清除。该设置项会清除当前目标、已完成目标、事件和计划版本，保留语言和外观偏好。应用自身无法恢复删除的记录。你可以在删除前复制复盘摘要，自行保管纯文本记录。

## 儿童、金融服务与安全边界

PJRFX 是手动计划工具，不转移、托管、存入或提取真实资金，也不提供投资、信贷、收益承诺或个性化财务建议。产品并非专门面向儿童。请勿在自由文本中录入银行凭证、支付卡号、身份证号或其他不必要的敏感信息。

## 变更与联系

如数据处理发生实质变化，应先更新本政策和 App Store 隐私回答，再发布相应版本。PJRFX 由独立开发者运营。如有隐私问题或需要支持，请联系 [juhuhu07@icloud.com](mailto:juhuhu07@icloud.com)。

---

# PJRFX Privacy Policy Draft

This policy is effective December 4, 2026. Review this text against the final signed build, SDK inventory, and launch regions. [Official English address](https://pgrfx1.com/privacy.html?lang=en)

PJRFX requires no account. Goal names, currency symbols, target and saved amounts, dates, deposit or withdrawal events, skipped periods, plan versions, and notes are stored in the app sandbox on your device. The app uses this information only to calculate and display pace, recovery choices, the timeline, and a recap.

The current version has no PJRFX backend, does not connect to a bank, and includes no advertising or analytics SDK. It does not transmit this local content to the developer or third parties. If you tap Copy recap, the visible plain-text recap is written to the system clipboard; later pasting, syncing, or sharing is controlled by your operating system and the apps you choose. Device backup and migration likewise depend on your platform settings.

When you tap Privacy policy in Settings, the app asks the external browser to open the official page in your selected language. If the browser cannot be launched, the app displays the built-in policy in the same language. The app opens the policy without sending your local savings records.

The current version requests no sensitive system permissions and performs no cross-app or cross-website tracking. Savings records stay in the app sandbox until you use Delete all data, uninstall the app, or the operating system removes them. Delete all data removes current and completed goals, events, and plan versions. The app keeps your language and appearance preferences. You can copy a plain-text recap before deletion.

PJRFX is a manual planning tool. It does not move, hold, deposit, or withdraw real money and does not provide investment, credit, return guarantees, or personalized financial advice. Do not enter bank credentials, card numbers, government identifiers, or other unnecessary sensitive information in free-text fields.

PJRFX is operated by an independent developer. For questions about privacy or for support, email [juhuhu07@icloud.com](mailto:juhuhu07@icloud.com).
