import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:langpack/controller.dart';
import 'package:langpack/models.dart';
import 'package:langpack/services/export_service.dart';
import 'package:langpack/services/translation_service.dart';
import 'package:langpack/ui/app.dart';
import 'package:langpack/ui/ios_modals.dart';
import 'package:langpack/ui/onboarding.dart';
import 'package:langpack/ui/privacy_policy.dart';
import 'package:langpack/ui/startup.dart';

class _FixtureTranslation extends TranslationService {
  @override
  Future<CredentialValidation> validateCredentials(
    String provider,
    Map<String, String> credentials, {
    String apiBaseUrl = '',
    CancelToken? token,
  }) async => CredentialValidation(
    provider: provider,
    status: 'valid',
    method: 'metadata',
    billableCharacters: 0,
    message: 'Mock authorization checked.',
  );
  @override
  Future<TranslationResult> translate(
    String source,
    String locale, {
    required CancelToken token,
    String sourceLocale = 'zh-Hans',
    String email = '',
    String apiBaseUrl = '',
    bool bypassCache = false,
    void Function(String)? onStatus,
  }) async {
    token.throwIfCancelled();
    return TranslationResult(
      text: source == '登录' ? 'Sign in' : 'Hello, {name}',
      provider: 'MyMemory',
    );
  }
}

class _PrivacyLauncher extends UrlLauncherPlatform {
  _PrivacyLauncher(this.available);

  final requests = <(String, PreferredLaunchMode)>[];
  final bool available;
  PlatformException? error;

  @override
  Null get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    requests.add((url, options.mode));
    if (error case final failure?) throw failure;
    return available;
  }
}

class _CapturingExport extends ExportService {
  final saved = <String, Uint8List>{};
  @override
  Future<bool> saveFile(String name, Uint8List bytes) async {
    saved[name] = bytes;
    return true;
  }
}

class _DelayedImportController extends AppController {
  final pending = Completer<List<DocumentBlock>>();
  @override
  Future<List<DocumentBlock>> pickDocument() => pending.future;
}

class _DelayedBackupController extends AppController {
  final pending = Completer<bool>();
  @override
  Future<bool> checkBackup() => pending.future;
}

