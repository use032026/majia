import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

class AppText {
  AppText(this.languageCode);

  static const appName = 'PJRFX';

  final String languageCode;
  bool get isZh => languageCode == 'zh';

  static AppText of(BuildContext context) =>
      AppText(Localizations.localeOf(context).languageCode);

  String get(String key) =>
      (_values[languageCode] ?? _values['en']!)[key] ?? key;

  String date(DateTime value) => isZh
      ? '${value.year}年${value.month}月${value.day}日'
      : DateFormat('MMM d, yyyy', 'en').format(value);

  String eventCount(int value) =>
      isZh ? '$value 条事件' : '$value ${value == 1 ? 'event' : 'events'}';
  String planCount(int value) => isZh
      ? '$value 个计划版本'
      : '$value ${value == 1 ? 'plan version' : 'plan versions'}';
  String remainingWeeks(int value) =>
      isZh ? '约 $value 周' : 'About $value weeks';

  String eventAmounts(String current, String? next) {
    final recorded = isZh ? '当前已记录 $current' : 'Recorded now $current';
    if (next == null) return recorded;
    return isZh ? '$recorded · 保存后 $next' : '$recorded · After saving $next';
  }

  String depositLimit(String limit) =>
      isZh ? '本次最多可记录存入 $limit' : 'You can record up to $limit more';

