import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_theme.dart';
import 'diagnostics.dart';
import 'domain.dart';
import 'notifications.dart';
import 'reports.dart';
import 'repository.dart';
import 'views.dart';
import 'words.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString(
      'assets/fonts/OFL-NotoSansSC.txt',
    );
    yield LicenseEntryWithLineBreaks(['Noto Sans SC'], license);
  });
  runApp(const DdjfxApp());
}

class DdjfxApp extends StatefulWidget {
  const DdjfxApp({
    super.key,
    this.repository,
    this.probe,
    this.reminderService,
    this.reportService,
  });

  final LocalRepository? repository;
  final EndpointProbe? probe;
  final ReminderService? reminderService;
  final ReportService? reportService;

  static const english = Locale('en');
  static const chinese = Locale.fromSubtags(
    languageCode: 'zh',
    scriptCode: 'Hans',
  );

  static Locale resolveLocale(
    List<Locale>? locales,
    Iterable<Locale> supported,
  ) {
    for (final locale in locales ?? const <Locale>[]) {
      if (locale.languageCode == 'zh') return chinese;
      if (locale.languageCode == 'en') return english;
    }
    return english;
  }

  @override
  State<DdjfxApp> createState() => _DdjfxAppState();
}

class _DdjfxAppState extends State<DdjfxApp> {
  late final _repository = widget.repository ?? LocalRepository();
  late final _probe = widget.probe ?? EndpointProbe();
  late final _reminderService = widget.reminderService ?? ReminderService();
  late final _reportService = widget.reportService ?? ReportService();
  bool _ready = false;
  bool _failed = false;
  bool _onboardingSeen = false;
  String? _language;
  String? _appearance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final onboarded = await _repository.preference('onboarded');
      final language = await _repository.preference('language');
      final appearance = await _repository.preference('appearance');
      if (!mounted) return;
      setState(() {
        _language = language;
        _appearance = appearance;
        _onboardingSeen = onboarded == '1';
        _ready = true;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<bool> _finishOnboarding() async {
    try {
      await _repository.setPreference('onboarded', '1');
      if (mounted) setState(() => _onboardingSeen = true);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _updatePreference(String key, String? value) async {
    await _repository.setPreference(key, value);
    if (!mounted) return;
    setState(() {
      if (key == 'language') _language = value;
      if (key == 'appearance') _appearance = value;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'DDJFX',
    theme: ddjfxTheme(Brightness.light),
    darkTheme: ddjfxTheme(Brightness.dark),
    themeMode: switch (_appearance) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    },
    locale: switch (_language) {
      'zh' => DdjfxApp.chinese,
      'en' => DdjfxApp.english,
      _ => null,
    },
    supportedLocales: const [DdjfxApp.english, DdjfxApp.chinese],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    localeListResolutionCallback: DdjfxApp.resolveLocale,
    home: _ready
        ? _onboardingSeen
              ? _Home(
                  repository: _repository,
                  probe: _probe,
                  reminderService: _reminderService,
                  reportService: _reportService,
                  language: _language,
                  appearance: _appearance,
                  updatePreference: _updatePreference,
                )
              : _Introduction(finish: _finishOnboarding)
        : Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: _failed
                    ? _RetryPanel(onRetry: _load)
                    : Image.asset(
                        Theme.of(context).brightness == Brightness.dark
                            ? 'assets/brand/launch-dark.png'
                            : 'assets/brand/launch-light.png',
                        width: 64,
                        height: 64,
                        excludeFromSemantics: true,
                      ),
              ),
            ),
          ),
  );
}

class _RetryPanel extends StatelessWidget {
  const _RetryPanel({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final words = Words.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(words('storeFailed')),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: onRetry, child: Text(words('tryAgain'))),
        ],
      ),
    );
  }
}

class _Introduction extends StatefulWidget {
  const _Introduction({this.finish});

  final Future<bool> Function()? finish;

  @override
  State<_Introduction> createState() => _IntroductionState();
}

class _IntroductionState extends State<_Introduction> {
  bool _saving = false;

