import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../core/file_upload.dart';
import '../core/owned_image_file.dart';
import '../core/login_password_policy.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/native_identity.dart';
import '../core/phone_country_preferences.dart';
import '../core/phone_validation.dart';
import '../core/pwa_runtime_stub.dart'
    if (dart.library.js_interop) '../core/pwa_runtime_web.dart'
    show reinstallCurrentPwa;
import '../widgets/account_safety_sheet.dart';
import '../widgets/mt5_terminal_access_card.dart';
import '../widgets/s86_widgets.dart';
import 'access_line_sheet.dart';
import 'auth_pages.dart';
import 'captcha_sheet.dart';

class _SettingsFrame extends StatelessWidget {
  const _SettingsFrame({
    required this.title,
    required this.child,
    this.classic = false,
  });
  final String title;
  final Widget child;
  final bool classic;
  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      scaffoldBackgroundColor: classic
          ? configuredColor(context, 'var(--color-bg-2)')
          : null,
      appBarTheme: Theme.of(context).appBarTheme.copyWith(
        toolbarHeight: classic ? 50 : 60,
        backgroundColor: classic
            ? configuredColor(context, 'var(--color-bg-2)')
            : null,
        titleTextStyle: TextStyle(
          fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: classic ? 18 : 20,
          height: classic ? 36 / 18 : 24 / 20,
          fontWeight: classic ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    ),
    child: PageFrame(title: title, child: child),
  );
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.modern = true});
  final bool modern;
  @override
  Widget build(BuildContext context) {
    if (!modern) return const _ClassicSettingsPage();
    final state = AppScope.of(context);
    final t = state.t;
    return _SettingsFrame(
      title: t('setting'),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 80),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SettingsRow(
                      title: t('system_settings'),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const SystemSettingsPage(),
                        ),
                      ),
                    ),
                    _SettingsRow(
                      title: state.tPreferLocale(
                        'setting2_trade_settings',
                        'trading_preference',
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const TradeSettingsPage(),
                        ),
                      ),
                    ),
                    _SettingsRow(
                      title: t('account_security'),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const SecurityPage(),
                        ),
                      ),
                    ),
                    _ComplaintSettingsRow(),
                    if (state.accessLines != null)
                      const _AccessLineSettingsRow(),
                    _SettingsRow(
                      title: t('clean_cache'),
                      value: '0.00KB',
                      onTap: () {},
                    ),
                    if (kIsWeb) const _VersionUpdateRow(modern: true),
                    _SettingsRow(
                      title: t('abount'),
                      onTap: () => openLink(context, '/mine/about'),
                    ),
                    if (state.loggedIn) ...[
                      const Spacer(),
                      SizedBox(
                        height: 48,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.error,
                            backgroundColor: configuredColor(
                              context,
                              Theme.of(context).brightness == Brightness.dark
                                  ? 'var(--color-bg-card-2)'
                                  : 'var(--color-bg-card)',
                            ),
                            textStyle: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                              height: 26 / 16,
                            ),
                            side: BorderSide.none,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: () async {
                            try {
                              await state.logout();
                              if (context.mounted) {
                                Navigator.popUntil(
                                  context,
                                  (route) => route.isFirst,
                                );
                              }
                            } catch (e) {
                              if (context.mounted) showMessage(context, '$e');
                            }
                          },
                          child: Text(t('login_out')),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AccessLineSettingsRow extends StatefulWidget {
  const _AccessLineSettingsRow({this.classic = false});
  final bool classic;

  @override
  State<_AccessLineSettingsRow> createState() => _AccessLineSettingsRowState();
}

class _AccessLineSettingsRowState extends State<_AccessLineSettingsRow> {
  bool _handledLink = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_handledLink ||
        route?.isCurrent != true ||
        Uri.tryParse(
              route?.settings.name ?? '',
            )?.queryParameters['openLineSwitch'] !=
            '1') {
      return;
    }
    _handledLink = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && route!.isCurrent) unawaited(showAccessLineSheet(context));
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final lines = state.accessLines!;
    return ListenableBuilder(
      listenable: lines,
      builder: (context, _) => _SettingsRow(
        classic: widget.classic,
        title: state.t('change_line'),
        value: lines.current.displayName(
          state.locale,
          state.t('change_line_main_station'),
        ),
        onTap: () => unawaited(showAccessLineSheet(context)),
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.title,
    this.value,
    this.onTap,
    this.classic = false,
    this.compact = false,
    this.valueColor,
    this.valueFontSize,
  });
  final String title;
  final String? value;
  final VoidCallback? onTap;
  final bool classic, compact;
  final Color? valueColor;
  final double? valueFontSize;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: classic ? 61 : (compact ? 44 : 53),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                height: 22 / 15,
                fontWeight: compact ? FontWeight.w400 : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 16),
          if (value?.isNotEmpty == true) ...[
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: classic
                        ? (MediaQuery.sizeOf(context).width * .38)
                              .clamp(0.0, 136.0)
                              .toDouble()
                        : 180,
                  ),
                  child: Text(
                    value!,
                    maxLines: 1,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: valueFontSize ?? 15,
                      height:
                          (valueFontSize == 12
                              ? (classic ? 18 : 16)
                              : (classic ? 20 : 22)) /
                          (valueFontSize ?? 15),
                      fontWeight: classic && valueFontSize == 12
                          ? FontWeight.w500
                          : FontWeight.w400,
                      color:
                          valueColor ??
                          configuredColor(context, 'var(--color-text-3)'),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (onTap != null)
            classic
                ? Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: configuredColor(context, 'var(--color-text-3)'),
                  )
                : const RotatedBox(
                    quarterTurns: 2,
                    child: S86Image(
                      'assets/images/profile2/chevron-left.svg',
                      width: 20,
                      height: 20,
                    ),
                  ),
        ],
      ),
    ),
  );
}

class _VersionUpdateRow extends StatelessWidget {
  const _VersionUpdateRow({this.modern = false});
  final bool modern;