  static const Map<String, Map<String, String>> _values = {
    'zh': {
      'appName': appName,
      'loading': '正在读取本地记录',
      'offlineBadge': '离线可用 · 不连接银行',
      'emptyTitle': '给波动留一点余地',
      'emptyBody': '只记录，不移动真实资金。把计划和实际分开，偏离后再选择怎样恢复。',
      'createGoal': '创建专注目标',
      'whyDifferent': '每次调整都会留下计划版本，不改写过去。',
      'pace': '节奏',
      'timeline': '时间线',
      'records': '记录',
      'currentGoal': '当前目标',
      'completedGoals': '已完成',
      'noCompletedGoals': '完成目标后，成果会保存在这里。',
      'settings': '设置',
      'recordWeek': '记录本周',
      'planTrack': '计划应达',
      'actualTrack': '实际记录',
      'difference': '当前差额',
      'weeklyPlan': '当前周额',
      'weeklyNeeded': '到期所需周额',
      'remaining': '距离目标',
      'remainingShort': '还差',
      'savedProgress': '已记录',
      'plannedWeekly': '计划每周存入',
      'paceDetails': '节奏详情',
      'firstRecordStatus': '等待首次记录',
      'firstRecordHelp': '添加第一笔记录后，$appName 才会开始比较计划与实际。',
      'recentEvents': '最近变化',
      'viewAll': '查看全部',
      'noEvents': '还没有金额变化。第一次记录后，计划与实际才会开始分开。',
      'statusAhead': '提前',
      'statusOnTrack': '按节奏进行',
      'statusRecovery': '需要恢复',
      'statusExpired': '目标日期已过',
      'statusCompleted': '目标已达成',
      'aheadHelp': '实际记录高于当前计划，不需要加速。',
      'onTrackHelp': '当前记录与计划一致，继续按可承受周额前进。',
      'recoveryHelp': '实际或当前周额低于计划。选择一种方式重算未来，不改写过去。',
      'expiredHelp': '日期已过但目标未完成。先记录真实变化，再选择新的节奏。',
      'completedHelp': '目标已达成。保存成果后即可创建新目标，记录仍可随时查看。',
      'completedOn': '完成日期',
      'viewRecovery': '查看恢复方案',
      'viewReview': '查看复盘',
      'startNew': '保存成果并创建新目标',
      'goalName': '目标名称',
      'goalNameHint': '例如：冬季旅行备用金',
      'currency': '货币符号',
      'targetAmount': '目标金额',
      'alreadySaved': '目前已存',
      'weeklyComfort': '当前可承受周额',
      'targetDate': '目标日期',
      'chooseDate': '选择日期',
      'create': '创建计划',
      'cancel': '取消',
      'required': '请填写此项',
      'invalidAmount': '请输入 0.01 至 9,999,999,999.99 的金额',
      'startingTooLarge': '目前已存必须小于目标金额',
      'dateInFuture': '目标日期必须在未来',
      'nameTooLong': '目标名称最多 40 个字符',
      'currencyInvalid': '货币符号需为 1–4 个字符',
      'planFeasible': '按这个周额，预计能在目标日前完成。',
      'planTight': '当前周额低于按期完成所需；创建后会提示恢复方案。',
      'manualOnly': '本 App 只保存手动记录，不代表银行余额，也不构成财务建议。',
      'eventTitle': '发生了什么？',
      'eventSubtitle': '选择最接近真实情况的一项。',
      'deposit': '已存',
      'depositHelp': '把真实放到目标里的金额记下来。',
      'withdrawal': '临时取出',
      'withdrawalHelp': '只减少本地记录，不会操作任何账户。',
      'skipped': '本周跳过',
      'skippedHelp': '保留一次真实偏离，方便之后选择恢复方式。',
      'amount': '金额',
      'reasonOptional': '原因（可选）',
      'reasonHint': '例如：这周收入较少',
      'noteTooLong': '原因最多 120 个字符',
      'withdrawalTooLarge': '取出金额不能超过当前记录',
      'saveEvent': '保存记录',
      'saved': '已保存',
      'saveFailed': '未能保存，本地旧数据没有改变。请重试或取消。',
      'loadFailed': '未能读取本地记录。请重启 App 后重试。',
      'loadFailedTitle': '本地记录暂时无法打开',
      'loadFailedSafety': '为避免覆盖旧记录，问题解决前不会开放新建或删除操作。',
      'invalidInput': '输入内容无效，请检查后重试。',
      'copyFailed': '未能写入剪贴板，本地记录没有改变。',
      'retry': '重试',
      'recoveryTitle': '选择未来怎样恢复',
      'recoveryIntro': '可用方案只改变未来计划；过去的金额和承诺会保留在时间线。',
      'keepDate': '保持目标日期',
      'keepDateHelp': '提高每周金额，日期不变。',
      'keepDateExpired': '原日期已过，请保持周额顺延，或自定新周额。',
      'keepWeekly': '保持当前周额',
      'keepWeeklyHelp': '周额不变，把目标日期顺延。',
      'customWeekly': '自定可承受周额',
      'customWeeklyHelp': '输入新的周额，自动计算目标日期。',
      'newWeekly': '新周额',
      'newDate': '新目标日期',
      'applyPlan': '保存新计划版本',
      'planSaved': '新的计划版本已保存',
      'timelineEmpty': '记录金额或调整计划后，变化会出现在这里。',
      'progressHistory': '进度与计划',
      'all': '全部',
      'deposits': '存入',
      'withdrawals': '取出',
      'skips': '跳过',
      'plans': '计划',
      'progressAfterEvent': '记录后进度',
      'planChanged': '计划已调整',
      'initialPlan': '初始计划',
      'copySummary': '复制复盘摘要',
      'copied': '复盘摘要已复制',
      'appearance': '外观',
      'preferences': '偏好设置',
      'darkMode': '深色模式',
      'darkModeOn': '已开启，减少夜间屏幕亮度',
      'darkModeOff': '已关闭，使用浅色外观',
      'language': '语言',
      'languageHelp': '选择应用界面的显示语言',
      'privacyTitle': '隐私与数据',
      'privacyPolicy': '隐私政策',
      'privacyPolicyHelp': '在浏览器中查看官方隐私政策',
      'policyOverview': '隐私概览',
      'policyOverviewBody': 'PJRFX 是离线储蓄计划工具。储蓄记录留在你的设备上，使用应用无需账号。',
      'policyEffectiveDate': '2026 年 12 月 4 日生效',
      'policyRecords': '记录和偏好设置',
      'policyRecordsBody':
          '应用保存你输入的目标名称、币种、金额、日期、存入和取出记录、跳过的周次、计划版本及备注，也会保存语言和外观偏好。这些信息用于展示进度、计算调整方案和生成复盘摘要。',
      'policyNetwork': '权限与网络访问',
      'policyNetworkBody':
          '应用不请求相机、相册、麦克风、位置、通讯录、蓝牙或通知权限，未集成广告、分析或跨应用跟踪。应用可离线使用，无账号服务器，也不向开发者或第三方发送储蓄记录。打开官网隐私政策时，系统浏览器会联网访问对应语言的页面，地址不包含你的储蓄记录。网站可在浏览器中保存语言偏好。',
      'policyStorage': '存储与删除',
      'policyStorageBody':
          '记录和偏好保存在设备的应用专用存储中。在设置中选择「删除全部本地数据」会移除当前目标、已完成目标和全部记录，保留语言和外观偏好。应用不提供云同步或文件备份，也无法恢复已删除的记录。卸载应用可能移除本地数据。系统备份和迁移取决于你的设备设置。',
      'policyClipboard': '剪贴板与共享',
      'policyClipboardBody':
          '主动复制复盘摘要时，应用把可见的摘要以纯文本写入系统剪贴板。之后的共享或剪贴板同步由操作系统及你粘贴到的应用处理。',
      'policyChildren': '儿童隐私',
      'policyChildrenBody': 'PJRFX 是通用的储蓄计划工具，并非专门面向儿童。',
      'policyContact': '政策更新与联系方式',
      'policyContactBody':
          'PJRFX 由独立开发者运营。若数据处理方式有变化，更新会在官网隐私政策公布。如有隐私相关问题，请联系 juhuhu07@icloud.com。',
      'localData': '本地数据',
      'privacyBody': '目标、金额和备注只保存在这台设备。无账号、无广告、无分析、无银行连接。卸载可能导致数据丢失。',
      'dataManagement': '数据管理',
      'deleteAll': '删除全部本地数据',
      'deleteAllHelp': '移除当前目标、已完成成果和全部记录，此操作不可撤销',
      'deleteTitle': '永久删除全部本地数据？',
      'deleteBody': '当前目标、已完成成果、金额事件和全部计划版本都会从本机删除，App 无法恢复。',
      'delete': '永久删除',
      'deleteCompleted': '删除这条记录',
      'deleteCompletedTitle': '永久删除这条历史目标？',
      'deleteCompletedBody': '该目标的金额记录和计划版本都会从本机删除，且无法恢复。',
      'deleteFailed': '删除失败，本地记录没有改变。请重试。',
      'archiveTitle': '保存成果并开始新目标？',
      'archiveBody': '本次目标会移入“已完成”，金额记录和计划版本都会保留。',
      'archiveAndStart': '保存并继续',
      'corruptTitle': '本地记录无法读取',
      'corruptBody': '$appName 没有自动覆盖损坏内容。要继续使用，请确认清除后重新开始。',
      'clearCorrupt': '清除损坏记录',
      'appBoundary': '$appName 不存钱，只帮你记录与调整计划。',
    },
    'en': {
      'appName': appName,
      'loading': 'Reading your local record',
      'offlineBadge': 'Works offline · No bank connection',
      'emptyTitle': 'Leave room for uneven weeks',
      'emptyBody':
          'Track only—no money moves. Keep plan and reality separate, then choose how to recover.',
      'createGoal': 'Create a focus goal',
      'whyDifferent':
          'Every adjustment becomes a plan version. The past is never rewritten.',
      'pace': 'Pace',
      'timeline': 'Timeline',
      'records': 'Records',
      'currentGoal': 'Current goal',
      'completedGoals': 'Completed',
      'noCompletedGoals': 'Completed goals will be saved here.',
      'settings': 'Settings',
      'recordWeek': 'Record this week',
      'planTrack': 'Planned by now',
      'actualTrack': 'Actually recorded',
      'difference': 'Current gap',
      'weeklyPlan': 'Current weekly pace',
      'weeklyNeeded': 'Weekly pace needed',
      'remaining': 'Remaining',
      'remainingShort': 'Still needed',
      'savedProgress': 'Recorded',
      'plannedWeekly': 'Planned each week',
      'paceDetails': 'Pace details',
      'firstRecordStatus': 'Waiting for the first record',
      'firstRecordHelp':
          'Add the first record before $appName compares the plan with reality.',
      'recentEvents': 'Recent changes',
      'viewAll': 'View all',
      'noEvents':
          'No money changes yet. Your plan and reality separate after the first record.',
      'statusAhead': 'Ahead',
      'statusOnTrack': 'On pace',
      'statusRecovery': 'Recovery needed',
      'statusExpired': 'Target date passed',
      'statusCompleted': 'Goal reached',
      'aheadHelp':
          'Your record is ahead of the current plan. No need to speed up.',
      'onTrackHelp':
          'Your record matches the plan. Keep the pace you can afford.',
      'recoveryHelp':
          'Reality or the current weekly pace is below plan. Recalculate the future without rewriting the past.',
      'expiredHelp':
          'The date passed before the goal was complete. Record reality, then choose a new pace.',
      'completedHelp':
          'Goal reached. Save this result to start another goal and keep the full record.',
      'completedOn': 'Completed on',
      'viewRecovery': 'View recovery options',
      'viewReview': 'View review',
      'startNew': 'Save result & start a new goal',
      'goalName': 'Goal name',
      'goalNameHint': 'For example: winter travel buffer',
      'currency': 'Currency symbol',
      'targetAmount': 'Target amount',
      'alreadySaved': 'Already saved',
      'weeklyComfort': 'Weekly amount you can afford',
      'targetDate': 'Target date',
      'chooseDate': 'Choose date',
      'create': 'Create plan',
      'cancel': 'Cancel',
      'required': 'This field is required',
      'invalidAmount': 'Enter an amount from 0.01 to 9,999,999,999.99',
      'startingTooLarge': 'Already saved must be below the target',
      'dateInFuture': 'Target date must be in the future',
      'nameTooLong': 'Goal name can have up to 40 characters',
      'currencyInvalid': 'Use 1–4 characters for currency',
      'planFeasible': 'At this pace, the plan can finish by the target date.',
      'planTight':
          'This pace is below what the date needs. Recovery options will be available after creation.',
      'manualOnly':
          'This app stores manual records only. It is not a bank balance or financial advice.',
      'eventTitle': 'What happened?',
      'eventSubtitle': 'Choose the option closest to reality.',
      'deposit': 'Saved',
      'depositHelp': 'Record money you actually set aside for this goal.',
      'withdrawal': 'Taken out',
      'withdrawalHelp': 'Reduces the local record only. No account is touched.',
      'skipped': 'Skipped this week',
      'skippedHelp':
          'Keep an honest gap so you can choose a recovery path later.',
      'amount': 'Amount',
      'reasonOptional': 'Reason (optional)',
      'reasonHint': 'For example: lower income this week',
      'noteTooLong': 'Reason can have up to 120 characters',
      'withdrawalTooLarge': 'You cannot take out more than the current record',
      'saveEvent': 'Save record',
      'saved': 'Saved',
      'saveFailed':
          'Could not save. Your previous local data is unchanged. Retry or cancel.',
      'loadFailed':
          'Could not read the local record. Restart the app and retry.',
      'loadFailedTitle': 'Local record is temporarily unavailable',
      'loadFailedSafety':
          'Create and delete stay locked until reading succeeds, so an older record cannot be overwritten.',
      'invalidInput': 'That input is invalid. Check it and try again.',
      'copyFailed':
          'Could not write to the clipboard. Your local record is unchanged.',
      'retry': 'Retry',
      'recoveryTitle': 'Choose how the future recovers',
      'recoveryIntro':
          'Available options change only the future plan. Past money and commitments remain on the timeline.',
      'keepDate': 'Keep the target date',
      'keepDateHelp': 'Raise the weekly amount and keep the date.',
      'keepDateExpired':
          'The original date passed. Extend at the current pace or set a new weekly amount.',
      'keepWeekly': 'Keep the weekly amount',
      'keepWeeklyHelp': 'Keep the amount and move the date later.',
      'customWeekly': 'Set an affordable weekly amount',
      'customWeeklyHelp': 'Enter a new amount and calculate the date.',
      'newWeekly': 'New weekly amount',
      'newDate': 'New target date',
      'applyPlan': 'Save new plan version',
      'planSaved': 'New plan version saved',
      'timelineEmpty': 'Money events and plan changes will appear here.',
      'progressHistory': 'Progress & plans',
      'all': 'All',
      'deposits': 'Deposits',
      'withdrawals': 'Withdrawals',
      'skips': 'Skips',
      'plans': 'Plans',
      'progressAfterEvent': 'Progress after event',
      'planChanged': 'Plan adjusted',
      'initialPlan': 'Initial plan',
      'copySummary': 'Copy review summary',
      'copied': 'Review summary copied',
      'appearance': 'Appearance',
      'preferences': 'Preferences',
      'darkMode': 'Dark mode',
      'darkModeOn': 'On for a dimmer nighttime interface',
      'darkModeOff': 'Off; using the light appearance',
      'language': 'Language',
      'languageHelp': 'Choose the language used throughout the app',
      'privacyTitle': 'Privacy & data',
      'privacyPolicy': 'Privacy Policy',
      'privacyPolicyHelp': 'View the official policy in your browser',
      'policyOverview': 'Privacy overview',
      'policyOverviewBody':
          'PJRFX is an offline savings planner. Your savings records stay on your device, and no account is required.',
      'policyEffectiveDate': 'Effective December 4, 2026',
      'policyRecords': 'Records and preferences',
      'policyRecordsBody':
          'The app saves the goal name, currency, amounts, dates, deposits, withdrawals, skipped weeks, plan versions, and notes you enter. It also saves your language and appearance preferences. The app uses these details to show progress, calculate recovery options, and prepare a recap.',
      'policyNetwork': 'Permissions and network access',
      'policyNetworkBody':
          'The app does not request camera, photos, microphone, location, contacts, Bluetooth, or notification access. It has no advertising, analytics, or cross-app tracking. It works offline, has no account server, and does not send savings records to the developer or third parties. The online privacy policy opens in your browser in your selected language. The address contains no savings records. The website can store your language preference in your browser.',
      'policyStorage': 'Storage and deletion',
      'policyStorageBody':
          'Records and preferences are stored in private app storage. Delete all local data in Settings removes your current and completed goals and their records. The app keeps the language and appearance preferences. PJRFX has no cloud sync or file backup feature and cannot restore deleted records. Uninstalling may remove local data. System backups and transfers depend on your device settings.',
      'policyClipboard': 'Clipboard and sharing',
      'policyClipboardBody':
          'When you copy a recap, the app writes the visible summary as plain text to the system clipboard. The operating system and any app you paste into handle subsequent sharing or clipboard sync.',
      'policyChildren': 'Children',
      'policyChildrenBody':
          'PJRFX is a general-purpose savings planner and is not directed at children.',
      'policyContact': 'Policy updates and contact',
      'policyContactBody':
          'PJRFX is operated by an independent developer. Changes to data handling are described in the online privacy policy. For privacy questions, contact juhuhu07@icloud.com.',
      'localData': 'Local data',
      'privacyBody':
          'Goals, amounts, and notes stay on this device. No account, ads, analytics, or bank connection. Uninstalling may remove the data.',
      'dataManagement': 'Data management',
      'deleteAll': 'Delete all local data',
      'deleteAllHelp':
          'Remove the current goal, completed results, and every record. This cannot be undone.',
      'deleteTitle': 'Permanently delete all local data?',
      'deleteBody':
          'The current goal, completed results, money events, and every plan version will be removed from this device. The app cannot recover them.',
      'delete': 'Delete permanently',
      'deleteCompleted': 'Delete this record',
      'deleteCompletedTitle': 'Permanently delete this completed goal?',
      'deleteCompletedBody':
          'Its money records and plan versions will be removed from this device and cannot be recovered.',
      'deleteFailed':
          'Delete failed. Your local record was not changed. Try again.',
      'archiveTitle': 'Save this result and start a new goal?',
      'archiveBody':
          'This goal moves to Completed. Its money records and plan versions stay available.',
      'archiveAndStart': 'Save and continue',
      'corruptTitle': 'The local record cannot be read',
      'corruptBody':
          '$appName did not overwrite the damaged content. To continue, confirm a clear start.',
      'clearCorrupt': 'Clear damaged record',
      'appBoundary':
          '$appName never holds money. It only helps you record and adjust a plan.',
    },
  };
}