  Future<void> _close() async {
    final callback = widget.finish;
    if (callback == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    final saved = await callback();
    if (!mounted) return;
    setState(() => _saving = false);
    if (!saved) _notice(context, Words.of(context)('storeFailed'));
  }

  @override
  Widget build(BuildContext context) {
    final words = Words.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('DDJFX')),
      body: PageList(
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 18, bottom: 18),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: BrandMark(size: 72),
            ),
          ),
          PageHeading(words('onboardingTitle')),
          Block(
            child: Column(
              children: [
                for (final (icon, title, description) in [
                  (
                    Icons.travel_explore_rounded,
                    'onboardingCheckTitle',
                    'onboardingCheck',
                  ),
                  (
                    Icons.compare_arrows_rounded,
                    'onboardingHistoryTitle',
                    'onboardingHistory',
                  ),
                  (
                    Icons.notifications_none_rounded,
                    'onboardingReminderTitle',
                    'onboardingReminder',
                  ),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            icon,
                            size: 21,
                            color: colors.onPrimaryContainer,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                words(title),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                words(description),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          FilledButton(
            key: const Key('onboarding-finish'),
            onPressed: _saving ? null : _close,
            child: Text(words(widget.finish == null ? 'done' : 'begin')),
          ),
          if (widget.finish != null)
            TextButton(
              key: const Key('onboarding-skip'),
              onPressed: _saving ? null : _close,
              child: Text(words('skip')),
            ),
        ],
      ),
    );
  }
}

enum _ReportAction { summary, json, pdf }

class _Home extends StatefulWidget {
  const _Home({
    required this.repository,
    required this.probe,
    required this.reminderService,
    required this.reportService,
    required this.language,
    required this.appearance,
    required this.updatePreference,
  });