  Future<void> _confirmUpdate(BuildContext context) async {
    final t = AppScope.of(context).t;
    final border = configuredColor(context, 'var(--color-border)');
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
      builder: (dialog) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        constraints: const BoxConstraints.tightFor(width: 320),
        backgroundColor: configuredColor(dialog, 'var(--color-popup-bg)'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                child: Text(
                  t('version_update'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Text(
                  t('newVersion.title'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              Divider(color: border, height: .5, thickness: .5),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final confirm in [false, true]) ...[
                      if (confirm)
                        VerticalDivider(
                          color: border,
                          width: .5,
                          thickness: .5,
                        ),
                      Expanded(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: configuredColor(
                              dialog,
                              confirm
                                  ? 'var(--color-theme)'
                                  : 'var(--color-text)',
                            ),
                            minimumSize: const Size(0, 48),
                            shape: const RoundedRectangleBorder(),
                          ),
                          onPressed: () => Navigator.pop(dialog, confirm),
                          child: Text(
                            t(
                              confirm
                                  ? 'newVersion.confirm'
                                  : 'newVersion.cancel',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed == true && context.mounted) await reinstallCurrentPwa();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return _SettingsRow(
      title: state.t('version_update'),
      classic: !modern,
      value: modern
          ? state.t('is_latest_version')
          : 'v${state.runtime.version}',
      valueColor: modern
          ? configuredColor(context, 'var(--color-text-3)')
          : null,
      valueFontSize: modern ? 12 : null,
      onTap: () => _confirmUpdate(context),
    );
  }
}

class SystemSettingsPage extends StatefulWidget {
  const SystemSettingsPage({super.key});
  @override
  State<SystemSettingsPage> createState() => _SystemSettingsPageState();
}

class _SystemSettingsPageState extends State<SystemSettingsPage> {
  List<(String, String, String)> _knownLanguages = [];
  int _languageRequest = 0;

  Future<List<(String, String, String)>> _languageOptionsForSheet() async {
    final request = ++_languageRequest;
    final choices = await _availableLanguageOptions(
      context,
      previousOptions: _knownLanguages,
    );
    if (mounted && request == _languageRequest) _knownLanguages = choices;
    return choices;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.t;
    return _SettingsFrame(
      title: t('system_settings'),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _PreferenceHeading(t('app_theme'), classic: false),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final mode in [
                ThemeMode.light,
                ThemeMode.dark,
                ThemeMode.system,
              ]) ...[
                if (mode != ThemeMode.light) const SizedBox(width: 17),
                Expanded(
                  child: Semantics(
                    selected: state.themeMode == mode,
                    button: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => state.setTheme(mode),
                      child: Container(
                        height: 99,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 15,
                        ),
                        decoration: BoxDecoration(
                          color: configuredColor(
                            context,
                            Theme.of(context).brightness == Brightness.dark
                                ? 'var(--color-bg-card-2)'
                                : 'var(--color-bg-card)',
                          ),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: state.themeMode == mode
                                ? Theme.of(context).colorScheme.primary
                                : Colors.transparent,
                          ),
                        ),
                        child: Column(
                          children: [
                            _ThemePreview(mode: mode),
                            const Spacer(),
                            Text(
                              t(
                                mode == ThemeMode.system
                                    ? 'app_theme_follow_system'
                                    : mode == ThemeMode.light
                                    ? 'app_theme_light'
                                    : 'app_theme_dark',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                height: 20 / 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 32),
          _PreferenceHeading(t('system_settings'), classic: false),
          const SizedBox(height: 10),
          _SettingsRow(
            title: t('system_language'),
            value: _languageName(state.locale),
            compact: true,
            onTap: () async {
              final language = await _showSettingOptions<String>(
                context,
                title: state.tPreferLocale(
                  'setting2_language_settings',
                  'system_language',
                ),
                selected: state.locale,
                enrichedOptions: _languageOptionsForSheet(),
                options: _languages.entries
                    .map((e) => (e.key, e.value))
                    .toList(),
              );
              if (language == null || language == state.locale) return;
              try {
                await state.changeLanguage(language);
              } catch (error) {
                if (context.mounted) showMessage(context, '$error');
              }
            },
          ),
          const _TimeZoneRow(),
        ],
      ),
    );
  }
}

class _ThemePreview extends StatelessWidget {
  const _ThemePreview({required this.mode});
  final ThemeMode mode;
  @override
  Widget build(BuildContext context) {
    final dark = mode == ThemeMode.dark;
    final auto = mode == ThemeMode.system;
    final color = dark ? const Color(0xff2f3440) : Colors.white;
    return Container(
      width: 60,
      height: 40,
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: auto
            ? const Color(0xff8b929d)
            : dark
            ? const Color(0xff111318)
            : const Color(0xffe7eaf0),
        borderRadius: BorderRadius.circular(4),
      ),
      child: auto
          ? const Stack(
              children: [
                Positioned(
                  left: 4.5,
                  top: 3,
                  child: S86Image(
                    'assets/images/setting2/theme-auto.svg',
                    width: 36,
                    height: 27,
                  ),
                ),
              ],
            )
          : Stack(
              children: [
                Positioned(
                  left: 7,
                  top: 6,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                    ),
                  ),
                ),
                for (final line in [
                  (27.0, 7.0, 19.0, 7.0),
                  (27.0, 16.0, 25.0, 3.0),
                  (7.0, 25.0, 39.0, 7.0),
                ])
                  Positioned(
                    left: line.$1,
                    top: line.$2,
                    child: Container(
                      width: line.$3,
                      height: line.$4,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

Future<List<(String, String, String)>> _availableLanguageOptions(
  BuildContext context, {
  List<(String, String, String)> previousOptions = const [],
}) async {
  final state = AppScope.of(context);
  final language = state.locale;
  List<(String, String, String)> fallback() =>
      previousOptions.map((entry) => (entry.$1, entry.$2, '')).toList();
  try {
    final result = asMap(
      await state.api.get('/violet/api/account/languages/available'),
    );
    if (state.locale != language) return fallback();
    final choices = <(String, String, String)>[];
    final seen = <String>{};
    for (final row in asMaps(result['languages'])) {
      final raw = textValue(row['code']);
      final locale = raw == 'zh-Hans'
          ? 'zh-CN'
          : raw == 'zh-Hant'
          ? 'zh-TW'
          : raw == 'en'
          ? 'en-US'
          : raw;
      if (!_languages.containsKey(locale) || !seen.add(locale)) continue;
      final name = textValue(row['name']);
      choices.add((
        locale,
        name.isEmpty ? _languageName(locale) : name,
        textValue(row['localized_name']),
      ));
    }
    return choices.isEmpty ? fallback() : choices;
  } catch (_) {
    return fallback();
  }
}

Future<T?> _showSettingOptions<T>(
  BuildContext context, {
  required String title,
  required T selected,
  required List<(T, String)> options,
  Future<List<(T, String, String)>>? enrichedOptions,
}) {
  var draft = selected;
  final t = AppScope.of(context).t;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    enableDrag: false,
    backgroundColor: configuredColor(context, 'var(--color-popup-bg)'),
    barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setDraft) => FutureBuilder<List<(T, String, String)>>(
        future: enrichedOptions,
        builder: (context, snapshot) {
          final pending =
              enrichedOptions != null &&
              snapshot.connectionState != ConnectionState.done;
          final rows = snapshot.data?.isNotEmpty == true
              ? snapshot.data!
              : options.map((option) => (option.$1, option.$2, '')).toList();
          final canConfirm =
              !pending && rows.any((option) => option.$1 == draft);
          return SizedBox(
            height: (MediaQuery.sizeOf(context).height - 104).clamp(
              240.0,
              740.0,
            ),
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 50,
                      height: 4,
                      margin: const EdgeInsets.only(top: 10),
                      decoration: BoxDecoration(
                        color: configuredColor(context, 'var(--color-text-4)'),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                    child: Text(
                      title,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                        height: 28 / 20,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final option = rows[index];
                        final described = option.$3.isNotEmpty;
                        return Semantics(
                          checked: draft == option.$1,
                          inMutuallyExclusiveGroup: true,
                          child: InkWell(
                            onTap: pending
                                ? null
                                : () => setDraft(() => draft = option.$1),
                            child: Container(
                              constraints: BoxConstraints(
                                minHeight: described ? 72 : 50,
                              ),
                              padding: described
                                  ? const EdgeInsets.fromLTRB(0, 10, 0, 12)
                                  : EdgeInsets.zero,
                              child: Row(
                                spacing: 16,
                                crossAxisAlignment: described
                                    ? CrossAxisAlignment.start
                                    : CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          option.$2,
                                          style: TextStyle(
                                            fontSize: described ? 18 : 15,
                                            height: described
                                                ? 26 / 18
                                                : 22 / 15,
                                          ),
                                        ),
                                        if (described) ...[
                                          const SizedBox(height: 4),
                                          Text(
                                            option.$3,
                                            style: TextStyle(
                                              fontSize: 14,
                                              height: 20 / 14,
                                              color: configuredColor(
                                                context,
                                                'var(--color-text-2)',
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (draft == option.$1)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        top: described ? 4 : 0,
                                      ),
                                      child: const S86Image(
                                        'assets/images/setting2/selected.svg',
                                        width: 18,
                                        height: 18,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 25),
                    child: Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                backgroundColor:
                                    Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? const Color(0xff181b22)
                                    : const Color(0xfff4f6fa),
                                foregroundColor: Theme.of(
                                  context,
                                ).colorScheme.onSurface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              onPressed: () => Navigator.pop(sheetContext),
                              child: Text(t('cancel')),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              onPressed: canConfirm
                                  ? () => Navigator.pop(sheetContext, draft)
                                  : null,
                              child: Text(t('confirm')),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _TimeZoneRow extends StatefulWidget {
  const _TimeZoneRow();
  @override
  State<_TimeZoneRow> createState() => _TimeZoneRowState();
}

class _TimeZoneRowState extends State<_TimeZoneRow> {
  int _zone = 8;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _zone = p.getInt('s86.timezone') ?? 8);
    });
  }

  @override
  Widget build(BuildContext context) => _SettingsRow(
    title: AppScope.of(context).t('system_time_zone'),
    value: 'UTC${_zone >= 0 ? '+' : ''}$_zone',
    compact: true,
    onTap: () async {
      final zone = await _showSettingOptions<int>(
        context,
        title: AppScope.of(context).t('time_zone'),
        selected: _zone,
        options: [
          for (var i = 12; i >= -12; i--)
            (i, 'UTC ${i >= 0 ? '+' : ''}$i, 00:00'),
        ],
      );
      if (zone == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('s86.timezone', zone);
      if (mounted) setState(() => _zone = zone);
    },
  );
}

class TradeSettingsPage extends StatefulWidget {
  const TradeSettingsPage({super.key, this.embedded = false});
  final bool embedded;
  @override
  State<TradeSettingsPage> createState() => _TradeSettingsPageState();
}

class _TradeSettingsPageState extends State<TradeSettingsPage> {
  bool _batch = true;
  bool _simple = true;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) {
        setState(() {
          _batch = p.getBool('s86.batchClose') ?? true;
          _simple = p.getBool('s86.simpleClose') ?? true;
        });
      }
    });
  }

  Future<void> _save(String key, bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(key, value)) throw StateError('偏好未保存');
      if (mounted) {
        setState(() {
          if (key == 's86.batchClose') _batch = value;
          if (key == 's86.simpleClose') _simple = value;
        });
      }
    } catch (_) {
      // 插件会先改内存缓存，失败后重读持久层，不能让交易读取未保存的新值。
      try {
        await prefs?.reload();
      } catch (_) {
        /* 读取仍失败时保留原界面值并明确提示。 */
      }
      if (mounted) showMessage(context, '偏好未保存，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.t;
    final classic = widget.embedded;
    final accent = configuredColor(context, 'var(--color-theme)');
    final border = configuredColor(context, 'var(--color-border)');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = configuredColor(
      context,
      classic || dark ? 'var(--color-bg-card-2)' : 'var(--color-bg-card)',
    );
    final options = [
      _TradePreferenceOption(
        classic: classic,
        id: 'batch',
        title: t('batch_close_position'),
        descriptions: [t('batch_close_position_desc')],
        value: _batch,
        onTap: _saving ? null : () => _save('s86.batchClose', !_batch),
      ),
      _TradePreferenceOption(
        classic: classic,
        id: 'simple',
        title: t('simple_close_position_setting'),
        descriptions: [
          t('simple_close_position_desc'),
          t('one_click_close_max_deviation_note'),
        ],
        value: _simple,
        onTap: _saving ? null : () => _save('s86.simpleClose', !_simple),
      ),
    ];
    final children = <Widget>[
      _PreferenceHeading(
        classic
            ? t('rise_fall_color')
            : state.tPreferLocale(
                'setting2_rise_fall_color_settings',
                'rise_fall_color',
              ),
        classic: classic,
      ),
      SizedBox(height: classic ? 10 : 9),
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final green in [false, true]) ...[
              if (green) const SizedBox(width: 16),
              Expanded(
                child: _PreferenceChoice(
                  classic: classic,
                  selected: state.greenUp == green,
                  color: cardColor,
                  borderColor: classic ? border : accent,
                  onTap: () => state.setGreenUp(green),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: classic ? 84 : 99),
                    child: Padding(
                      padding: classic
                          ? const EdgeInsets.fromLTRB(17, 15, 17, 12)
                          : const EdgeInsets.fromLTRB(8, 23, 8, 10),
                      child: Column(
                        crossAxisAlignment: classic
                            ? CrossAxisAlignment.start
                            : CrossAxisAlignment.center,
                        children: [
                          Row(
                            mainAxisAlignment: classic
                                ? MainAxisAlignment.start
                                : MainAxisAlignment.center,
                            children: [
                              _RiseChip(
                                classic: classic,
                                color: configuredColor(
                                  context,
                                  green
                                      ? 'var(--market-green)'
                                      : 'var(--market-red)',
                                ),
                                up: true,
                              ),
                              SizedBox(width: classic ? 6 : 4),
                              _RiseChip(
                                classic: classic,
                                color: configuredColor(
                                  context,
                                  green
                                      ? 'var(--market-red)'
                                      : 'var(--market-green)',
                                ),
                                up: false,
                              ),
                            ],
                          ),
                          SizedBox(height: classic ? 10 : 8),
                          Text(
                            t(
                              green
                                  ? 'red_fall_green_rise'
                                  : 'red_rise_green_fall',
                            ),
                            textAlign: classic
                                ? TextAlign.start
                                : TextAlign.center,
                            style: classic
                                ? const TextStyle(
                                    fontSize: 13,
                                    height: 17 / 13,
                                    fontWeight: FontWeight.w500,
                                  )
                                : const TextStyle(
                                    fontSize: 14,
                                    height: 20 / 14,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      SizedBox(height: classic ? 22 : 36),
      _PreferenceHeading(
        classic
            ? t('trading_preference')
            : state.tPreferLocale('setting2_more_settings', 'more'),
        classic: classic,
      ),
      SizedBox(height: classic ? 10 : 20),
      if (classic)
        _ClassicPreferenceGroup(children: options)
      else ...[
        options.first,
        const SizedBox(height: 20),
        options.last,
      ],
      SizedBox(height: classic ? 8 : 20),
      Container(
        constraints: BoxConstraints(minHeight: classic ? 0 : 56),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: classic
              ? const Color(0x1a2d7aff)
              : configuredColor(context, 'var(--color-theme-soft)'),
          borderRadius: BorderRadius.circular(classic ? 12 : 8),
        ),
        child: Text(
          t('simple_close_position_notice'),
          style: TextStyle(color: accent, fontSize: 12, height: 16 / 12),
        ),
      ),
    ];
    if (classic) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    return _SettingsFrame(
      title: state.tPreferLocale(
        'setting2_trade_settings',
        'trading_preference',
      ),
      child: ListView(padding: const EdgeInsets.all(16), children: children),
    );
  }
}

class _PreferenceHeading extends StatelessWidget {
  const _PreferenceHeading(this.title, {required this.classic});
  final String title;
  final bool classic;

  @override
  Widget build(BuildContext context) => Text(
    title,
    style: TextStyle(
      color: configuredColor(
        context,
        classic ? 'var(--color-text-2)' : 'var(--color-text-3)',
      ),
      fontSize: 14,
      height: classic ? 17 / 14 : 20 / 14,
    ),
  );
}

class _PreferenceChoice extends StatelessWidget {
  const _PreferenceChoice({
    required this.classic,
    required this.selected,
    required this.color,
    required this.borderColor,
    required this.onTap,
    required this.child,
  });
  final bool classic, selected;
  final Color color, borderColor;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(classic ? 10 : 8);
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                color: color,
                borderRadius: radius,
                border: Border.all(
                  color: selected ? borderColor : Colors.transparent,
                  width: classic ? .5 : 1,
                ),
                boxShadow: classic
                    ? const [
                        BoxShadow(
                          color: Color(0x05000000),
                          offset: Offset(0, 2),
                          blurRadius: 4,
                        ),
                      ]
                    : null,
              ),
              child: child,
            ),
            if (classic && selected)
              const Positioned(
                top: -6,
                right: -6,
                child: S86Image(
                  'assets/images/profile/select.svg',
                  width: 18,
                  height: 18,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ClassicPreferenceGroup extends StatelessWidget {
  const _ClassicPreferenceGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: configuredColor(context, 'var(--color-bg-card-2)'),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Theme.of(context).dividerColor, width: .5),
    ),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            const Divider(height: .5, thickness: .5, indent: 16, endIndent: 16),
          children[i],
        ],
      ],
    ),
  );
}

class _TradePreferenceOption extends StatelessWidget {
  const _TradePreferenceOption({
    required this.classic,
    required this.id,
    required this.title,
    required this.descriptions,
    required this.value,
    this.onTap,
  });
  final bool classic, value;
  final String id, title;
  final List<String> descriptions;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final heading = Text(
      title,
      style: classic
          ? const TextStyle(
              fontSize: 14,
              height: 19 / 14,
              fontWeight: FontWeight.w500,
            )
          : const TextStyle(
              fontSize: 15,
              height: 22 / 15,
              fontWeight: FontWeight.w400,
            ),
    );
    final descriptionStyle = TextStyle(
      color: configuredColor(context, 'var(--color-text-3)'),
      fontSize: 12,
      height: 16 / 12,
    );
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Duration(milliseconds: classic ? 200 : 300);
    final track = AnimatedContainer(
      duration: duration,
      curve: Curves.ease,
      width: classic ? 46 : 40,
      height: classic ? 28 : 24,
      padding: EdgeInsets.all(classic ? 3 : 2),
      decoration: BoxDecoration(
        color: value
            ? configuredColor(context, 'var(--color-theme)')
            : classic
            ? const Color(0xffe1e4ea)
            : configuredColor(context, 'var(--color-border)'),
        borderRadius: BorderRadius.circular(classic ? 14 : 20),
      ),
      child: AnimatedAlign(
        duration: duration,
        curve: classic ? Curves.ease : const Cubic(.3, 1.05, .4, 1.05),
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: classic ? 22 : 20,
          height: classic ? 22 : 20,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: classic
                ? const [
                    BoxShadow(
                      color: Color(0x1f000000),
                      offset: Offset(0, 1),
                      blurRadius: 2,
                    ),
                  ]
                : const [
                    BoxShadow(
                      color: Color(0x0d000000),
                      offset: Offset(0, 3),
                      blurRadius: 1,
                    ),
                  ],
          ),
        ),
      ),
    );
    Widget toggle(Widget child) => Semantics(
      key: ValueKey('trade-preference-toggle-$id'),
      label: title,
      hint: classic ? descriptions.join('\n') : null,
      toggled: value,
      enabled: onTap != null,
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(onTap: onTap, child: child),
      ),
    );
    if (classic) {
      return toggle(
        Container(
          constraints: const BoxConstraints(minHeight: 75),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    heading,
                    const SizedBox(height: 8),
                    Text(descriptions.join('\n'), style: descriptionStyle),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Padding(padding: const EdgeInsets.only(top: 1), child: track),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: ExcludeSemantics(child: heading)),
            const SizedBox(width: 16),
            toggle(track),
          ],
        ),
        for (final description in descriptions)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Text(description, style: descriptionStyle),
            ),
          ),
      ],
    );
  }
}

class _RiseChip extends StatelessWidget {
  const _RiseChip({
    required this.classic,
    required this.color,
    required this.up,
  });
  final bool classic;
  final Color color;
  final bool up;
  @override
  Widget build(BuildContext context) => Container(
    width: classic ? 30 : 32,
    height: classic ? 30 : 32,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(6),
    ),
    alignment: Alignment.center,
    child: classic
        ? Text(
            up ? '↑' : '↓',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          )
        : RotatedBox(
            quarterTurns: up ? 2 : 0,
            child: const S86Image(
              'assets/images/setting2/trade-arrow.svg',
              width: 20,
              height: 20,
            ),
          ),
  );
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key, this.modern = true});
  final bool modern;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _busy = false;
  int _zone = 8;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) setState(() => _zone = prefs.getInt('s86.timezone') ?? 8);
    });
  }

  Future<void> _editNickname() async {
    if (_busy) return;
    final state = AppScope.of(context);
    final generation = state.api.sessionGeneration;
    final token = state.api.token;
    Future<void> save(String value) async {
      if (!mounted ||
          !identical(AppScope.of(context), state) ||
          generation != state.api.sessionGeneration ||
          token != state.api.token) {
        throw StateError('登录身份已变化，请重试。');
      }
      await state.api.post('/violet/api/user/update/info', {'nickname': value});
      if (!mounted ||
          !identical(AppScope.of(context), state) ||
          generation != state.api.sessionGeneration ||
          token != state.api.token) {
        throw StateError('登录身份已变化，请重试。');
      }
      state.applySavedProfileText('nickname', value);
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: configuredColor(context, 'var(--color-bg-card)'),
      barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _ProfileTextEditor(
        title: state.t('edit_nickname'),
        nickname: true,
        initialValue: textValue(state.user['nickname']),
        onSave: save,
      ),
    );
  }

  Future<void> _editAvatar() async {
    if (_busy) return;
    final state = AppScope.of(context);
    final generation = state.api.sessionGeneration;
    final token = state.api.token;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(state.t('take_photo')),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(state.t('from_album')),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null ||
        !mounted ||
        !identical(AppScope.of(context), state) ||
        generation != state.api.sessionGeneration ||
        token != state.api.token) {
      return;
    }
    XFile? image;
    try {
      image = await ImagePicker().pickImage(
        source: source,
        requestFullMetadata: source != ImageSource.gallery,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 90,
      );
      if (image == null || !mounted) return;
      if (!identical(AppScope.of(context), state) ||
          generation != state.api.sessionGeneration ||
          token != state.api.token) {
        throw StateError('登录身份已变化，请重试。');
      }
      setState(() => _busy = true);
      final url = await uploadImage(
        state,
        image,
        isCancelled: () =>
            !mounted ||
            !identical(AppScope.of(context), state) ||
            generation != state.api.sessionGeneration ||
            token != state.api.token,
      );
      if (!mounted ||
          !identical(AppScope.of(context), state) ||
          generation != state.api.sessionGeneration ||
          token != state.api.token) {
        return;
      }
      await state.api.post('/violet/api/user/update/info', {'avatar': url});
      if (!mounted ||
          !identical(AppScope.of(context), state) ||
          generation != state.api.sessionGeneration ||
          token != state.api.token) {
        return;
      }
      state.applySavedProfileText('avatar', url);
      showMessage(context, state.t('save_successfully'));
    } catch (error) {
      if (mounted) showMessage(context, '$error');
    } finally {
      releaseOwnedImageFile(image);
      if (mounted) setState(() => _busy = false);
    }
  }

