import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import 'comparison_summary.dart';
import 'domain.dart';

class Words {
  const Words(this.chinese);

  factory Words.of(BuildContext context) =>
      Words(Localizations.localeOf(context).languageCode == 'zh');

  final bool chinese;

  String call(String key, {String? fallback}) {
    final pair = _copy[key];
    if (pair == null) return fallback ?? key;
    return chinese ? pair.$1 : pair.$2;
  }

  String date(DateTime value) => DateFormat(
    'yyyy-MM-dd HH:mm:ss',
    chinese ? 'zh_CN' : 'en',
  ).format(value.toLocal());

  String comparisonValue(
    SnapshotChange change,
    Snapshot source,
    String? value, {
    String Function(DateTime)? formatDate,
  }) {
    if (value == null) {
      // One DNS check can have an empty result while the other never ran.
      final observed = change.group == 'dns'
          ? source.dnsObserved
          : change.kind != 'unavailable';
      return call(observed ? 'absent' : 'unknown');
    }
    if (change.field == 'durationMs') return '$value ms';
    if (change.field == 'expiresAt' || change.field.startsWith('expiresAt:')) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return (formatDate ?? date)(parsed);
    }
    return value;
  }

  String comparisonSummary(ComparisonSummary summary) {
    final changed = summary.differences.length;
    final comparable = changed + summary.unchanged.length;
    final unavailable = summary.unavailable.length;
    if (comparable == 0) return call('noComparable');
    final result = switch (changed) {
      0 => call('noChanges'),
      _ when chinese => '可比较的 $comparable 项中有 $changed 项发生变化。',
      _ when comparable == 1 => 'The only comparable field changed.',
      _ => '$changed of $comparable comparable fields changed.',
    };
    if (unavailable == 0) return result;
    return chinese
        ? '$result另有 $unavailable 项不可比。'
        : '$result $unavailable ${unavailable == 1 ? 'field' : 'fields'} could not be compared.';
  }

  static const _copy = <String, (String, String)>{
    'check': ('检测', 'Check'),
    'history': ('历史', 'History'),
    'settings': ('设置', 'Settings'),
    'checkTitle': ('网站端点检测', 'Check a website endpoint'),
    'checkLead': (
      '查看 DNS、HTTPS 和 HTTP 响应，并保存检测记录。',
      'Inspect DNS, HTTPS and HTTP responses and keep a record.',
    ),
    'urlLabel': ('网址或域名', 'URL or domain'),
    'paste': ('粘贴', 'Paste'),
    'start': ('开始检测', 'Run check'),
    'invalid': (
      '请输入有效的 HTTP/HTTPS 网址或域名。',
      'Enter a valid HTTP or HTTPS URL or domain.',
    ),
    'clipboard': ('剪贴板中没有可用的网址。', 'No usable URL was found on the clipboard.'),
    'example': ('填入 example.com', 'Use example.com'),
    'latest': ('最近检测', 'Recent checks'),
    'viewAll': ('查看历史', 'View history'),
    'searchHistory': ('搜索域名或路径', 'Search domain or path'),
    'clearSearch': ('清除搜索', 'Clear search'),
    'clearSelection': ('取消选择', 'Clear selection'),
    'noMatches': ('没有匹配的检测记录。', 'No matching checks.'),
    'emptyHistory': (
      '完成第一次检测后，快照会出现在这里。',
      'Your first check will appear here.',
    ),
    'working': ('正在检测…', 'Checking…'),
    'saving': ('正在保存检测结果…', 'Saving the result…'),
    'cancel': ('取消', 'Cancel'),
    'canceled': ('已取消检测。', 'Check canceled.'),
    'snapshot': ('检测结果', 'Check result'),
    'retry': ('重新检测', 'Run again'),
    'comparePrevious': ('与上次对比', 'Compare with previous'),
    'compare': ('对比', 'Compare'),
    'pickTwo': ('选择同一端点的两次检测。', 'Select two checks for the same endpoint.'),
    'view': ('查看', 'View'),
    'delete': ('删除', 'Delete'),
    'deleteSnapshot': ('删除这次检测？', 'Delete this check?'),
    'deleteDescription': (
      '这次快照会从本机历史中移除。',
      'This snapshot will be removed from history.',
    ),
    'export': ('导出报告', 'Export report'),
    'exportLead': (
      '摘要省略路径、IP 和响应头。分享文件前，请核对主机、路径和 IP。',
      'The summary omits paths, IP addresses and headers. Check hosts, paths and IP addresses before sharing files.',
    ),
    'copySummary': ('复制摘要', 'Copy summary'),
    'summaryCopied': ('已复制摘要。', 'Summary copied.'),
    'copyFailed': ('复制失败，请重试。', 'Could not copy the summary. Try again.'),
    'json': ('共享 JSON', 'Share JSON'),
    'pdf': ('共享 PDF', 'Share PDF'),
    'exportFailed': ('无法分享报告，请重试。', 'Could not share the report. Try again.'),
    'saved': ('已保存到本机', 'Saved on this device'),
    'saveFailed': (
      '保存失败。可以重试保存或导出本次结果。',
      'Saving failed. Retry saving or export this result.',
    ),
    'saveRetry': ('重试保存', 'Retry save'),
    'storeFailed': ('无法访问本机记录，请重试。', 'Could not access local data. Try again.'),
    'tryAgain': ('重试', 'Try again'),
    'inputUrl': ('输入地址', 'Entered URL'),
    'finalUrl': ('最终地址', 'Final URL'),
    'statusCode': ('HTTP 状态码', 'HTTP status'),
    'durationMs': ('响应头耗时', 'Response headers time'),
    'durationNote': (
      '从发起请求到收到响应头。',
      'Time from starting the request to receiving its response headers.',
    ),
    'certificateDays': ('证书剩余时间', 'Certificate time left'),
    'days': ('天', 'days'),
    'unknown': ('未采集', 'Unavailable'),
    'absent': ('未返回', 'Absent'),
    'completed': ('已完成', 'Complete'),
    'partial': ('部分完成', 'Partial'),
    'failed': ('失败', 'Failed'),
    'timeout': (
      '请求超时，已保存可用的检测数据。',
      'The request timed out. Available observations were retained.',
    ),
    'dns': ('DNS 解析', 'DNS resolution'),
    'ipv4': ('IPv4', 'IPv4'),
    'ipv6': ('IPv6', 'IPv6'),
    'dnsError': (
      '域名解析失败。请检查地址或网络。',
      'DNS lookup failed. Check the address or network.',
    ),
    'tlsError': (
      '无法完成 HTTPS 证书验证。',
      'Could not validate the HTTPS certificate.',
    ),
    'network': ('无法连接端点。请检查网络。', 'Could not connect. Check your network.'),
    'httpError': ('未收到有效的 HTTP 响应。', 'A valid HTTP response was unavailable.'),
    'redirect_invalid': (
      '重定向地址无效或协议不受支持。',
      'The redirect target is invalid or uses an unsupported scheme.',
    ),
    'redirect_loop': ('检测到重定向循环。', 'A redirect loop was detected.'),
    'redirect_limit': (
      '已达到 10 次重定向的检测上限。',
      'The check reached its limit of 10 redirects.',
    ),
    'tls': ('HTTPS 证书', 'HTTPS certificate'),
    'host': ('主机', 'Host'),
    'issuer': ('签发者', 'Issuer'),
    'expiresAt': ('到期时间', 'Expiry'),
    'noCertificate': ('本次未取得 HTTPS 证书。', 'No HTTPS certificate was captured.'),
    'redirects': ('重定向链', 'Redirect chain'),
    'chain': ('跳转序列', 'Redirect sequence'),
    'to': ('跳转到', 'Redirects to'),
    'headers': ('缓存和安全响应头', 'Cache and security headers'),
    'hopHeaders': ('此跳响应头', 'Headers for this hop'),
    'emptyHeaders': ('没有可展示的响应头。', 'No headers to display.'),
    'http': ('HTTP 响应', 'HTTP response'),
    'previous': ('较早快照', 'Earlier check'),
    'current': ('较晚快照', 'Later check'),
    'changed': ('变化', 'Changed'),
    'added': ('新增', 'Added'),
    'removed': ('移除', 'Removed'),
    'unavailable': ('不可比', 'Unavailable'),
    'same': ('无变化', 'Unchanged'),
    'noChanges': ('两次可比较的字段一致。', 'The comparable fields match.'),
    'noComparable': ('两次检测没有可比较的字段。', 'No fields could be compared.'),
    'unavailableFields': ('查看不可比字段', 'Show unavailable fields'),
    'sameFields': ('查看未变化字段', 'Show unchanged fields'),
    'reminders': ('证书提醒', 'Certificate reminders'),
    'setReminder': ('设置到期提醒', 'Set expiry reminder'),
    'editReminder': ('编辑提醒', 'Edit reminder'),
    'removeReminder': ('取消提醒', 'Remove reminder'),
    'noReminders': (
      '在 HTTPS 证书详情中创建到期提醒。',
      'Create an expiry reminder from HTTPS certificate details.',
    ),
    'reminderTiming': ('提前提醒', 'Notify before expiry'),
    'expected': ('预计提醒时间', 'Planned reminder'),
    'reminderOldExpiry': ('提醒依据的旧到期时间', 'Earlier expiry used by this reminder'),
    'pastReminder': ('所选时间已过。', 'This reminder time has passed.'),
    'saveReminder': ('保存提醒', 'Save reminder'),
    'reminderSaved': ('已设置本地提醒。', 'Local reminder scheduled.'),
    'reminderDenied': (
      '通知未获授权。可在系统设置中开启。',
      'Notifications are off. You can enable them in system settings.',
    ),
    'reminderFailed': (
      '无法更新提醒，请重试。',
      'Could not update the reminder. Try again.',
    ),
    'removeReminderTitle': ('取消此证书提醒？', 'Remove this certificate reminder?'),
    'removeReminderLead': (
      '设备会取消这条已计划的通知。',
      'The scheduled notification will be canceled.',
    ),
    'notificationTitle': ('HTTPS 证书即将到期', 'HTTPS certificate expires soon'),
    'preferenceTitle': ('语言与外观', 'Language and appearance'),
    'privacyPolicy': ('隐私政策', 'Privacy Policy'),
    'privacyOpenFailed': (
      '无法打开隐私政策，请重试。',
      'Could not open the privacy policy. Try again.',
    ),
    'language': ('语言', 'Language'),
    'appearance': ('外观', 'Appearance'),
    'system': ('跟随系统', 'Follow system'),
    'light': ('浅色', 'Light'),
    'dark': ('深色', 'Dark'),
    'queryHidden': ('查询参数值已隐藏。', 'Query values are hidden.'),
    'reenterQuery': (
      '请补全原网址的查询参数，再发起检测。',
      'Re-enter the original query parameters before checking again.',
    ),
    'onboardingTitle': ('查看端点的变化', 'See what changed'),
    'onboardingCheckTitle': ('检测端点', 'Check an endpoint'),
    'onboardingCheck': (
      '输入网址，查看 DNS、证书、跳转和响应头。',
      'Enter a URL to inspect DNS, certificates, redirects and response headers.',
    ),
    'onboardingHistoryTitle': ('对比快照', 'Compare snapshots'),
    'onboardingHistory': (
      '快照存于本机，可对比两次结果并导出报告。',
      'Compare two checks saved on this device, then export a report.',
    ),
    'onboardingReminderTitle': ('证书到期提醒', 'Certificate expiry reminders'),
    'onboardingReminder': (
      '检测到 HTTPS 证书后，可设置本地到期提醒。',
      'Set a local expiry reminder after checking an HTTPS certificate.',
    ),
    'onboardingReplay': ('重看首次引导', 'Replay introduction'),
    'skip': ('跳过', 'Skip'),
    'begin': ('开始使用', 'Get started'),
    'done': ('完成', 'Done'),
  };
}