  final LocalRepository repository;
  final EndpointProbe probe;
  final ReminderService reminderService;
  final ReportService reportService;
  final String? language;
  final String? appearance;
  final Future<void> Function(String key, String? value) updatePreference;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  final _input = TextEditingController();
  final _historySearch = TextEditingController();
  final _inputFocus = FocusNode();
  final _selection = <String>{};
  List<Snapshot> _snapshots = [];
  List<ReminderRecord> _reminders = [];
  int _tab = 0;
  bool _busy = false;
  bool _savingSnapshot = false;
  bool _showCheckResult = false;
  String? _lastRequestId;
  String? _lastRequestUrl;
  bool _invalidInput = false;
  bool _loading = true;
  bool _loadFailed = false;
  bool _mutating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    widget.probe.cancel();
    _input.dispose();
    _historySearch.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loadFailed) setState(() => _loadFailed = false);
    try {
      final snapshots = await widget.repository.snapshots();
      final reminders = await widget.repository.reminders();
      if (!mounted) return;
      setState(() {
        _snapshots = snapshots;
        _reminders = reminders;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _switchTab(int value) {
    if (_tab == value) return;
    if (value != 0 && _busy) {
      _showCheckResult = false;
      widget.probe.cancel();
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _historySearch.clear();
      _selection.clear();
      _tab = value;
    });
  }

  Future<void> _runCheck() async {
    if (_busy || _loading) return;
    final Endpoint endpoint;
    try {
      endpoint = Endpoint.parse(_input.text);
    } on FormatException {
      setState(() => _invalidInput = true);
      _inputFocus.requestFocus();
      return;
    }
    _inputFocus.unfocus();
    setState(() {
      _busy = true;
      _showCheckResult = true;
      _invalidInput = false;
    });
    try {
      final result = await widget.probe.run(endpoint);
      if (!mounted) return;
      setState(() => _savingSnapshot = true);
      _lastRequestId = result.id;
      _lastRequestUrl = endpoint.requestUri.toString();
      final saved = await _saveSnapshot(result);
      if (mounted && _showCheckResult && _tab == 0) {
        _showSnapshot(result, saved: saved);
      }
    } on ProbeCancelled {
      if (mounted && _tab == 0) _notice(context, Words.of(context)('canceled'));
    } catch (_) {
      if (mounted) _notice(context, Words.of(context)('network'));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _savingSnapshot = false;
        });
      }
    }
  }

  Future<bool> _saveSnapshot(Snapshot snapshot) async {
    try {
      await widget.repository.saveSnapshot(snapshot);
      if (mounted) {
        setState(() {
          _snapshots = [
            snapshot,
            ..._snapshots.where((item) => item.id != snapshot.id),
          ]..sort((a, b) => b.detectedAt.compareTo(a.detectedAt));
        });
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted || _tab != 0 || _busy) return;
      if (data?.text case final text? when text.trim().isNotEmpty) {
        _setInput(text.trim());
        return;
      }
    } on PlatformException {
      // Show the same feedback when the system disallows paste.
    }
    if (mounted) _notice(context, Words.of(context)('clipboard'));
  }

  void _setInput(String value) {
    _input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() => _invalidInput = false);
  }

  void _showSnapshot(Snapshot snapshot, {bool saved = true}) {
    final previous = _snapshots
        .where(
          (other) =>
              other.key == snapshot.key &&
              other.id != snapshot.id &&
              other.detectedAt.isBefore(snapshot.detectedAt),
        )
        .firstOrNull;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (resultContext) => ResultPage(
          snapshot: snapshot,
          previous: previous,
          saved: saved,
          save: _saveSnapshot,
          recheck: (item) {
            Navigator.of(resultContext).pop();
            _switchTab(0);
            if (item.hasQuery && item.id != _lastRequestId) {
              _setInput(item.url);
              _inputFocus.requestFocus();
              _notice(context, Words.of(context)('reenterQuery'));
              return;
            }
            _setInput(
              item.id == _lastRequestId
                  ? _lastRequestUrl ?? item.url
                  : item.url,
            );
            _runCheck();
          },
          share: _shareReport,
          onReminder: _chooseReminder,
          reminders: _reminders,
        ),
      ),
    );
  }

  Future<void> _shareReport(
    BuildContext anchor,
    List<Snapshot> snapshots,
    List<SnapshotChange> changes,
  ) async {
    final words = Words.of(anchor);
    final action = await showCupertinoModalPopup<_ReportAction>(
      context: anchor,
      builder: (dialog) => CupertinoActionSheet(
        title: Text(words('export')),
        message: Text(words('exportLead')),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(dialog, _ReportAction.summary),
            child: Text(words('copySummary')),
          ),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(dialog, _ReportAction.json),
            child: Text(words('json')),
          ),
          CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(dialog, _ReportAction.pdf),
            child: Text(words('pdf')),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(dialog),
          child: Text(words('cancel')),
        ),
      ),
    );
    if (action == null || !anchor.mounted) return;
    if (action == _ReportAction.summary) {
      try {
        final summary = widget.reportService.buildSummary(
          snapshots,
          chinese: words.chinese,
          changes: changes,
        );
        await Clipboard.setData(ClipboardData(text: summary));
        if (anchor.mounted) _notice(anchor, words('summaryCopied'));
      } catch (_) {
        if (anchor.mounted) _notice(anchor, words('copyFailed'));
      }
      return;
    }
    final renderBox = anchor.findRenderObject();
    final origin = renderBox is RenderBox && renderBox.hasSize
        ? Rect.fromCenter(
            center: renderBox.localToGlobal(renderBox.size.center(Offset.zero)),
            width: 2,
            height: 2,
          )
        : null;
    try {
      await widget.reportService.share(
        snapshots,
        pdf: action == _ReportAction.pdf,
        chinese: words.chinese,
        changes: changes,
        origin: origin,
      );
    } catch (_) {
      if (anchor.mounted) _notice(anchor, words('exportFailed'));
    }
  }

  Future<void> _delete(Snapshot snapshot) async {
    if (_mutating) return;
    final words = Words.of(context);
    final confirmed = await confirmAction(
      context,
      words('deleteSnapshot'),
      words('deleteDescription'),
      words('delete'),
    );
    if (!mounted || !confirmed || _mutating) return;
    setState(() => _mutating = true);
    try {
      await widget.repository.deleteSnapshot(snapshot.id);
      if (!mounted) return;
      setState(() {
        _snapshots.removeWhere((item) => item.id == snapshot.id);
        if (_snapshots.isEmpty) _historySearch.clear();
        _selection.remove(snapshot.id);
        // A lone check has a disabled checkbox. Don't leave it checked.
        final remaining = _snapshots
            .where((item) => item.key == snapshot.key)
            .take(2)
            .toList();
        if (remaining.length == 1) _selection.remove(remaining.single.id);
      });
    } catch (_) {
      if (mounted) _notice(context, words('storeFailed'));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  DateTime _reminderDate(DateTime expiry, int days) =>
      expiry.subtract(Duration(days: days));

  Future<ReminderRecord?> _chooseReminder(
    BuildContext anchor,
    CertificateInfo certificate,
  ) async {
    if (_mutating) return null;
    final words = Words.of(anchor);
    final previous = _reminders
        .where((item) => item.host == certificate.host)
        .firstOrNull;
    final now = DateTime.now();
    final available = [1, 7, 14, 30]
        .where(
          (days) => _reminderDate(certificate.expiresAt, days).isAfter(now),
        )
        .toList();
    if (available.isEmpty) {
      _notice(anchor, words('pastReminder'));
      return null;
    }
    final leadDays = await showCupertinoModalPopup<int>(
      context: anchor,
      builder: (dialog) => CupertinoActionSheet(
        title: Text(words(previous == null ? 'setReminder' : 'editReminder')),
        message: Text(
          '${certificate.host}\n${words('expiresAt')} ${words.date(certificate.expiresAt)}',
        ),
        actions: [
          for (final days in available)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.pop(dialog, days),
              child: Text(
                words.chinese
                    ? '提前 $days 天 · ${words.date(_reminderDate(certificate.expiresAt, days))}'
                    : '$days days before · ${words.date(_reminderDate(certificate.expiresAt, days))}',
              ),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(dialog),
          child: Text(words('cancel')),
        ),
      ),
    );
    if (!mounted || !anchor.mounted || leadDays == null || _mutating) {
      return null;
    }
    setState(() => _mutating = true);
    final record = ReminderRecord(
      id: previous?.id ?? _reminderId(),
      host: certificate.host,
      expiresAt: certificate.expiresAt,
      scheduledAt: _reminderDate(certificate.expiresAt, leadDays),
      leadDays: leadDays,
    );
    try {
      if (!await _schedule(record, words)) {
        if (anchor.mounted) _notice(anchor, words('reminderDenied'));
        return null;
      }
      try {
        await widget.repository.saveReminder(record);
      } catch (_) {
        if (previous != null && previous.scheduledAt.isAfter(DateTime.now())) {
          await _schedule(previous, words);
        } else {
          await widget.reminderService.cancel(record.id);
        }
        rethrow;
      }
      if (mounted) {
        setState(() {
          _reminders = [
            ..._reminders.where((item) => item.host != record.host),
            record,
          ]..sort((a, b) => a.scheduledAt.compareTo(b.scheduledAt));
        });
      }
      if (anchor.mounted) _notice(anchor, words('reminderSaved'));
      return record;
    } catch (_) {
      if (anchor.mounted) _notice(anchor, words('reminderFailed'));
      return null;
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  int _reminderId() {
    final random = Random.secure();
    int id;
    do {
      id = random.nextInt(1 << 30) + 1;
    } while (_reminders.any((item) => item.id == id));
    return id;
  }

  Future<bool> _schedule(ReminderRecord record, Words words) =>
      widget.reminderService.schedule(
        id: record.id,
        scheduledAt: record.scheduledAt,
        title: words('notificationTitle'),
        body: '${record.host} · ${words.date(record.expiresAt)}',
      );

  Future<void> _removeReminder(ReminderRecord record) async {
    if (_mutating) return;
    final words = Words.of(context);
    final confirmed = await confirmAction(
      context,
      words('removeReminderTitle'),
      words('removeReminderLead'),
      words('removeReminder'),
    );
    if (!mounted || !confirmed || _mutating) return;
    setState(() => _mutating = true);
    try {
      await widget.reminderService.cancel(record.id);
      try {
        await widget.repository.deleteReminder(record.host);
      } catch (_) {
        if (record.scheduledAt.isAfter(DateTime.now())) {
          await _schedule(record, words);
        }
        rethrow;
      }
      if (mounted) {
        setState(
          () => _reminders.removeWhere((item) => item.host == record.host),
        );
      }
    } catch (_) {
      if (mounted) _notice(context, words('reminderFailed'));
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _preferences(
    String key,
    Map<String, String> options,
    String? current,
  ) async {
    final words = Words.of(context);
    final value = await showCupertinoModalPopup<String>(
      context: context,
      builder: (dialog) => CupertinoActionSheet(
        title: Text(words(key)),
        actions: [
          for (final option in options.entries)
            CupertinoActionSheetAction(
              isDefaultAction: option.key == (current ?? 'system'),
              onPressed: () => Navigator.pop(dialog, option.key),
              child: Text(option.value),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(dialog),
          child: Text(words('cancel')),
        ),
      ),
    );
    if (!mounted || value == null) return;
    try {
      await widget.updatePreference(key, value == 'system' ? null : value);
    } catch (_) {
      if (mounted) _notice(context, words('storeFailed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = Words.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandMark(),
            SizedBox(width: 10),
            Text(
              'DDJFX',
              style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1),
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: _switchTab,
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.travel_explore_outlined),
            label: words('check'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.history_rounded),
            label: words('history'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            label: words('settings'),
          ),
        ],
      ),
      body: _loadFailed
          ? Center(child: _RetryPanel(onRetry: _load))
          : _loading
          ? const Center(child: CircularProgressIndicator())
          : switch (_tab) {
              0 => _checkView(context, words),
              1 => _historyView(context, words),
              _ => _settingsView(context, words),
            },
    );
  }

  Widget _checkView(BuildContext context, Words words) {
    return PageList(
      hasNavigation: true,
      children: [
        PageHeading(words('checkTitle'), subtitle: words('checkLead')),
        Block(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('endpoint-input'),
                controller: _input,
                focusNode: _inputFocus,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: (_) {
                  if (_invalidInput) setState(() => _invalidInput = false);
                },
                onSubmitted: (_) => _runCheck(),
                decoration: InputDecoration(
                  labelText: words('urlLabel'),
                  hintText: 'example.com',
                  errorText: _invalidInput ? words('invalid') : null,
                  errorMaxLines: 3,
                  suffixIcon: IconButton(
                    tooltip: words('paste'),
                    onPressed: _busy ? null : _paste,
                    icon: const Icon(Icons.content_paste_rounded),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (_busy)
                Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const LinearProgressIndicator(),
                      const SizedBox(height: 7),
                      Text(words(_savingSnapshot ? 'saving' : 'working')),
                      if (!_savingSnapshot)
                        OutlinedButton(
                          onPressed: widget.probe.cancel,
                          child: Text(words('cancel')),
                        ),
                    ],
                  ),
                )
              else
                FilledButton(
                  key: const Key('run-check'),
                  onPressed: _runCheck,
                  child: Text(words('start')),
                ),
              if (!_busy)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => _setInput('example.com'),
                    child: Text(words('example')),
                  ),
                ),
            ],
          ),
        ),
        Block(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    words('latest'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  TextButton(
                    onPressed: () => _switchTab(1),
                    child: Text(words('viewAll')),
                  ),
                ],
              ),
              if (_snapshots.isEmpty) Text(words('emptyHistory')),
              for (final item in _snapshots.take(3))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    item.url,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  subtitle: Text(words.date(item.detectedAt)),
                  trailing: ResultBadge(item),
                  onTap: _busy ? null : () => _showSnapshot(item),
                ),
            ],
          ),
        ),
      ],
    );
  }

  bool _matchesHistory(String url, String query) {
    if (query.isEmpty || url.toLowerCase().contains(query)) return true;
    if (!url.contains('%')) return false;
    // Decode the saved, sanitized URL only for matching. Keep its group key.
    try {
      return Uri.decodeFull(url).toLowerCase().contains(query);
    } on ArgumentError {
      return false; // Incomplete or invalid percent escape.
    } on FormatException {
      return false; // Escaped bytes that are not UTF-8.
    }
  }

  Widget _historyView(BuildContext context, Words words) {
    final query = _historySearch.text.trim().toLowerCase();
    final groups = <String, List<Snapshot>>{};
    final selected = <Snapshot>[];
    for (final snapshot in _snapshots) {
      if (!_matchesHistory(snapshot.url, query)) continue;
      (groups[snapshot.key] ??= []).add(snapshot);
      if (_selection.contains(snapshot.id)) selected.add(snapshot);
    }
    final history = PageList(
      hasNavigation: true,
      children: [
        PageHeading(words('history'), subtitle: words('pickTwo')),
        if (_snapshots.isEmpty)
          Block(child: Text(words('emptyHistory')))
        else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              key: const Key('history-search'),
              controller: _historySearch,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.search,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: words('searchHistory'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _historySearch.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: words('clearSearch'),
                        onPressed: () => setState(_historySearch.clear),
                        icon: const Icon(Icons.clear_rounded),
                      ),
              ),
            ),
          ),
          if (groups.isEmpty) Block(child: Text(words('noMatches'))),
        ],
        for (final group in groups.values)
          Block(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  group.first.url,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontFamily: 'monospace'),
                ),
                const SizedBox(height: 6),
                for (final item in group)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _selection.contains(item.id),
                          semanticLabel: words.date(item.detectedAt),
                          onChanged: group.length < 2
                              ? null
                              : (checked) =>
                                    _pick(group, item.id, checked ?? false),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: () => _showSnapshot(item),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 7),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(words.date(item.detectedAt)),
                                  if (item.hasQuery)
                                    Text(
                                      words('queryHidden'),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  const SizedBox(height: 4),
                                  ResultBadge(item),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: words('delete'),
                          onPressed: _mutating ? null : () => _delete(item),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        children: [
          Expanded(child: history),
          // Leave room for both the search field and the 60dp action row.
          if (selected.isNotEmpty && constraints.maxHeight >= 120)
            _historyActions(selected, words),
        ],
      ),
    );
  }

  Widget _historyActions(List<Snapshot> selected, Words words) => SafeArea(
    top: false,
    bottom: false,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${selected.length}/2 · ${selected.first.url}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              tooltip: words('clearSelection'),
              onPressed: () => setState(_selection.clear),
              icon: const Icon(Icons.clear_rounded),
            ),
            OutlinedButton(
              onPressed: selected.length == 2 && !_mutating
                  ? () => _showComparison(selected)
                  : null,
              child: Text(words('compare')),
            ),
          ],
        ),
      ),
    ),
  );

  void _pick(List<Snapshot> group, String id, bool checked) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (!checked) {
        _selection.remove(id);
        return;
      }
      _selection.removeWhere(
        (selected) => !group.any((item) => item.id == selected),
      );
      if (_selection.length == 2) _selection.remove(_selection.first);
      _selection.add(id);
    });
  }

  void _showComparison(List<Snapshot> selected) {
    if (selected.length != 2 || selected.first.key != selected.last.key) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ComparePage(
          older: selected.last,
          newer: selected.first,
          share: _shareReport,
        ),
      ),
    );
  }

  Future<void> _openPrivacyPolicy() async {
    final language = Words.of(context).chinese ? 'zh' : 'en';
    final url = Uri.https('ddjfx1.com', '/privacy.html', {'lang': language});
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // A platform error is handled in the same way as a declined launch.
    }
    if (mounted) _notice(context, Words.of(context)('privacyOpenFailed'));
  }

  Widget _settingsView(BuildContext context, Words words) {
    final language = {'system': words('system'), 'zh': '简体中文', 'en': 'English'};
    final appearance = {
      'system': words('system'),
      'light': words('light'),
      'dark': words('dark'),
    };
    return PageList(
      hasNavigation: true,
      children: [
        PageHeading(words('settings')),
        Block(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                words('preferenceTitle'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(words('language')),
                subtitle: Text(language[widget.language] ?? words('system')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () =>
                    _preferences('language', language, widget.language),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(words('appearance')),
                subtitle: Text(
                  appearance[widget.appearance] ?? words('system'),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () =>
                    _preferences('appearance', appearance, widget.appearance),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(words('onboardingReplay')),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const _Introduction(),
                  ),
                ),
              ),
            ],
          ),
        ),
        Block(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(words('privacyPolicy')),
            trailing: const Icon(Icons.open_in_new_rounded),
            onTap: _openPrivacyPolicy,
          ),
        ),
        Block(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                words('reminders'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              if (_reminders.isEmpty) Text(words('noReminders')),
              for (final item in _reminders)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValueLine(words('host'), item.host, mono: true),
                      ValueLine(
                        words('expected'),
                        words.date(item.scheduledAt),
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          OutlinedButton(
                            onPressed: _mutating
                                ? null
                                : () => _chooseReminder(
                                    context,
                                    CertificateInfo(
                                      host: item.host,
                                      issuer: '',
                                      expiresAt: item.expiresAt,
                                    ),
                                  ),
                            child: Text(words('editReminder')),
                          ),
                          TextButton(
                            onPressed: _mutating
                                ? null
                                : () => _removeReminder(item),
                            child: Text(words('removeReminder')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

void _notice(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