  String _openedTime(dynamic value) {
    final raw = num.tryParse(textValue(value));
    if (raw == null || !raw.isFinite || raw <= 0) return '--';
    final millis = raw > 1000000000000 ? raw.toInt() : (raw * 1000).toInt();
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(
      DateTime.fromMillisecondsSinceEpoch(
        millis,
        isUtc: true,
      ).add(Duration(hours: _zone)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final u = state.user;
    final t = state.t;
    if (!state.loggedIn) return const LoginPage();
    final area = textValue(u['tel_area_code']);
    final phone = textValue(u['tel']);
    final areaPrefix = area.isEmpty || !widget.modern
        ? ''
        : '${area.startsWith('+') ? '' : '+'}$area ';
    final rows = <(String, String, String, VoidCallback?)>[
      (
        'nickname',
        t('nickname'),
        textValue(u['nickname']),
        () => widget.modern
            ? _editNickname()
            : openLink(context, '/mine/text?name=nickname'),
      ),
      ('name', t('real_name'), textValue(u['name']), null),
      ('country', t('country'), textValue(u['country']), null),
      (
        'tel',
        t('phone'),
        phone.isEmpty ? '' : '$areaPrefix$phone',
        !widget.modern || phone.isEmpty
            ? () => openLink(context, '/mine/phone')
            : null,
      ),
      (
        'email',
        t('email'),
        textValue(u['email']),
        !widget.modern || textValue(u['email']).isEmpty
            ? () => openLink(context, '/mine/email')
            : null,
      ),
      (
        'identity_type',
        t('card_type'),
        t(
          {
                'ID_CARD': 'id_card',
                'PASSPORT': 'passport',
                'DRIVER_LICENSE': 'driver_license',
              }[u['identity_type']] ??
              '',
        ),
        null,
      ),
      ('identity_value', t('card_num'), textValue(u['identity_value']), null),
      (
        'account_opened_time',
        t('open_account_time'),
        _openedTime(u['account_opened_time']),
        null,
      ),
      (
        'signature',
        t('sign'),
        textValue(u['signature']),
        () => openLink(context, '/mine/text?name=sign'),
      ),
    ];
    final background = configuredColor(context, 'var(--color-bg-card)');
    final card = Column(
      children: [
        for (final (index, row) in rows.indexed)
          _ProfileInfoRow(
            field: row.$1,
            title: row.$2,
            value: row.$3,
            fallback: switch (row.$1) {
              'nickname' => t('click_add_nickname'),
              'signature' => t('click_set_signature'),
              'tel' || 'email' => t('no_bind'),
              _ => '--',
            },
            modern: widget.modern,
            divider: index > 0,
            onTap: row.$4,
          ),
      ],
    );
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: background,
        appBarTheme: theme.appBarTheme.copyWith(backgroundColor: background),
      ),
      child: PageFrame(
        title: t('profile_detail'),
        child: _busy
            ? const LoadingView()
            : ListView(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.modern ? 16 : 14,
                ),
                children: [
                  SizedBox(height: widget.modern ? 40 : 32),
                  Center(
                    child: Semantics(
                      button: true,
                      label: t('modify'),
                      child: InkWell(
                        onTap: _editAvatar,
                        customBorder: const CircleBorder(),
                        child: SizedBox(
                          width: widget.modern ? 74 : 68,
                          height: widget.modern ? 64 : 60,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: widget.modern ? 5 : 4,
                                top: 0,
                                child: ClipOval(
                                  child: S86Image(
                                    textValue(u['avatar']).isEmpty
                                        ? widget.modern
                                              ? 'assets/images/profile2/default-avatar.png'
                                              : Theme.of(context).brightness ==
                                                    Brightness.dark
                                              ? 'assets/images/profile/avatar_dark.svg'
                                              : 'assets/images/profile/avatar.svg'
                                        : textValue(u['avatar']),
                                    width: widget.modern ? 64 : 60,
                                    height: widget.modern ? 64 : 60,
                                    fit: widget.modern
                                        ? BoxFit.cover
                                        : BoxFit.contain,
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 0,
                                bottom: widget.modern ? -2 : 4,
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: widget.modern
                                        ? background
                                        : configuredColor(
                                            context,
                                            'var(--color-bg)',
                                          ),
                                    border: widget.modern
                                        ? Border.all(
                                            color: theme.dividerColor,
                                            width: .5,
                                          )
                                        : null,
                                  ),
                                  alignment: Alignment.center,
                                  child: S86Image(
                                    widget.modern
                                        ? 'assets/images/profile2/camera.svg'
                                        : 'assets/images/profile/camera_icon.svg',
                                    width: 13,
                                    height: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: widget.modern ? 31 : 32),
                  if (widget.modern)
                    card
                  else
                    Material(
                      key: const ValueKey('classic-profile-info-card'),
                      borderRadius: BorderRadius.circular(8),
                      color: configuredColor(context, 'var(--color-bg)'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: card,
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _ProfileInfoRow extends StatelessWidget {
  const _ProfileInfoRow({
    required this.field,
    required this.title,
    required this.value,
    required this.fallback,
    required this.modern,
    required this.divider,
    this.onTap,
  });

  final String field, title, value, fallback;
  final bool modern, divider;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final editable = field == 'nickname' || field == 'signature';
    final empty =
        value.isEmpty || field == 'account_opened_time' && value == '--';
    final placeholder =
        empty &&
        (!modern ||
            editable ||
            const {'country', 'tel', 'email'}.contains(field));
    final valueColor = configuredColor(
      context,
      placeholder
          ? 'var(--color-text-4)'
          : (modern ? 'var(--color-text-2)' : 'var(--color-text-3)'),
    );
    final valueContent = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: modern ? 8 : 12,
      children: [
        Flexible(
          child: Text(
            empty ? fallback : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: modern ? 15 : 12,
              height: modern ? 20 / 15 : 1.5,
              letterSpacing: 0,
              color: valueColor,
            ),
          ),
        ),
        if (editable)
          S86Image(
            modern
                ? 'assets/images/profile2/edit.svg'
                : Theme.of(context).brightness == Brightness.dark
                ? 'assets/images/profile/edit_dark.svg'
                : 'assets/images/profile/edit.svg',
            width: modern ? 20 : 12,
            height: modern ? 20 : 12,
          )
        else if (modern && onTap != null)
          const RotatedBox(
            quarterTurns: 2,
            child: S86Image(
              'assets/images/profile2/chevron-left.svg',
              width: 20,
              height: 20,
            ),
          )
        else if (!modern && empty)
          Icon(
            Icons.chevron_right,
            size: 12,
            color: configuredColor(context, 'var(--color-text-2)'),
          ),
      ],
    );
    final row = Container(
      key: ValueKey('profile-info-$field'),
      constraints: BoxConstraints(minHeight: modern ? 53.2 : 50),
      decoration: !modern && divider
          ? BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: Theme.of(context).dividerColor,
                  width: .5,
                ),
              ),
            )
          : null,
      child: Row(
        spacing: 8,
        children: [
          Flexible(
            child: Text(
              title,
              style: TextStyle(
                fontSize: modern ? 15 : 14,
                height: modern ? 20 / 15 : 1.5,
                letterSpacing: 0,
              ),
            ),
          ),
          Expanded(
            child: modern
                ? valueContent
                : InkWell(
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: valueContent,
                    ),
                  ),
          ),
        ],
      ),
    );
    return modern ? InkWell(onTap: onTap, child: row) : row;
  }
}

class ProfileTextPage extends StatefulWidget {
  const ProfileTextPage({super.key, required this.name});
  final String name;
  @override
  State<ProfileTextPage> createState() => _ProfileTextPageState();
}

class _ProfileTextPageState extends State<ProfileTextPage> {
  int? _owner;
  AppState? _stateOwner;
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.loggedIn) return const LoginPage();
    _owner ??= state.api.sessionGeneration;
    _stateOwner ??= state;
    if (_owner != state.api.sessionGeneration ||
        !identical(_stateOwner, state)) {
      return PageFrame(
        title: '',
        child: EmptyView(message: '登录身份已变化，请返回重试。'),
      );
    }
    final nickname = widget.name == 'nickname';
    final field = nickname ? 'nickname' : 'signature';
    final generation = _owner!;
    return _ProfileTextEditor(
      title: state.t(nickname ? 'edit_nickname' : 'edit_sign'),
      nickname: nickname,
      fullPage: true,
      initialValue: textValue(state.user[field]),
      onSave: (value) async {
        if (!context.mounted ||
            !identical(AppScope.of(context), state) ||
            generation != state.api.sessionGeneration) {
          throw StateError('登录身份已变化，请重试。');
        }
        await state.api.post('/violet/api/user/update/info', {field: value});
        if (!context.mounted ||
            !identical(AppScope.of(context), state) ||
            generation != state.api.sessionGeneration) {
          throw StateError('登录身份已变化，请重试。');
        }
        state.applySavedProfileText(field, value);
      },
    );
  }
}

class _ProfileTextEditor extends StatefulWidget {
  const _ProfileTextEditor({
    required this.title,
    required this.nickname,
    required this.initialValue,
    required this.onSave,
    this.fullPage = false,
  });
  final String title;
  final bool nickname;
  final bool fullPage;
  final String initialValue;
  final Future<void> Function(String) onSave;
  @override
  State<_ProfileTextEditor> createState() => _ProfileTextEditorState();
}

class _ProfileTextEditorState extends State<_ProfileTextEditor> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  bool _saving = false, _invalid = false;
  AppState? _owner;
  int? _ownerGeneration;
  bool get _current =>
      mounted &&
      !_invalid &&
      identical(AppScope.of(context), _owner) &&
      _owner?.api.sessionGeneration == _ownerGeneration;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (_owner != null &&
        (!identical(_owner, app) ||
            _ownerGeneration != app.api.sessionGeneration)) {
      _invalid = true;
      _controller.clear();
    }
    _owner ??= app;
    _ownerGeneration ??= app.api.sessionGeneration;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_current) return;
    final t = AppScope.of(context).t;
    final rawValue = _controller.text;
    final value = widget.nickname && !widget.fullPage
        ? rawValue.trim()
        : rawValue;
    if (widget.nickname && value.trim().isEmpty) {
      showMessage(context, t('save_valid_tip_1'));
      return;
    }
    if (widget.nickname && !RegExp(r'^[a-zA-Z0-9\s]+$').hasMatch(value)) {
      showMessage(context, t('save_valid_tip_2'));
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.onSave(value);
      if (!mounted) return;
      if (_current && (ModalRoute.of(context)?.isCurrent ?? true)) {
        Navigator.pop(context);
        showMessage(context, t('save_successfully'));
      }
    } catch (error) {
      if (!mounted) return;
      if (_current && (ModalRoute.of(context)?.isCurrent ?? true)) {
        showMessage(context, '$error');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    if (!_current) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('登录身份已变化，请重新打开编辑页面。'),
              TextButton(
                onPressed: () => Navigator.maybePop(context),
                child: Text(t('cancel')),
              ),
            ],
          ),
        ),
      );
    }
    final popup = widget.nickname && !widget.fullPage;
    final limit = widget.nickname ? 24 : 500;
    final textColor = configuredColor(context, 'var(--color-text)');
    final hintColor = configuredColor(context, 'var(--color-text-4)');
    final brand = configuredColor(context, 'var(--color-theme)');
    final field = Container(
      key: const ValueKey('profile-text-field-surface'),
      height: widget.nickname ? 48 : null,
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: widget.nickname ? 0 : 10,
      ),
      decoration: BoxDecoration(
        color: configuredColor(
          context,
          popup ? 'var(--color-popup-bg)' : 'var(--color-bg)',
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: widget.nickname
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.end,
        spacing: popup ? 18 : 5,
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              autofocus: popup,
              readOnly: _saving,
              maxLength: limit,
              maxLines: widget.nickname ? 1 : 5,
              style: TextStyle(
                fontSize: popup ? 15 : 14,
                height: 1.5,
                letterSpacing: 0,
                color: textColor,
              ),
              decoration: const InputDecoration(
                filled: false,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                counterText: '',
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: !popup && widget.nickname ? 10 : 0),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (_, value, _) => Text(
                '${value.text.characters.length}/$limit',
                style: TextStyle(
                  color: hintColor,
                  fontSize: popup ? 15 : 12,
                  height: 1.5,
                  letterSpacing: 0,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (!popup) {
      final theme = Theme.of(context);
      final background = configuredColor(context, 'var(--color-bg-card)');
      return Theme(
        data: theme.copyWith(
          scaffoldBackgroundColor: background,
          appBarTheme: theme.appBarTheme.copyWith(backgroundColor: background),
        ),
        child: PageFrame(
          title: widget.title,
          actions: [
            TextButton(
              onPressed: _saving ? null : _save,
              style: TextButton.styleFrom(
                foregroundColor: brand,
                textStyle: const TextStyle(
                  fontFamily: 'packages/s86_app/SourceHanSansCN',
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                ),
              ),
              child: Text(t(_saving ? 'loading' : 'save')),
            ),
          ],
          child: ListView(
            padding: const EdgeInsets.fromLTRB(15, 28, 15, 24),
            children: [
              field,
              if (widget.nickname)
                Padding(
                  padding: const EdgeInsets.fromLTRB(17, 9, 17, 0),
                  child: Text(
                    t('edit_nickname_tip'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: configuredColor(context, 'var(--color-text-3)'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: 443,
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 50,
                          height: 4,
                          margin: const EdgeInsets.only(top: 10, bottom: 16),
                          decoration: BoxDecoration(
                            color: configuredColor(
                              context,
                              'var(--color-bg-3)',
                            ),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          widget.title,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w500,
                            height: 1.2,
                          ),
                        ),
                      ),
                      const SizedBox(height: 27),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: field,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(
                          '${t('save_valid_tip_1')}，${t('save_valid_tip_2')}',
                          style: TextStyle(
                            color: hintColor,
                            fontSize: 12,
                            height: 1.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 208),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: TextButton(
                                  onPressed: _saving
                                      ? null
                                      : () => Navigator.pop(context),
                                  style: TextButton.styleFrom(
                                    backgroundColor: configuredColor(
                                      context,
                                      'var(--color-bg-2)',
                                    ),
                                    foregroundColor: configuredColor(
                                      context,
                                      'var(--color-text-2)',
                                    ),
                                    textStyle: const TextStyle(
                                      fontFamily:
                                          'packages/s86_app/SourceHanSansCN',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: Text(t('cancel')),
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: SizedBox(
                                height: 48,
                                child: FilledButton(
                                  style: FilledButton.styleFrom(
                                    textStyle: const TextStyle(
                                      fontFamily:
                                          'packages/s86_app/SourceHanSansCN',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  onPressed: _saving ? null : _save,
                                  child: Text(
                                    t(_saving ? 'loading' : 'confirm'),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AccountPage extends StatefulWidget {
  const AccountPage({super.key, this.modern = true});
  final bool modern;
  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  ({Object token, bool reset})? _pendingAction;
  bool get _busy => _pendingAction != null;
  bool _loading = false;
  String? _loadError;
  AppState? _readOwner;
  int? _readGeneration;
  int _readVersion = 0;
  final Set<String> _collapsed = {};
  String? _selection;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (_readGeneration != app.api.sessionGeneration) {
      _readGeneration = app.api.sessionGeneration;
      _readVersion++;
      _loading = false;
      _loadError = null;
      if (_pendingAction?.reset == true) _pendingAction = null;
    }
    if (!identical(_readOwner, app)) {
      _readOwner = app;
      _readVersion++;
      _loading = false;
      _loadError = null;
      _pendingAction = null;
      _collapsed.clear();
      final generation = app.api.sessionGeneration;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            identical(AppScope.of(context), app) &&
            app.api.sessionGeneration == generation) {
          _refresh();
        }
      });
    }
    final selection = _key(app.account);
    if (_selection != selection) {
      _selection = selection;
      _collapsed.clear();
    }
  }

  String _key(Map<String, dynamic> a) =>
      '${a['platform']}:${a['type']}:${a['id']}';

  Future<void> _refresh() async {
    if (_loading || _busy) return;
    final app = AppScope.of(context),
        generation = AppScope.of(context).api.sessionGeneration,
        request = ++_readVersion;
    if (!app.loggedIn) return;
    bool current() =>
        mounted &&
        identical(AppScope.of(context), app) &&
        app.api.sessionGeneration == generation &&
        request == _readVersion;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      await app.refreshUser(allowMissingAccount: true);
    } catch (error) {
      if (current()) setState(() => _loadError = '$error');
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  Future<void> _action(
    Map<String, dynamic> account, {
    bool reset = false,
  }) async {
    if (_busy) return;
    final state = AppScope.of(context);
    final owner = state.api.sessionGeneration;
    final userId = state.api.userId;
    final t = state.t;
    final accountLabel = switch (textValue(account['type'])) {
      '0' || '4' => t('real_account'),
      '1' => t('simulation_account'),
      '2' => t('binary_option_account'),
      _ => textValue(account['label'], t('account')),
    };
    final message = reset
        ? t('reset_account_tip')
        : t('switch_account_tip', args: {'account': accountLabel});
    Widget confirmation(BuildContext dialogContext) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            S86Image(
              reset
                  ? 'assets/images/authentication2/result-rejected.svg'
                  : 'assets/images/profile/account-manage2/switch-modal.png',
              width: reset ? 80 : 110,
              height: reset ? 80 : 110,
            ),
            const SizedBox(height: 20),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, height: 1.5),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: reset
                            ? configuredColor(context, 'var(--color-bg-2)')
                            : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => Navigator.pop(dialogContext, false),
                      child: Text(state.t(reset ? 'cancel' : 'switch_later')),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => Navigator.pop(dialogContext, true),
                      child: Text(state.t(reset ? 'confirm' : 'switch_now')),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    final popupColor = configuredColor(context, 'var(--color-popup-bg)');
    bool? yes;
    if (widget.modern) {
      yes = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: popupColor,
        barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: confirmation,
      );
    } else {
      yes = await _classicConfirmation(context, reset: reset, message: message);
    }
    if (yes != true ||
        !mounted ||
        _busy ||
        !identical(AppScope.of(context), state) ||
        owner != state.api.sessionGeneration) {
      return;
    }
    final request = Object();
    bool sameAction() =>
        mounted &&
        identical(AppScope.of(context), state) &&
        identical(_pendingAction?.token, request);
    bool current() {
      if (!sameAction()) return false;
      final generation = state.api.sessionGeneration;
      if (generation == owner) return true;
      final session = state.api.session;
      return !reset &&
          generation == owner + 2 &&
          state.api.userId == userId &&
          textValue(session['transaction_account']) ==
              textValue(account['id']) &&
          textValue(session['transaction_account_type']) ==
              textValue(account['type']) &&
          textValue(session['transaction_platform']).toUpperCase() ==
              textValue(account['platform']).toUpperCase();
    }

    setState(() => _pendingAction = (token: request, reset: reset));
    try {
      if (reset) {
        await state.api.post('/violet/api/transaction/accounts/reset', {
          'account_id': account['id'],
          'account_platform': account['platform'],
        });
        if (!current()) return;
        await state.refreshUser();
        if (mounted && current()) showMessage(context, t('reset_success'));
      } else {
        await state.switchAccount(account);
      }
      if (current()) setState(_collapsed.clear);
    } catch (e) {
      if (mounted && current()) showMessage(context, '$e');
    } finally {
      if (sameAction()) setState(() => _pendingAction = null);
    }
  }

  Future<bool?> _classicConfirmation(
    BuildContext context, {
    required bool reset,
    required String message,
  }) {
    final t = AppScope.of(context).t;
    final muted = configuredColor(context, 'var(--color-text-3)');
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final border = configuredColor(context, 'var(--color-border)');
    return showDialog<bool>(
      context: context,
      barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 24),
        constraints: BoxConstraints.tightFor(width: reset ? 273 : 298),
        backgroundColor: configuredColor(context, 'var(--color-bg-card-2)'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: SingleChildScrollView(
          child: reset
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      constraints: const BoxConstraints(minHeight: 154),
                      padding: const EdgeInsets.fromLTRB(19, 23, 19, 16),
                      child: Column(
                        children: [
                          Text(
                            t('alarm'),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            message,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              height: 20 / 14,
                              color: secondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(color: border, height: 1),
                    SizedBox(
                      height: 45,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: muted,
                              ),
                              onPressed: () =>
                                  Navigator.pop(dialogContext, false),
                              child: Text(t('cancel')),
                            ),
                          ),
                          VerticalDivider(color: border, width: 1),
                          Expanded(
                            child: TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, true),
                              child: Text(t('confirm')),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Container(
                  constraints: const BoxConstraints(minHeight: 270),
                  padding: const EdgeInsets.fromLTRB(20, 3, 20, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const S86Image(
                        'assets/images/profile/account_switch_popup.png',
                        width: 108,
                        height: 98,
                      ),
                      const SizedBox(height: 2),
                      SizedBox(
                        width: 235,
                        child: Text(
                          message,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            height: 20 / 14,
                            color: secondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 48),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(115, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: const StadiumBorder(),
                        ),
                        onPressed: () => Navigator.pop(dialogContext, true),
                        child: Text(t('switch_now')),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: muted),
                        onPressed: () => Navigator.pop(dialogContext, false),
                        child: Text(t('switch_later')),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.t;
    if (!state.loggedIn) return const LoginPage();
    final accounts = state.accounts
        .where((a) => textValue(a['type']) != '3')
        .toList();
    bool isCurrent(Map<String, dynamic> a) =>
        textValue(a['id']) == textValue(state.account['id']) &&
        textValue(a['type']) == textValue(state.account['type']) &&
        textValue(a['platform']) == textValue(state.account['platform']);
    final current = accounts.where(isCurrent).toList(),
        others = accounts.where((a) => !isCurrent(a)).toList();
    final page = PageFrame(
      title: t('account_manage'),
      child: _busy || _loading
          ? const LoadingView()
          : _loadError != null
          ? ErrorView(message: _loadError!, onRetry: _refresh)
          : accounts.isEmpty
          ? RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [SizedBox(height: 300, child: EmptyView())],
              ),
            )
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  16,
                  widget.modern ? 18 : 16,
                  16,
                  52,
                ),
                children: [
                  if (current.isNotEmpty) ...[
                    Text(
                      t('current_account'),
                      style: TextStyle(
                        fontSize: widget.modern ? 16 : 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: widget.modern ? 12 : 10),
                    for (final a in current)
                      _card(context, {...a, ...state.account}, true),
                  ],
                  if (others.isNotEmpty) ...[
                    if (current.isNotEmpty)
                      SizedBox(height: widget.modern ? 26 : 22),
                    Text(
                      t('other_account'),
                      style: TextStyle(
                        fontSize: widget.modern ? 16 : 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: widget.modern ? 12 : 10),
                    for (final a in others) _card(context, a, false),
                  ],
                ],
              ),
            ),
    );
    if (widget.modern) return page;
    final theme = Theme.of(context);
    final background = configuredColor(context, 'var(--color-bg-2)');
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: background,
        appBarTheme: theme.appBarTheme.copyWith(backgroundColor: background),
      ),
      child: page,
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> a, bool selected) {
    final state = AppScope.of(context), t = AppScope.of(context).t;
    final modern = widget.modern;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final theme = Theme.of(context).colorScheme;
    final border = configuredColor(context, 'var(--color-border)');
    final textMuted = configuredColor(context, 'var(--color-text-3)');
    final demo = textValue(a['type']) == '1';
    final real = ['0', '4'].contains(textValue(a['type']));
    final active = [true, 1, '1'].contains(a['is_active']);
    final terminalCustomer =
        state.user['mt5_terminal_customer'] == true ||
        textValue(state.account['trading_channel']) == '2';
    final status = real && !active
        ? t(modern ? 'account_reviewing' : 'under_review')
        : t(
            (switch ((real, demo)) {
                  (true, _) => {
                    '0': 'normal',
                    '1': 'disable',
                    '2': 'deregistered',
                    '3': 'blacklist',
                  },
                  (_, true) => {'0': 'normal'},
                  _ => const <String, String>{},
                })[textValue(a['status'])] ??
                '--',
          );
    final statusColor = textValue(a['status']) == '0' && (!real || active)
        ? modern
              ? const Color(0xff23b96b)
              : configuredColor(context, 'var(--color-success)')
        : textValue(a['status']) == '1' || (real && !active)
        ? const Color(0xfff1851b)
        : configuredColor(context, 'var(--color-danger)');
    String amount(dynamic raw) {
      final value = num.tryParse(textValue(raw));
      return value == null || !value.isFinite
          ? '--'
          : NumberFormat('#,##0.00').format(value);
    }

    final level = textValue(a['margin_level']);
    final margin = level.isEmpty
        ? '--'
        : level.contains('%')
        ? level
        : '$level%';
    final open = selected != _collapsed.contains(_key(a));
    final metrics = [
      (t(demo ? 'simulation_funds' : 'balance'), amount(a['balance'])),
      (t('net_worth'), amount(a['equity'])),
      if (!demo) (t('margin_level'), margin),
    ];
    final bg = !modern && dark
        ? const Color(0xff212229)
        : configuredColor(
            context,
            modern && selected ? 'var(--color-bg-2)' : 'var(--color-bg-card-2)',
          );
    final inner = !modern && dark
        ? const Color(0xff212329)
        : configuredColor(
            context,
            modern && selected
                ? 'var(--color-bg-card-2)'
                : 'var(--color-bg-card)',
          );
    final id = textValue(a['id'], '--');
    final icon = modern && (real || demo)
        ? 'assets/images/profile/account-manage2/${demo ? 'account-demo.png' : 'account-real.png'}'
        : textValue(a['icon']);
    final hasPrimaryAction = selected && (real || demo && !terminalCustomer);
    final primaryAction = SizedBox(
      width: double.infinity,
      height: modern ? 40 : 34,
      child: FilledButton(
        style: FilledButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: TextStyle(
            fontFamily: 'packages/s86_app/SourceHanSansCN',
            fontSize: modern ? 13 : 12,
          ),
        ),
        onPressed: () => demo
            ? _action(a, reset: true)
            : openLink(context, '/mine/wallet/diposit'),
        child: Text(t(demo ? 'reset_account' : 'charge')),
      ),
    );
    Widget classicAction(String label, {required bool reset}) {
      final color = reset ? const Color(0xfff1851b) : theme.primary;
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _action(a, reset: reset),
        child: Container(
          constraints: const BoxConstraints(minWidth: 46, minHeight: 20),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              S86Image(
                'assets/images/profile/${reset ? 'account_reset.svg' : 'account_switch.svg'}',
                width: 12,
                height: 12,
              ),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: color),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      key: ValueKey('account-${_key(a)}'),
      margin: EdgeInsets.only(bottom: modern ? 12 : 8),
      padding: modern
          ? const EdgeInsets.all(16)
          : const EdgeInsets.fromLTRB(13, 15, 13, 16),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: !modern && selected ? theme.primary : border),
        borderRadius: BorderRadius.circular(modern ? 24 : 12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              S86Image(icon, width: modern ? 38 : 34, height: modern ? 38 : 34),
              SizedBox(width: modern ? 10 : 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: modern
                                ? 128
                                : selected
                                ? double.infinity
                                : 96,
                          ),
                          child: Text(
                            textValue(a['label']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              height: 20 / 14,
                            ),
                          ),
                        ),
                        if (textValue(asMap(a['trader_info'])['level_alias'])
                            case final alias when alias.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: theme.primary.withValues(alpha: .1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              alias,
                              style: TextStyle(
                                color: theme.primary,
                                fontSize: modern ? 10 : 11,
                                height: 1.7,
                              ),
                            ),
                          ),
                        if (!modern && !selected)
                          classicAction(t('switch_account'), reset: false),
                        if (!modern && !selected && demo && !terminalCustomer)
                          classicAction(t('reset'), reset: true),
                      ],
                    ),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: id));
                        showMessage(context, t('copy_success'));
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                modern ? id : '${t('account')} $id',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: textMuted,
                                ),
                              ),
                              SizedBox(width: modern ? 5 : 6),
                              S86Image(
                                'assets/images/profile/account_copy.svg',
                                width: 12,
                                height: 12,
                                color: modern ? textMuted : null,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: modern ? 42 : 46,
                  maxWidth: 96,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(modern ? 6 : 10),
                  ),
                  child: Text(
                    status,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: statusColor,
                      fontSize: modern ? 11 : 12,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < metrics.length; i++) ...[
                if (i > 0) const SizedBox(width: 9),
                Expanded(
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 52),
                    padding: const EdgeInsets.fromLTRB(8, 7, 8, 6),
                    decoration: BoxDecoration(
                      color: inner,
                      border: modern
                          ? null
                          : Border.all(color: border, width: .5),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          metrics[i].$1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: modern ? 11 : 12,
                            height: modern ? 16 / 11 : 16 / 12,
                            color: textMuted,
                          ),
                        ),
                        SizedBox(height: modern ? 3 : 4),
                        Text(
                          metrics[i].$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 18 / 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (!modern && hasPrimaryAction) ...[
            const SizedBox(height: 20),
            primaryAction,
          ],
          SizedBox(height: modern ? 14 : 17),
          Semantics(
            button: true,
            expanded: open,
            child: InkWell(
              onTap: () => setState(() {
                final key = _key(a);
                if (!_collapsed.add(key)) _collapsed.remove(key);
              }),
              child: SizedBox(
                height: modern ? 28 : 20,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      t('margin_detail'),
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (modern)
                      RotatedBox(
                        quarterTurns: open ? 2 : 0,
                        child: S86Image(
                          'assets/images/positionmanager/position_chevron.svg',
                          width: 14,
                          height: 14,
                          color: textMuted,
                        ),
                      )
                    else
                      Icon(
                        open
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 14,
                        color: textMuted,
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (open)
            for (final row in [
              ('free_margin', amount(a['margin_free'])),
              ('currency_type', textValue(a['currency'], '--')),
              ('used_margin', amount(a['margin_used'])),
              ('margin_level', margin),
            ])
              Padding(
                padding: EdgeInsets.only(top: modern ? 8 : 7),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        t(row.$1),
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).textTheme.bodySmall?.color,
                        ),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        row.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: modern ? 13 : 14),
                      ),
                    ),
                  ],
                ),
              ),
          if (textValue(a['trading_channel']) == '2')
            Mt5TerminalAccessCard(account: a, compact: true),
          if (modern && (hasPrimaryAction || !selected)) ...[
            const SizedBox(height: 16),
            Divider(height: 1, color: border),
            SizedBox(height: selected ? 16 : 12),
            if (hasPrimaryAction)
              primaryAction
            else
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: configuredColor(
                          context,
                          'var(--color-bg-card)',
                        ),
                        side: BorderSide.none,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        minimumSize: const Size(0, 36),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      onPressed: () => _action(a),
                      icon: const S86Image(
                        'assets/images/profile/account_switch.svg',
                        width: 14,
                        height: 14,
                      ),
                      label: Text(
                        t('switch_account'),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  if (demo && !terminalCustomer) ...[
                    const SizedBox(width: 24),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: configuredColor(
                            context,
                            'var(--color-bg-card)',
                          ),
                          side: BorderSide.none,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: const Size(0, 36),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        onPressed: () => _action(a, reset: true),
                        icon: const S86Image(
                          'assets/images/market2/refresh.svg',
                          width: 14,
                          height: 14,
                        ),
                        label: Text(
                          t('reset'),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
          ],
        ],
      ),
    );
  }
}

class SecurityPage extends StatelessWidget {
  const SecurityPage({super.key, this.modern = true});
  final bool modern;
  @override
  Widget build(BuildContext context) {
    if (!modern) return const _ClassicSecurityPage();
    final state = AppScope.of(context);
    final t = state.t;
    final user = state.user;
    if (!state.loggedIn) return const LoginPage();
    final fundSet = [true, 1, '1'].contains(user['funds_password_status']);
    final modify = state.tPreferLocale('setting2_go_modify', 'modify');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rows = <(String, String, bool, String)>[
      (
        'phone',
        t('bind_mobile'),
        [true, 1, '1'].contains(user['tel_bind_status']),
        '/mine/phone',
      ),
      (
        'email',
        t('bind_email'),
        [true, 1, '1'].contains(user['email_bind_status']),
        '/mine/email',
      ),
      (
        'password',
        state.tPreferLocale(
          'setting2_modify_login_password',
          'set_login_password',
        ),
        false,
        '/mine/verifyPassword2',
      ),
      (
        'password',
        state.tPreferLocale(
          'setting2_fund_password_settings',
          'set_sum_password',
        ),
        false,
        fundSet ? '/mine/fundPassword2/reset' : '/mine/fundPassword2',
      ),
    ];
    return _SettingsFrame(
      title: t('account_security'),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 42, 16, 32),
        children: [
          const S86Image(
            'assets/images/profile/security.svg',
            width: 123,
            height: 96,
          ),
          const SizedBox(height: 14),
          Text(
            t('account_security_tip'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: configuredColor(context, 'var(--color-text-3)'),
              fontSize: 12,
              height: 14 / 12,
            ),
          ),
          const SizedBox(height: 45),
          for (final row in rows)
            SizedBox(
              height: 58,
              child: Row(
                children: [
                  S86Image(
                    'assets/images/setting2/${row.$1}.svg',
                    width: 20,
                    height: 20,
                    color: dark ? const Color(0xffeeece7) : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      row.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, height: 20 / 14),
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 64,
                    height: 26,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(64, 26),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        disabledBackgroundColor: configuredColor(
                          context,
                          dark ? 'var(--color-bg-card-2)' : 'var(--color-bg-2)',
                        ),
                        disabledForegroundColor: configuredColor(
                          context,
                          dark ? 'var(--color-text-3)' : 'var(--color-text-4)',
                        ),
                        textStyle: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(
                              fontSize: 12,
                              height: 18 / 12,
                              fontWeight: FontWeight.w500,
                            ),
                        shape: const StadiumBorder(),
                      ),
                      onPressed: row.$3
                          ? null
                          : () => openLink(context, row.$4),
                      child: Text(
                        row.$3
                            ? t('finished')
                            : row.$4 == '/mine/verifyPassword2' ||
                                  row.$4 == '/mine/fundPassword2/reset'
                            ? modify
                            : t('to_complete'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

const _languages = <String, String>{
  'zh-CN': '简体中文',
  'zh-TW': '繁體中文',
  'en-US': 'English',
  'vi-VN': 'Tiếng Việt',
  'th-TH': 'ไทย',
  'id-ID': 'Bahasa Indonesia',
  'ms-MY': 'Bahasa Melayu',
  'ja-JP': '日本語',
  'ko-KR': '한국어',
  'fr-FR': 'Français',
  'de-DE': 'Deutsch',
  'es-ES': 'Español',
  'it-IT': 'Italiano',
  'pt-BR': 'Português (Brasil)',
  'pt-PT': 'Português',
  'ru-RU': 'Русский',
  'ar-SA': 'العربية',
  'hi-IN': 'हिन्दी',
  'fil-PH': 'Filipino',
  'si-LK': 'සිංහල',
  'nl-NL': 'Nederlands',
  'fi-FI': 'Suomi',
  'nb-NO': 'Norsk',
  'da-DK': 'Dansk',
  'sv-SE': 'Svenska',
  'pl-PL': 'Polski',
  'cs-CZ': 'Čeština',
  'sk-SK': 'Slovenčina',
  'hu-HU': 'Magyar',
  'ro-RO': 'Română',
  'bg-BG': 'Български',
  'hr-HR': 'Hrvatski',
  'uk-UA': 'Українська',
  'tr-TR': 'Türkçe',
  'el-GR': 'Ελληνικά',
};
String _languageName(String locale) => _languages[locale] ?? locale;

class LanguagePage extends StatefulWidget {
  const LanguagePage({super.key});
  @override
  State<LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends State<LanguagePage> {
  List<(String, String, String)> _options = [];
  String? _locale;
  AppState? _stateOwner;
  int _request = 0;
  bool _loading = true, _switching = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (!identical(_stateOwner, state)) {
      _stateOwner = state;
      _options = [];
      _locale = null;
      _loading = true;
    }
    final locale = state.locale;
    if (_locale != locale) {
      _locale = locale;
      _options = _options.map((e) => (e.$1, e.$2, '')).toList();
      _load();
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    final options = await _availableLanguageOptions(
      context,
      previousOptions: _options,
    );
    if (!mounted || request != _request) return;
    setState(() {
      _options = options.isEmpty
          ? _languages.entries.map((e) => (e.key, e.value, '')).toList()
          : options;
      _loading = false;
    });
  }

  Future<void> _select(String locale) async {
    if (_switching || AppScope.of(context).locale == locale) return;
    setState(() => _switching = true);
    try {
      await AppScope.of(context).changeLanguage(locale);
    } catch (e) {
      if (mounted) showMessage(context, '$e');
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return PageFrame(
      title: state.t('system_language'),
      child: _loading && _options.isEmpty
          ? const Padding(
              padding: EdgeInsets.only(top: 32),
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: [
                for (final option in _options)
                  Semantics(
                    selected: state.locale == option.$1,
                    button: true,
                    child: InkWell(
                      onTap: _switching ? null : () => _select(option.$1),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 72),
                        padding: const EdgeInsets.fromLTRB(0, 10, 0, 12),
                        child: Row(
                          spacing: 16,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                spacing: 4,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    option.$2,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      height: 26 / 18,
                                    ),
                                  ),
                                  if (option.$3.isNotEmpty)
                                    Text(
                                      option.$3,
                                      style: TextStyle(
                                        fontSize: 14,
                                        height: 20 / 14,
                                        color: configuredColor(
                                          context,
                                          'var(--color-text-2)',
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (state.locale == option.$1)
                              const S86Image(
                                'assets/images/setting2/language-selected.svg',
                                width: 24,
                                height: 26,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class SecurityActionPage extends StatefulWidget {
  const SecurityActionPage({
    super.key,
    required this.path,
    this.passwordType,
    this.recoverFund = false,
    this.initialContact = '',
    this.initialDialCode = '+86',
    this.initialVerification = false,
  });
  final String initialContact, initialDialCode;
  final bool initialVerification;
  final String path;
  final String? passwordType;
  final bool recoverFund;
  @override
  State<SecurityActionPage> createState() => _SecurityActionPageState();
}

class _SecurityActionPageState extends State<SecurityActionPage> {
  final _form = GlobalKey<FormState>();
  final _contact = TextEditingController(),
      _code = TextEditingController(),
      _old = TextEditingController(),
      _password = TextEditingController(),
      _confirm = TextEditingController();
  bool _busy = false,
      _visible = false,
      _confirmVisible = false,
      _sent = false,
      _verified = false,
      _complete = false;
  String? _oldHash, _loginPasswordFeedback;
  IdentityCodeReceipt? _fundReceipt;
  ({String code, int isGoogleJwt})? _fundCode;
  bool _oldVisible = false;
  bool _autoCodeRequested = false;
  bool _phoneCountrySelected = false;
  String _dial = '+86';
  Map<String, dynamic> _country = defaultPhoneCountry;
  int _stage = 0, _countdown = 0, _revision = 0;
  int? _owner;
  AppState? _stateOwner;
  Timer? _timer;
  bool get _phone => widget.path.contains('phone');
  bool get _email => widget.path.contains('email');
  bool get _binding => _phone || _email;
  bool get _fund =>
      widget.passwordType == 'fund' ||
      widget.path.contains('fundPassword') ||
      widget.path.contains('assestpwd');
  LoginPasswordPolicy get _passwordPolicy =>
      LoginPasswordPolicy.fromUser(AppScope.of(context).user);
  bool get _modern =>
      widget.path.contains('2') ||
      (_fund &&
          !_hasFund &&
          AppScope.of(context).runtime.clientVariant == 'modern');
  bool get _hasFund =>
      !widget.recoverFund &&
      [
        true,
        1,
        '1',
      ].contains(AppScope.of(context).user['funds_password_status']);
  bool get _needsCode => _binding || (_fund && !_hasFund);
  bool get _modernLoginPassword => _modern && !_fund && !_binding;
  bool get _emailTarget {
    if (_binding) return _email;
    final u = AppScope.of(context).user;
    final hasPhone =
        [true, 1, '1'].contains(u['tel_bind_status']) &&
        textValue(u['tel']).isNotEmpty;
    final hasEmail =
        [true, 1, '1'].contains(u['email_bind_status']) &&
        textValue(u['email']).isNotEmpty;
    return hasEmail && (textValue(u['country']) != 'CN' || !hasPhone);
  }

  String get _target => _binding
      ? _contact.text.trim()
      : textValue(AppScope.of(context).user[_emailTarget ? 'email' : 'tel']);
  String get _titleKey => _phone
      ? 'phone_num_bind'
      : _email
      ? 'email_bind'
      : _fund
      ? 'setting2_fund_password_settings'
      : 'reset_password';
  @override
  void initState() {
    super.initState();
    _contact.text = widget.initialContact;
    _dial = widget.initialDialCode;
    if (_dial != '+86') {
      _phoneCountrySelected = true;
      _country = {'key': primaryPhoneRegion(_dial) ?? '', 'code': _dial};
    }
    if (widget.initialVerification &&
        _binding &&
        widget.initialContact.isNotEmpty) {
      _stage = 1;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final generation = state.api.sessionGeneration;
    final changed = _owner != generation || !identical(_stateOwner, state);
    if (_owner != null && changed) {
      _clearVerification();
      for (final c in [_contact, _old, _password, _confirm]) {
        c.clear();
      }
      _busy = false;
      _stage = 0;
      _complete = false;
      _oldHash = null;
      _loginPasswordFeedback = null;
      _autoCodeRequested = false;
      _phoneCountrySelected = false;
      _country = defaultPhoneCountry;
      _dial = '+86';
    }
    _owner = generation;
    _stateOwner = state;
    if (_phone &&
        _stage == 0 &&
        !_phoneCountrySelected &&
        !_busy &&
        _contact.text.isEmpty) {
      final customer = _customerPhoneCountry(state);
      if (customer != null) {
        _country = customer;
        _dial = textValue(customer['code']);
      } else if (changed) {
        _loadBindingCountry(state, generation, _revision);
      }
    }
    if (!_complete &&
        ((_fund && !_hasFund) || (_binding && _stage == 1)) &&
        !_autoCodeRequested &&
        _target.isNotEmpty) {
      _autoCodeRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _send();
      });
    }
  }

  Map<String, dynamic>? _customerPhoneCountry(AppState state) {
    if (!state.loggedIn) return null;
    final key = textValue(state.user['country']).trim().toUpperCase();
    final savedDial = phoneCountryDialCode(state.user['tel_area_code']);
    final dial = savedDial.isEmpty ? phoneRegionDialCode(key) : savedDial;
    if (dial == null) return null;
    final region = phoneRegionDialCode(key) != null
        ? key
        : primaryPhoneRegion(dial);
    if (region == null) return null;
    return {
      if (region == 'CN') ...defaultPhoneCountry,
      'key': region,
      'code': dial,
    };
  }

  Future<void> _loadBindingCountry(
    AppState state,
    int generation,
    int revision,
  ) async {
    final language = state.api.locale;
    final country = await PhoneCountryPreferences(
      state.api,
    ).preferred(useIp: _modern);
    if (country == null ||
        !_current(generation, revision) ||
        language != state.api.locale ||
        _phoneCountrySelected ||
        _stage != 0 ||
        _busy ||
        _contact.text.isNotEmpty ||
        _customerPhoneCountry(state) != null) {
      return;
    }
    setState(() {
      _country = country;
      _dial = textValue(country['code'], '+86');
    });
  }

  void _clearVerification() {
    _revision++;
    _timer?.cancel();
    _timer = null;
    _sent = false;
    _verified = false;
    _code.clear();
    _fundReceipt?.firebase?.cancel();
    _fundReceipt = null;
    _fundCode = null;
    _countdown = 0;
  }

  bool _current(int owner, int revision) =>
      mounted &&
      identical(_stateOwner, AppScope.of(context)) &&
      _owner == owner &&
      AppScope.of(context).api.sessionGeneration == owner &&
      _revision == revision;
  @override
  void dispose() {
    _timer?.cancel();
    _fundReceipt?.firebase?.cancel();
    _fundCode = null;
    for (final c in [_contact, _code, _old, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || _complete || _countdown > 0) return;
    final state = AppScope.of(context),
        owner = state.api.sessionGeneration,
        revision = _revision;
    setState(() => _busy = true);
    try {
      if (!_binding) {
        final receipt = await sendFundVerification(
          context,
          email: _emailTarget ? _target : null,
          phone: _target,
          dialCode: textValue(state.user['tel_area_code'], '+86'),
          country: textValue(state.user['country'], 'CN'),
          isCurrent: () => _current(owner, revision),
        );
        if (receipt == null) return;
        if (!mounted || !_current(owner, revision)) {
          receipt.firebase?.cancel();
          return;
        }
        _fundReceipt?.firebase?.cancel();
        _fundReceipt = receipt;
        _fundCode = null;
      } else {
        final captcha = await showS86Captcha(context);
        if (captcha == null || !mounted || !_current(owner, revision)) return;
        await state.api.post('/violet/api/user/send_vcode', {
          ...captcha,
          'code_type': _phone ? 3 : 9,
          if (_phone) ...{'tel': _target, 'tel_area_code': _dial},
          if (_email) 'email': _target.toLowerCase(),
        });
        if (!mounted || !_current(owner, revision)) return;
      }
      setState(() {
        _sent = true;
        _countdown = 60;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!_current(owner, revision) || _countdown <= 1) {
          timer.cancel();
          if (mounted) setState(() => _countdown = 0);
        } else {
          setState(() => _countdown--);
        }
      });
    } catch (e) {
      if (mounted && _current(owner, revision)) showMessage(context, '$e');
    } finally {
      if (_current(owner, revision)) setState(() => _busy = false);
    }
  }

  bool _validFund(String value) {
    if (!RegExp(r'^\d{6}$').hasMatch(value)) return false;
    final deltas = [
      for (var i = 1; i < value.length; i++)
        value.codeUnitAt(i) - value.codeUnitAt(i - 1),
    ];
    return !deltas.every((v) => v == 1) && !deltas.every((v) => v == -1);
  }

  Future<void> _nextContact() async {
    if (_busy) return;
    if (_modern) {
      final error = _contactError(_contact.text);
      if (error != null) {
        showMessage(context, error);
        return;
      }
    } else if (!_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _clearVerification();
      _stage = 1;
    });
    await _send();
  }

  void _cancel() {
    setState(() {
      _clearVerification();
      _stage = 0;
      _complete = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.maybePop(context);
    });
  }

  void _back() {
    if (_binding && _stage == 1 && !_complete) {
      setState(() {
        _clearVerification();
        _stage = 0;
        _busy = false;
      });
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> _submit() async {
    if (_busy || _complete) return;
    final state = AppScope.of(context), t = AppScope.of(context).t;
    if (_modernLoginPassword) {
      final errors = _form.currentState!.validateGranularly();
      if (errors.isNotEmpty) {
        setState(() {
          final formatError = t(_passwordPolicy.errorKey);
          _loginPasswordFeedback = errors
              .map((field) => field.errorText)
              .where((message) => message != formatError)
              .firstOrNull;
        });
        return;
      }
    } else if (!_form.currentState!.validate()) {
      return;
    }
    final owner = state.api.sessionGeneration, revision = _revision;
    final line = state.api.accessLineGeneration;
    final receiptLine = _fundReceipt?.lineGeneration;
    bool ownsCodeLine() =>
        receiptLine == null ||
        (receiptLine == state.api.accessLineGeneration &&
            ModalRoute.isCurrentOf(context) != false);
    final hadFund = _hasFund;
    final contact = _email ? _target.toLowerCase() : _target;
    final areaCode = _dial;
    if (_needsCode && !_verified && !_sent) {
      showMessage(context, t('retrieveS86.sendCodeFirst'));
      return;
    }
    if (!ownsCodeLine()) {
      showMessage(context, t('retrieveS86.sendCodeFirst'));
      return;
    }
    setState(() {
      _busy = true;
      _loginPasswordFeedback = null;
    });
    try {
      if (!_modern && !_binding && (!_fund || _hasFund) && _oldHash == null) {
        final hash = state.api.hashPassword(_old.text);
        final checked = asMap(
          await state.api.post(
            _fund
                ? '/violet/api/user/check_funds_password_same'
                : '/violet/api/user/check_password_same',
            {'old_password': hash},
          ),
        );
        if (!mounted || !_current(owner, revision)) return;
        if (![true, 1, '1'].contains(checked['is'])) {
          throw StateError(t('old_password_error'));
        }
        setState(() {
          _oldHash = hash;
          _old.clear();
        });
        return;
      }
      if (_fund && !_hasFund && !_verified) {
        final verified =
            _fundCode ??
            (_fundReceipt == null
                ? (code: _code.text.trim(), isGoogleJwt: 0)
                : await _fundReceipt!.verify(
                    _code.text.trim(),
                    target: _fundReceipt!.target,
                    generation: owner,
                    lineGeneration: line,
                  ));
        if (!_current(owner, revision) || !ownsCodeLine()) return;
        _fundCode = verified;
        await state.api.post('/violet/api/user/validate/code', {
          'type': _emailTarget ? '2' : '1',
          'code': verified.code,
          'code_type': 7,
        });
        if (!_current(owner, revision) || !ownsCodeLine()) return;
        setState(() {
          _verified = true;
          _stage = 2;
        });
        return;
      }
      if (_binding) {
        await state.api.post(
          _phone ? '/violet/api/user/bind_tel' : '/violet/api/user/bind_email',
          {
            'code': _code.text.trim(),
            if (_phone) ...{'tel': contact, 'area_code': areaCode},
            if (_email) 'email': contact,
          },
        );
      } else {
        final existing = !_fund || _hasFund;
        final oldPassword = _oldHash ?? state.api.hashPassword(_old.text);
        if (existing && _oldHash == null) {
          final checked = asMap(
            await state.api.post(
              _fund
                  ? '/violet/api/user/check_funds_password_same'
                  : '/violet/api/user/check_password_same',
              {'old_password': oldPassword},
            ),
          );
          if (!mounted || !_current(owner, revision)) return;
          if (![true, 1, '1'].contains(checked['is'])) {
            throw StateError(t('old_password_error'));
          }
        }
        if (!_current(owner, revision) || !ownsCodeLine()) return;
        await state.api.post(
          _fund
              ? existing
                    ? '/violet/api/user/update/funds_password'
                    : '/violet/api/user/set/funds_password'
              : '/violet/api/user/update_password',
          {
            if (existing) 'old_password': oldPassword,
            'new_password': state.api.hashPassword(_password.text),
            'confirm_password': state.api.hashPassword(_confirm.text),
            if (_fund && !existing) ...{
              'code': _fundCode?.code ?? _code.text.trim(),
              'is_google_jwt': _fundCode?.isGoogleJwt ?? 0,
            },
          },
        );
        if (!mounted || !_current(owner, revision)) return;
        if (!_fund) {
          await state.logout();
          if (!mounted) return;
          Navigator.pushReplacementNamed(
            context,
            _modern
                ? '/common2?returnPath=%2Fmine%2Flogin2'
                : '/common?returnPath=%2Fmine%2Flogin',
          );
          return;
        }
      }
      if (!mounted || !_current(owner, revision)) return;
      _complete = true;
      _timer?.cancel();
      state.applySavedUserFields({
        if (_phone) ...{
          'tel': contact,
          'tel_area_code': areaCode,
          'tel_bind_status': 1,
        },
        if (_email) ...{'email': contact, 'email_bind_status': 1},
        if (_fund) 'funds_password_status': 1,
      });
      if (_binding) {
        if (_modern) {
          Navigator.pushReplacementNamed(
            context,
            '/mine/bind-success2?contactType=${_email ? 'email' : 'tel'}',
          );
        } else {
          _finishBinding(context);
        }
      } else {
        Navigator.pushReplacementNamed(
          context,
          '${_modern ? '/common2' : '/common'}?type=fund&action=${hadFund ? 'update' : 'set'}',
        );
      }
    } catch (e) {
      if (!mounted || !_current(owner, revision)) return;
      if (_modernLoginPassword) {
        setState(
          () => _loginPasswordFeedback = e is StateError ? e.message : '$e',
        );
      } else {
        showMessage(context, '$e');
      }
    } finally {
      if (_current(owner, revision)) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() async {
    final state = AppScope.of(context);
    if ([true, 1, '1'].contains(state.user['tel_bind_status']) &&
        ![true, 1, '1'].contains(state.user['email_bind_status'])) {
      final owner = state.api.sessionGeneration, revision = _revision;
      final contact = await showAccountSafetySheet(
        context,
        title: 'account_security',
        options: const [
          (
            icon: 'tel',
            label: 'bind_mobile',
            action: 'bind',
            destination: null,
          ),
          (
            icon: 'email',
            label: 'bind_email',
            action: 'go_bind',
            destination: '/mine/email',
          ),
        ],
      );
      if (contact != null && mounted && _current(owner, revision)) {
        await openLink(context, contact);
      }
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        settings: RouteSettings(
          name: _fund
              ? null
              : _modern
              ? '/mine/login2/retrieve'
              : '/mine/login/retrieve',
        ),
        builder: (_) => _fund
            ? SecurityActionPage(path: '/mine/fundPassword2', recoverFund: true)
            : PasswordRecoveryPage(
                variant: _modern
                    ? LoginPageVariant.modern
                    : LoginPageVariant.classic,
              ),
      ),
    );
  }

  Future<void> _showCodeHelp() async {
    final owner = _owner!, revision = _revision;
    if (_modern) {
      await showVerificationCodeHelp(
        context,
        email: _emailTarget,
        isCurrent: () => _current(owner, revision),
      );
      return;
    }
    final t = AppScope.of(context).t;
    final service = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                t(
                  _emailTarget
                      ? 'newRegister.checkEmailSupportTip'
                      : 'newRegister.checkPhoneAndSpam',
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => Navigator.pop(sheet, true),
                child: Text(t('connect_us')),
              ),
            ],
          ),
        ),
      ),
    );
    if (service == true && mounted && _current(owner, revision)) {
      await openLink(context, '/mine/service');
    }
  }

  InputDecoration _decoration(String hint, {Widget? suffix}) => InputDecoration(
    hintText: hint,
    filled: true,
    fillColor: configuredColor(context, 'var(--color-bg-card)'),
    contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: Theme.of(context).dividerColor),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: Theme.of(context).dividerColor),
    ),
    suffixIcon: suffix,
  );

  String? _contactError(String? input) {
    final t = AppScope.of(context).t;
    final value = input?.trim() ?? '';
    if (_phone) {
      if (value.isEmpty) return t('input_phone_number');
      return isValidMobileNumber(value, textValue(_country['key']))
          ? null
          : t('phone_error');
    }
    if (_modern && value.isEmpty) return t('please_input_email');
    return RegExp(r'^[\w-]+@(?:[\w-]+\.)+[\w-]{2,4}$').hasMatch(value)
        ? null
        : t('email_error');
  }

  Future<void> _selectBindingCountry() async {
    final owner = _owner, revision = _revision;
    final country = await showCountryPicker(
      context,
      selected: _modern || !identical(_country, defaultPhoneCountry)
          ? _country
          : null,
      rememberSelection: true,
      mode: _modern ? CountryPickerMode.dial : CountryPickerMode.classic,
    );
    if (country == null ||
        !mounted ||
        owner == null ||
        !_current(owner, revision)) {
      return;
    }
    setState(() {
      _clearVerification();
      _phoneCountrySelected = true;
      _country = country;
      _dial = textValue(country['code']);
    });
  }

  Widget _bindingContactInput() {
    final t = AppScope.of(context).t;
    final muted = configuredColor(context, 'var(--color-text-3)');
    final hint = t(_phone ? 'phone' : 'please_input_email');
    final flag = textValue(_country['flag_url']);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_phone) ...[
          SizedBox(
            width: 76,
            height: _modern ? 46 : 48,
            child: TextButton(
              style: _modern
                  ? TextButton.styleFrom(
                      padding: const EdgeInsets.fromLTRB(14, 0, 3, 0),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: configuredColor(
                        context,
                        'var(--color-text)',
                      ),
                    )
                  : null,
              onPressed: _busy ? null : _selectBindingCountry,
              child: Row(
                children: [
                  if (flag.isNotEmpty) ...[
                    ClipOval(
                      child: S86Image(
                        flag,
                        width: 16,
                        height: 16,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      _dial.replaceFirst('+', ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, height: 20 / 14),
                    ),
                  ),
                  const Icon(Icons.keyboard_arrow_down, size: 16),
                ],
              ),
            ),
          ),
          if (!_modern) const SizedBox(width: 4),
        ],
        Expanded(
          child: TextFormField(
            key: const ValueKey('security-contact'),
            controller: _contact,
            enabled: !_busy,
            style: const TextStyle(fontSize: 15, height: 20 / 15),
            keyboardType: _phone
                ? TextInputType.phone
                : TextInputType.emailAddress,
            autofillHints: _phone
                ? const [AutofillHints.telephoneNumberNational]
                : const [AutofillHints.email],
            decoration: _modern
                ? InputDecoration(
                    hintText: hint,
                    hintStyle: TextStyle(color: muted, fontSize: 15),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 15,
                      vertical: 13,
                    ),
                  )
                : _decoration(hint),
            onChanged: (_) => setState(_clearVerification),
            onFieldSubmitted: (_) => _nextContact(),
            validator: _modern ? null : _contactError,
          ),
        ),
      ],
    );
    return _modern
        ? Container(
            height: 48,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: configuredColor(context, 'var(--color-bg-card)'),
              border: Border.all(
                color: configuredColor(context, 'var(--color-border)'),
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: row,
          )
        : row;
  }

  TextStyle _verificationHintStyle() => TextStyle(
    color: configuredColor(context, 'var(--color-text-3)'),
    fontSize: 12,
    height: 18 / 12,
  );

  Widget _verificationResend(String label) {
    final muted = configuredColor(context, 'var(--color-text-3)');
    return Center(
      child: TextButton(
        style: _modern
            ? TextButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                foregroundColor: muted,
                disabledForegroundColor: muted,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontFamily: 'packages/s86_app/SourceHanSansCN',
                  fontSize: 14,
                  height: 20 / 14,
                ),
              )
            : null,
        onPressed: _busy || _countdown > 0 ? null : _send,
        child: _modern
            ? Text.rich(
                TextSpan(
                  text: label,
                  children: [
                    if (_countdown > 0)
                      TextSpan(
                        text: ' (${_countdown}s)',
                        style: TextStyle(
                          color: configuredColor(
                            context,
                            'var(--color-success)',
                          ),
                        ),
                      ),
                  ],
                ),
              )
            : Text('$label${_countdown > 0 ? ' ($_countdown s)' : ''}'),
      ),
    );
  }

  Widget _passwordField(
    TextEditingController controller,
    String hint, {
    bool confirm = false,
    bool old = false,
  }) => TextFormField(
    key: ValueKey(
      old
          ? 'security-old'
          : confirm
          ? 'security-confirm'
          : 'security-password',
    ),
    controller: controller,
    enabled: !_busy,
    obscureText: old
        ? (_fund || _modern || !_oldVisible)
        : !(confirm ? _confirmVisible : _visible),
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: _fund ? TextInputType.number : TextInputType.visiblePassword,
    style: TextStyle(
      fontSize: 15 * (_modern && _fund ? _fundScale : 1),
      height: _modern && _fund ? 20 / 15 : null,
    ),
    inputFormatters: _fund
        ? [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ]
        : old
        ? null
        : _passwordPolicy.formatters,
    onChanged: (_) => setState(() => _loginPasswordFeedback = null),
    autovalidateMode: _modernLoginPassword
        ? AutovalidateMode.onUserInteractionIfError
        : null,
    errorBuilder: _modernLoginPassword
        ? (_, _) => const SizedBox.shrink()
        : null,
    decoration:
        _decoration(
          hint,
          suffix: old
              ? (!_modern && !_fund
                    ? IconButton(
                        onPressed: () =>
                            setState(() => _oldVisible = !_oldVisible),
                        icon: Icon(
                          _oldVisible
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 20,
                        ),
                      )
                    : null)
              : IconButton(
                  tooltip: AppScope.of(context).t(
                    (confirm ? _confirmVisible : _visible)
                        ? 'register2.hidePassword'
                        : 'register2.showPassword',
                  ),
                  onPressed: () => setState(() {
                    if (confirm) {
                      _confirmVisible = !_confirmVisible;
                    } else {
                      _visible = !_visible;
                    }
                  }),
                  icon: Icon(
                    (confirm ? _confirmVisible : _visible)
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 20,
                  ),
                ),
        ).copyWith(
          isDense: _modern && _fund,
          constraints: _modern && _fund
              ? BoxConstraints(minHeight: 48 * _fundScale)
              : null,
          contentPadding: _modern && _fund
              ? EdgeInsets.symmetric(
                  horizontal: 14 * _fundScale,
                  vertical: 12 * _fundScale,
                )
              : null,
          suffixIconConstraints: _modern && _fund
              ? BoxConstraints(
                  minWidth: 44 * _fundScale,
                  minHeight: 44 * _fundScale,
                )
              : null,
        ),
    validator: (v) => old
        ? ((v?.isNotEmpty == true &&
                  (!_fund || RegExp(r'^\d{6}$').hasMatch(v!)))
              ? null
              : hint)
        : confirm
        ? ((v?.isNotEmpty == true && v == _password.text)
              ? null
              : AppScope.of(context).t('sum_password_not_same'))
        : (_fund ? _validFund(v ?? '') : _passwordPolicy.accepts(v ?? ''))
        ? null
        : AppScope.of(
            context,
          ).t(_fund ? 'use_non_consecutive' : _passwordPolicy.errorKey),
  );

  double get _fundScale => MediaQuery.sizeOf(context).width / 390;

  Widget _modernFundForm() {
    final state = AppScope.of(context);
    final t = state.t, scale = _fundScale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _hasFund
              ? state.tPreferLocale(
                  'setting2_reset_fund_password',
                  'setting2_fund_password_settings',
                )
              : t('set_sum_password'),
          style: TextStyle(
            fontSize: 24 * scale,
            height: 34 / 24,
            fontWeight: FontWeight.w400,
          ),
        ),
        if (!_hasFund) ...[
          SizedBox(height: 3 * scale),
          Text(
            t('set_sum_password_tip'),
            style: TextStyle(
              fontSize: 12 * scale,
              height: 17 / 12,
              color: configuredColor(context, 'var(--color-text-3)'),
            ),
          ),
        ],
        SizedBox(height: 27 * scale),
        if (_hasFund) ...[
          _passwordField(_old, t('input_old_password'), old: true),
          SizedBox(height: 8 * scale),
        ],
        _passwordField(
          _password,
          t(_hasFund ? 'new_password_input' : 'sum_password_input'),
        ),
        SizedBox(height: 8 * scale),
        _passwordField(
          _confirm,
          t(_hasFund ? 'confirm_password_input' : 'sum_password_confirm'),
          confirm: true,
        ),
        SizedBox(height: 16 * scale),
        Row(
          children: [
            Icon(
              Icons.check,
              key: const ValueKey('fund-rule-status'),
              size: 16 * scale,
              color: configuredColor(
                context,
                _validFund(_password.text)
                    ? 'var(--color-success)'
                    : 'var(--color-text-3)',
              ),
            ),
            SizedBox(width: 8 * scale),
            Expanded(
              child: Text(
                t('non_repeating_consecutive_numbers'),
                style: TextStyle(
                  fontSize: 12 * scale,
                  height: 2,
                  color: configuredColor(context, 'var(--color-text-3)'),
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: 40 * scale),
        SizedBox(
          width: double.infinity,
          height: 48 * scale,
          child: FilledButton(
            style: FilledButton.styleFrom(
              textStyle: TextStyle(
                fontSize: 14 * scale,
                fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8 * scale),
              ),
            ),
            onPressed: _busy ? null : _submit,
            child: Text(
              t(
                _busy
                    ? 'loading'
                    : _hasFund
                    ? 'next'
                    : 'confirm_other',
              ),
            ),
          ),
        ),
        if (_hasFund) ...[
          SizedBox(height: 16 * scale),
          Center(
            child: TextButton(
              onPressed: _busy ? null : _forgot,
              child: Text(t('forget_the_password')),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), t = AppScope.of(context).t;
    if (!state.loggedIn) return const LoginPage();
    final verification = _needsCode && (!_binding || _stage == 1) && !_verified;
    final automaticCode = _fundReceipt?.canVerifyWithoutCode == true;
    final oldStep =
        !_modern && !_binding && (!_fund || _hasFund) && _oldHash == null;
    final showPasswords = !_binding && !verification && !oldStep;
    final dedicatedFundPage =
        widget.path.startsWith('/mine/fundPassword2') && showPasswords;
    return PopScope(
      canPop: !(_binding && _stage == 1 && !_complete),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Theme(
        data: dedicatedFundPage
            ? Theme.of(context).copyWith(
                appBarTheme: Theme.of(
                  context,
                ).appBarTheme.copyWith(toolbarHeight: 60 * _fundScale),
              )
            : Theme.of(context),
        child: PageFrame(
          title: '',
          actions: [TextButton(onPressed: _cancel, child: Text(t('cancel')))],
          child: SingleChildScrollView(
            padding: dedicatedFundPage
                ? EdgeInsets.fromLTRB(
                    16 * _fundScale,
                    10 * _fundScale,
                    16 * _fundScale,
                    24 * _fundScale,
                  )
                : EdgeInsets.fromLTRB(16, _modern ? 10 : 5, 16, 24),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_complete) ...[
                    const SizedBox(height: 40),
                    const Center(
                      child: Icon(
                        Icons.check_circle_outline,
                        color: Color(0xff23b96b),
                        size: 76,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Center(
                      child: Text(
                        t(
                          _phone
                              ? 'phone_num_bind_success'
                              : 'email_bind_success',
                        ),
                        style: const TextStyle(fontSize: 24),
                      ),
                    ),
                    const SizedBox(height: 32),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: FilledButton(
                        onPressed: () => Navigator.maybePop(context),
                        child: Text(t('confirm')),
                      ),
                    ),
                  ] else if (_modern && _fund && showPasswords) ...[
                    _modernFundForm(),
                  ] else ...[
                    Text(
                      t(
                        oldStep
                            ? 'check_your_pwd'
                            : verification
                            ? _emailTarget
                                  ? 'email_verification'
                                  : 'mobile_verification'
                            : _titleKey,
                      ),
                      style: TextStyle(
                        fontSize: _modern ? 24 : 22,
                        fontWeight: _modern ? FontWeight.w400 : FontWeight.w700,
                        height: 34 / 24,
                      ),
                    ),
                    if (!_binding && !_fund && showPasswords)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          t('login2.resetPasswordHint'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    if (_modern && verification && !automaticCode)
                      Text(
                        t(
                          _emailTarget
                              ? 'verification_code_sent_to_email'
                              : 'verification_code_sent_to_mobile',
                        ),
                        style: _verificationHintStyle(),
                      ),
                    SizedBox(
                      height: verification
                          ? 29
                          : _modern
                          ? 25
                          : 40,
                    ),
                    if (_binding && _stage == 0) _bindingContactInput(),
                    if (verification) ...[
                      Text(
                        t('verify_phone_or_email_to'),
                        style: _modern
                            ? _verificationHintStyle()
                            : Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _emailTarget
                            ? _target
                            : '(${(_binding ? _dial : textValue(state.user['tel_area_code'], '+86')).replaceFirst('+', '')}) ${_target.length > 5 ? '${_target.substring(0, 2)}****${_target.substring(_target.length - 3)}' : _target}',
                        style: const TextStyle(fontSize: 16, height: 24 / 16),
                      ),
                      const SizedBox(height: 15),
                      if (automaticCode)
                        Text(t('verification_success'))
                      else
                        VerificationCodeBoxes(
                          key: const ValueKey('security-code'),
                          controller: _code,
                          enabled: !_busy,
                          hint: t(
                            _emailTarget
                                ? 'please_input_email_verify_code'
                                : 'please_input_phone_verify_code',
                          ),
                          showInsertionPoint: _modern,
                          onChanged: (_) => setState(() => _fundCode = null),
                        ),
                      if (_modern) const SizedBox(height: 2),
                      _verificationResend(t('verify_code_send_again')),
                    ],
                    if (oldStep) ...[
                      _passwordField(_old, t('input_old_password'), old: true),
                      const SizedBox(height: 36),
                    ],
                    if (showPasswords) ...[
                      if (_modern && (!_fund || _hasFund)) ...[
                        _passwordField(
                          _old,
                          t('input_old_password'),
                          old: true,
                        ),
                        const SizedBox(height: 12),
                      ],
                      _passwordField(_password, t('new_password_input')),
                      const SizedBox(height: 12),
                      _passwordField(
                        _confirm,
                        t('confirm_password_input'),
                        confirm: true,
                      ),
                      const SizedBox(height: 18),
                      if (_fund)
                        Text(
                          t('use_non_consecutive'),
                          style: Theme.of(context).textTheme.bodySmall,
                        )
                      else
                        for (final check in _passwordPolicy.checklist(
                          _password.text,
                        ))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.check,
                                  size: 14,
                                  color: check.$2
                                      ? const Color(0xff23b96b)
                                      : Theme.of(context).disabledColor,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    t(check.$1),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      if (_loginPasswordFeedback case final message?)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            message,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                          ),
                        ),
                    ],
                    SizedBox(height: _modern && verification ? 14 : 24),
                    SizedBox(
                      width: double.infinity,
                      height: _modernLoginPassword ? null : 48,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: _modernLoginPassword
                              ? const Size(0, 48)
                              : null,
                          textStyle: _modern
                              ? const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                )
                              : null,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              _modern ? 8 : 999,
                            ),
                          ),
                        ),
                        onPressed:
                            _busy ||
                                verification &&
                                    !automaticCode &&
                                    _code.text.length != 6
                            ? null
                            : (_binding && _stage == 0
                                  ? _nextContact
                                  : _submit),
                        child: Text(
                          t(
                            _busy
                                ? (_modern && verification
                                      ? 'verifying'
                                      : 'loading')
                                : _modern && verification && _binding
                                ? 'confirm_other'
                                : oldStep ||
                                      _binding && _stage == 0 ||
                                      showPasswords && !_fund
                                ? 'next'
                                : 'confirm',
                          ),
                        ),
                      ),
                    ),
                    if (verification) ...[
                      if (_modern) const SizedBox(height: 3),
                      Center(
                        child: TextButton(
                          style: _modern
                              ? TextButton.styleFrom(
                                  minimumSize: const Size(132, 44),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    height: 20 / 14,
                                  ),
                                )
                              : null,
                          onPressed: _showCodeHelp,
                          child: Text(t('verification_code_not_received')),
                        ),
                      ),
                    ],
                    if (showPasswords || oldStep)
                      Center(
                        child: TextButton(
                          onPressed: _busy ? null : _forgot,
                          child: Text(t('forget_the_password')),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Mt5TerminalPasswordPage extends StatefulWidget {
  const Mt5TerminalPasswordPage({
    super.key,
    required this.accountId,
    this.passwordType = 'main',
  });
  final String accountId, passwordType;
  @override
  State<Mt5TerminalPasswordPage> createState() =>
      _Mt5TerminalPasswordPageState();
}

class _Mt5TerminalPasswordPageState extends State<Mt5TerminalPasswordPage> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController(),
      _confirm = TextEditingController(),
      _code = TextEditingController();
  late String _type = widget.passwordType == 'investor' ? 'investor' : 'main';
  bool _busy = false, _visible = false, _saved = false;
  bool _checkingAccount = false;
  String? _accountError;
  int _countdown = 0;
  int? _owner;
  AppState? _stateOwner;
  Timer? _timer;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final owner = state.api.sessionGeneration;
    final changed = _owner != owner || !identical(_stateOwner, state);
    if (_owner != null && changed) {
      _timer?.cancel();
      _password.clear();
      _confirm.clear();
      _code.clear();
      _countdown = 0;
      _busy = false;
      _saved = false;
    }
    _owner = owner;
    _stateOwner = state;
    if (changed) {
      _accountError = null;
      _checkingAccount =
          state.loggedIn && _accountId != null && _listedAccount == null;
      if (state.loggedIn) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_current(owner, state)) _checkAccount(owner, state);
        });
      }
    }
  }

  bool _current(int owner, AppState state) =>
      mounted &&
      identical(state, AppScope.of(context)) &&
      _owner == owner &&
      AppScope.of(context).api.sessionGeneration == owner;
  int? get _accountId => int.tryParse(widget.accountId.trim());
  Map<String, dynamic>? get _listedAccount => AppScope.of(context).accounts
      .where(
        (a) =>
            _accountId != null &&
            int.tryParse(textValue(a['id'])) == _accountId,
      )
      .firstOrNull;
  Map<String, dynamic>? get _account =>
      textValue(_listedAccount?['trading_channel']) == '2'
      ? _listedAccount
      : null;

  Future<void> _checkAccount(int owner, AppState state) async {
    if (_checkingAccount) {
      try {
        await state.refreshUser(allowMissingAccount: true);
      } catch (error) {
        if (_current(owner, state)) {
          setState(() {
            _checkingAccount = false;
            _accountError = '$error';
          });
        }
        return;
      }
    }
    if (!mounted || !_current(owner, state)) return;
    if (_checkingAccount) setState(() => _checkingAccount = false);
    if (_account == null &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        Navigator.canPop(context)) {
      showMessage(context, state.t('mt5Terminal.notTerminalAccount'));
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in [_password, _confirm, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy || _countdown > 0 || _account == null) return;
    final state = AppScope.of(context),
        owner = AppScope.of(context).api.sessionGeneration;
    setState(() => _busy = true);
    try {
      final captcha = await showS86Captcha(context);
      if (captcha == null || !mounted || !_current(owner, state)) return;
      await state.api.post('/violet/api/user/send_vcode', {
        ...captcha,
        'code_type': 4,
      });
      if (!mounted || !_current(owner, state)) return;
      setState(() => _countdown = 60);
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!_current(owner, state) || _countdown <= 1) {
          timer.cancel();
          if (mounted) setState(() => _countdown = 0);
        } else {
          setState(() => _countdown--);
        }
      });
    } catch (e) {
      if (mounted && _current(owner, state)) showMessage(context, '$e');
    } finally {
      if (_current(owner, state)) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy ||
        _saved ||
        _account == null ||
        !_form.currentState!.validate()) {
      return;
    }
    final state = AppScope.of(context),
        owner = AppScope.of(context).api.sessionGeneration;
    setState(() => _busy = true);
    try {
      // MT5 终端接口接收原始密码。
      await state.api.post('/violet/api/user/set/mt5_terminal_password', {
        'account_id': _accountId,
        'password_type': _type,
        'new_password': _password.text,
        'confirm_password': _confirm.text,
        'code': _code.text,
      });
      if (!mounted || !_current(owner, state)) return;
      setState(() => _saved = true);
      _timer?.cancel();
      _password.clear();
      _confirm.clear();
      _code.clear();
      showMessage(context, state.t('mt5Terminal.passwordSaved'));
      if (ModalRoute.of(context)?.isCurrent != false) {
        unawaited(Navigator.maybePop(context));
      }
      unawaited(
        state.refreshUser(allowMissingAccount: true).catchError((Object _) {}),
      );
    } catch (e) {
      if (mounted && _current(owner, state)) showMessage(context, '$e');
    } finally {
      if (_current(owner, state)) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), t = AppScope.of(context).t;
    if (!state.loggedIn) return const LoginPage();
    final policy = LoginPasswordPolicy.mt5;
    if (_saved) {
      return PageFrame(
        title: t('mt5Terminal.passwordTitle'),
        child: EmptyView(message: t('mt5Terminal.passwordSaved')),
      );
    }
    if (_checkingAccount || _accountError != null) {
      return PageFrame(
        title: t('mt5Terminal.passwordTitle'),
        child: _checkingAccount
            ? const LoadingView()
            : ErrorView(
                message: _accountError!,
                onRetry: () {
                  setState(() {
                    _checkingAccount = true;
                    _accountError = null;
                  });
                  _checkAccount(state.api.sessionGeneration, state);
                },
              ),
      );
    }
    if (_account == null) {
      return PageFrame(
        title: t('mt5Terminal.passwordTitle'),
        child: EmptyView(message: t('mt5Terminal.notTerminalAccount')),
      );
    }
    return PageFrame(
      title: t('mt5Terminal.passwordTitle'),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${t('mt5Terminal.login')}：$_accountId',
            style: TextStyle(
              fontSize: 14,
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: .8),
            ),
          ),
          const SizedBox(height: 12),
          RadioGroup<String>(
            groupValue: _type,
            onChanged: (type) {
              if (type != null && !_busy) setState(() => _type = type);
            },
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final (type, label) in [
                  ('main', 'mt5Terminal.mainPassword'),
                  ('investor', 'mt5Terminal.investorPassword'),
                ])
                  InkWell(
                    onTap: _busy ? null : () => setState(() => _type = type),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: Radio<String>(
                            value: type,
                            enabled: !_busy,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(child: Text(t(label))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Form(
            key: _form,
            child: Column(
              children: [
                TextFormField(
                  key: const ValueKey('mt5-password'),
                  controller: _password,
                  enabled: !_busy,
                  obscureText: !_visible,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLength: 16,
                  decoration: InputDecoration(
                    hintText: t('mt5Terminal.newPassword'),
                    counterText: '',
                    errorMaxLines: 5,
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _visible = !_visible),
                      icon: Icon(
                        _visible
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (v) =>
                      policy.accepts(v ?? '') ? null : t(policy.errorKey),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('mt5-confirm'),
                  controller: _confirm,
                  enabled: !_busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLength: 16,
                  decoration: InputDecoration(
                    hintText: t('mt5Terminal.confirmPassword'),
                    counterText: '',
                  ),
                  validator: (v) =>
                      v == _password.text ? null : t('sum_password_not_same'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('mt5-code'),
                  controller: _code,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(8),
                  ],
                  decoration: InputDecoration(
                    hintText: t('mt5Terminal.code'),
                    suffixIcon: TextButton(
                      onPressed: _busy || _countdown > 0 ? null : _send,
                      child: Text(
                        _countdown > 0
                            ? '${_countdown}s'
                            : t('get_verification_code'),
                      ),
                    ),
                  ),
                  validator: (v) =>
                      v?.isNotEmpty == true ? null : t('mt5Terminal.code'),
                ),
                const SizedBox(height: 10),
                Text(
                  t(policy.errorKey),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Text(
                  t('mt5Terminal.codeHint'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(t(_busy ? 'loading' : 'confirm')),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ClassicSettingsPage extends StatelessWidget {
  const _ClassicSettingsPage();
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), t = AppScope.of(context).t;
    Widget group(List<Widget> rows) => Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: configuredColor(context, 'var(--color-bg-card-2)'),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          for (final (index, row) in rows.indexed)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 17, 0),
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: index == rows.length - 1
                      ? null
                      : Border(
                          bottom: BorderSide(
                            width: .5,
                            color: configuredColor(
                              context,
                              'var(--color-border)',
                            ),
                          ),
                        ),
                ),
                child: row,
              ),
            ),
        ],
      ),
    );
    return _SettingsFrame(
      classic: true,
      title: t('setting'),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 13, 16, 106),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    group([
                      _SettingsRow(
                        classic: true,
                        title: t('favorite_settings'),
                        onTap: () =>
                            openLink(context, '/mine/setting/preference'),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    group([
                      _SettingsRow(
                        classic: true,
                        title: t('account_security'),
                        onTap: () =>
                            openLink(context, '/mine/setting/security'),
                      ),
                      _SettingsRow(
                        classic: true,
                        title: t('online_custom'),
                        onTap: () => openLink(context, '/mine/service'),
                      ),
                      const _ComplaintSettingsRow(modern: false),
                    ]),
                    const SizedBox(height: 12),
                    group([
                      if (state.accessLines != null)
                        const _AccessLineSettingsRow(classic: true),
                      _SettingsRow(
                        classic: true,
                        title: t('clean_cache'),
                        value: '0.00KB',
                        onTap: () {},
                      ),
                      const _VersionUpdateRow(),
                      _SettingsRow(
                        classic: true,
                        title: t('abount'),
                        onTap: () => openLink(context, '/mine/about'),
                      ),
                    ]),
                    if (state.loggedIn) ...[
                      const Spacer(),
                      SizedBox(
                        height: 48,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.error,
                            backgroundColor: configuredColor(
                              context,
                              'var(--color-bg-card-2)',
                            ),
                            side: BorderSide.none,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w400,
                              height: 26 / 16,
                            ),
                          ),
                          onPressed: () async {
                            try {
                              await state.logout();
                              if (context.mounted) {
                                Navigator.popUntil(
                                  context,
                                  (route) => route.isFirst,
                                );
                              }
                            } catch (e) {
                              if (context.mounted) showMessage(context, '$e');
                            }
                          },
                          child: Text(t('login_out')),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ComplaintSettingsRow extends StatefulWidget {
  const _ComplaintSettingsRow({this.modern = true});
  final bool modern;
  @override
  State<_ComplaintSettingsRow> createState() => _ComplaintSettingsRowState();
}

class _ComplaintSettingsRowState extends State<_ComplaintSettingsRow>
    with RouteAware, WidgetsBindingObserver {
  (AppState, int)? _owner;
  ModalRoute<dynamic>? _route;
  RouteObserver<PageRoute<dynamic>>? _pageRoutes;
  int _request = 0, _unread = 0;
  bool _active = false, _backgrounded = false;
  bool _refreshPending = false, _refreshQueued = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _backgrounded =
        binding.lifecycleState == AppLifecycleState.hidden ||
        binding.lifecycleState == AppLifecycleState.paused;
    binding.addObserver(this);
  }

  @override
  void dispose() {
    _pageRoutes?.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Observe current-route changes to release a refresh deferred by a popup.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final route = ModalRoute.of(context);
    final routes = route is PageRoute<dynamic>
        ? AppScope.pageRoutesOf(context)
        : null;
    if (_route != route || _pageRoutes != routes) {
      _pageRoutes?.unsubscribe(this);
      _route = route;
      _pageRoutes = routes;
      if (route is PageRoute<dynamic>) routes?.subscribe(this, route);
      _setActive(current);
    } else if (routes == null) {
      _setActive(current);
    }
    final state = AppScope.of(context);
    final owner = (state, state.api.sessionGeneration);
    if (_owner != owner) {
      _owner = owner;
      _unread = 0;
      _request++;
      _refreshPending = true;
    }
    _scheduleRefresh();
  }

  @override
  void didPopNext() => _setActive(true);

  @override
  void didPushNext() => _setActive(false);

  @override
  void didPop() => _setActive(false);

  void _setActive(bool active) {
    if (_active == active) return;
    _active = active;
    if (active) {
      _refreshPending = true;
      _scheduleRefresh();
    } else {
      _request++;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (!_backgrounded) _request++;
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      if (_active) {
        _refreshPending = true;
        _scheduleRefresh();
      }
    }
  }

  void _scheduleRefresh() {
    if (!_refreshPending || _refreshQueued || !_active || _backgrounded) {
      return;
    }
    _refreshQueued = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _refreshQueued = false;
      if (!mounted || !_active || _backgrounded || _route?.isCurrent == false) {
        return;
      }
      _refreshPending = false;
      unawaited(_load());
    });
    binding.ensureVisualUpdate();
  }

  Future<void> _load() async {
    final state = AppScope.of(context);
    if (!state.loggedIn) return;
    final owner = (state, state.api.sessionGeneration), request = ++_request;
    var unread = 0;
    try {
      unread =
          int.tryParse(
            textValue(
              asMap(
                await state.api.get('/violet/api/user/complaint/summary'),
              )['unread_count'],
            ),
          ) ??
          0;
    } catch (_) {}
    if (mounted &&
        _active &&
        _owner == owner &&
        identical(AppScope.of(context), state) &&
        state.api.sessionGeneration == owner.$2 &&
        request == _request) {
      setState(() => _unread = unread);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return _SettingsRow(
      classic: !widget.modern,
      title: state.t('complaint.title'),
      value: _unread > 0 ? state.t('complaint.has_reply') : '',
      valueColor: configuredColor(context, 'var(--color-danger)'),
      valueFontSize: widget.modern ? 13 : 12,
      onTap: () => openLink(
        context,
        '/mine/complaint',
        params: const {'fromSettings': true},
      ),
    );
  }
}

class ClassicPreferencePage extends StatefulWidget {
  const ClassicPreferencePage({super.key});
  @override
  State<ClassicPreferencePage> createState() => _ClassicPreferencePageState();
}

class _ClassicPreferencePageState extends State<ClassicPreferencePage> {
  int _zone = 8;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _zone = p.getInt('s86.timezone') ?? 8);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), t = state.t;
    final background = configuredColor(context, 'var(--color-bg-2)');
    final cardColor = configuredColor(context, 'var(--color-bg-card-2)');
    final border = configuredColor(context, 'var(--color-border)');
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: Text(t('favorite_settings')),
        backgroundColor: background,
        toolbarHeight: 50,
        titleTextStyle: Theme.of(context).appBarTheme.titleTextStyle?.copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          height: 2,
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 358),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PreferenceHeading(t('app_theme'), classic: true),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        for (final (mode, label) in [
                          (ThemeMode.light, 'app_theme_light'),
                          (ThemeMode.dark, 'app_theme_dark'),
                          (ThemeMode.system, 'app_theme_follow_system'),
                        ]) ...[
                          if (mode != ThemeMode.light)
                            const SizedBox(width: 17),
                          Expanded(
                            child: _PreferenceChoice(
                              classic: true,
                              selected: state.themeMode == mode,
                              color: cardColor,
                              borderColor: border,
                              onTap: () => state.setTheme(mode),
                              child: SizedBox(
                                height: 86,
                                child: Stack(
                                  alignment: Alignment.topCenter,
                                  children: [
                                    Positioned(
                                      top: 18,
                                      child: _ClassicThemePreview(mode: mode),
                                    ),
                                    Positioned(
                                      bottom: 10,
                                      left: 8,
                                      right: 8,
                                      child: Text(
                                        t(label),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          height: 17 / 13,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 22),
                    const TradeSettingsPage(embedded: true),
                    const SizedBox(height: 22),
                    _PreferenceHeading(t('system_settings'), classic: true),
                    const SizedBox(height: 10),
                    _ClassicPreferenceGroup(
                      children: [
                        _ClassicPreferenceLink(
                          title: t('system_language'),
                          value: _languageName(state.locale),
                          onTap: () => openLink(
                            context,
                            '/mine/setting/preference/lang',
                          ),
                        ),
                        _ClassicPreferenceLink(
                          title: t('system_time_zone'),
                          value: 'UTC${_zone >= 0 ? '+' : ''}$_zone',
                          onTap: () async {
                            final value = await Navigator.push<int>(
                              context,
                              MaterialPageRoute<int>(
                                builder: (_) => const TimezonePage(),
                              ),
                            );
                            if (value != null && mounted) {
                              setState(() => _zone = value);
                            }
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClassicThemePreview extends StatelessWidget {
  const _ClassicThemePreview({required this.mode});
  final ThemeMode mode;

  @override
  Widget build(BuildContext context) {
    final auto = mode == ThemeMode.system;
    final border = Theme.of(context).dividerColor;
    return Container(
      width: 52,
      height: 28,
      decoration: BoxDecoration(
        color: auto
            ? configuredColor(context, 'var(--color-theme)')
            : mode == ThemeMode.dark
            ? Colors.black
            : configuredColor(context, 'var(--color-bg-card)'),
        borderRadius: BorderRadius.circular(auto ? 7 : 4),
        border: auto ? null : Border.all(color: border, width: .5),
      ),
      child: auto
          ? const Center(
              child: Text(
                'AUTO',
                style: TextStyle(color: Colors.white, fontSize: 8),
              ),
            )
          : Stack(
              children: [
                for (final (left, top, width) in [
                  (8.0, 8.0, 14.0),
                  (24.0, 8.0, 18.0),
                  (8.0, 18.0, 34.0),
                ])
                  Positioned(
                    left: left,
                    top: top,
                    child: Container(
                      width: width,
                      height: 5,
                      decoration: BoxDecoration(
                        color: configuredColor(
                          context,
                          'var(--color-bg-card-2)',
                        ),
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(color: border, width: .5),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ClassicPreferenceLink extends StatelessWidget {
  const _ClassicPreferenceLink({
    required this.title,
    required this.value,
    required this.onTap,
  });
  final String title, value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final aside = configuredColor(context, 'var(--color-text-3)');
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  height: 19 / 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 128),
              child: Text(
                value,
                style: TextStyle(color: aside, fontSize: 13, height: 17 / 13),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 16, color: aside),
          ],
        ),
      ),
    );
  }
}

class TimezonePage extends StatefulWidget {
  const TimezonePage({super.key});
  @override
  State<TimezonePage> createState() => _TimezonePageState();
}

class _TimezonePageState extends State<TimezonePage> {
  int _zone = 8;
  bool _saving = false;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _zone = p.getInt('s86.timezone') ?? 8);
    });
  }

  Future<void> _select(int zone) async {
    if (_saving) return;
    setState(() => _saving = true);
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      if (!await prefs.setInt('s86.timezone', zone)) {
        throw StateError('偏好未保存，请重试');
      }
      if (mounted) Navigator.pop(context, zone);
    } catch (e) {
      try {
        await prefs?.reload();
      } catch (_) {}
      if (mounted) showMessage(context, '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: AppScope.of(context).t('time_zone'),
    child: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      children: [
        for (final zone in [
          8,
          for (var i = 12; i >= -12; i--)
            if (i != 8) i,
        ])
          Semantics(
            selected: _zone == zone,
            button: true,
            child: InkWell(
              onTap: _saving ? null : () => _select(zone),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'UTC ${zone >= 0 ? '+' : ''}$zone, 00:00',
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (_zone == zone)
                      Icon(
                        Icons.check,
                        size: 20,
                        color: configuredColor(context, 'var(--color-success)'),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class NoticePage extends StatefulWidget {
  const NoticePage({super.key});
  @override
  State<NoticePage> createState() => _NoticePageState();
}

class _NoticePageState extends State<NoticePage> {
  final _values = [true, false, false, false, true, true];
  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    final groups = [
      ('notification_settings', [(0, 'allow_notifications')]),
      (
        'transaction_related',
        [
          (1, 'order_transaction_reminder'),
          (2, 'mandatory_liquidation_reminder'),
          (3, 'margin_warning'),
        ],
      ),
      (
        'other_notifications',
        [(4, 'market_reminder'), (5, 'important_announcement')],
      ),
    ];
    return Scaffold(
      backgroundColor: configuredColor(context, 'var(--color-bg-card)'),
      appBar: AppBar(title: Text(t('notification_settings'))),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          children: [
            for (final group in groups) ...[
              if (group.$1.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 14, 10, 4),
                  child: Text(
                    t(group.$1),
                    style: TextStyle(
                      fontSize: 14,
                      color: configuredColor(context, 'var(--color-text-2)'),
                    ),
                  ),
                ),
              Container(
                decoration: BoxDecoration(
                  color: configuredColor(context, 'var(--color-bg)'),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: [
                    for (final row in group.$2)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: group.$2.indexOf(row) == 0
                            ? null
                            : BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    width: .5,
                                    color: Theme.of(context).dividerColor,
                                  ),
                                ),
                              ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                t(row.$2),
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                            _NoticeToggle(
                              index: row.$1,
                              label: t(row.$2),
                              value: _values[row.$1],
                              onChanged: (value) =>
                                  setState(() => _values[row.$1] = value),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NoticeToggle extends StatelessWidget {
  const _NoticeToggle({
    required this.index,
    required this.label,
    required this.value,
    required this.onChanged,
  });
  final int index;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 300);
    return Semantics(
      key: ValueKey('notice-toggle-$index'),
      label: label,
      toggled: value,
      enabled: true,
      onTap: () => onChanged(!value),
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: () => onChanged(!value),
          child: AnimatedContainer(
            key: ValueKey('notice-track-$index'),
            duration: duration,
            width: 40,
            height: 24,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: value
                  ? configuredColor(context, 'var(--color-theme)')
                  : const Color(0xff787880).withValues(
                      alpha: Theme.of(context).brightness == Brightness.dark
                          ? .32
                          : .16,
                    ),
            ),
            child: AnimatedAlign(
              duration: duration,
              curve: const Cubic(.3, 1.05, .4, 1.05),
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                key: ValueKey('notice-thumb-$index'),
                width: 20,
                height: 20,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x0d000000),
                      offset: Offset(0, 3),
                      blurRadius: 1,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ClassicSecurityPage extends StatelessWidget {
  const _ClassicSecurityPage();
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context),
        t = AppScope.of(context).t,
        u = AppScope.of(context).user;
    if (!state.loggedIn) {
      return const LoginPage(variant: LoginPageVariant.classic);
    }
    final fund = [true, 1, '1'].contains(u['funds_password_status']);
    final groups = [
      [
        (
          'tel',
          t('bind_mobile'),
          [true, 1, '1'].contains(u['tel_bind_status']),
          '/mine/phone',
        ),
        (
          'email',
          t('bind_email'),
          [true, 1, '1'].contains(u['email_bind_status']),
          '/mine/email',
        ),
      ],
      [
        (
          'infoNu_assestpwd',
          t('set_sum_password'),
          false,
          fund ? '/mine/verifyPassword?type=fund' : '/mine/assestpwd',
        ),
        (
          'infoNu_assestpwd',
          t('set_login_password'),
          false,
          '/mine/verifyPassword',
        ),
      ],
    ];
    return PageFrame(
      title: t('account_security'),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: [
          const SizedBox(height: 32),
          const Center(
            child: S86Image(
              'assets/images/profile/security.svg',
              width: 123,
              height: 96,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            t('account_security_tip'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 32),
          for (var i = 0; i < groups.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 20),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: configuredColor(context, 'var(--color-bg)'),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  for (final row in groups[i])
                    SizedBox(
                      height: 50,
                      child: Row(
                        children: [
                          S86Image(
                            'assets/images/profile/${row.$1}.svg',
                            width: 20,
                            height: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              row.$2,
                              style: const TextStyle(fontSize: 14),
                            ),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(64, 26),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: row.$3
                                ? null
                                : () => openLink(context, row.$4),
                            child: Text(
                              t(
                                row.$3
                                    ? 'finished'
                                    : i == 1 &&
                                          (row.$4.contains('verifyPassword'))
                                    ? 'modify'
                                    : 'to_complete',
                              ),
                              style: const TextStyle(fontSize: 12),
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
    );
  }
}

void _finishBinding(BuildContext context) {
  final state = AppScope.of(context);
  if (state.tabs.any((tab) => configuredTabPath(tab) == '/mine')) {
    unawaited(openLink(context, '/mine'));
  } else {
    Navigator.pushReplacementNamed(context, '/mine/info');
  }
}

class BindingSuccessPage extends StatelessWidget {
  const BindingSuccessPage({super.key, this.contactType = 'tel'});
  final String contactType;
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context), t = AppScope.of(context).t;
    if (!state.loggedIn) return const LoginPage();
    void complete() => _finishBinding(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) complete();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: complete,
            icon: S86Image(
              'assets/images/navBar/back_${Theme.of(context).brightness == Brightness.dark ? 'white' : 'black'}.png',
              width: 24,
              height: 24,
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 45, 16, 24),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                children: [
                  const S86Image(
                    'assets/images/profile/success/check.png',
                    width: 52,
                    height: 52,
                  ),
                  const SizedBox(height: 13),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 240),
                    child: Text(
                      t(
                        contactType == 'email'
                            ? 'email_bind_success'
                            : 'phone_num_bind_success',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: configuredColor(context, 'var(--color-success)'),
                        fontSize: 18,
                        fontWeight: FontWeight.w400,
                        height: 26 / 18,
                      ),
                    ),
                  ),
                  const SizedBox(height: 68),
                  SizedBox(
                    width: 154,
                    height: 38.5,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(154, 38.5),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        textStyle: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: complete,
                      child: Text(
                        t('complete'),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