Future<AppController> _controller({_CapturingExport? exporter}) async {
  SharedPreferences.setMockInitialValues({});
  final controller = AppController(
    translator: _FixtureTranslation(),
    exporter: exporter,
  );
  await controller.initialize();
  return controller;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('first launch recovers when Android reports an empty window', (
    tester,
  ) async {
    tester.view.physicalSize = Size.zero;
    tester.view.devicePixelRatio = 1.75;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final controller = AppController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(LangPackStartup(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(720, 1490);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const Key('onboarding-skip')));
    await _tap(tester, find.text('设置'));
    expect(find.byKey(const Key('settings-privacy-policy')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TRAFX keeps its name when switching from Chinese to English', (
    tester,
  ) async {
    final controller = await _controller();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      LangPackApp(
        controller: controller,
        startup: LangPackOnboarding(onComplete: () {}),
      ),
    );
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'TRAFX');
    expect(find.text('跳过'), findsOneWidget);
    expect(find.text('TRAFX'), findsOneWidget);

    await _tap(tester, find.byKey(const ValueKey('onboarding-locale')));
    expect(find.text('Skip'), findsOneWidget);
    expect(find.text('TRAFX'), findsOneWidget);
  });

  testWidgets('English target summary inflects source string count', (
    tester,
  ) async {
    final controller = await _controller();
    controller.setInterfaceLocale('en');
    controller.createProject('English QA');
    controller.addBlocks([DocumentBlock('Good morning')]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(LangPackApp(controller: controller));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('English QA').first);
    await _tap(tester, find.text('Translate missing items'));
    expect(find.text('1 string'), findsOneWidget);
    expect(find.text('1 strings'), findsNothing);
    controller.addBlocks([DocumentBlock('Good evening')]);
    await controller.flush();
    await tester.pumpAndSettle();
    expect(find.text('2 strings'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'English switch creates an English-source project and keeps its source fixed',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('EN'));
      expect(controller.settings.interfaceLocale, 'en');
      expect(find.text('My projects'), findsWidgets);
      await _tap(tester, find.text('New project'));
      final sourceChoice = tester
          .widget<CupertinoSlidingSegmentedControl<String>>(
            find.byKey(const ValueKey('new-project-source-locale')),
          );
      expect(sourceChoice.groupValue, 'en');
      await tester.enterText(
        find.byType(TextFormField).first,
        'English strings',
      );
      await _tap(
        tester,
        find.widgetWithText(CupertinoButton, 'Create project'),
      );
      expect(controller.currentProject!.sourceLocale, 'en');
      expect(find.bySemanticsLabel('Source: English (en)'), findsOneWidget);
      await _tap(tester, find.text('中文').first);
      expect(controller.settings.interfaceLocale, 'zh');
      expect(controller.currentProject!.sourceLocale, 'en');
      expect(find.bySemanticsLabel('源语言：英文（en）'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'English interface labels an existing Chinese-source project correctly',
    (tester) async {
      final controller = await _controller();
      controller.createProject('Existing project');
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('EN'));
      await _tap(tester, find.text('Existing project').first);
      expect(controller.currentProject!.sourceLocale, 'zh-Hans');
      expect(find.text('Source: Simplified Chinese (zh-Hans)'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final available in [true, false]) {
    testWidgets(
      'privacy policy follows interface language with browser available: $available',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previous = UrlLauncherPlatform.instance;
        final launcher = _PrivacyLauncher(available);
        UrlLauncherPlatform.instance = launcher;
        addTearDown(() => UrlLauncherPlatform.instance = previous);
        final controller = await _controller();
        addTearDown(controller.dispose);
        await tester.pumpWidget(LangPackApp(controller: controller));
        await tester.pumpAndSettle();
        await _tap(tester, find.text('设置'));
        expect(launcher.requests, isEmpty);

        for (final lang in ['zh', 'en']) {
          if (lang == 'en') {
            await _tap(tester, find.text('EN'));
            if (!available) {
              launcher.error = PlatformException(code: 'launch_failed');
            }
          }
          final url = 'https://trafx1.com/privacy.html?lang=$lang';
          await _tap(tester, find.byKey(const Key('settings-privacy-policy')));
          expect(launcher.requests.last, (
            url,
            PreferredLaunchMode.externalApplication,
          ));
          if (available) {
            expect(find.byType(PrivacyPolicyContent), findsNothing);
          } else {
            expect(find.text(url), findsOneWidget);
            expect(
              find.text(lang == 'en' ? 'Data on your device' : '保存在设备上的内容'),
              findsOneWidget,
            );
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
        }
        expect(launcher.requests, hasLength(2));
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'provider credentials are masked and session-only on a narrow settings screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('设置'));
      await _tap(tester, find.byKey(const ValueKey('provider-details-DeepL')));
      await _tap(tester, find.text('配置 DeepL'));
      final field = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.labelText == 'API 密钥',
      );
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      final remember = find.descendant(
        of: find.byType(IosFormSheet),
        matching: find.byType(CupertinoSwitch),
      );
      expect(tester.widget<CupertinoSwitch>(remember).value, isFalse);
      await tester.enterText(field, 'widget_session_fixture');
      await _tap(tester, find.widgetWithText(CupertinoButton, '保存'));
      expect(
        controller.credentialsFor('DeepL')['apiKey'],
        'widget_session_fixture',
      );
      expect(controller.credentialsSaved('DeepL'), isFalse);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('validation-status-DeepL')))
            .data,
        '上次验证：授权检查通过（未试译）',
      );
      expect(find.text('widget_session_fixture'), findsNothing);
      expect(
        (await SharedPreferences.getInstance()).getString(
          AppController.credentialStorageKey,
        ),
        isNull,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('provider-enable-DeepL')));
      expect(controller.settings.providerOrder, ['MyMemory', 'DeepL']);
      await controller.flush();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    '34 target languages can be searched and selected on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      controller.createProject('语言覆盖');
      controller.addBlocks([DocumentBlock('登录')]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('语言覆盖').first);
      await _tap(tester, find.text('翻译未完成项'));
      expect(find.textContaining('34 种目标语言'), findsOneWidget);
      final search = find.byKey(const ValueKey('language-search'));
      await tester.enterText(search, '葡萄牙');
      await tester.pumpAndSettle();
      expect(find.text('葡萄牙语（巴西）'), findsOneWidget);
      expect(find.text('葡萄牙语（葡萄牙）'), findsOneWidget);
      expect(find.text('书面挪威语'), findsNothing);
      await _tap(tester, find.text('选择搜索结果'));
      expect(
        controller.batchLocales,
        containsAll(['en', 'ja', 'pt-BR', 'pt-PT']),
      );
      expect(controller.settings.recentLocales, isEmpty);
      await tester.enterText(search, 'සිංහල');
      await tester.pumpAndSettle();
      expect(find.text('僧伽罗语'), findsOneWidget);
      await tester.enterText(search, 'does-not-exist');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的目标语言'), findsOneWidget);
      await _tap(tester, find.text('选择全部'));
      expect(controller.batchLocales.length, 34);
      expect(controller.batchLocales, isNot(contains('zh-Hans')));
      expect(controller.currentProject!.locales, ['en', 'ja']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final document in [false, true]) {
    testWidgets(
      'new ${document ? 'document' : 'text'} flow applies recent targets without recording checkbox changes',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = await _controller();
        controller.createProject('历史项目');
        controller.setLocales(['en']);
        controller.settings.recentLocales.addAll(['fil', 'nb']);
        addTearDown(controller.dispose);
        await tester.pumpWidget(LangPackApp(controller: controller));
        await tester.pumpAndSettle();
        expect(controller.currentProject!.locales, ['en']);
        await _tap(tester, find.text(document ? '导入文档' : '输入文案'));
        expect(controller.currentProject!.locales, ['en']);
        expect(controller.batchLocales, ['fil', 'nb']);
        expect(controller.settings.recentLocales, ['fil', 'nb']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'restoring the built-in proxy ignores a late custom server status',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final controller = _DelayedBackupController();
      await controller.initialize();
      await controller.saveSettings(
        email: '',
        apiBaseUrl: 'https://custom.example',
        includeSource: true,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('偏好设置'));
      await _tap(tester, find.text('检测服务'));
      await _tap(tester, find.text('恢复内置在线服务'));
      controller.pending.complete(false);
      await tester.pumpAndSettle();
      expect(controller.settings.apiBaseUrl, isEmpty);
      expect(find.text('开发者服务需访问码授权；自备密钥可独立配置。'), findsOneWidget);
      expect(find.text('当前服务器尚未启用备用翻译'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'native settings show built-in proxy and can restore it from a custom server',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('偏好设置'));
      expect(find.text('开发者服务需访问码授权；自备密钥可独立配置。'), findsOneWidget);
      expect(find.text(defaultBackupServiceOrigin), findsOneWidget);
      expect(find.text('自定义服务器（可选）'), findsOneWidget);
      expect(find.text('恢复内置在线服务'), findsNothing);
      await controller.saveSettings(
        email: '',
        apiBaseUrl: 'https://custom.example',
        includeSource: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('https://custom.example'), findsOneWidget);
      await _tap(tester, find.text('恢复内置在线服务'));
      expect(controller.settings.apiBaseUrl, isEmpty);
      expect(find.text(defaultBackupServiceOrigin), findsOneWidget);
      final stored = (await SharedPreferences.getInstance()).getString(
        AppController.storageKey,
      )!;
      expect(stored, contains('"apiBaseUrl":""'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'mobile starts with an empty workspace and can create a project',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('还没有项目'), findsOneWidget);
      expect(controller.projects, isEmpty);
      await _tap(tester, find.text('新建项目'));
      await tester.enterText(find.byType(TextFormField).first, '移动端文案');
      await _tap(tester, find.widgetWithText(CupertinoButton, '创建项目'));
      expect(controller.currentProject?.name, '移动端文案');
      expect(controller.currentProject?.entries, isEmpty);
      await controller.flush();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final compact in [true, false]) {
    testWidgets(
      '${compact ? 'Mobile export' : 'Wide review'} issues open the correct string and locale',
      (tester) async {
        tester.view.physicalSize = compact
            ? const Size(390, 844)
            : const Size(1440, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = await _controller();
        addTearDown(controller.dispose);
        final project = controller.createProject('Issue QA');
        controller.addBlocks([
          DocumentBlock('未选中'),
          DocumentBlock('登录'),
          DocumentBlock('退出'),
        ]);
        controller.selectEntry(project.entries.first, false);
        final target = project.entries.last;
        controller.updateEntryKey(target, 'sign_out');
        controller.editTranslation(project.entries[1], 'en', 'Sign in');
        controller.editTranslation(target, 'en', 'Sign out');
        if (!compact) controller.setInterfaceLocale('en');
        await tester.pumpWidget(LangPackApp(controller: controller));
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Issue QA'));
        await _tap(tester, find.text(compact ? '导出语言包' : 'Review'));
        await _tap(
          tester,
          find.textContaining(compact ? '请先修复' : 'integrity issues found'),
        );
        await _tap(
          tester,
          find.text(
            compact ? '#2 · sign_out · 日语' : '#2 · sign_out · Japanese',
          ),
        );

        final editor = find.byKey(ValueKey('translation-${target.id}-ja'));
        final field = find.descendant(
          of: editor,
          matching: find.byType(TextField),
        );
        expect(field.hitTestable(), findsOneWidget);
        await tester.enterText(field, 'ログアウト');
        await tester.pumpAndSettle();
        expect(target.value('ja').text, 'ログアウト');
        expect(target.value('en').text, 'Sign out');
        expect(controller.validate().single.entryId, project.entries[1].id);
        await controller.flush();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final compact in [true, false]) {
    testWidgets(
      '${compact ? 'Compact' : 'Wide'} review jumps to the next unconfirmed translation in the active language',
      (tester) async {
        tester.view.physicalSize = compact
            ? const Size(320, 568)
            : const Size(1440, 1100);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = await _controller();
        addTearDown(controller.dispose);
        final project = controller.createProject('Review queue');
        controller.addBlocks([
          for (final source in ['登录', '注册', '密码', '取消', '编辑', '退出'])
            DocumentBlock(source),
        ]);
        final entries = project.entries;
        controller.editTranslation(entries[0], 'en', 'Sign in');
        controller.editTranslation(entries[1], 'en', 'Sign up');
        controller.reviewTranslation(entries[1], 'en', true);
        controller.editTranslation(entries[2], 'ja', 'パスワード');
        controller.editTranslation(entries[3], 'en', 'Cancel');
        controller.selectEntry(entries[3], false);
        controller.editTranslation(entries[4], 'en', 'Edit');
        entries[4].value('en').status = TranslationStatus.translating;
        controller.editTranslation(entries[5], 'en', 'Sign out');
        if (!compact) controller.setInterfaceLocale('en');
        await tester.pumpWidget(LangPackApp(controller: controller));
        await tester.pumpAndSettle();
        await _tap(tester, find.text('Review queue'));
        await _tap(tester, find.text(compact ? '校对' : 'Review'));
        final jump = find.byKey(const ValueKey('review-next-unreviewed'));
        Finder editor(int i, String locale) => find.descendant(
          of: find.byKey(ValueKey('translation-${entries[i].id}-$locale')),
          matching: find.byType(TextField),
        );
        expect(
          find.text(compact ? '下一条待确认（剩 2 条）' : 'Next unreviewed (2 left)'),
          findsOneWidget,
        );
        await _tap(tester, jump);
        expect(editor(5, 'en').hitTestable(), findsOneWidget);
        expect(entries[0].value('en').reviewed, isFalse);
        expect(entries[2].translations.containsKey('en'), isFalse);
        await _tap(
          tester,
          compact
              ? find.byKey(const ValueKey('review-confirmation-toggle'))
              : find.text('Reviewed and confirmed'),
        );
        expect(entries[5].value('en').reviewed, isTrue);
        expect(
          find.text(compact ? '下一条待确认（剩 1 条）' : 'Next unreviewed (1 left)'),
          findsOneWidget,
        );
        await _tap(tester, jump);
        expect(editor(0, 'en').hitTestable(), findsOneWidget);
        expect(tester.widget<TextButton>(jump).onPressed, isNull);
        await tester.enterText(editor(0, 'en'), '');
        await tester.pumpAndSettle();
        expect(jump, findsNothing);
        await _tap(tester, find.byKey(const ValueKey('review-locale-ja')));
        await _tap(tester, jump);
        expect(editor(2, 'ja').hitTestable(), findsOneWidget);
        expect(entries[2].value('ja').text, 'パスワード');
        expect(entries[3].selected, isFalse);
        expect(entries[4].value('en').status, TranslationStatus.translating);
        await controller.flush();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'a duplicate key opens the second entry without changing languages',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      addTearDown(controller.dispose);
      final project = controller.createProject('Duplicate keys');
      controller.addBlocks([DocumentBlock('登录'), DocumentBlock('退出')]);
      for (final entry in project.entries) {
        controller.updateEntryKey(entry, 'sign_in');
        for (final locale in project.locales) {
          controller.editTranslation(entry, locale, 'Translation');
        }
      }
      controller.setInterfaceLocale('en');
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Duplicate keys'));
      await _tap(tester, find.text('Review'));
      await _tap(tester, find.byKey(const ValueKey('review-locale-ja')));
      await _tap(tester, find.textContaining('integrity issues found'));
      expect(find.text('Duplicate resource key.'), findsOneWidget);
      await _tap(tester, find.text('#2 · sign_in'));
      final target = project.entries.last;
      final key = find.byKey(ValueKey('key-${target.id}'));
      expect(key.hitTestable(), findsOneWidget);
      expect(
        find.byKey(ValueKey('translation-${target.id}-ja')),
        findsOneWidget,
      );
      await tester.enterText(key, 'sign_out');
      await tester.pumpAndSettle();
      expect(project.entries.first.key, 'sign_in');
      expect(controller.validate(), isEmpty);
      await controller.flush();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'draft export lists only blockers until the duplicate key is fixed',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      addTearDown(controller.dispose);
      final project = controller.createProject('Draft QA');
      controller.addBlocks([DocumentBlock('登录'), DocumentBlock('退出')]);
      for (final entry in project.entries) {
        controller.updateEntryKey(entry, 'sign_in');
        controller.editTranslation(entry, 'en', 'Translation');
      }
      final target = project.entries.last;
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Draft QA'));
      await _tap(tester, find.text('导出语言包'));
      expect(find.textContaining('请先修复 3 项问题'), findsOneWidget);
      await _tap(tester, find.text('导出草稿'));
      await _tap(tester, find.textContaining('请先修复 1 项问题'));
      expect(find.text('该语言译文尚未补全。'), findsNothing);
      expect(find.text('存在重复 key：sign_in'), findsOneWidget);
      await _tap(tester, find.text('#2 · sign_in'));
      final key = find.byKey(ValueKey('key-${target.id}'));
      expect(key.hitTestable(), findsOneWidget);
      await tester.enterText(key, 'sign_out');
      await tester.pumpAndSettle();

      await _tap(tester, find.text('下一步：导出语言包'));
      expect(find.textContaining('请先修复 2 项问题'), findsOneWidget);
      await _tap(tester, find.text('导出草稿'));
      expect(find.text('validation-report.json'), findsWidgets);
      await _tap(tester, find.textContaining('还有 2 项待处理问题'));
      expect(find.text('该语言译文尚未补全。'), findsNWidgets(2));
      await _tap(tester, find.text('#2 · sign_out · 日语'));
      expect(
        find.byKey(ValueKey('translation-${target.id}-ja')).hitTestable(),
        findsOneWidget,
      );
      await controller.flush();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('wide export page localizes format and naming hints', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = await _controller();
    addTearDown(controller.dispose);
    controller.createProject('Export QA');
    controller.addBlocks([DocumentBlock('登录')]);
    await tester.pumpWidget(LangPackApp(controller: controller));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Export QA'));
    await _tap(tester, find.text('导出语言包'));

    const zh = '格式：UTF-8 · JSON · 2 空格缩进\n命名：snake_case · 按 Key 排序';
    const en =
        'Format: UTF-8 · JSON · 2-space indentation\n'
        'Naming: snake_case · Sorted by key';
    expect(find.text(zh), findsOneWidget);
    expect(find.text(en), findsNothing);

    await _tap(tester, find.text('EN'));
    expect(find.text(en), findsOneWidget);
    expect(find.text(zh), findsNothing);
    await controller.flush();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop text to translation, proofreading and JSON ZIP export', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final exporter = _CapturingExport();
    final controller = await _controller(exporter: exporter);
    controller.createProject('产品文案');
    addTearDown(controller.dispose);
    await tester.pumpWidget(LangPackApp(controller: controller));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('输入文案'));
    await tester.enterText(find.byType(TextField).first, '登录\n你好，{name}');
    await tester.pumpAndSettle();
    expect(find.text('2 / 2 段'), findsOneWidget);
    await _tap(tester, find.text('下一步：选择语言'));
    expect(controller.currentProject!.entries.length, 2);
    expect(find.text('为你的内容，选择目的地'), findsOneWidget);
    await _tap(tester, find.text('开始增量翻译'));
    expect(controller.running, isFalse);
    expect(controller.currentProject!.translatedCount, 4);
    await _tap(tester, find.text('进入翻译校对'));
    expect(find.text('好译文，值得再看一眼'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    final translation = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '英语译文',
    );
    await tester.enterText(translation, 'Log in');
    await tester.pumpAndSettle();
    await tester.enterText(translation, 'Log in now');
    await tester.pumpAndSettle();
    expect(
      controller.currentProject!.entries.first.value('en').text,
      'Log in now',
    );
    expect(tester.testTextInput.isVisible, isTrue);
    await _tap(tester, find.text('已人工校对确认'));
    expect(
      controller.currentProject!.entries.first.value('en').reviewed,
      isTrue,
    );
    await _tap(tester, find.text('下一步：导出语言包'));
    expect(find.text('zh-Hans.json'), findsWidgets);
    await _tap(tester, find.text('保存全部语言包 .zip'));
    expect(exporter.saved.keys.any((name) => name.endsWith('.zip')), isTrue);
    await _tap(tester, find.text('保存当前 JSON'));
    expect(exporter.saved.keys.any((name) => name.endsWith('.json')), isTrue);
    expect(controller.currentProject!.exports.length, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'mobile document preview, language selection and draft export have no overflow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      controller.createProject('小屏幕回归');
      controller.addBlocks([
        DocumentBlock('登录'),
        DocumentBlock('欢迎使用我们的多语言翻译产品，{name}。'),
      ]);
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('导入文档'));
      expect(find.text('选择需要翻译的文档'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.byTooltip('返回'));
      await _tap(tester, find.text('翻译未完成项'));
      expect(find.text('目标语言'), findsWidgets);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('返回项目'));
      await _tap(tester, find.text('导出语言包'));
      expect(find.text('把语言，带到你的产品中'), findsOneWidget);
      expect(find.textContaining('请先修复'), findsOneWidget);
      await _tap(tester, find.text('导出草稿'));
      expect(find.text('en.json'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'invalid text clears the old preview and disables the next step',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = await _controller();
      controller.createProject('输入边界');
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('输入文案'));
      final field = find.byType(TextField).first;
      await tester.enterText(field, '登录');
      await tester.pumpAndSettle();
      expect(find.text('1 / 1 段'), findsOneWidget);
      await tester.enterText(field, List.filled(1001, '登录').join('\n'));
      await tester.pumpAndSettle();
      expect(find.text('0 / 0 段'), findsOneWidget);
      final next = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('下一步：选择语言'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        ),
      );
      expect(next.onPressed, isNull);
      expect(controller.currentProject!.entries, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a late document result cannot enter another project input session',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final controller = _DelayedImportController();
      await controller.initialize();
      final first = controller.createProject('第一个项目');
      final second = controller.createProject('第二个项目');
      controller.openProject(first.id);
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('导入文档'));
      await tester.ensureVisible(find.text('选择文件'));
      await tester.tap(find.text('选择文件'));
      await tester.pump();
      await _tap(
        tester,
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('我的项目'),
        ),
      );
      await _tap(tester, find.text('第二个项目'));
      await _tap(tester, find.text('导入文档'));
      controller.pending.complete([DocumentBlock('旧项目文档内容')]);
      await tester.pumpAndSettle();
      expect(controller.currentProject!.id, second.id);
      expect(find.text('旧项目文档内容'), findsNothing);
      expect(find.text('0 / 0 段'), findsOneWidget);
      expect(second.entries, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'mobile project and source editing dialogs remain usable above a 320px keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final controller = await _controller();
      addTearDown(controller.dispose);
      await tester.pumpWidget(LangPackApp(controller: controller));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('新建项目'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await tester.pumpAndSettle();
      expect(tester.view.viewInsets.bottom, 320);
      expect(
        MediaQuery.viewInsetsOf(
          tester.element(find.byType(IosFormSheet)),
        ).bottom,
        320,
      );
      await tester.enterText(find.byType(TextFormField).first, '键盘项目');
      final description = find
          .descendant(
            of: find.byType(IosFormSheet),
            matching: find.byType(TextField),
          )
          .last;
      await tester.ensureVisible(description);
      await tester.enterText(description, '用小屏幕完成项目创建，说明输入框和创建按钮都应可用。');
      await _tap(tester, find.widgetWithText(CupertinoButton, '创建项目'));
      expect(controller.currentProject!.name, '键盘项目');
      controller.addBlocks([DocumentBlock('需要校对的中文原文。')]);
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('文案操作'));
      await _tap(tester, find.text('编辑原文'));
      expect(find.text('编辑中文原文'), findsOneWidget);
      expect(
        MediaQuery.viewInsetsOf(
          tester.element(find.byType(IosFormSheet)),
        ).bottom,
        320,
      );
      final sourceField = find.descendant(
        of: find.byType(IosFormSheet),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(sourceField);
      await tester.enterText(sourceField, '已经在键盘上方完成编辑的新原文。');
      await _tap(tester, find.widgetWithText(CupertinoButton, '保存'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        controller.currentProject!.entries.single.source,
        '已经在键盘上方完成编辑的新原文。',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
