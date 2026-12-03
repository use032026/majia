import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../core/file_upload.dart';
import '../core/owned_image_file.dart';
import '../core/h5_attribution.dart' show normalizeInviteCode;
import '../core/login_password_policy.dart';
import '../core/native_identity.dart';
import '../core/phone_country_preferences.dart';
import '../core/phone_decoder.dart';
import '../core/phone_validation.dart';
import '../core/remembered_login.dart';
import '../core/app_scope.dart';
import '../core/app_state.dart';
import '../core/api_client.dart';
import '../widgets/s86_widgets.dart';
import 'captcha_sheet.dart';
import 'identity_page.dart' show validIdentityCnNumber;
import 'invite_code_field.dart';

String _tr(BuildContext context, String key) => AppScope.of(context).t(key);
final _singleLineEmail = FilteringTextInputFormatter.deny(
  RegExp(r'[\r\n\u2028\u2029]+'),
);

class _EmailDomainSuggestions extends StatefulWidget {
  const _EmailDomainSuggestions({
    required this.controller,
    required this.fieldBuilder,
    this.surface = Colors.white,
  });

  final TextEditingController controller;
  final Widget Function(FocusNode) fieldBuilder;
  final Color surface;

  @override
  State<_EmailDomainSuggestions> createState() =>
      _EmailDomainSuggestionsState();
}

class _EmailDomainSuggestionsState extends State<_EmailDomainSuggestions> {
  final _focus = FocusNode();
  final _menu = MenuController();
  String? _selected;
  bool _updateScheduled = false;
  static const _domains = [
    '@gmail.com',
    '@outlook.com',
    '@yahoo.com',
    '@hotmail.com',
    '@icloud.com',
  ];

  @override
  void initState() {
    super.initState();
    _focus.addListener(_scheduleUpdate);
    widget.controller.addListener(_scheduleUpdate);
  }

  @override
  void didUpdateWidget(_EmailDomainSuggestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_scheduleUpdate);
    widget.controller.addListener(_scheduleUpdate);
    _selected = null;
    _scheduleUpdate();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scheduleUpdate);
    _focus.dispose();
    super.dispose();
  }

  Iterable<String> get _options {
    final email = widget.controller.text;
    if (email.isEmpty || email == _selected) return const [];
    final parts = email.split('@');
    final prefix = '@${parts.length > 1 ? parts[1].toLowerCase() : ''}';
    return _domains
        .where((domain) => domain.startsWith(prefix))
        .map((domain) => '${parts.first}$domain');
  }

  void _scheduleUpdate() {
    if (_updateScheduled) return;
    _updateScheduled = true;
    // 切换登录会话时，父表单可能在构建阶段清空旧输入。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (!mounted) return;
      if (!_focus.hasFocus || widget.controller.text != _selected) {
        _selected = null;
      }
      if (_focus.hasFocus && _options.isNotEmpty) {
        setState(() {});
        if (!_menu.isOpen) _menu.open();
      } else if (_menu.isOpen) {
        _menu.close();
      }
    });
  }

  void _select(String option) {
    _selected = option;
    widget.controller.value = TextEditingValue(
      text: option,
      selection: TextSelection.collapsed(offset: option.length),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final border = BorderSide(color: Theme.of(context).dividerColor);
      final foreground =
          ThemeData.estimateBrightnessForColor(widget.surface) ==
              Brightness.dark
          ? Colors.white
          : const Color(0xff181b22);
      return MenuAnchor(
        controller: _menu,
        childFocusNode: _focus,
        alignmentOffset: const Offset(0, 4),
        crossAxisUnconstrained: false,
        style: MenuStyle(
          alignment: AlignmentDirectional.bottomStart,
          minimumSize: WidgetStatePropertyAll(Size(width, 0)),
          maximumSize: WidgetStatePropertyAll(Size(width, 203)),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          backgroundColor: WidgetStatePropertyAll(widget.surface),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              side: border,
              borderRadius: BorderRadius.circular(9),
            ),
          ),
        ),
        menuChildren: [
          for (final option in _options)
            MenuItemButton(
              requestFocusOnHover: false,
              style: MenuItemButton.styleFrom(
                foregroundColor: foreground,
                minimumSize: const Size(0, 35),
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
              ),
              onPressed: () => _select(option),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: option.substring(0, option.indexOf('@')),
                      style: TextStyle(
                        color: foreground.withValues(alpha: .60),
                      ),
                    ),
                    TextSpan(text: option.substring(option.indexOf('@'))),
                  ],
                ),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14),
              ),
            ),
        ],
        child: widget.fieldBuilder(_focus),
      );
    },
  );
}

enum LoginPageVariant { classic, modern, s86 }

String _registrationPath(LoginPageVariant variant) => switch (variant) {
  LoginPageVariant.classic => '/mine/login/register',
  LoginPageVariant.modern => '/mine/register2',
  LoginPageVariant.s86 => '/mine/register_s86',
};

String _registrationIdentityPath(bool classic) => classic
    ? '/mine/login/register/identityVerification'
    : '/mine/register2/identity';

String _registrationResultPath(bool classic) =>
    classic ? '/mine/login/register/result' : '/mine/register2/result';

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    this.rememberedStorage,
    this.initialIdentity,
    this.variant = LoginPageVariant.s86,
    this.initialCodeMode = false,
    this.inviteCode = '',
    this.onAuthenticated,
    this.nativeIdentity,
  });
  final LoginPageVariant variant;
  final bool initialCodeMode;
  final String inviteCode;
  final VoidCallback? onAuthenticated;
  final RememberedLoginStorage? rememberedStorage;
  final LoginIdentity? initialIdentity;
  final NativeIdentity? nativeIdentity;
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _identity = TextEditingController();
  final _secret = TextEditingController();
  final _form = GlobalKey<FormState>();
  int _channel = 0;
  bool _codeMode = false;
  bool _agree = true;
  bool get _classic => widget.variant == LoginPageVariant.classic;
  bool get _modern => widget.variant == LoginPageVariant.modern;
  bool get _s86 => widget.variant == LoginPageVariant.s86;
  bool _visible = false;
  bool _busy = false;
  bool _sending = false;
  bool _verificationError = false;
  int _countdown = 0;
  Timer? _timer;
  String _dialCode = '+86';
  Map<String, dynamic> _country = defaultPhoneCountry;
  IdentityCodeReceipt? _codeReceipt;
  List<Map<String, dynamic>> _oauthConfigs = [];

  RememberedLoginStore? _remembered;
  AppState? _rememberedOwner;
  int? _observedSession;
  int? _pendingLoginOwner;
  ModalRoute<dynamic>? _pendingLoginRoute;
  bool _disposedForAcceptedLogin = false;
  int _rememberIntent = 0;
  int _formRevision = 0;
  bool _wasCurrent = false;
  bool _remember = false;
  bool _restoreAllowed = true;
  bool _applyingIdentity = false;
  String _lastIdentity = '', _lastSecret = '';
  String _passwordDraft = '';
  List<RememberedLogin> _savedAccounts = [];

  LoginIdentity get _loginIdentity => LoginIdentity(
    channel: RememberedLoginChannel.values[_channel],
    account: _identity.text,
    dialCode: _dialCode,
    countryKey: textValue(_country['key']),
  );
  List<RememberedLogin> get _currentSavedAccounts => _savedAccounts
      .where(
        (entry) =>
            entry.identity.channel == _loginIdentity.channel &&
            (entry.identity.channel != RememberedLoginChannel.phone ||
                entry.identity.dialCode == _loginIdentity.dialCode),
      )
      .toList();

  void _applyForm(VoidCallback apply) {
    _applyingIdentity = true;
    try {
      apply();
    } finally {
      _lastIdentity = _identity.text;
      _lastSecret = _secret.text;
      _applyingIdentity = false;
    }
  }

  bool _sameRememberedContext(RememberedLoginStore store) =>
      mounted &&
      identical(_remembered, store) &&
      identical(AppScope.of(context), _rememberedOwner) &&
      RememberedLoginStore.contextFor(AppScope.of(context).runtime) ==
          store.context;

  void _storageUnavailable() {
    if (mounted) {
      showMessage(context, AppScope.of(context).t('rememberLogin.unavailable'));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final resumed = isCurrent && !_wasCurrent;
    _wasCurrent = isCurrent;
    final ownerChanged = !identical(_rememberedOwner, state);
    if (_remembered == null ||
        ownerChanged ||
        _remembered!.context !=
            RememberedLoginStore.contextFor(state.runtime)) {
      _formRevision++;
      final first = _remembered == null;
      _rememberedOwner = state;
      _remembered = RememberedLoginStore(
        state.runtime,
        storage: widget.rememberedStorage,
      );
      _observedSession = state.api.sessionGeneration;
      _savedAccounts = [];
      _remember = false;
      _verificationError = false;
      _restoreAllowed = first && widget.initialIdentity != null ? false : true;
      _country = defaultPhoneCountry;
      _dialCode = '+86';
      _applyForm(() {
        _identity.clear();
        _passwordDraft = '';
        _secret.clear();
        _visible = false;
        if (first &&
            widget.initialIdentity?.valid == true &&
            (widget.variant == LoginPageVariant.s86 ||
                widget.initialIdentity?.channel !=
                    RememberedLoginChannel.account)) {
          _applyIdentity(widget.initialIdentity!);
        }
      });
      _loadSavedAccounts();
      if (identical(_country, defaultPhoneCountry)) {
        _loadDefaultCountry(state);
      }
    } else if (_observedSession != state.api.sessionGeneration) {
      final ownInstallation =
          _pendingLoginOwner != null &&
          _observedSession == _pendingLoginOwner &&
          state.api.sessionGeneration == _pendingLoginOwner! + 2;
      _observedSession = state.api.sessionGeneration;
      if (!ownInstallation) {
        _formRevision++;
        _restoreAllowed = false;
        _remember = false;
        _verificationError = false;
        _timer?.cancel();
        _countdown = 0;
        _codeReceipt?.firebase?.cancel();
        _codeReceipt = null;
        _applyForm(() {
          _secret.clear();
          _passwordDraft = '';
          _visible = false;
        });
      }
    } else if (resumed) {
      _loadDefaultCountry(state, useIp: false);
    }
  }

  Future<void> _loadDefaultCountry(AppState app, {bool useIp = true}) async {
    final generation = app.api.sessionGeneration;
    final language = app.api.locale;
    final revision = _formRevision;
    final country = _country;
    final selected = await PhoneCountryPreferences(
      app.api,
    ).preferred(useIp: useIp);
    if (!mounted ||
        selected == null ||
        !identical(_rememberedOwner, app) ||
        generation != app.api.sessionGeneration ||
        language != app.api.locale ||
        revision != _formRevision ||
        !identical(_country, country) ||
        identical(_country, selected) ||
        _identity.text.isNotEmpty ||
        _secret.text.isNotEmpty ||
        _busy ||
        _sending) {
      return;
    }
    setState(() {
      _country = selected;
      _dialCode = textValue(selected['code'], '+86');
    });
    if (_channel == RememberedLoginChannel.phone.index) {
      _restoreForCurrent(latest: true);
    }
  }

  Future<void> _loadSavedAccounts() async {
    final store = _remembered!;
    final version = _formRevision;
    final session = AppScope.of(context).api.sessionGeneration;
    try {
      final entries = await store.list();
      if (!mounted) return;
      if (!_sameRememberedContext(store) ||
          AppScope.of(context).api.sessionGeneration != session) {
        return;
      }
      setState(() => _savedAccounts = entries);
      if (version == _formRevision && _restoreAllowed) {
        await _restoreForCurrent(latest: _identity.text.trim().isEmpty);
      }
    } catch (_) {
      if (_sameRememberedContext(store) && version == _formRevision) {
        _storageUnavailable();
      }
    }
  }

  Future<void> _restoreForCurrent({bool latest = false}) async {
    if (_codeMode || !_restoreAllowed || _remembered == null) return;
    final candidates = _currentSavedAccounts;
    final entry = latest
        ? candidates.firstOrNull
        : candidates
              .where((e) => e.identity.matches(_loginIdentity))
              .firstOrNull;
    if (entry != null) await _restoreEntry(entry);
  }

  Future<void> _restoreEntry(RememberedLogin entry) async {
    final store = _remembered!;
    final version = _formRevision;
    final identity = _loginIdentity;
    final secret = _secret.text;
    final session = AppScope.of(context).api.sessionGeneration;
    try {
      final password = await store.readPassword(entry.identity);
      if (!mounted) return;
      if (!_sameRememberedContext(store) ||
          version != _formRevision ||
          !_restoreAllowed ||
          _codeMode ||
          password == null ||
          !identity.matches(_loginIdentity) ||
          secret != _secret.text ||
          session != AppScope.of(context).api.sessionGeneration) {
        return;
      }
      setState(
        () => _applyForm(() {
          _applyIdentity(entry.identity);
          _secret.text = password;
          _remember = true;
          _visible = false;
        }),
      );
    } catch (_) {
      if (_sameRememberedContext(store) && version == _formRevision) {
        _storageUnavailable();
      }
    }
  }

  void _applyIdentity(LoginIdentity identity) {
    _passwordDraft = '';
    _channel = identity.channel.index;
    _identity.text = identity.account;
    if (identity.channel == RememberedLoginChannel.phone) {
      final sameCountry =
          identity.dialCode == _dialCode &&
          (identity.countryKey.isEmpty ||
              identity.countryKey == textValue(_country['key']));
      _dialCode = identity.dialCode;
      _country = {
        if (sameCountry) ..._country,
        'code': identity.dialCode,
        'key': identity.countryKey.isNotEmpty
            ? identity.countryKey
            : sameCountry
            ? textValue(_country['key'])
            : primaryPhoneRegion(identity.dialCode) ?? '',
      };
    }
    _visible = false;
  }

  void _identityChanged() {
    if (_applyingIdentity || _identity.text == _lastIdentity) return;
    _lastIdentity = _identity.text;
    _formRevision++;
    _restoreAllowed = true;
    _timer?.cancel();
    _codeReceipt?.firebase?.cancel();
    _codeReceipt = null;
    setState(
      () => _applyForm(() {
        _secret.clear();
        _passwordDraft = '';
        _remember = false;
        _visible = false;
        _countdown = 0;
        _verificationError = false;
      }),
    );
    _restoreForCurrent();
  }

  void _secretChanged() {
    if (_applyingIdentity || _secret.text == _lastSecret) return;
    _lastSecret = _secret.text;
    _formRevision++;
    if (_verificationError) setState(() => _verificationError = false);
    if (!_codeMode) _restoreAllowed = true;
  }

  void _selectSavedAccount(RememberedLogin entry) {
    if (_busy || _sending || !_currentSavedAccounts.contains(entry)) return;
    _formRevision++;
    _restoreAllowed = true;
    setState(
      () => _applyForm(() {
        _applyIdentity(entry.identity);
        _secret.clear();
        _remember = false;
      }),
    );
    if (!_codeMode) _restoreEntry(entry);
  }

  Future<void> _setRemember(bool value) async {
    final store = _remembered;
    if (store == null) return;
    _formRevision++;
    final intent = ++_rememberIntent;
    final identity = _loginIdentity;
    final messenger = ScaffoldMessenger.of(context);
    final failure = AppScope.of(context).t('rememberLogin.unavailable');
    setState(() {
      _remember = value;
      _restoreAllowed = value;
    });
    if (value || !identity.valid) return;
    try {
      await store.remove(identity);
      if (!mounted) return;
      if (_sameRememberedContext(store)) {
        setState(
          () => _savedAccounts.removeWhere(
            (entry) => entry.identity.matches(identity),
          ),
        );
      }
    } catch (_) {
      if (mounted &&
          _sameRememberedContext(store) &&
          intent == _rememberIntent &&
          !_remember &&
          identity.matches(_loginIdentity)) {
        setState(() {
          _remember = true;
          _restoreAllowed = true;
        });
      }
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(failure)));
      }
    }
  }

  void _setMode() {
    if (_busy || _sending) return;
    _formRevision++;
    setState(
      () => _applyForm(() {
        _verificationError = false;
        if (_codeMode) {
          _codeMode = false;
          _secret.text = _passwordDraft;
          _passwordDraft = '';
        } else {
          _passwordDraft = _secret.text;
          _codeMode = true;
          _secret.clear();
        }
        _visible = false;
      }),
    );
    if (!_codeMode && _secret.text.isEmpty) {
      _restoreForCurrent(latest: _identity.text.trim().isEmpty);
    }
  }

  Future<void> _openRecovery() async {
    final identity = await Navigator.of(context).push<LoginIdentity>(
      MaterialPageRoute(
        settings: RouteSettings(
          name: switch (widget.variant) {
            LoginPageVariant.classic => '/mine/login/retrieve',
            LoginPageVariant.modern => '/mine/login2/retrieve',
            LoginPageVariant.s86 => '/mine/login_s86/retrieve',
          },
        ),
        builder: (_) => PasswordRecoveryPage(
          variant: widget.variant,
          returnIdentity: true,
          initialCountry: textValue(_country['key'], 'CN'),
          initialDialCode: _dialCode,
          initialPhoneCountry: identical(_country, defaultPhoneCountry)
              ? null
              : _country,
        ),
      ),
    );
    if (identity == null || !mounted) return;
    _formRevision++;
    _restoreAllowed = false;
    setState(
      () => _applyForm(() {
        _applyIdentity(identity);
        _codeMode = false;
        _secret.clear();
        _remember = false;
      }),
    );
  }

  @override
  void initState() {
    super.initState();
    _codeMode = widget.initialCodeMode;
    if (_classic && widget.initialCodeMode) _channel = 1;
    _identity.addListener(_identityChanged);
    _secret.addListener(_secretChanged);
    if (!kIsWeb) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        final result = await AppScope.of(
          context,
        ).api.get('/violet/api/register/config/list');
        if (mounted) {
          setState(() => _oauthConfigs = _registrationConfigs(result));
        }
      } catch (_) {
        /* 未确认启用的第三方入口不展示。 */
      }
    });
  }

  @override
  void dispose() {
    final owner = _rememberedOwner;
    final route = _pendingLoginRoute;
    _disposedForAcceptedLogin =
        owner != null &&
        _pendingLoginOwner != null &&
        owner.loggedIn &&
        owner.api.isCustomer &&
        owner.api.sessionGeneration == _pendingLoginOwner! + 2 &&
        route?.isActive == true &&
        route?.isCurrent == true;
    if (!_disposedForAcceptedLogin) _formRevision++;
    _timer?.cancel();
    _codeReceipt?.firebase?.cancel();
    _identity.removeListener(_identityChanged);
    _secret.removeListener(_secretChanged);
    _identity.dispose();
    _secret.dispose();
    super.dispose();
  }

  void _setChannel(int channel) {
    if (_busy || _sending || channel == _channel) return;
    _formRevision++;
    _restoreAllowed = true;
    _timer?.cancel();
    _codeReceipt?.firebase?.cancel();
    _codeReceipt = null;
    setState(
      () => _applyForm(() {
        _countdown = 0;
        _channel = channel;
        _verificationError = false;
        _identity.clear();
        _passwordDraft = '';
        _secret.clear();
        _remember = false;
        _visible = false;
        if (channel == 2) _codeMode = false;
      }),
    );
    _restoreForCurrent(latest: true);
  }

  Future<void> _login() async {
    if (_modern && !_agree) {
      showMessage(context, _tr(context, 'register_private_tips'));
      return;
    }
    if (_busy || !_form.currentState!.validate()) return;
    final state = AppScope.of(context);
    final identity = _identity.text.trim();
    final channel = _channel;
    final dial = _dialCode;
    final owner = state.api.sessionGeneration;
    final line = state.api.accessLineGeneration;
    final store = _remembered;
    final identitySnapshot = _loginIdentity;
    final passwordSnapshot = _secret.text;
    final version = _formRevision;
    final rememberSnapshot = _remember && !_codeMode;
    final route = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final storageFailure = state.t('rememberLogin.unavailable');
    final sourceContext = RememberedLoginStore.contextFor(state.runtime);
    final target = _verificationTarget(
      email: channel == 1 ? identity.toLowerCase() : null,
      phone: channel == 0 ? identity : null,
      dialCode: _dialCode,
    );
    bool sameForm() =>
        mounted &&
        owner == state.api.sessionGeneration &&
        line == state.api.accessLineGeneration &&
        identical(state, AppScope.of(context)) &&
        version == _formRevision &&
        passwordSnapshot == _secret.text &&
        channel == _channel &&
        dial == _dialCode &&
        identity == _identity.text.trim();
    void guard() {
      if (!sameForm() || route?.isCurrent == false) {
        throw const IdentityException('登录状态或账号已变化，请重试。');
      }
    }

    setState(() {
      _busy = true;
      _verificationError = false;
    });
    _pendingLoginOwner = owner;
    _pendingLoginRoute = route;
    var verifyingCode = false;
    var offerAccountLogin = false;
    try {
      final payload = <String, dynamic>{
        'login_type': channel == 2 ? 4 : channel,
        if (channel == 0) ...{'tel': identity, 'tel_area_code': _dialCode},
        if (channel == 1) 'email': identity.toLowerCase(),
        if (channel == 2) 'customer_number': identity,
      };
      if (_codeMode) {
        verifyingCode = true;
        var code = _secret.text.trim();
        var isGoogleJwt = 0;
        if (_codeReceipt != null) {
          final verified = await _codeReceipt!.verify(
            code,
            target: target,
            generation: owner,
            lineGeneration: line,
          );
          code = verified.code;
          isGoogleJwt = verified.isGoogleJwt;
        } else if (channel == 0 &&
            await _phoneUsesFirebase(
              context,
              _dialCode,
              6,
              nativeIdentity: widget.nativeIdentity,
            )) {
          throw const IdentityException('请先为当前号码获取 Firebase 验证码。');
        }
        guard();
        await state.api.post('/violet/api/account/validate/code', {
          if (channel == 0) ...{
            'tel': identity,
            'area_code': _dialCode,
            'type': '1',
          },
          if (channel == 1) ...{'email': identity.toLowerCase(), 'type': '2'},
          'code_type': 6,
          'code': code,
          'is_google_jwt': isGoogleJwt,
        });
        guard();
        payload.addAll({'verify_code': code, 'is_google_jwt': isGoogleJwt});
        verifyingCode = false;
      } else {
        payload['password'] = state.api.hashPassword(passwordSnapshot);
      }
      guard();
      await state.login(payload);
      // ApiClient 每次安装会话先撤销旧请求、再发布身份，共提升两次代数。
      // 只接受本次一次安装，不能把另一页面随后建立的会话当作本表单成功。
      final acceptedGeneration = owner + 2;
      final acceptedToken = state.api.token;
      final acceptedUser = state.api.userId;
      bool authorized() {
        if (store == null ||
            !identical(_remembered, store) ||
            !identical(_rememberedOwner, state) ||
            RememberedLoginStore.contextFor(state.runtime) != store.context ||
            !state.api.isCustomer ||
            state.api.sessionGeneration != acceptedGeneration ||
            state.api.token != acceptedToken ||
            state.api.userId != acceptedUser ||
            version != _formRevision ||
            !_remember ||
            _codeMode ||
            route?.isActive != true ||
            route?.isCurrent != true) {
          return false;
        }
        final navigatorContext = route!.navigator?.context;
        if (navigatorContext == null ||
            !navigatorContext.mounted ||
            !identical(AppScope.of(navigatorContext), state)) {
          return false;
        }
        if (!mounted && !_disposedForAcceptedLogin) return false;
        final current = LoginIdentity(
          channel: RememberedLoginChannel.values[_channel],
          account: _lastIdentity,
          dialCode: _dialCode,
          countryKey: textValue(_country['key']),
        );
        return identitySnapshot.matches(current) &&
            passwordSnapshot == _lastSecret;
      }

      if (rememberSnapshot && authorized()) {
        try {
          final saved = await store!.save(
            identitySnapshot,
            passwordSnapshot,
            authorized: authorized,
          );
          if (saved && mounted && authorized()) {
            final entries = await store.list();
            if (mounted && authorized()) {
              setState(() => _savedAccounts = entries);
            }
          }
        } catch (_) {
          if (messenger.mounted) {
            messenger.showSnackBar(SnackBar(content: Text(storageFailure)));
          }
        }
        await store!.drain();
      }
      if (!mounted ||
          !identical(state, AppScope.of(context)) ||
          sourceContext !=
              RememberedLoginStore.contextFor(AppScope.of(context).runtime) ||
          state.api.sessionGeneration != acceptedGeneration ||
          !state.api.isCustomer ||
          route?.isCurrent == false) {
        return;
      }
      final complete = widget.onAuthenticated;
      if (complete != null) {
        complete();
      } else {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (error) {
      if (mounted &&
          identical(state, AppScope.of(context)) &&
          route?.isCurrent != false) {
        if (_s86 && error is AccountLoginRequired && channel != 2) {
          offerAccountLogin = sameForm();
        } else if (_s86 && verifyingCode && sameForm()) {
          _timer?.cancel();
          setState(() {
            _countdown = 0;
            _verificationError = true;
          });
        } else {
          showMessage(context, _identityMessage(context, error));
        }
      }
    } finally {
      _pendingLoginOwner = null;
      if (mounted) setState(() => _busy = false);
    }
    if (offerAccountLogin && sameForm() && route?.isCurrent != false) {
      final action = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(state.t('loginS86.accountNoticeTitle')),
          content: Text(
            state.t(
              channel == 1
                  ? 'loginS86.emailLoginRestricted'
                  : 'loginS86.phoneLoginRestricted',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(state.t('login2.customerService')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(state.t('loginS86.useAccountLogin')),
            ),
          ],
        ),
      );
      if (!mounted || !sameForm() || route?.isCurrent == false) return;
      if (action == true) {
        _setChannel(RememberedLoginChannel.account.index);
      } else if (action == false) {
        await _contactService(context);
      }
    }
  }

  Future<void> _sendCode() async {
    if (_modern && !_agree) {
      showMessage(context, _tr(context, 'register_private_tips'));
      return;
    }
    if (_sending || _countdown > 0 || _identity.text.trim().isEmpty) return;
    final identity = _identity.text.trim();
    final channel = _channel;
    final dial = _dialCode;
    final country = textValue(_country['key'], 'CN');
    final codeMode = _codeMode;
    bool current() =>
        mounted &&
        _codeMode == codeMode &&
        _channel == channel &&
        _dialCode == dial &&
        textValue(_country['key'], 'CN') == country &&
        _identity.text.trim() == identity;
    if (channel == 0 && !isValidMobileNumber(identity, country)) {
      showMessage(context, _tr(context, 'phone_error'));
      return;
    }
    setState(() => _sending = true);
    try {
      final result = await sendNativeVerification(
        context,
        email: channel == 1 ? identity : null,
        phone: channel == 0 ? identity : null,
        dialCode: dial,
        country: country,
        type: 6,
        nativeIdentity: widget.nativeIdentity,
        isCurrent: current,
      );
      if (result == null || !current()) return;
      _codeReceipt?.firebase?.cancel();
      _codeReceipt = result['identity_receipt'] as IdentityCodeReceipt?;
      _timer?.cancel();
      setState(() {
        _countdown = 60;
        _verificationError = false;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _countdown <= 1) {
          timer.cancel();
          if (mounted) setState(() => _countdown = 0);
        } else {
          setState(() => _countdown--);
        }
      });
    } catch (e) {
      if (mounted && current()) {
        showMessage(context, _identityMessage(context, e));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _agreementFooter(BuildContext context) {
    final t = AppScope.of(context).t;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: _agree,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _agree = v ?? false),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Wrap(
              children: [
                Text(
                  t('have_read_and_agree'),
                  style: const TextStyle(fontSize: 12),
                ),
                InkWell(
                  onTap: () => openLink(
                    context,
                    textValue(
                      asMap(
                        AppScope.of(context).schema['h5_config'],
                      )['user_agreement_url'],
                    ),
                  ),
                  child: Text(
                    t('agreement_label'),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                InkWell(
                  onTap: () => openLink(
                    context,
                    textValue(
                      asMap(
                        AppScope.of(context).schema['h5_config'],
                      )['privacy_policy_url'],
                    ),
                  ),
                  child: Text(
                    t('privacy_label'),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.primary,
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

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    final account = _channel == 2;
    final automaticCode =
        _codeMode && _codeReceipt?.canVerifyWithoutCode == true;
    final joined = _channel == 0 && (_classic || _modern);
    Widget identityField([FocusNode? focus]) => TextFormField(
      controller: _identity,
      focusNode: focus,
      style: _classic || _modern
          ? const TextStyle(fontSize: 14, height: 22 / 14)
          : null,
      enabled: !_busy && !_sending,
      keyboardType: switch (_channel) {
        1 => TextInputType.emailAddress,
        0 when _classic => TextInputType.phone,
        _ => TextInputType.number,
      },
      autocorrect: false,
      inputFormatters: switch (_channel) {
        0 when _classic => null,
        1 => [_singleLineEmail],
        _ => [FilteringTextInputFormatter.digitsOnly],
      },
      decoration: _loginDecoration(context).copyWith(
        border: joined ? InputBorder.none : null,
        enabledBorder: joined ? InputBorder.none : null,
        focusedBorder: joined ? InputBorder.none : null,
        suffixIcon: _currentSavedAccounts.isEmpty
            ? null
            : _RememberedAccountMenu(
                entries: _currentSavedAccounts,
                selected: _loginIdentity,
                enabled: !_busy && !_sending,
                onSelected: _selectSavedAccount,
              ),
        hintText: account
            ? t('loginS86.accountPlaceholder')
            : _channel == 0
            ? t('input_phone_number')
            : t('please_input_email'),
      ),
      validator: (value) {
        final v = value?.trim() ?? '';
        if (account) {
          return RegExp(r'^[1-9]\d{0,11}$').hasMatch(v)
              ? null
              : t('loginS86.accountInvalid');
        }
        if (_channel == 1) {
          return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v)
              ? null
              : t('email_error');
        }
        if (v.isEmpty) return t('input_phone_number');
        if (_classic && !_codeMode) return null;
        return isValidMobileNumber(v, textValue(_country['key']))
            ? null
            : t('phone_error');
      },
    );
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: _modern
            ? 68
            : _classic
            ? 50
            : 65.38,
        automaticallyImplyLeading: !_modern,
        leading: _modern
            ? const Padding(
                padding: EdgeInsets.only(left: 16),
                child: Center(
                  child: S86Image(
                    'assets/images/logo.svg',
                    width: 36,
                    height: 36,
                  ),
                ),
              )
            : Navigator.canPop(context)
            ? const BackButton()
            : null,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: IconButton.filledTonal(
              style: IconButton.styleFrom(
                backgroundColor: configuredColor(context, 'var(--color-bg-2)'),
              ),
              onPressed: () => _contactService(context),
              icon: S86Image(
                'assets/images/register2/service.svg',
                width: 18,
                height: 18,
                color: Theme.of(context).brightness == Brightness.dark
                    ? Colors.white
                    : null,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            _classic ? 14 : 16,
            _modern
                ? 22
                : _classic
                ? 5
                : 4,
            _classic ? 14 : 16,
            28,
          ),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!_modern && !_classic) ...[
                  const S86Image(
                    'assets/images/logo.svg',
                    width: 50,
                    height: 50,
                  ),
                  const SizedBox(height: 19),
                ],
                Text(
                  t(
                    _classic
                        ? (_codeMode ? 'sms_code_login' : 'password_login')
                        : 'login2.welcome',
                  ),
                  style: TextStyle(
                    fontSize: _classic ? 22 : 24,
                    fontWeight: _modern ? FontWeight.w600 : FontWeight.w700,
                    height: 1.2,
                  ),
                ),
                SizedBox(
                  height: _classic
                      ? 40
                      : _modern
                      ? 15
                      : 25,
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _LoginTab(
                        t(_classic ? 'phone' : 'login2.phoneLogin'),
                        _channel == 0,
                        () => _setChannel(0),
                        variant: widget.variant,
                      ),
                      SizedBox(
                        width: MediaQuery.sizeOf(context).width < 360 ? 24 : 35,
                      ),
                      _LoginTab(
                        t(_classic ? 'email' : 'login2.emailLogin'),
                        _channel == 1,
                        () => _setChannel(1),
                        variant: widget.variant,
                      ),
                      if (!_modern && !_classic) ...[
                        SizedBox(
                          width: MediaQuery.sizeOf(context).width < 360
                              ? 24
                              : 35,
                        ),
                        _LoginTab(
                          t('loginS86.accountLogin'),
                          _channel == 2,
                          () => _setChannel(2),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(
                  height: _classic
                      ? 22
                      : _modern
                      ? 20
                      : 25,
                ),
                Container(
                  decoration: joined
                      ? BoxDecoration(
                          border: Border.all(
                            color: Theme.of(context).dividerColor,
                          ),
                          borderRadius: BorderRadius.circular(8),
                        )
                      : null,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_channel == 0) ...[
                        SizedBox(
                          width: _classic
                              ? 70
                              : _modern
                              ? 76
                              : 100,
                          height: 48,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.onSurface,
                              side: joined
                                  ? BorderSide.none
                                  : BorderSide(
                                      color: Theme.of(context).dividerColor,
                                      width: .5,
                                    ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: _busy || _sending
                                ? null
                                : () async {
                                    final selected = await showCountryPicker(
                                      context,
                                      selected: _country,
                                      rememberSelection: true,
                                      mode: _classic
                                          ? CountryPickerMode.classic
                                          : CountryPickerMode.dial,
                                    );
                                    if (selected != null && mounted) {
                                      _formRevision++;
                                      _restoreAllowed = true;
                                      setState(
                                        () => _applyForm(() {
                                          _country = selected;
                                          _dialCode = textValue(
                                            selected['code'],
                                            '+86',
                                          );
                                          _timer?.cancel();
                                          _codeReceipt?.firebase?.cancel();
                                          _codeReceipt = null;
                                          _countdown = 0;
                                          _verificationError = false;
                                          _secret.clear();
                                          _passwordDraft = '';
                                          _remember = false;
                                        }),
                                      );
                                      _restoreForCurrent(latest: true);
                                    }
                                  },
                            child: Row(
                              children: [
                                if (textValue(
                                  _country['flag_url'] ?? _country['flag'],
                                ).isNotEmpty) ...[
                                  S86Image(
                                    textValue(
                                      _country['flag_url'] ?? _country['flag'],
                                    ),
                                    width: 20,
                                    height: 20,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Text(
                                    _dialCode,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                                const Icon(Icons.keyboard_arrow_down, size: 16),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(width: joined ? 0 : 12),
                      ],
                      Expanded(
                        child: _channel == 1 && !_classic
                            ? _EmailDomainSuggestions(
                                controller: _identity,
                                surface: configuredColor(
                                  context,
                                  _modern
                                      ? 'var(--color-bg)'
                                      : 'var(--color-bg-card)',
                                ),
                                fieldBuilder: identityField,
                              )
                            : identityField(),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: _classic ? 8 : 20),
                TextFormField(
                  controller: _secret,
                  readOnly: automaticCode,
                  style: _classic || _modern
                      ? const TextStyle(fontSize: 14, height: 22 / 14)
                      : null,
                  enabled: !_busy && !_sending,
                  obscureText: !_codeMode && !_visible,
                  keyboardType: _codeMode
                      ? TextInputType.number
                      : TextInputType.visiblePassword,
                  inputFormatters: _codeMode
                      ? [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ]
                      : null,
                  decoration: _loginDecoration(context).copyWith(
                    errorText: _codeMode && _verificationError
                        ? t('loginS86.verificationError')
                        : null,
                    errorMaxLines: 3,
                    hintText: _codeMode
                        ? t(
                            automaticCode
                                ? 'verification_success'
                                : 'loginS86.verificationPlaceholder',
                          )
                        : t(
                            account
                                ? 'loginS86.accountPasswordPlaceholder'
                                : 'loginS86.passwordPlaceholder',
                          ),
                    suffixIcon: _codeMode
                        ? TextButton(
                            onPressed: _busy || _sending || _countdown > 0
                                ? null
                                : _sendCode,
                            child: Text(
                              _countdown > 0
                                  ? '${_countdown}s'
                                  : t(
                                      _verificationError
                                          ? 'loginS86.retryCode'
                                          : 'get_verification_code',
                                    ),
                              style: const TextStyle(fontSize: 12),
                            ),
                          )
                        : IconButton(
                            onPressed: () =>
                                setState(() => _visible = !_visible),
                            icon: Icon(
                              _visible
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                            ),
                          ),
                  ),
                  validator: (v) => _codeMode
                      ? automaticCode || RegExp(r'^\d{6}$').hasMatch(v ?? '')
                            ? null
                            : t('loginS86.verificationPlaceholder')
                      : (v?.isNotEmpty == true
                            ? null
                            : t('loginS86.passwordPlaceholder')),
                  onFieldSubmitted: (_) => _login(),
                ),
                Row(
                  children: [
                    if (!_codeMode)
                      Expanded(
                        child: _RememberPasswordOption(
                          value: _remember,
                          onChanged: _setRemember,
                        ),
                      ),
                    if (_codeMode) const Spacer(),
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _busy ? null : _openRecovery,
                          child: Text(
                            t('forget_the_password'),
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).textTheme.bodySmall?.color,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_modern) _agreementFooter(context),
                Center(
                  child: SizedBox(
                    width: _classic ? 200 : double.infinity,
                    height: 48,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            _classic ? 999 : 8,
                          ),
                        ),
                      ),
                      onPressed: _busy ? null : _login,
                      child: Text(_busy ? t('loading') : t('login')),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (!account)
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 4,
                    spacing: 8,
                    children: [
                      if (!account)
                        TextButton(
                          onPressed: _busy || _sending ? null : _setMode,
                          child: Text(
                            t(_codeMode ? 'password_login' : 'sms_code_login'),
                          ),
                        )
                      else
                        const SizedBox(),
                      TextButton(
                        onPressed: () {
                          if (widget.inviteCode.isNotEmpty) {
                            openLink(
                              context,
                              _modern
                                  ? '/mine/register2'
                                  : '/mine/login/register',
                              params: {'invite_code': widget.inviteCode},
                            );
                          } else {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                settings: RouteSettings(
                                  name: _registrationPath(widget.variant),
                                ),
                                builder: (_) => RegisterPage(
                                  variant: widget.variant,
                                  nativeIdentity: widget.nativeIdentity,
                                ),
                              ),
                            );
                          }
                        },
                        child: Text(t('loginS86.openAccount')),
                      ),
                    ],
                  ),
                if (kIsWeb &&
                    (_classic || _modern) &&
                    _oauthEntry(
                      _oauthConfigs,
                      textValue(_country['key']),
                    ).isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Center(
                    child: Text(
                      t('login2.otherLoginMethods'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () async {
                              if ((_modern || _classic) && !_agree) {
                                showMessage(
                                  context,
                                  t('register_private_tips'),
                                );
                                return;
                              }
                              setState(() => _busy = true);
                              try {
                                await _googleSignIn(
                                  context,
                                  country: _country,
                                  configs: _oauthConfigs,
                                  classic: _classic,
                                  inviteCode: normalizeInviteCode(
                                    widget.inviteCode.isEmpty
                                        ? AppScope.of(
                                            context,
                                          ).registrationInviteCode
                                        : widget.inviteCode,
                                  ),
                                  onAuthenticated: widget.onAuthenticated,
                                );
                              } catch (error) {
                                if (context.mounted) {
                                  showMessage(
                                    context,
                                    _identityMessage(context, error),
                                  );
                                }
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                      icon: const S86Image(
                        'assets/images/profile/google_icon.png',
                        width: 20,
                        height: 20,
                      ),
                      label: const Text('Google'),
                    ),
                  ),
                ],
                if (_classic) _agreementFooter(context),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RememberPasswordOption extends StatelessWidget {
  const _RememberPasswordOption({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;
  @override
  Widget build(BuildContext context) => Semantics(
    checked: value,
    label: AppScope.of(context).t('rememberLogin.label'),
    child: InkWell(
      onTap: () => onChanged(!value),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              value ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 16,
              color: value
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).textTheme.bodySmall?.color,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                AppScope.of(context).t('rememberLogin.label'),
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).textTheme.bodySmall?.color,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _RememberedAccountMenu extends StatelessWidget {
  const _RememberedAccountMenu({
    required this.entries,
    required this.selected,
    required this.enabled,
    required this.onSelected,
  });
  final List<RememberedLogin> entries;
  final LoginIdentity selected;
  final bool enabled;
  final ValueChanged<RememberedLogin> onSelected;
  @override
  Widget build(BuildContext context) => PopupMenuButton<RememberedLogin>(
    tooltip: AppScope.of(context).t('rememberLogin.savedAccounts'),
    enabled: enabled,
    icon: const Icon(Icons.keyboard_arrow_down, size: 16),
    position: PopupMenuPosition.under,
    constraints: BoxConstraints(
      minWidth: 0,
      maxWidth: (MediaQuery.sizeOf(context).width - 32).clamp(0.0, 246.0),
      maxHeight: (MediaQuery.sizeOf(context).height / 2).clamp(0.0, 320.0),
    ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    color: Theme.of(context).brightness == Brightness.dark
        ? const Color(0xff181b22)
        : Colors.white,
    onSelected: onSelected,
    itemBuilder: (context) => [
      for (final entry in entries)
        PopupMenuItem(
          value: entry,
          child: Semantics(
            selected: entry.identity.matches(selected),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    entry.identity.account,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                if (entry.identity.matches(selected))
                  Icon(
                    Icons.check,
                    size: 16,
                    color: Theme.of(context).colorScheme.primary,
                  ),
              ],
            ),
          ),
        ),
    ],
  );
}

InputDecoration _loginDecoration(BuildContext context) {
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide(color: Theme.of(context).dividerColor, width: .5),
  );
  return InputDecoration(
    filled: true,
    fillColor: Theme.of(context).brightness == Brightness.dark
        ? const Color(0xff181b22)
        : Colors.white,
    border: border,
    enabledBorder: border,
    disabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: BorderSide(color: Theme.of(context).colorScheme.primary),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
  );
}

class _LoginTab extends StatelessWidget {
  const _LoginTab(
    this.label,
    this.active,
    this.onTap, {
    this.variant = LoginPageVariant.s86,
  });
  final LoginPageVariant variant;
  final String label;
  final bool active;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: variant == LoginPageVariant.classic && active
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: active
                  ? Theme.of(context).colorScheme.onSurface
                  : Theme.of(context).textTheme.bodySmall?.color,
            ),
          ),
        ),
        Container(
          height: variant == LoginPageVariant.classic
              ? 0
              : variant == LoginPageVariant.modern
              ? 4
              : 2,
          width: variant == LoginPageVariant.modern ? 24 : 40,
          color: active
              ? Theme.of(context).colorScheme.onSurface
              : Colors.transparent,
        ),
      ],
    ),
  );
}

Future<void> _contactService(BuildContext context) =>
    openLink(context, '/mine/service');

/// Register2NoticePopup's modern verification help, shared by binding/recovery.
Future<void> showVerificationCodeHelp(
  BuildContext context, {
  required bool email,
  required bool Function() isCurrent,
}) async {
  final app = AppScope.of(context),
      generation = AppScope.of(context).api.sessionGeneration;
  bool current() =>
      context.mounted &&
      identical(AppScope.of(context), app) &&
      app.api.sessionGeneration == generation &&
      isCurrent();
  final service = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: configuredColor(context, 'var(--color-popup-bg)'),
    barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(19)),
    ),
    builder: (sheet) => SafeArea(
      top: false,
      child: SizedBox(
        height: 334,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    Container(
                      width: 48,
                      height: 4,
                      margin: const EdgeInsets.only(top: 10),
                      decoration: BoxDecoration(
                        color: Theme.of(sheet).dividerColor,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 10),
                    S86Image(
                      'assets/images/binding2/${email ? 'email' : 'phone'}-code-help.png',
                      width: 125,
                      height: 115,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      app.t('newRegister.didNotReceiveCode'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        app.t(
                          email
                              ? 'newRegister.checkEmailSupportTip'
                              : 'newRegister.checkPhoneAndSpam',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          height: 22 / 14,
                          color: configuredColor(sheet, 'var(--color-text-2)'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(15, 15, 15, 24),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: Theme.of(sheet).dividerColor),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          backgroundColor: configuredColor(
                            sheet,
                            'var(--color-bg-card)',
                          ),
                          foregroundColor: configuredColor(
                            sheet,
                            'var(--color-text-3)',
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => Navigator.pop(sheet, false),
                        child: Text(app.t('close')),
                      ),
                    ),
                  ),
                  const SizedBox(width: 19),
                  Expanded(
                    child: SizedBox(
                      height: 46,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => Navigator.pop(sheet, true),
                        child: Text(app.t('online_custom')),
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
  );
  if (service == true && context.mounted && current()) {
    await openLink(context, '/mine/service');
  }
}

String _identityMessage(BuildContext context, Object error) {
  final typed = identityError(error);
  return typed.translationKey == null
      ? typed.message
      : AppScope.of(context).t(typed.translationKey!);
}

String _verificationTarget({
  String? email,
  String? phone,
  required String dialCode,
}) =>
    email?.trim().toLowerCase() ??
    '${dialCode.startsWith('+') ? dialCode : '+$dialCode'}${phone?.trim() ?? ''}';

List<Map<String, dynamic>> _registrationConfigs(dynamic data) =>
    asMaps(data).isNotEmpty
    ? asMaps(data)
    : asMaps(asMap(data)['list'] ?? asMap(data)['configs']);
List<String> _registrationDocumentTypes(dynamic options) {
  const supported = ['ID_CARD', 'PASSPORT', 'DRIVER_LICENSE'];
  return options is List && options.isNotEmpty
      ? supported.where(options.contains).toList()
      : supported.toList();
}

String _defaultRegistrationDocument(List<String> options) =>
    options.contains('ID_CARD') ? 'ID_CARD' : options.firstOrNull ?? '';

Map<String, dynamic> _oauthEntry(
  List<Map<String, dynamic>> configs,
  String country,
) {
  final config =
      configs
          .where((e) => e['scope'] == country && e['enabled'] == true)
          .firstOrNull ??
      configs
          .where((e) => e['scope'] == 'GLOBAL' && e['enabled'] == true)
          .firstOrNull ??
      {};
  bool permitsGoogle(Map<String, dynamic> entry) {
    final providers = entry['providers'];
    return providers is List && providers.contains('google');
  }

  final oauth = asMaps(config['entry'])
      .where(
        (entry) =>
            entry['entry_type'] == 'OAUTH' &&
            entry['enabled'] == true &&
            (!kIsWeb || permitsGoogle(entry)),
      )
      .firstOrNull;
  return oauth != null && permitsGoogle(oauth) ? oauth : const {};
}

Future<bool> _phoneUsesFirebase(
  BuildContext context,
  String dialCode,
  int type, {
  NativeIdentity? nativeIdentity,
}) async {
  if (!const {1, 2, 6, 7}.contains(type)) return false;
  if (!kIsWeb &&
      !await (nativeIdentity ?? NativeIdentity.instance).isNativeConfigured()) {
    return false;
  }
  if (!context.mounted) return false;
  final Map<String, dynamic> result;
  try {
    result = asMap(
      await AppScope.of(
        context,
      ).api.get('/violet/api/user/get/phone_verification_method'),
    );
  } on ApiException {
    if (kIsWeb) rethrow;
    return false;
  }
  final methods = asMaps(result['data'])
      .where(
        (item) => textValue(item['area_code'])
            .split(',')
            .map((value) => value.trim().replaceAll('+', ''))
            .contains(dialCode.replaceAll('+', '')),
      )
      .toList();
  methods.sort(
    (a, b) => (int.tryParse(textValue(a['sorts'])) ?? 0).compareTo(
      int.tryParse(textValue(b['sorts'])) ?? 0,
    ),
  );
  return methods.isNotEmpty && textValue(methods.first['istype']) == '7';
}

Future<void> _googleSignIn(
  BuildContext context, {
  required Map<String, dynamic> country,
  required List<Map<String, dynamic>> configs,
  required bool classic,
  VoidCallback? onAuthenticated,
  NativeIdentity? nativeIdentity,
  String inviteCode = '',
}) async {
  final state = AppScope.of(context);
  final owner = state.api.sessionGeneration;
  final line = state.api.accessLineGeneration;
  final route = ModalRoute.of(context);
  bool ownsRoute() =>
      context.mounted &&
      identical(AppScope.of(context), state) &&
      (kIsWeb ||
          (route?.isCurrent != false &&
              line == state.api.accessLineGeneration));
  void guard() {
    if (!ownsRoute() || owner != state.api.sessionGeneration) {
      throw const IdentityException('登录状态已变化，请重试。');
    }
  }

  guard();
  final identity = await (nativeIdentity ?? NativeIdentity.instance).google(
    language: state.locale,
    guard: kIsWeb ? null : guard,
  );
  if (identity == null) return;
  guard();
  final verification = asMap(
    await state.api.post('/violet/api/oauth/third-party/verify', {
      'id_token': identity.firebaseIdToken,
      'login_type': 2,
      'app_id': 1,
      'platform': 'h5',
    }),
  );
  guard();
  final oauth = textValue(verification['oauth_token']);
  if (oauth.isEmpty) throw const IdentityException('第三方身份验证未返回业务凭证。');
  if (verification['user_exist'] == true) {
    final result = asMap(
      await state.api.post('/violet/api/account/oauth/login', {
        'oauth_token': oauth,
      }),
    );
    guard();
    if (textValue(result['token']).isEmpty) {
      throw const IdentityException('第三方登录未返回有效会话。');
    }
    final before = state.api.sessionGeneration;
    await state.adoptRegistrationSession(result);
    if (context.mounted &&
        ownsRoute() &&
        _isRegistrationSession(state, result, before)) {
      if (onAuthenticated != null) {
        onAuthenticated();
      } else {
        final navigator = Navigator.of(context);
        if (!kIsWeb) {
          final profile = state.tabs.indexWhere(
            (tab) => configuredTabPath(tab) == '/mine',
          );
          if (profile >= 0) state.selectTab(profile);
        }
        navigator.popUntil((route) => route.isFirst);
      }
    }
    return;
  }
  _RegistrationResult.forgetVerifiedOutcome(state);
  final result = asMap(
    await state.api.post('/violet/api/register/start', {
      'oauth_token': oauth,
      'country': country['key'],
      'language': state.api.languageHeader,
      'invite_code': inviteCode,
    }),
  );
  guard();
  state.attribution?.registrationSucceeded(result, inviteCode);
  if (result['next_step'] == 'IDENTITY') {
    final step =
        asMaps(_oauthEntry(configs, textValue(country['key']))['steps'])
            .where(
              (step) =>
                  step['step_code'] == 'IDENTITY' && step['enabled'] == true,
            )
            .firstOrNull ??
        {};
    final token = textValue(result['register_token']);
    if (token.isEmpty) throw const IdentityException('注册凭证已失效，请重试。');
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: _registrationIdentityPath(classic)),
        builder: (_) => RegistrationIdentityPage(
          registerToken: token,
          classic: classic,
          owner: state,
          ownerGeneration: owner,
          fields: asMaps(step['fields']),
          country: country,
          account: identity.email,
          inviteCode: inviteCode,
        ),
      ),
    );
  } else {
    final before = state.api.sessionGeneration;
    if (textValue(result['token']).isNotEmpty) {
      await state.adoptRegistrationSession(result);
    }
    if (context.mounted &&
        ownsRoute() &&
        _isRegistrationSession(state, result, before)) {
      final page = _RegistrationResult.verified(
        result: result,
        account: identity.email,
        classic: classic,
        owner: state,
        generation: state.api.sessionGeneration,
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: RouteSettings(name: _registrationResultPath(classic)),
          builder: (_) => page,
        ),
      );
    }
  }
}

typedef _RegistrationInstall = ({
  AppState owner,
  int generation,
  String token,
  String user,
});
bool _acceptsRegistrationInstall(
  _RegistrationInstall? snapshot,
  AppState app,
) =>
    snapshot != null &&
    identical(snapshot.owner, app) &&
    app.api.sessionGeneration == snapshot.generation + 2 &&
    snapshot.token.isNotEmpty &&
    snapshot.user.isNotEmpty &&
    app.api.token == snapshot.token &&
    app.api.userId == snapshot.user;

bool _isRegistrationSession(
  AppState state,
  Map<String, dynamic> result,
  int before,
) {
  final token = textValue(result['token']);
  return token.isEmpty
      ? state.api.sessionGeneration == before
      : state.api.sessionGeneration == before + 2 &&
            state.api.token == token &&
            state.api.userId == textValue(result['user_id']);
}

typedef NativeSmsSender =
    Future<FirebaseSmsChallenge> Function(
      String phone, {
      required String language,
    });

/// Authenticated fund verification mirrors fundPasswordVCode.ts. Only its
/// Firebase branch reads and locally decodes the account's bound phone.
Future<IdentityCodeReceipt?> sendFundVerification(
  BuildContext context, {
  String? email,
  required String phone,
  required String dialCode,
  required String country,
  bool Function()? isCurrent,
  NativeSmsSender? sendSms,
  NativeIdentity? nativeIdentity,
}) async {
  final app = AppScope.of(context);
  final generation = app.api.sessionGeneration;
  final line = app.api.accessLineGeneration;
  final route = ModalRoute.of(context);
  void guard() {
    if (!context.mounted ||
        !identical(AppScope.of(context), app) ||
        app.api.sessionGeneration != generation ||
        (!kIsWeb &&
            (route?.isCurrent == false ||
                app.api.accessLineGeneration != line)) ||
        isCurrent?.call() == false) {
      throw const IdentityException('验证对象或登录状态已变化，请重试。');
    }
  }

  final normalizedEmail = email?.trim().toLowerCase();
  final dial = dialCode.startsWith('+') ? dialCode : '+$dialCode';
  final identity = nativeIdentity ?? NativeIdentity.instance;
  if (normalizedEmail == null &&
      await _phoneUsesFirebase(context, dial, 7, nativeIdentity: identity)) {
    guard();
    final data = asMap(await app.api.get('/violet/api/user/phone_decoder'));
    guard();
    final decoded = decodePhoneNumber(textValue(data['phone']));
    final target = dial + decoded;
    FirebaseSmsChallenge? challenge;
    try {
      challenge = sendSms == null
          ? await identity.sendSms(target, language: app.locale, guard: guard)
          : await sendSms(target, language: app.locale);
      guard();
      return IdentityCodeReceipt(
        target: target,
        generation: generation,
        firebase: challenge,
        lineGeneration: kIsWeb ? null : line,
      );
    } catch (_) {
      challenge?.cancel();
      rethrow;
    }
  }
  guard();
  if (!context.mounted) return null;
  final captcha = await showS86Captcha(context);
  if (captcha == null) return null;
  guard();
  await app.api.post('/violet/api/user/send_vcode', {
    ...captcha,
    'code_type': 7,
    'email': ?normalizedEmail,
  });
  guard();
  return IdentityCodeReceipt(
    target: normalizedEmail ?? dial + phone,
    generation: generation,
  );
}

Future<Map<String, dynamic>?> sendNativeVerification(
  BuildContext context, {
  String? email,
  String? phone,
  required String dialCode,
  required String country,
  required int type,
  NativeSmsSender? sendSms,
  NativeIdentity? nativeIdentity,
  bool Function()? isCurrent,
}) async {
  final state = AppScope.of(context);
  final owner = state.api.sessionGeneration;
  final line = state.api.accessLineGeneration;
  final route = ModalRoute.of(context);
  final target = _verificationTarget(
    email: email,
    phone: phone,
    dialCode: dialCode,
  );
  void guard() {
    if (!context.mounted ||
        !identical(AppScope.of(context), state) ||
        owner != state.api.sessionGeneration ||
        (!kIsWeb &&
            (route?.isCurrent == false ||
                state.api.accessLineGeneration != line)) ||
        isCurrent?.call() == false) {
      throw const IdentityException('登录状态已变化，请重新获取验证码。');
    }
  }

  final identity = nativeIdentity ?? NativeIdentity.instance;
  if (phone != null &&
      await _phoneUsesFirebase(
        context,
        dialCode,
        type,
        nativeIdentity: identity,
      )) {
    guard();
    final requiresExistingPhone = !kIsWeb && type == 6;
    if (type == 2 || requiresExistingPhone) {
      var registered = false;
      try {
        await state.api.post('/violet/api/account/check-unique', {
          'tel': phone,
          'countrycode': country,
          'tel_area_code': dialCode,
        });
      } on ApiException catch (error) {
        final duplicate = textValue(asMap(error.data)['duplicate_field']);
        if (!requiresExistingPhone ||
            error.outcomeUnknown ||
            error.code != 120009 ||
            (duplicate.isNotEmpty && duplicate != 'tel')) {
          rethrow;
        }
        registered = true;
      }
      guard();
      if (requiresExistingPhone && !registered) {
        throw IdentityException(state.t('account_not_exist'));
      }
    }
    final challenge = sendSms == null
        ? await identity.sendSms(target, language: state.locale, guard: guard)
        : await sendSms(target, language: state.locale);
    try {
      guard();
      return {
        'identity_receipt': IdentityCodeReceipt(
          target: target,
          generation: owner,
          firebase: challenge,
          lineGeneration: kIsWeb ? null : line,
        ),
      };
    } catch (_) {
      challenge.cancel();
      rethrow;
    }
  }
  if (!context.mounted) return null;
  guard();
  final captcha = await showS86Captcha(context);
  if (captcha == null || !context.mounted) return null;
  guard();
  String? session;
  if (type == 2) {
    await state.api.post('/violet/api/account/check-unique', {
      'email': ?email,
      'tel': ?phone,
      'countrycode': country,
      'tel_area_code': dialCode,
    });
    guard();
    session = textValue(
      asMap(
        await state.api.post('/violet/api/account/vcode_session', {}),
      )['session_id'],
    );
    guard();
  }
  final result = asMap(
    await state.api.get(
      email != null
          ? '/violet/api/account/email_vcode'
          : '/violet/api/account/sms_vcode',
      query: {
        ...captcha,
        'type': type,
        'country_code': country,
        'vcode_session_id': session,
        'email': ?email,
        if (phone != null) ...{'tel': phone, 'tel_area_code': dialCode},
      },
    ),
  );
  guard();
  return {
    ...result,
    'vcode_session_id': session,
    'identity_receipt': IdentityCodeReceipt(target: target, generation: owner),
  };
}

enum CountryPickerMode { classic, country, dial }

Future<Map<String, dynamic>?> showCountryPicker(
  BuildContext context, {
  Map<String, dynamic>? selected,
  required CountryPickerMode mode,
  bool rememberSelection = false,
}) async {
  final app = AppScope.of(context);
  final generation = app.api.sessionGeneration;
  final pending = mode == CountryPickerMode.classic
      ? Navigator.of(context).push<Map<String, dynamic>>(
          MaterialPageRoute(
            builder: (_) => CountryPage(
              selected: selected,
              loadDefault: rememberSelection && selected == null,
            ),
          ),
        )
      : showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          enableDrag: false,
          backgroundColor: configuredColor(context, 'var(--color-popup-bg)'),
          barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          constraints: const BoxConstraints(maxWidth: 600),
          builder: (_) => _CountrySheet(selected: selected, mode: mode),
        );
  final result = await pending;
  if (result == null ||
      !context.mounted ||
      !identical(AppScope.of(context), app) ||
      app.api.sessionGeneration != generation) {
    return null;
  }
  if (rememberSelection) {
    unawaited(PhoneCountryPreferences(app.api).remember(result));
  }
  return result;
}

class CountryPage extends StatelessWidget {
  const CountryPage({
    super.key,
    this.selected,
    this.rememberSelection = false,
    this.loadDefault = false,
  });
  final Map<String, dynamic>? selected;
  final bool rememberSelection;
  final bool loadDefault;
  @override
  Widget build(BuildContext context) => PageFrame(
    title: AppScope.of(context).t('country_of_registration'),
    child: _CountrySheet(
      selected: selected,
      mode: CountryPickerMode.classic,
      rememberSelection: rememberSelection,
      loadDefault: rememberSelection || loadDefault,
    ),
  );
}

class _CountrySheet extends StatefulWidget {
  const _CountrySheet({
    this.selected,
    required this.mode,
    this.rememberSelection = false,
    this.loadDefault = false,
  });
  final Map<String, dynamic>? selected;
  final CountryPickerMode mode;
  final bool rememberSelection;
  final bool loadDefault;
  @override
  State<_CountrySheet> createState() => _CountrySheetState();
}

class _CountrySheetState extends State<_CountrySheet> {
  List<Map<String, dynamic>>? _list;
  List<Map<String, dynamic>> _hot = [];
  late Map<String, dynamic>? _draft = widget.selected;
  final _search = TextEditingController();
  String? _error;
  bool get _classic => widget.mode == CountryPickerMode.classic;
  bool get _dial => widget.mode == CountryPickerMode.dial;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _code(Map<String, dynamic>? row) {
    return phoneCountryDialCode(row?['code'] ?? row?['tel_area_code']);
  }

  Future<void> _load() async {
    final app = AppScope.of(context);
    final generation = app.api.sessionGeneration;
    bool current() =>
        mounted &&
        identical(AppScope.of(context), app) &&
        generation == app.api.sessionGeneration;
    setState(() => _error = null);
    try {
      final preferences = PhoneCountryPreferences(app.api);
      final directory = await preferences.directory();
      if (!current()) return;
      setState(() {
        _list = directory.countries;
        _hot = directory.hot;
      });
      if (_draft == null && widget.loadDefault) {
        final preferred = await preferences.preferred();
        if (current() && _draft == null) {
          setState(() => _draft = preferred ?? defaultPhoneCountry);
        }
      }
    } catch (error) {
      if (current()) setState(() => _error = '$error');
    }
  }

  Widget _countryRow(Map<String, dynamic> country) {
    final selected =
        _draft != null &&
        country['key'] == _draft!['key'] &&
        (_classic || _code(country) == _code(_draft));
    final flag = textValue(country['flag_url'] ?? country['flag']);
    final primary = configuredColor(context, 'var(--color-theme)');
    final border = configuredColor(context, 'var(--color-border)');
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: () {
          if (_classic) {
            if (widget.rememberSelection) {
              final app = AppScope.of(context);
              unawaited(PhoneCountryPreferences(app.api).remember(country));
            }
            Navigator.pop(context, country);
          } else {
            setState(() => _draft = country);
          }
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: _classic ? 36 : 44),
          child: Row(
            spacing: _classic ? 8 : 12,
            children: [
              if (flag.isNotEmpty)
                ClipOval(
                  child: S86Image(
                    flag,
                    width: 20,
                    height: 20,
                    fit: BoxFit.cover,
                  ),
                )
              else if (_classic)
                const SizedBox.square(dimension: 20),
              Expanded(
                child: Text(
                  textValue(country['name']),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              if (_classic && selected)
                const Padding(
                  padding: EdgeInsets.only(right: 12),
                  child: S86Image(
                    'assets/images/profile/checked_alpha.svg',
                    width: 18,
                    height: 18,
                  ),
                ),
              if (_classic || _dial)
                Text(
                  _code(country),
                  style: TextStyle(
                    fontSize: 14,
                    color: configuredColor(
                      context,
                      _classic ? 'var(--color-text-3)' : 'var(--color-text-2)',
                    ),
                  ),
                ),
              if (!_classic)
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? primary : null,
                    border: Border.all(color: selected ? primary : border),
                  ),
                  child: selected
                      ? const Icon(Icons.check, size: 13, color: Colors.white)
                      : null,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _countries() {
    final t = AppScope.of(context).t;
    final error = _error;
    if (error != null) return ErrorView(message: error, onRetry: _load);
    final list = _list;
    if (list == null) return const LoadingView();
    final query = _search.text.trim().toLowerCase();
    bool matches(Map<String, dynamic> country) => [
      country['name'],
      country['key'],
      country['code'],
    ].any((value) => textValue(value).toLowerCase().contains(query));
    final hot = _hot.where(matches).toList();
    final regular = list.where(matches).toList();
    if (hot.isEmpty && regular.isEmpty) {
      return EmptyView(
        message: t(_classic ? 'no_record' : 'register2.noCountryResult'),
      );
    }
    final grouped = !_classic || query.isEmpty;
    final items = <Object>[
      if (grouped && hot.isNotEmpty)
        t(_classic ? 'hot_country' : 'register2.hotCountries'),
      ...hot,
      if (grouped && regular.isNotEmpty)
        t(_classic ? 'other_country' : 'register2.otherCountries'),
      ...regular,
    ];
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        _classic ? 14 : 16,
        _classic ? 0 : 14,
        _classic ? 14 : 16,
        18,
      ),
      itemCount: items.length,
      itemBuilder: (_, index) {
        final entry = items[index];
        return entry is String
            ? Padding(
                padding: EdgeInsets.symmetric(vertical: _classic ? 12 : 7),
                child: Text(
                  entry,
                  style: TextStyle(
                    fontSize: 12,
                    color: configuredColor(context, 'var(--color-text-3)'),
                  ),
                ),
              )
            : _countryRow(entry as Map<String, dynamic>);
      },
    );
  }

  Widget _footer() {
    final t = AppScope.of(context).t;
    final surface = configuredColor(context, 'var(--color-bg-card)');
    final primary = configuredColor(context, 'var(--color-theme)');
    final border = configuredColor(context, 'var(--color-border)');
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: border)),
      ),
      child: Row(
        spacing: 20,
        children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: primary,
                  backgroundColor: surface,
                  shape: shape,
                  textStyle: const TextStyle(fontSize: 16),
                ),
                onPressed: () => Navigator.pop(context),
                child: Text(t('cancel')),
              ),
            ),
          ),
          Expanded(
            child: SizedBox(
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(shape: shape),
                onPressed: _draft == null || _list == null || _error != null
                    ? null
                    : () => Navigator.pop(context, _draft),
                child: Text(t('confirm')),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_classic) ...[
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(
                color: configuredColor(context, 'var(--color-border)'),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
            child: Text(
              t(_dial ? 'register2.dialCodeTitle' : 'register2.countryTitle'),
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w500,
                height: 28 / 22,
              ),
            ),
          ),
        ],
        Padding(
          padding: EdgeInsets.symmetric(horizontal: _classic ? 14 : 16),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              constraints: const BoxConstraints.tightFor(height: 44),
              filled: true,
              fillColor: configuredColor(context, 'var(--color-bg-card)'),
              border: OutlineInputBorder(
                borderSide: BorderSide.none,
                borderRadius: BorderRadius.circular(_classic ? 22 : 8),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).deleteButtonTooltip,
                      icon: const Icon(Icons.cancel_outlined, size: 18),
                      onPressed: () => setState(_search.clear),
                    ),
              hintText: t(
                _classic
                    ? 'search'
                    : _dial
                    ? 'register2.searchDialCode'
                    : 'register2.searchCountry',
              ),
            ),
          ),
        ),
        Expanded(child: _countries()),
        if (!_classic) _footer(),
      ],
    );
    if (_classic) return content;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: (MediaQuery.sizeOf(context).height - 104).clamp(200.0, 740.0),
          child: content,
        ),
      ),
    );
  }
}

class RegisterPage extends StatefulWidget {
  const RegisterPage({
    super.key,
    this.variant = LoginPageVariant.s86,
    this.inviteCode = '',
    this.nativeIdentity,
  });
  final LoginPageVariant variant;
  final String inviteCode;
  final NativeIdentity? nativeIdentity;
  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  bool get _classic => widget.variant == LoginPageVariant.classic;
  NativeIdentity get _nativeIdentity =>
      widget.nativeIdentity ?? NativeIdentity.instance;
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _name = TextEditingController();
  final _document = TextEditingController();
  final _inviteCode = TextEditingController();
  List<Map<String, dynamic>>? _configs;
  String? _error;
  Map<String, dynamic> _country = defaultPhoneCountry;
  String _entryType = 'EMAIL';
  bool _agree = true;
  bool _visible = false;
  bool _confirmVisible = false;
  bool _documentVisible = false;
  bool _busy = false;
  bool _sending = false;
  bool _googleAvailable = kIsWeb;
  String? _vcodeSession;
  IdentityCodeReceipt? _codeReceipt;
  String _documentType = 'ID_CARD';
  int _codeCountdown = 0;
  Timer? _codeTimer;
  String _lastVerificationTarget = '';
  AppState? _stateOwner;
  _RegistrationInstall? _expectedInstall;
  int? _ownerGeneration;
  int _contextRevision = 0;
  bool _clearing = false;
  bool _current(AppState state, int generation, int revision) =>
      mounted &&
      identical(AppScope.of(context), state) &&
      state.api.sessionGeneration == generation &&
      revision == _contextRevision;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (_stateOwner == null && _inviteCode.text.isEmpty) {
      _inviteCode.text = normalizeInviteCode(
        widget.inviteCode.isEmpty
            ? app.registrationInviteCode
            : widget.inviteCode,
      );
    }
    if (identical(_stateOwner, app) &&
        _acceptsRegistrationInstall(_expectedInstall, app)) {
      _ownerGeneration = app.api.sessionGeneration;
      return;
    }
    if (_stateOwner != null &&
        (!identical(_stateOwner, app) ||
            _ownerGeneration != app.api.sessionGeneration)) {
      _expectedInstall = null;
      _contextRevision++;
      _configs = null;
      _error = null;
      _busy = false;
      _sending = false;
      _country = defaultPhoneCountry;
      _clearing = true;
      for (final controller in [
        _email,
        _phone,
        _code,
        _password,
        _confirm,
        _name,
        _document,
        _inviteCode,
      ]) {
        controller.clear();
      }
      _clearing = false;
      _resetCode();
      _visible = false;
      _confirmVisible = false;
      _documentVisible = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(AppScope.of(context), app)) {
          _load();
        }
      });
    }
    _stateOwner = app;
    _ownerGeneration = app.api.sessionGeneration;
  }

  @override
  void initState() {
    super.initState();
    _lastVerificationTarget = _registrationTarget;
    _email.addListener(_verificationIdentityChanged);
    _phone.addListener(_verificationIdentityChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    if (!kIsWeb) {
      unawaited(
        _nativeIdentity.isNativeConfigured(google: true).then((ready) {
          if (mounted && ready) setState(() => _googleAvailable = true);
        }),
      );
    }
  }

  @override
  void dispose() {
    _codeTimer?.cancel();
    _codeReceipt?.firebase?.cancel();
    _email.removeListener(_verificationIdentityChanged);
    _phone.removeListener(_verificationIdentityChanged);
    for (final c in [
      _email,
      _phone,
      _code,
      _password,
      _confirm,
      _name,
      _document,
      _inviteCode,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final state = AppScope.of(context),
        generation = AppScope.of(context).api.sessionGeneration,
        revision = _contextRevision;
    setState(() => _error = null);
    if (identical(_country, defaultPhoneCountry)) {
      _loadDefaultCountry(state, generation, revision);
    }
    try {
      final data = await state.api.get('/violet/api/register/config/list');
      final configs = _registrationConfigs(data);
      if (_current(state, generation, revision)) {
        setState(() => _configs = configs);
      }
    } catch (e) {
      if (_current(state, generation, revision)) setState(() => _error = '$e');
    }
  }

  Future<void> _loadDefaultCountry(
    AppState state,
    int generation,
    int revision,
  ) async {
    final language = state.api.locale;
    final selected = await PhoneCountryPreferences(state.api).preferred();
    if (selected == null ||
        !_current(state, generation, revision) ||
        language != state.api.locale ||
        !identical(_country, defaultPhoneCountry) ||
        _busy ||
        _sending ||
        [
          _email,
          _phone,
          _code,
          _password,
          _confirm,
          _name,
          _document,
        ].any((controller) => controller.text.isNotEmpty)) {
      return;
    }
    setState(() {
      _country = selected;
      _resetCode();
    });
  }

  Map<String, dynamic> get _config {
    final list = _configs ?? [];
    return list
            .where((e) => e['scope'] == _country['key'] && e['enabled'] == true)
            .firstOrNull ??
        list
            .where((e) => e['scope'] == 'GLOBAL' && e['enabled'] == true)
            .firstOrNull ??
        {};
  }

  List<Map<String, dynamic>> get _entries =>
      asMaps(_config['entry']).where((e) => e['enabled'] == true).toList();
  List<Map<String, dynamic>> get _fields {
    final entry =
        _entries.where((e) => e['entry_type'] == _entryType).firstOrNull ?? {};
    final basic =
        asMaps(entry['steps'])
            .where((e) => e['step_code'] == 'BASIC' && e['enabled'] == true)
            .firstOrNull ??
        {};
    return asMaps(basic['fields']);
  }

  List<String> get _documentTypes =>
      _registrationDocumentTypes(_field('id_type')['options']);
  String get _documentValue =>
      _country['key'] == 'CN' && _documentType == 'ID_CARD'
      ? _document.text.trim().replaceAll('x', 'X')
      : _document.text.trim();

  Map<String, dynamic> _field(String code) =>
      _fields.where((e) => e['code'] == code).firstOrNull ?? {};
  bool _show(String code, [bool fallback = false]) =>
      _classic && code == 'verify_code'
      ? true
      : _field(code)['visible'] as bool? ?? (_classic ? false : fallback);
  bool _editable(String code) => _field(code)['editable'] != false;
  bool _required(String code, [bool fallback = false]) =>
      _field(code)['required'] as bool? ?? fallback;
  String get _registrationTarget =>
      '$_entryType:${_country['key']}:${_country['code']}:${_entryType == 'EMAIL' ? _email.text.trim().toLowerCase() : _phone.text.trim()}';

  void _resetCode() {
    _codeTimer?.cancel();
    _codeTimer = null;
    _codeCountdown = 0;
    _codeReceipt?.firebase?.cancel();
    _codeReceipt = null;
    _vcodeSession = null;
    _code.clear();
    _lastVerificationTarget = _registrationTarget;
  }

  void _verificationIdentityChanged() {
    if (!mounted ||
        _clearing ||
        _registrationTarget == _lastVerificationTarget) {
      return;
    }
    setState(_resetCode);
  }

  void _changeEntry(String entry) {
    if (_busy || _sending || entry == _entryType) return;
    setState(() {
      _entryType = entry;
      if (entry == 'EMAIL') {
        _phone.clear();
      } else {
        _email.clear();
      }
      _resetCode();
    });
  }

  Future<void> _chooseCountry(CountryPickerMode mode) async {
    if (_busy || _sending || !_editable('country')) return;
    final state = AppScope.of(context),
        generation = AppScope.of(context).api.sessionGeneration,
        revision = _contextRevision;
    final selected = await showCountryPicker(
      context,
      selected: _country,
      mode: _classic ? CountryPickerMode.classic : mode,
      rememberSelection: _classic,
    );
    if (selected == null || !_current(state, generation, revision)) return;
    setState(() {
      _country = selected;
      _resetCode();
    });
  }

  bool get _canSubmit {
    if (_busy ||
        _sending ||
        !_agree ||
        _entries.every((entry) => entry['entry_type'] != _entryType)) {
      return false;
    }
    final values = <String, String>{
      'country': textValue(_country['key']),
      'email': _email.text.trim(),
      'tel': _phone.text.trim(),
      'verify_code': _code.text.trim(),
      'password': _password.text,
      'confirm_password': _confirm.text,
      'name': _name.text.trim(),
      'id_type': _documentType,
      'id_number': _document.text.trim(),
    };
    if (_fields.any(
      (field) =>
          field['visible'] == true &&
          field['required'] == true &&
          !(field['code'] == 'verify_code' && _automaticCode) &&
          (values[textValue(field['code'])] ?? '').isEmpty,
    )) {
      return false;
    }
    if (_entryType == 'EMAIL' &&
        _show('email', true) &&
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_email.text.trim())) {
      return false;
    }
    if (_entryType == 'MOBILE' &&
        _show('tel', true) &&
        !isValidMobileNumber(_phone.text.trim(), textValue(_country['key']))) {
      return false;
    }
    if (_show('verify_code', true) &&
        !_automaticCode &&
        !RegExp(r'^\d{6}$').hasMatch(_code.text.trim())) {
      return false;
    }
    if (_show('password') &&
        _password.text.isNotEmpty &&
        !RegExp(
          r'^(?=.*[A-Za-z])(?=.*\d)[A-Za-z0-9]{8,20}$',
        ).hasMatch(_password.text)) {
      return false;
    }
    if (_show('confirm_password') && _confirm.text != _password.text) {
      return false;
    }
    if (_show('id_number') &&
        _country['key'] == 'CN' &&
        _documentType == 'ID_CARD' &&
        _documentValue.isNotEmpty &&
        !validIdentityCnNumber(_documentValue)) {
      return false;
    }
    return true;
  }

  bool get _automaticCode => _codeReceipt?.canVerifyWithoutCode == true;

  Widget _fieldView(BuildContext context, String label, Widget child) =>
      Padding(
        padding: EdgeInsets.only(bottom: _classic ? 16 : 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                height: 17 / 12,
              ),
            ),
            const SizedBox(height: 4),
            child,
          ],
        ),
      );

  Future<void> _protocol(String key) async {
    final url = textValue(asMap(AppScope.of(context).schema['h5_config'])[key]);
    if (url.isNotEmpty) await openLink(context, url);
  }

  Future<Map<String, dynamic>?> _recoverRegistration(
    ApiException error,
    Map<String, dynamic> registration,
    AppState state,
    VoidCallback guard,
  ) async {
    final duplicate = error.code == 120009
        ? textValue(asMap(error.data)['duplicate_field'])
        : '';
    final accountConflict = duplicate == 'email' || duplicate == 'tel';
    final unknown =
        error.outcomeUnknown ||
        [499, 20001, 110002, 140020].contains(error.code) ||
        error.code == null;
    final password = textValue(registration['password']);
    if (password.isEmpty || (!accountConflict && !unknown)) throw error;

    final email = textValue(registration['email']);
    final phone = textValue(registration['tel']);
    final useEmail = accountConflict ? duplicate == 'email' : email.isNotEmpty;
    Map<String, dynamic> login = {};
    guard();
    if ((useEmail ? email : phone).isNotEmpty) {
      try {
        login = asMap(
          await state.api.post('/violet/api/account/login', {
            if (useEmail) 'email': email,
            if (!useEmail) ...{
              'tel': phone,
              'tel_area_code': registration['tel_area_code'],
            },
            'password': password,
            'login_type': useEmail ? 1 : 0,
            'app_id': 1,
            'device_id': state.api.deviceId,
            'platform': 'h5',
          }),
        );
      } on ApiException {
        // 仍根据原注册错误选择恢复提示。
      }
    }
    guard();
    final status = num.tryParse(textValue(login['user_status']));
    if (status == 4) return {'result': 'PENDING'};
    final customer = textValue(login['user_id']);
    final token = login['token'];
    if (![1, 2, 3, 5].contains(status) &&
        login['need_select_account'] != true &&
        token is String &&
        token.trim().isNotEmpty &&
        customer.isNotEmpty &&
        customer != 'anonymous') {
      return {...login, 'result': 'SUCCESS'};
    }
    final messageKey = accountConflict
        ? useEmail
              ? 'newRegister.emailAlreadyRegistered'
              : 'newRegister.phoneAlreadyRegistered'
        : 'newRegister.registerOutcomeUnknown';
    if (!mounted) return null;
    final goLogin = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: Text(state.t(messageKey)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(state.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(state.t('go_login')),
          ),
        ],
      ),
    );
    if (goLogin == true && mounted) {
      guard();
      await Navigator.of(context).pushReplacementNamed(
        state.runtime.resolveClientEntryRoute('/mine/login'),
      );
    }
    return null;
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    if (!_agree) {
      showMessage(context, _tr(context, 'register_private_tips'));
      return;
    }
    final state = AppScope.of(context);
    final owner = state.api.sessionGeneration, revision = _contextRevision;
    final line = state.api.accessLineGeneration;
    final sourceRoute = ModalRoute.of(context);
    _RegistrationInstall? ownInstall;
    bool operationCurrent() =>
        _current(state, owner, revision) ||
        (mounted &&
            identical(AppScope.of(context), state) &&
            revision == _contextRevision &&
            _acceptsRegistrationInstall(ownInstall, state));
    final entryType = _entryType;
    final countryKey = _country['key'];
    final target = _verificationTarget(
      email: entryType == 'EMAIL' ? _email.text.trim().toLowerCase() : null,
      phone: entryType == 'MOBILE' ? _phone.text.trim() : null,
      dialCode: textValue(_country['code']),
    );
    void guard() {
      if (!_current(state, owner, revision) ||
          sourceRoute?.isCurrent == false ||
          (!kIsWeb && state.api.accessLineGeneration != line) ||
          _entryType != entryType ||
          countryKey != _country['key'] ||
          target !=
              _verificationTarget(
                email: _entryType == 'EMAIL'
                    ? _email.text.trim().toLowerCase()
                    : null,
                phone: _entryType == 'MOBILE' ? _phone.text.trim() : null,
                dialCode: textValue(_country['code']),
              )) {
        throw const IdentityException('注册对象或登录状态已变化，请重试。');
      }
    }

    setState(() => _busy = true);
    try {
      _RegistrationResult.forgetVerifiedOutcome(state);
      var verifyCode = _code.text.trim();
      if (_codeReceipt != null) {
        verifyCode = (await _codeReceipt!.verify(
          verifyCode,
          target: target,
          generation: owner,
          lineGeneration: line,
        )).code;
      } else if (entryType == 'MOBILE' &&
          await _phoneUsesFirebase(
            context,
            textValue(_country['code']),
            2,
            nativeIdentity: _nativeIdentity,
          )) {
        throw const IdentityException('请先为当前号码获取 Firebase 验证码。');
      }
      guard();
      final payload = {
        'oauth_token': null,
        'country': _country['key'],
        'language': state.api.languageHeader,
        'tel_area_code': _country['code'],
        'tel': _entryType == 'MOBILE' ? _phone.text.trim() : '',
        'email': _entryType == 'EMAIL' ? _email.text.trim().toLowerCase() : '',
        'password': _password.text.isEmpty
            ? ''
            : state.api.hashPassword(_password.text),
        'verify_code': verifyCode,
        'invite_code': normalizeInviteCode(_inviteCode.text),
        'vcode_session_id': _vcodeSession,
        if (_name.text.trim().isNotEmpty) 'name': _name.text.trim(),
        if (_documentValue.isNotEmpty) ...{
          if (_documentType.isNotEmpty) 'identity_document_type': _documentType,
          'identity_document_number': _documentValue,
        },
      };
      Map<String, dynamic>? result;
      try {
        await state.api.post('/violet/api/account/check-unique', {
          'email': payload['email'],
          'tel': payload['tel'],
          'tel_area_code': payload['tel_area_code'],
          'countrycode': payload['country'],
          if (_documentType.isNotEmpty && _documentValue.isNotEmpty) ...{
            'identity_document_type': _documentType,
            'identity_document_number': _documentValue,
          },
          if (textValue(payload['password']).isNotEmpty)
            'password': payload['password'],
        });
        guard();
        result = asMap(
          await state.api.post('/violet/api/register/start', payload),
        );
        guard();
        state.attribution?.registrationSucceeded(
          result,
          textValue(payload['invite_code']),
        );
      } on ApiException catch (error) {
        result = await _recoverRegistration(error, payload, state, guard);
      }
      if (result == null) return;
      guard();
      if (result['next_step'] == 'IDENTITY') {
        final entry =
            _entries
                .where((entry) => entry['entry_type'] == _entryType)
                .firstOrNull ??
            {};
        final step =
            asMaps(entry['steps'])
                .where(
                  (step) =>
                      step['step_code'] == 'IDENTITY' &&
                      step['enabled'] == true,
                )
                .firstOrNull ??
            {};
        final token = textValue(result['register_token']);
        if (token.isEmpty) {
          throw StateError(state.t('register2.registrationExpired'));
        }
        if (!mounted || !identical(AppScope.of(context), state)) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            settings: RouteSettings(name: _registrationIdentityPath(_classic)),
            builder: (_) => RegistrationIdentityPage(
              registerToken: token,
              classic: _classic,
              owner: state,
              ownerGeneration: owner,
              fields: asMaps(step['fields']),
              country: _country,
              account: _entryType == 'EMAIL'
                  ? _email.text.trim()
                  : _phone.text.trim(),
              inviteCode: textValue(payload['invite_code']),
            ),
          ),
        );
      } else {
        final before = state.api.sessionGeneration;
        if (textValue(result['token']).isNotEmpty) {
          ownInstall = (
            owner: state,
            generation: before,
            token: textValue(result['token']),
            user: textValue(result['user_id']),
          );
          _expectedInstall = ownInstall;
          try {
            await state.adoptRegistrationSession(result);
          } finally {
            if (_expectedInstall == ownInstall) _expectedInstall = null;
          }
        }
        if (!mounted ||
            !identical(AppScope.of(context), state) ||
            !_isRegistrationSession(state, result, before)) {
          return;
        }
        if (result['result'] != 'REJECTED' ||
            result['reject_code'] == 'BLACKLIST_FORBID_REGISTER') {
          _resetCode();
          _password.clear();
          _confirm.clear();
        }
        final page = _RegistrationResult.verified(
          result: result,
          account: textValue(payload[entryType == 'EMAIL' ? 'email' : 'tel']),
          classic: _classic,
          owner: state,
          generation: state.api.sessionGeneration,
        );
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            settings: RouteSettings(name: _registrationResultPath(_classic)),
            builder: (_) => page,
          ),
        );
      }
    } catch (e) {
      if (mounted && operationCurrent()) {
        showMessage(context, '$e');
      }
    } finally {
      if (operationCurrent()) setState(() => _busy = false);
    }
  }

  Future<void> _sendCode() async {
    if (_busy || _sending || _codeCountdown > 0) {
      return;
    }
    if (!_agree) {
      showMessage(context, _tr(context, 'register_private_tips'));
      return;
    }
    final identity = _entryType == 'EMAIL'
        ? _email.text.trim().toLowerCase()
        : _phone.text.trim();
    final valid = _entryType == 'EMAIL'
        ? RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(identity)
        : isValidMobileNumber(identity, textValue(_country['key']));
    if (!valid) {
      showMessage(
        context,
        _tr(context, _entryType == 'EMAIL' ? 'email_error' : 'phone_error'),
      );
      return;
    }
    final state = AppScope.of(context),
        generation = AppScope.of(context).api.sessionGeneration,
        revision = _contextRevision;
    final entry = _entryType;
    final target = _registrationTarget;
    setState(() => _sending = true);
    try {
      final result = await sendNativeVerification(
        context,
        email: entry == 'EMAIL' ? identity : null,
        phone: entry == 'MOBILE' ? identity : null,
        dialCode: textValue(_country['code']),
        country: textValue(_country['key']),
        type: 2,
        nativeIdentity: _nativeIdentity,
        isCurrent: () =>
            _current(state, generation, revision) &&
            entry == _entryType &&
            target == _registrationTarget,
      );
      if (result != null &&
          _current(state, generation, revision) &&
          entry == _entryType &&
          target == _registrationTarget &&
          identity ==
              (_entryType == 'EMAIL'
                  ? _email.text.trim().toLowerCase()
                  : _phone.text.trim())) {
        setState(() {
          _codeReceipt?.firebase?.cancel();
          _codeReceipt = result['identity_receipt'] as IdentityCodeReceipt?;
          final session = textValue(result['vcode_session_id']);
          _vcodeSession = !kIsWeb && session.isEmpty ? null : session;
          _codeCountdown = 60;
          _codeTimer?.cancel();
          _codeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
            if (!_current(state, generation, revision) || _codeCountdown <= 1) {
              timer.cancel();
              if (mounted) setState(() => _codeCountdown = 0);
            } else {
              setState(() => _codeCountdown--);
            }
          });
        });
      }
    } catch (e) {
      if (mounted && _current(state, generation, revision)) {
        showMessage(context, '$e');
      }
    } finally {
      if (_current(state, generation, revision)) {
        setState(() => _sending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    if (_error != null) {
      return PageFrame(
        title: t('register2.pageTitle'),
        child: ErrorView(message: _error!, onRetry: _load),
      );
    }
    if (_configs == null) {
      return PageFrame(
        title: t('register2.pageTitle'),
        child: const LoadingView(),
      );
    }
    final entries = _entries
        .where((entry) => ['EMAIL', 'MOBILE'].contains(entry['entry_type']))
        .toList();
    if (!entries.any((entry) => entry['entry_type'] == _entryType)) {
      if (entries.any((entry) => entry['entry_type'] == 'EMAIL')) {
        _entryType = 'EMAIL';
      } else if (entries.any((entry) => entry['entry_type'] == 'MOBILE')) {
        _entryType = 'MOBILE';
      }
    }
    if (!_documentTypes.contains(_documentType)) {
      _documentType = _defaultRegistrationDocument(_documentTypes);
    }
    final fieldEnabled = !_busy && !_sending;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(_classic ? 6 : 8),
      borderSide: BorderSide(
        color: _classic ? Colors.transparent : Theme.of(context).dividerColor,
      ),
    );
    InputDecoration decoration(String hint) => InputDecoration(
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: configuredColor(
        context,
        widget.variant == LoginPageVariant.modern
            ? 'var(--color-bg)'
            : 'var(--color-bg-card)',
      ),
      border: border,
      enabledBorder: border,
      disabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: Theme.of(context).colorScheme.primary),
      ),
      errorBorder: border.copyWith(
        borderSide: BorderSide(color: Theme.of(context).colorScheme.error),
      ),
      focusedErrorBorder: border.copyWith(
        borderSide: BorderSide(color: Theme.of(context).colorScheme.error),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      constraints: const BoxConstraints(minHeight: 48),
      suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      hintStyle: TextStyle(
        fontSize: 14,
        height: 20 / 14,
        color: Theme.of(context).textTheme.bodySmall?.color,
      ),
    );
    return Theme(
      data: Theme.of(context).copyWith(
        textTheme: Theme.of(context).textTheme.copyWith(
          bodyLarge: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(fontSize: 14, height: 20 / 14),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            minimumSize: const Size(44, 44),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        appBarTheme: Theme.of(context).appBarTheme.copyWith(
          toolbarHeight: _classic ? 50 : 60,
          titleTextStyle: TextStyle(
            fontFamily: 'packages/s86_app/SourceHanSansCN',
            fontSize: _classic ? 18 : 20,
            fontWeight: FontWeight.w500,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
      child: PageFrame(
        title: t(_classic ? 'newRegister.pageTitle' : 'register2.pageTitle'),
        actions: [
          IconButton(
            onPressed: () => _contactService(context),
            tooltip: t('online_custom'),
            icon: S86Image(
              'assets/images/register2/service.svg',
              width: 18,
              height: 18,
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.white
                  : null,
            ),
          ),
        ],
        child: SingleChildScrollView(
          padding: _classic
              ? const EdgeInsets.fromLTRB(18, 28, 18, 35)
              : const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Form(
            key: _formKey,
            onChanged: () => setState(() {}),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('newRegister.title'),
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: _classic ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
                if (!_classic) const SizedBox(height: 7),
                if (!_classic)
                  Text(
                    t('register2.subtitle'),
                    style: TextStyle(
                      fontSize: 14,
                      height: 17 / 14,
                      color: Theme.of(context).textTheme.bodySmall?.color,
                    ),
                  ),
                if (_classic && entries.length > 1) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(4),
                    color: configuredColor(context, 'var(--color-bg-card)'),
                    child: Row(
                      children: [
                        for (final entry in entries)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                      _entryType == entry['entry_type']
                                      ? Theme.of(context).colorScheme.primary
                                      : configuredColor(
                                          context,
                                          'var(--color-bg-card-2)',
                                        ),
                                  foregroundColor:
                                      _entryType == entry['entry_type']
                                      ? Colors.white
                                      : Theme.of(context).colorScheme.onSurface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                onPressed: () => _changeEntry(
                                  textValue(entry['entry_type']),
                                ),
                                child: Text(
                                  t(
                                    entry['entry_type'] == 'EMAIL'
                                        ? 'email'
                                        : 'phone',
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ] else if (entries.length > 1) ...[
                  const SizedBox(height: 20),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final entry in entries)
                          Padding(
                            padding: const EdgeInsets.only(right: 30),
                            child: _LoginTab(
                              t(
                                entry['entry_type'] == 'EMAIL'
                                    ? 'register2.emailRegister'
                                    : 'register2.mobileRegister',
                              ),
                              _entryType == entry['entry_type'],
                              () =>
                                  _changeEntry(textValue(entry['entry_type'])),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                if (entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Text(t('register2.registrationUnavailable')),
                  )
                else ...[
                  if ((_entryType == 'EMAIL' || _classic) && _show('country'))
                    _fieldView(
                      context,
                      t('register2.countryRegion'),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            foregroundColor: configuredColor(
                              context,
                              'var(--color-text-2)',
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            side: BorderSide(
                              color: Theme.of(context).dividerColor,
                            ),
                          ),
                          onPressed: fieldEnabled && _editable('country')
                              ? () => _chooseCountry(CountryPickerMode.country)
                              : null,
                          child: Row(
                            children: [
                              if (textValue(
                                _country['flag_url'] ?? _country['flag'],
                              ).isNotEmpty) ...[
                                S86Image(
                                  textValue(
                                    _country['flag_url'] ?? _country['flag'],
                                  ),
                                  width: 20,
                                  height: 20,
                                ),
                                const SizedBox(width: 6),
                              ],
                              Expanded(
                                child: Text(
                                  textValue(
                                    _country['value'] ??
                                        _country['name'] ??
                                        _country['key'],
                                  ),
                                ),
                              ),
                              if (_editable('country'))
                                const Icon(Icons.keyboard_arrow_down, size: 16),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_entryType == 'EMAIL' && _show('email', true))
                    _fieldView(
                      context,
                      t('newRegister.emailAddress'),
                      _EmailDomainSuggestions(
                        controller: _email,
                        fieldBuilder: (focus) => TextFormField(
                          controller: _email,
                          focusNode: focus,
                          inputFormatters: [_singleLineEmail],
                          enabled: fieldEnabled && _editable('email'),
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          decoration: decoration(t('please_input_email')),
                          validator: (value) =>
                              (value?.trim().isEmpty ?? true) &&
                                  !_required('email', true)
                              ? null
                              : RegExp(
                                  r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                ).hasMatch(value?.trim() ?? '')
                              ? null
                              : t('email_error'),
                        ),
                      ),
                    ),
                  if (_entryType == 'MOBILE' && _show('tel', true))
                    _fieldView(
                      context,
                      t('input_phone_number'),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 88,
                            height: 48,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: configuredColor(
                                  context,
                                  'var(--color-text-2)',
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                side: BorderSide(
                                  color: Theme.of(context).dividerColor,
                                  width: .5,
                                ),
                              ),
                              onPressed: fieldEnabled && _editable('country')
                                  ? () => _chooseCountry(CountryPickerMode.dial)
                                  : null,
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      textValue(_country['code']),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (_editable('country'))
                                    const Icon(
                                      Icons.keyboard_arrow_down,
                                      size: 16,
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: _phone,
                              enabled: fieldEnabled && _editable('tel'),
                              keyboardType: TextInputType.phone,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: decoration(t('input_phone_number')),
                              validator: (value) =>
                                  isValidMobileNumber(
                                    value ?? '',
                                    textValue(_country['key']),
                                  )
                                  ? null
                                  : t('phone_error'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_show('verify_code', true))
                    _fieldView(
                      context,
                      t('newRegister.verifyCode'),
                      TextFormField(
                        controller: _code,
                        readOnly: _automaticCode,
                        enabled: fieldEnabled,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        decoration:
                            decoration(
                              t(
                                _automaticCode
                                    ? 'verification_success'
                                    : 'newRegister.enterVerificationCode',
                              ),
                            ).copyWith(
                              suffixIcon: TextButton(
                                onPressed:
                                    _busy || _sending || _codeCountdown > 0
                                    ? null
                                    : _sendCode,
                                child: Text(
                                  _codeCountdown > 0
                                      ? '${t('verify_code_send_again')} $_codeCountdown'
                                            's'
                                      : t('get_verification_code'),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    height: 20 / 14,
                                  ),
                                ),
                              ),
                            ),
                        validator: (value) =>
                            _automaticCode ||
                                RegExp(r'^\d{6}$').hasMatch(value ?? '')
                            ? null
                            : t('newRegister.enterVerificationCode'),
                      ),
                    ),
                  if (_show('password'))
                    _fieldView(
                      context,
                      t('set_pwd'),
                      TextFormField(
                        controller: _password,
                        enabled: fieldEnabled && _editable('password'),
                        obscureText: !_visible,
                        decoration:
                            decoration(
                              t('newRegister.passwordRuleDesc'),
                            ).copyWith(
                              suffixIcon: IconButton(
                                tooltip: t(
                                  _visible
                                      ? 'register2.hidePassword'
                                      : 'register2.showPassword',
                                ),
                                onPressed: () =>
                                    setState(() => _visible = !_visible),
                                icon: Icon(
                                  _visible
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 18,
                                ),
                              ),
                            ),
                        validator: (value) =>
                            (value?.isEmpty ?? true) && !_required('password')
                            ? null
                            : RegExp(
                                r'^(?=.*[A-Za-z])(?=.*\d)[A-Za-z0-9]{8,20}$',
                              ).hasMatch(value ?? '')
                            ? null
                            : t('password_error_format_tips'),
                      ),
                    ),
                  if (_show('confirm_password'))
                    _fieldView(
                      context,
                      t('newRegister.confirmPassword'),
                      TextFormField(
                        controller: _confirm,
                        enabled: fieldEnabled && _editable('confirm_password'),
                        obscureText: !_confirmVisible,
                        decoration:
                            decoration(
                              t('newRegister.passwordMismatch'),
                            ).copyWith(
                              suffixIcon: IconButton(
                                tooltip: t(
                                  _confirmVisible
                                      ? 'register2.hidePassword'
                                      : 'register2.showPassword',
                                ),
                                onPressed: () => setState(
                                  () => _confirmVisible = !_confirmVisible,
                                ),
                                icon: Icon(
                                  _confirmVisible
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 18,
                                ),
                              ),
                            ),
                        validator: (value) =>
                            (value?.isEmpty ?? true) &&
                                !_required('confirm_password') &&
                                _password.text.isEmpty
                            ? null
                            : value == _password.text
                            ? null
                            : t('sum_password_not_same'),
                      ),
                    ),
                  if (_show('name'))
                    _fieldView(
                      context,
                      t('real_name'),
                      TextFormField(
                        controller: _name,
                        enabled: fieldEnabled && _editable('name'),
                        decoration: decoration(t('newRegister.enterRealName')),
                        validator: (value) =>
                            !_required('name') ||
                                value?.trim().isNotEmpty == true
                            ? null
                            : t('newRegister.enterRealName'),
                      ),
                    ),
                  if (_show('id_type'))
                    _fieldView(
                      context,
                      t('card_type'),
                      DropdownButtonFormField<String>(
                        initialValue: _documentType.isEmpty
                            ? null
                            : _documentType,
                        decoration: decoration(t('select_id_type')),
                        validator: (value) =>
                            _required('id_type') &&
                                !_documentTypes.contains(value)
                            ? t('select_id_type')
                            : null,
                        items: [
                          for (final type in _documentTypes)
                            DropdownMenuItem(
                              value: type,
                              child: Text(
                                t(
                                  {
                                        'ID_CARD': 'id_card',
                                        'PASSPORT': 'passport',
                                        'DRIVER_LICENSE': 'driver_license',
                                      }[type] ??
                                      type,
                                ),
                              ),
                            ),
                        ],
                        onChanged: fieldEnabled && _editable('id_type')
                            ? (value) =>
                                  setState(() => _documentType = value ?? '')
                            : null,
                      ),
                    ),
                  if (_show('id_number'))
                    _fieldView(
                      context,
                      t('card_num'),
                      TextFormField(
                        controller: _document,
                        enabled: fieldEnabled && _editable('id_number'),
                        obscureText: !_documentVisible,
                        decoration: decoration(t('please_input_card_num'))
                            .copyWith(
                              suffixIcon: IconButton(
                                tooltip: t(
                                  _documentVisible
                                      ? 'register2.hideDocumentNumber'
                                      : 'register2.showDocumentNumber',
                                ),
                                onPressed: () => setState(
                                  () => _documentVisible = !_documentVisible,
                                ),
                                icon: Icon(
                                  _documentVisible
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 18,
                                ),
                              ),
                            ),
                        validator: (value) {
                          if (_required('id_number') &&
                              value?.trim().isNotEmpty != true) {
                            return t('please_input_card_num');
                          }
                          if (_country['key'] == 'CN' &&
                              _documentType == 'ID_CARD' &&
                              value?.trim().isNotEmpty == true &&
                              !validIdentityCnNumber(value!)) {
                            return t('id_card_format_error');
                          }
                          return null;
                        },
                      ),
                    ),
                  _fieldView(
                    context,
                    t('agentRebate.registerInviteCode'),
                    InviteCodeField(
                      controller: _inviteCode,
                      enabled: fieldEnabled,
                      decoration: decoration(
                        t('agentRebate.registerInvitePlaceholder'),
                      ),
                    ),
                  ),
                  if (_googleAvailable &&
                      _oauthEntry(
                        _configs ?? [],
                        textValue(_country['key']),
                      ).isNotEmpty) ...[
                    Center(child: Text(t('register2.or'))),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy || _sending
                            ? null
                            : () async {
                                if (_busy || _sending) return;
                                if (!_agree) {
                                  showMessage(
                                    context,
                                    t('register_private_tips'),
                                  );
                                  return;
                                }
                                setState(() => _busy = true);
                                try {
                                  await _googleSignIn(
                                    context,
                                    country: _country,
                                    configs: _configs ?? [],
                                    classic: _classic,
                                    nativeIdentity: _nativeIdentity,
                                    inviteCode: normalizeInviteCode(
                                      _inviteCode.text,
                                    ),
                                  );
                                } catch (error) {
                                  if (context.mounted) {
                                    showMessage(
                                      context,
                                      _identityMessage(context, error),
                                    );
                                  }
                                } finally {
                                  if (mounted) setState(() => _busy = false);
                                }
                              },
                        icon: const S86Image(
                          'assets/images/profile/google_icon.png',
                          width: 20,
                          height: 20,
                        ),
                        label: Text(t('register2.continueWithGoogle')),
                      ),
                    ),
                  ],
                  if (_classic)
                    Padding(
                      padding: const EdgeInsets.only(top: 20, bottom: 10),
                      child: SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: primaryButton(
                          context,
                          t(_busy ? 'loading' : 'next'),
                          _canSubmit ? _submit : null,
                        ),
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 28,
                        height: 40,
                        child: Checkbox(
                          value: _agree,
                          onChanged: _busy || _sending
                              ? null
                              : (value) =>
                                    setState(() => _agree = value ?? false),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 9),
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                t('have_read_and_agree'),
                                style: const TextStyle(fontSize: 12),
                              ),
                              _ProtocolLink(
                                label: t('user_agreement'),
                                onTap: () => _protocol('user_agreement_url'),
                              ),
                              Text(
                                t('and'),
                                style: const TextStyle(fontSize: 12),
                              ),
                              _ProtocolLink(
                                label: t('privacy_policy'),
                                onTap: () => _protocol('privacy_policy_url'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!_classic) ...[
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: primaryButton(
                        context,
                        _busy ? t('loading') : t('register2.nextStep'),
                        _canSubmit ? _submit : null,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProtocolLink extends StatelessWidget {
  const _ProtocolLink({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );
}

class RegistrationResultEntryPage extends StatelessWidget {
  const RegistrationResultEntryPage({
    super.key,
    required this.variant,
    this.inviteCode = '',
    this.legacySuccess = false,
  });

  final LoginPageVariant variant;
  final String inviteCode;
  final bool legacySuccess;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final outcome = _RegistrationResult.recentVerifiedOutcome(state);
    if (legacySuccess && outcome?.status != 'SUCCESS') {
      return RegistrationResultUnavailablePage(
        variant: variant,
        inviteCode: inviteCode,
      );
    }
    final classic = variant == LoginPageVariant.classic;
    final page = outcome == null
        ? _RegistrationResult.fromLink(
            ModalRoute.of(context)?.settings,
            classic: classic,
            owner: state,
          )
        : _RegistrationResult(
            result: {
              'result': outcome.status,
              'reject_code': outcome.rejectCode,
            },
            account: outcome.account,
            classic: classic,
            owner: state,
            generation: outcome.generation,
          );
    if (!legacySuccess) return page;

    final t = state.t;
    return PageFrame(
      title: '',
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Center(
            child: S86Image(
              'assets/images/profile/success/check.png',
              width: 54,
              height: 54,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            t('account_register_success'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(t('welcome_to_join'), textAlign: TextAlign.center),
          const SizedBox(height: 32),
          Center(
            child: FilledButton(
              onPressed: () => page._returnHome(context, toMine: true),
              child: Text(t('start_using')),
            ),
          ),
        ],
      ),
    );
  }
}

class RegistrationResultUnavailablePage extends StatelessWidget {
  const RegistrationResultUnavailablePage({
    super.key,
    required this.variant,
    this.inviteCode = '',
  });

  final LoginPageVariant variant;
  final String inviteCode;

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    return PageFrame(
      title: t('newRegister.pageTitle'),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(t('register2.registrationExpired')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => openLink(
                context,
                _registrationPath(variant),
                params: {if (inviteCode.isNotEmpty) 'invite_code': inviteCode},
              ),
              child: Text(t('newRegister.pageTitle')),
            ),
          ],
        ),
      ),
    );
  }
}

typedef _VerifiedRegistrationOutcome = ({
  int generation,
  int lineGeneration,
  DateTime verifiedAt,
  String status,
  String rejectCode,
  String account,
});

class _RegistrationResult extends StatelessWidget {
  const _RegistrationResult({
    required this.result,
    required this.account,
    required this.classic,
    required this.owner,
    required this.generation,
  });

  final Map<String, dynamic> result;
  final String account;
  final bool classic;
  final AppState owner;
  final int generation;
  static final _outcomes = Expando<_VerifiedRegistrationOutcome>();

  factory _RegistrationResult.fromLink(
    RouteSettings? settings, {
    required bool classic,
    required AppState owner,
  }) {
    final query = Uri.tryParse(settings?.name ?? '')?.queryParametersAll;
    final arguments = asMap(settings?.arguments);
    String value(String key) {
      final raw = query?[key]?.firstOrNull ?? arguments[key];
      return raw is String ? raw : '';
    }

    final status = switch (value('status')) {
      'SUCCESS' => 'SUCCESS',
      'REJECTED' => 'REJECTED',
      _ => 'PENDING',
    };
    final account = [
      value('account'),
      if (owner.loggedIn) ...[
        textValue(owner.user['email']),
        textValue(owner.user['tel']),
      ],
    ].firstWhere((account) => account.isNotEmpty, orElse: () => '');
    // Link values only supply display text. Only verified() records outcomes.
    return _RegistrationResult(
      result: {'result': status, 'reject_code': value('reject_code')},
      account: account,
      classic: classic,
      owner: owner,
      generation: owner.api.sessionGeneration,
    );
  }

  factory _RegistrationResult.verified({
    required Map<String, dynamic> result,
    required String account,
    required bool classic,
    required AppState owner,
    required int generation,
  }) {
    final status = textValue(result['result']);
    final rejectCode = textValue(result['reject_code']);
    if (const {'SUCCESS', 'PENDING', 'REJECTED'}.contains(status)) {
      _outcomes[owner] = (
        generation: generation,
        lineGeneration: owner.api.accessLineGeneration,
        verifiedAt: DateTime.now(),
        status: status,
        rejectCode: rejectCode,
        account: account,
      );
    }
    return _RegistrationResult(
      result: {'result': status, 'reject_code': rejectCode},
      account: account,
      classic: classic,
      owner: owner,
      generation: generation,
    );
  }

  // A confirmed result takes precedence over presentation data from the link.
  static _VerifiedRegistrationOutcome? recentVerifiedOutcome(AppState state) {
    final outcome = _outcomes[state];
    if (outcome == null) return null;
    final age = DateTime.now().difference(outcome.verifiedAt);
    if (state.api.sessionGeneration != outcome.generation ||
        state.api.accessLineGeneration != outcome.lineGeneration ||
        age.isNegative ||
        age > const Duration(minutes: 10)) {
      _outcomes[state] = null;
      return null;
    }
    return outcome;
  }

  static void forgetVerifiedOutcome(AppState state) => _outcomes[state] = null;

  void _returnHome(BuildContext context, {bool toMine = false}) {
    if (toMine && !owner.loggedIn) {
      Navigator.of(context).pushNamedAndRemoveUntil(
        owner.runtime.resolveClientEntryRoute('/mine/login'),
        (route) => route.isFirst,
      );
      return;
    }
    final index = owner.tabs.indexWhere((tab) {
      final path = configuredTabPath(tab);
      return toMine ? path == '/mine' : tab['is_home'] == true || path == '/';
    });
    if (index >= 0) owner.selectTab(index);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  String? _downloadUrl() {
    final base = Uri.tryParse(owner.h5BaseUrl);
    if (base == null ||
        !base.isScheme('https') ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      return null;
    }
    final prefix = base.toString().replaceFirst(RegExp(r'/+$'), '');
    final package = Uri.encodeQueryComponent(owner.runtime.packageName);
    return '$prefix/common/#/download?packageName=$package';
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.t;
    if (!identical(state, owner) || state.api.sessionGeneration != generation) {
      return PageFrame(
        title: '',
        child: EmptyView(message: t('register2.registrationExpired')),
      );
    }
    final status = textValue(result['result']);
    final success = status == 'SUCCESS', rejected = status == 'REJECTED';
    final blacklisted =
        rejected && result['reject_code'] == 'BLACKLIST_FORBID_REGISTER';
    final title = t(
      success
          ? 'newRegister.resultSuccessTitle'
          : rejected
          ? 'newRegister.resultFailedTitle'
          : 'newRegister.resultSubmitTitle',
    );
    final illustration = classic
        ? 'assets/images/register/${success
              ? 'success_img.png'
              : rejected
              ? 'error_img.png'
              : 'submit_img.png'}'
        : 'assets/images/register2/${success
              ? 'result-success.png'
              : rejected
              ? 'result-rejected.png'
              : 'result-pending.svg'}';
    final downloadUrl = _downloadUrl();
    final showAccount =
        account.isNotEmpty && (success || (classic && !rejected));
    final support = t('newRegister.resultContactService');
    final stackActions = MediaQuery.textScalerOf(context).scale(14) > 19;
    Widget action(
      String label,
      VoidCallback onPressed, {
      bool primary = true,
    }) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 46),
      child: SizedBox(
        width: double.infinity,
        child: primary
            ? FilledButton(onPressed: onPressed, child: Text(label))
            : OutlinedButton(onPressed: onPressed, child: Text(label)),
      ),
    );
    void download() {
      if (downloadUrl != null) {
        unawaited(
          openLink(
            context,
            '/webview',
            params: {'url': downloadUrl, 'presentation': 'h5'},
          ),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(title), automaticallyImplyLeading: false),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  S86Image(
                    illustration,
                    width: classic ? 200 : 160,
                    height: 160,
                  ),
                  const SizedBox(height: 20),
                  if (success) ...[
                    Text(
                      t('newRegister.resultSuccessMsg1'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      t('newRegister.resultSuccessMsg2'),
                      textAlign: TextAlign.center,
                    ),
                    if (showAccount && !classic) ...[
                      const SizedBox(height: 12),
                      Text(
                        "${t('account')}：$account",
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (downloadUrl != null && !classic && !stackActions)
                      Row(
                        children: [
                          Expanded(
                            child: action(t('click_download'), download),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: action(
                              t('newRegister.resultLoginDeposit'),
                              () => _returnHome(context, toMine: true),
                            ),
                          ),
                        ],
                      )
                    else ...[
                      if (downloadUrl != null && !classic) ...[
                        action(t('click_download'), download),
                        const SizedBox(height: 12),
                      ],
                      action(
                        t('newRegister.resultLoginDeposit'),
                        () => _returnHome(context, toMine: true),
                      ),
                    ],
                  ] else if (rejected) ...[
                    Text(
                      t(
                        blacklisted
                            ? 'newRegister.resultUnavailableMsg'
                            : 'newRegister.resultFailedMsg',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    if (!blacklisted) ...[
                      action(
                        t('newRegister.resultGoModify'),
                        () => Navigator.maybePop(context),
                      ),
                      const SizedBox(height: 12),
                    ],
                    action(
                      support,
                      () => _contactService(context),
                      primary: false,
                    ),
                  ] else ...[
                    Text(
                      t('newRegister.resultPendingMsg'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: t('newRegister.resultPendingDetailsBefore'),
                          ),
                          TextSpan(
                            text: t(
                              'newRegister.resultPendingDetailsHighlight',
                            ),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          TextSpan(
                            text: t('newRegister.resultPendingDetailsAfter'),
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    action(support, () => _contactService(context)),
                    const SizedBox(height: 12),
                    action(
                      t('back'),
                      () => _returnHome(context),
                      primary: false,
                    ),
                  ],
                  if (classic &&
                      !rejected &&
                      (showAccount || downloadUrl != null)) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        if (showAccount)
                          Expanded(child: Text("${t('account')}: $account")),
                        if (downloadUrl != null)
                          TextButton(
                            onPressed: download,
                            child: Text(t('click_download')),
                          ),
                      ],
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

class RegistrationIdentityPage extends StatefulWidget {
  const RegistrationIdentityPage({
    super.key,
    required this.registerToken,
    this.classic = false,
    this.owner,
    this.ownerGeneration,
    required this.fields,
    required this.country,
    required this.account,
    this.inviteCode = '',
  });
  final String registerToken;
  final bool classic;
  final AppState? owner;
  final int? ownerGeneration;
  final List<Map<String, dynamic>> fields;
  final Map<String, dynamic> country;
  final String account;
  final String inviteCode;
  @override
  State<RegistrationIdentityPage> createState() =>
      _RegistrationIdentityPageState();
}

class _RegistrationIdentityPageState extends State<RegistrationIdentityPage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _number = TextEditingController();
  late Map<String, dynamic> _country;
  String _documentType = 'ID_CARD', _front = '', _back = '';
  String _ocrName = '', _ocrNumber = '';
  bool _ocrPerformed = false, _busy = false, _visible = false;
  double? _progress;
  AppState? _stateOwner;
  _RegistrationInstall? _expectedInstall;
  int? _ownerGeneration;
  bool _invalid = false;
  bool get _current =>
      mounted &&
      !_invalid &&
      identical(AppScope.of(context), _stateOwner) &&
      _stateOwner?.api.sessionGeneration == _ownerGeneration;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    _stateOwner ??= widget.owner ?? app;
    _ownerGeneration ??=
        widget.ownerGeneration ?? _stateOwner!.api.sessionGeneration;
    if (identical(app, _stateOwner) &&
        _acceptsRegistrationInstall(_expectedInstall, app)) {
      _ownerGeneration = app.api.sessionGeneration;
    }
    if (!identical(app, _stateOwner) ||
        app.api.sessionGeneration != _ownerGeneration) {
      _expectedInstall = null;
      _invalid = true;
      _name.clear();
      _number.clear();
      _front = '';
      _back = '';
      _ocrName = '';
      _ocrNumber = '';
      _ocrPerformed = false;
      _busy = false;
      _progress = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _country = Map<String, dynamic>.from(widget.country);
    if (!_documentTypes.contains(_documentType)) {
      _documentType = _defaultRegistrationDocument(_documentTypes);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  Map<String, dynamic> _field(String code) =>
      widget.fields.where((field) => field['code'] == code).firstOrNull ?? {};
  bool _show(String code) => _field(code)['visible'] == true;
  bool _required(String code) => _field(code)['required'] == true;
  bool _editable(String code) => _field(code)['editable'] != false;
  List<String> get _documentTypes =>
      _registrationDocumentTypes(_field('id_type')['options']);

  String _normalizedNumber(String raw) =>
      raw.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
  bool _validCnId(String raw) {
    final value = _normalizedNumber(raw);
    if (!RegExp(r'^[1-9]\d{16}[0-9X]$').hasMatch(value)) return false;
    final birthday = DateTime.tryParse(
      '${value.substring(6, 10)}-${value.substring(10, 12)}-${value.substring(12, 14)}',
    );
    if (birthday == null ||
        birthday.isAfter(DateTime.now()) ||
        birthday.month.toString().padLeft(2, '0') != value.substring(10, 12) ||
        birthday.day.toString().padLeft(2, '0') != value.substring(12, 14)) {
      return false;
    }
    const weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2];
    var sum = 0;
    for (var i = 0; i < 17; i++) {
      sum += int.parse(value[i]) * weights[i];
    }
    return '10X98765432'[sum % 11] == value[17];
  }

  Future<void> _pick(bool front) async {
    if (_busy || !_current) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: Text(_tr(context, 'take_photo')),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: Text(_tr(context, 'from_album')),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ],
      ),
    );
    if (source == null || !mounted || !_current) return;
    final state = AppScope.of(context);
    XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: source,
        requestFullMetadata: source != ImageSource.gallery,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 90,
      );
      if (file == null || !_current) return;
      setState(() {
        _busy = true;
        _progress = 0;
        _ocrPerformed = false;
      });
      final url = await uploadImage(
        state,
        file,
        isCancelled: () => !_current,
        onProgress: (progress) {
          if (_current) setState(() => _progress = progress);
        },
      );
      if (!_current) return;
      setState(() {
        if (front) {
          _front = url;
        } else {
          _back = url;
        }
      });
      if (_front.isNotEmpty && _back.isNotEmpty) await _recognize();
    } catch (e) {
      if (mounted && _current) showMessage(context, '$e');
    } finally {
      releaseOwnedImageFile(file);
      if (_current) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _recognize() async {
    if (!_current) return;
    final result = asMap(
      await _stateOwner!.api.postRegistration(
        '/violet/api/register/materials',
        {
          'document_type': _documentType,
          'materials': [
            {'material_type': 'ID_FRONT', 'file_url': _front},
            {'material_type': 'ID_BACK', 'file_url': _back},
          ],
        },
        registerToken: widget.registerToken,
      ),
    );
    if (!_current) return;
    final document = asMap(result['document_info']);
    if (textValue(document['name']).isEmpty &&
        textValue(document['id_number']).isEmpty) {
      return;
    }
    setState(() {
      _ocrPerformed = true;
      _ocrName = textValue(document['name']);
      _ocrNumber = textValue(document['id_number']);
      if (_ocrName.isNotEmpty) _name.text = _ocrName;
      if (_ocrNumber.isNotEmpty) _number.text = _normalizedNumber(_ocrNumber);
    });
  }

  Future<void> _submit() async {
    if (_busy || !_current || !_form.currentState!.validate()) return;
    final state = AppScope.of(context);
    final t = state.t;
    if (_required('id_image') && (_front.isEmpty || _back.isEmpty)) {
      showMessage(context, t('card_upload_tip'));
      return;
    }
    var ocrMatch = _ocrPerformed
        ? (_name.text.trim() == _ocrName.trim() &&
                  _normalizedNumber(_number.text) ==
                      _normalizedNumber(_ocrNumber)
              ? 1
              : 2)
        : 0;
    if (ocrMatch == 2) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(t('newRegister.identityInfo')),
          content: Text(t('newRegister.verifyIDInfoTip')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(t('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(t('confirm')),
            ),
          ],
        ),
      );
      if (confirmed != true || !_current) return;
    }
    setState(() => _busy = true);
    try {
      _RegistrationResult.forgetVerifiedOutcome(state);
      final result = asMap(
        await state.api.postRegistration('/violet/api/register/step', {
          'name': _name.text.trim(),
          'identity_document_type': _documentType,
          'identity_document_number': _normalizedNumber(_number.text),
          'ocr_match': ocrMatch,
        }, registerToken: widget.registerToken),
      );
      if (!_current) return;
      state.attribution?.registrationSucceeded(result, widget.inviteCode);
      final before = state.api.sessionGeneration;
      if (textValue(result['token']).isNotEmpty) {
        final install = (
          owner: state,
          generation: before,
          token: textValue(result['token']),
          user: textValue(result['user_id']),
        );
        _expectedInstall = install;
        try {
          await state.adoptRegistrationSession(result);
        } finally {
          if (_expectedInstall == install) _expectedInstall = null;
        }
      }
      if (!mounted ||
          !identical(AppScope.of(context), state) ||
          !_isRegistrationSession(state, result, before)) {
        return;
      }
      final page = _RegistrationResult.verified(
        result: result,
        account: widget.account,
        classic: widget.classic,
        owner: state,
        generation: state.api.sessionGeneration,
      );
      final route = MaterialPageRoute<void>(
        settings: RouteSettings(name: _registrationResultPath(widget.classic)),
        builder: (_) => page,
      );
      if (result['result'] == 'REJECTED' &&
          result['reject_code'] != 'BLACKLIST_FORBID_REGISTER') {
        await Navigator.of(context).push(route);
      } else {
        await Navigator.of(context).pushReplacement(route);
      }
    } catch (e) {
      if (mounted && _current) showMessage(context, '$e');
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    if (!_current) {
      return PageFrame(
        title: t('register2.pageTitle'),
        child: EmptyView(message: t('register2.registrationExpired')),
      );
    }
    return PageFrame(
      title: t('register2.pageTitle'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t('newRegister.identityInfo'),
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                t('newRegister.identityInfoTip'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 24),
              if (_show('country')) ...[
                Text(
                  t('register2.countryRegion'),
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _busy || !_editable('country')
                      ? null
                      : () async {
                          final country = await showCountryPicker(
                            context,
                            selected: _country,
                            mode: widget.classic
                                ? CountryPickerMode.classic
                                : CountryPickerMode.country,
                          );
                          if (country != null && _current) {
                            setState(() => _country = country);
                          }
                        },
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          textValue(
                            _country['value'] ??
                                _country['name'] ??
                                _country['key'],
                          ),
                        ),
                      ),
                      const Icon(Icons.keyboard_arrow_down),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],
              if (_show('name')) ...[
                TextFormField(
                  controller: _name,
                  enabled: !_busy && _editable('name'),
                  decoration: InputDecoration(
                    labelText: t('real_name'),
                    hintText: t('register2.enterMatchingName'),
                  ),
                  validator: (value) =>
                      _required('name') && value?.trim().isNotEmpty != true
                      ? t('register2.enterMatchingName')
                      : null,
                ),
                const SizedBox(height: 20),
              ],
              if (_show('id_type')) ...[
                DropdownButtonFormField<String>(
                  initialValue: _documentType.isEmpty ? null : _documentType,
                  decoration: InputDecoration(labelText: t('card_type')),
                  validator: (value) =>
                      _required('id_type') && !_documentTypes.contains(value)
                      ? t('select_id_type')
                      : null,
                  items: _documentTypes
                      .map(
                        (type) => DropdownMenuItem(
                          value: type,
                          child: Text(
                            t(
                              {
                                    'ID_CARD': 'id_card',
                                    'PASSPORT': 'passport',
                                    'DRIVER_LICENSE': 'driver_license',
                                  }[type] ??
                                  type,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: _busy || !_editable('id_type')
                      ? null
                      : (value) => setState(() {
                          _documentType = value ?? 'ID_CARD';
                          _front = '';
                          _back = '';
                          _ocrPerformed = false;
                        }),
                ),
                const SizedBox(height: 20),
              ],
              if (_show('id_number')) ...[
                TextFormField(
                  controller: _number,
                  enabled: !_busy && _editable('id_number'),
                  obscureText: !_visible,
                  decoration: InputDecoration(
                    labelText: t('card_num'),
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _visible = !_visible),
                      icon: Icon(
                        _visible
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                  validator: (value) {
                    if (_required('id_number') &&
                        value?.trim().isNotEmpty != true) {
                      return t('card_num');
                    }
                    if (_country['key'] == 'CN' &&
                        _documentType == 'ID_CARD' &&
                        value?.isNotEmpty == true &&
                        !_validCnId(value!)) {
                      return t('id_card_format_error');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 20),
              ],
              if (_show('id_image')) ...[
                Text(
                  t('newRegister.idDocumentImages'),
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (final front in [true, false])
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: front ? 8 : 0,
                            left: front ? 0 : 8,
                          ),
                          child: InkWell(
                            onTap: _busy ? null : () => _pick(front),
                            child: Container(
                              height: 150,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerLow,
                                border: Border.all(
                                  color: Theme.of(context).dividerColor,
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                children: [
                                  Expanded(
                                    child: S86Image(
                                      (front ? _front : _back).isEmpty
                                          ? 'assets/images/register2/${front ? 'id-front-placeholder.png' : 'id-back-placeholder.png'}'
                                          : front
                                          ? _front
                                          : _back,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    t(
                                      front
                                          ? 'register2.uploadPortraitSide'
                                          : 'register2.uploadEmblemSide',
                                    ),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  t('register2.shootingRequirements'),
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),
                for (final key in [
                  'requirementLight',
                  'requirementFrame',
                  'requirementText',
                  'requirementValid',
                ])
                  Text(
                    '• ${t('register2.$key')}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 24),
              ],
              if (_progress != null) ...[
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 16),
              ],
              SizedBox(
                width: double.infinity,
                height: 48,
                child: primaryButton(
                  context,
                  _busy ? t('loading') : t('confirm'),
                  _busy ? null : _submit,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef NativeVerificationSender =
    Future<Map<String, dynamic>?> Function(
      BuildContext context, {
      String? email,
      String? phone,
      required String dialCode,
      required String country,
      required int type,
    });

class PasswordRecoveryPage extends StatefulWidget {
  const PasswordRecoveryPage({
    super.key,
    this.variant = LoginPageVariant.s86,
    this.initialPhone,
    this.initialEmail,
    this.initialDialCode = '+86',
    this.initialCountry = 'CN',
    this.initialPhoneCountry,
    this.verificationSender,
    this.now,
    this.returnIdentity = false,
  });
  final DateTime Function()? now;
  final bool returnIdentity;
  final LoginPageVariant variant;
  final NativeVerificationSender? verificationSender;
  final String? initialPhone, initialEmail;
  final String initialDialCode, initialCountry;
  final Map<String, dynamic>? initialPhoneCountry;
  Map<String, dynamic> get _countrySeed =>
      initialPhoneCountry ??
      (initialCountry == 'CN' && initialDialCode == '+86'
          ? defaultPhoneCountry
          : {'key': initialCountry, 'code': initialDialCode});
  @override
  State<PasswordRecoveryPage> createState() => _PasswordRecoveryPageState();
}

class _PasswordRecoveryPageState extends State<PasswordRecoveryPage>
    with WidgetsBindingObserver {
  final _identity = TextEditingController(),
      _code = TextEditingController(),
      _password = TextEditingController(),
      _confirm = TextEditingController();
  int _channel = 0, _step = 0, _countdown = 0, _revision = 0;
  bool _busy = false,
      _sent = false,
      _verified = false,
      _visible = false,
      _confirmVisible = false,
      _updating = false,
      _success = false,
      _resetAttempted = false;
  static const _scale = 375 / 390;
  String _dialCode = '+86', _completedAccount = '';
  Map<String, dynamic> _country = defaultPhoneCountry;
  final _drafts = <int, String>{0: '', 1: '', 2: ''};
  Map<String, dynamic>? _lookup;
  LoginPasswordPolicy get _passwordPolicy =>
      LoginPasswordPolicy.fromServer(_lookup?['password_policy']);
  bool get _newPasswordInvalid =>
      _resetAttempted && !_passwordPolicy.accepts(_password.text);
  bool get _confirmPasswordInvalid =>
      _resetAttempted &&
      (_confirm.text.isEmpty || _confirm.text != _password.text);
  LoginIdentity? _recoveredIdentity;
  String? _method, _ticketDevice, _ticketPackage, _validationError;
  DateTime? _expires;
  DateTime? _resendDeadline;
  Timer? _timer;
  bool _wasInBackground = false;
  AppState? _owner;
  int? _ownerGeneration;
  Route<dynamic>? _overlay;
  NavigatorState? _overlayNavigator;
  Object? _overlayToken;
  DateTime _now() => widget.now?.call() ?? DateTime.now();
  @override
  void initState() {
    super.initState();
    _country = widget._countrySeed;
    _dialCode = textValue(_country['code'], '+86');
    _identity.addListener(_identityChanged);
    if (!kIsWeb && widget.variant == LoginPageVariant.s86) {
      WidgetsBinding.instance.addObserver(this);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.variant != LoginPageVariant.s86) return;
    final app = AppScope.of(context);
    final generation = app.api.sessionGeneration;
    final changed = !identical(_owner, app) || _ownerGeneration != generation;
    if (_owner != null && changed) {
      _restart(clearIdentity: true);
      _removeOverlay();
      _country = defaultPhoneCountry;
      _dialCode = '+86';
    }
    _owner = app;
    _ownerGeneration = generation;
    if (changed && identical(_country, defaultPhoneCountry)) {
      _loadDefaultCountry(app, generation, _revision);
    }
  }

  Future<void> _loadDefaultCountry(
    AppState app,
    int generation,
    int revision,
  ) async {
    final language = app.api.locale;
    final selected = await PhoneCountryPreferences(app.api).preferred();
    if (selected == null ||
        !_current(app, generation, revision) ||
        language != app.api.locale ||
        _step != 0 ||
        _busy) {
      return;
    }
    setState(() {
      _country = selected;
      _dialCode = textValue(selected['code'], '+86');
    });
  }

  bool _current(AppState owner, int generation, int revision) =>
      mounted &&
      identical(_owner, owner) &&
      identical(AppScope.of(context), owner) &&
      owner.api.sessionGeneration == generation &&
      revision == _revision;
  void _identityChanged() {
    if (mounted && !_updating && _step == 0) {
      _drafts[_channel] = _identity.text;
      setState(_restart);
    }
  }

  void _restart({bool clearIdentity = false}) {
    _revision++;
    _clearCountdown();
    _lookup = null;
    _expires = null;
    _ticketDevice = null;
    _ticketPackage = null;
    _sent = false;
    _verified = false;
    _busy = false;
    _success = false;
    _resetAttempted = false;
    _step = 0;
    _method = null;
    _validationError = null;
    _recoveredIdentity = null;
    _completedAccount = '';
    _code.clear();
    _password.clear();
    _confirm.clear();
    _visible = false;
    _confirmVisible = false;
    if (clearIdentity) {
      _drafts.updateAll((_, _) => '');
      _updating = true;
      _identity.clear();
      _updating = false;
    }
  }

  void _removeOverlay() {
    final route = _overlay, nav = _overlayNavigator;
    _overlay = null;
    _overlayToken = null;
    if (route != null && nav != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (nav.mounted && route.isActive) nav.removeRoute(route);
      });
    }
  }

  @override
  void dispose() {
    _revision++;
    _clearCountdown();
    if (!kIsWeb) WidgetsBinding.instance.removeObserver(this);
    _removeOverlay();
    _identity.removeListener(_identityChanged);
    for (final c in [_identity, _code, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  String _t(String key) => AppScope.of(context).t(key);
  bool _validIdentity(int channel, String value) => channel == 2
      ? RegExp(r'^[1-9]\d{0,11}$').hasMatch(value)
      : channel == 1
      ? RegExp(r'^[^\s@]+@[^\s@][^\s.@]*\.[^\s@]+$').hasMatch(value)
      : isValidMobileNumber(value, textValue(_country['key']));
  Future<bool> _find({
    int? channel,
    String? identity,
    VoidCallback? onFound,
  }) async {
    if (_busy) return false;
    final selected = channel ?? _channel,
        value = (identity ?? _identity.text).trim(),
        dial = _dialCode;
    if (!_validIdentity(selected, value)) {
      final error = _t(
        selected == 2
            ? 'loginS86.accountInvalid'
            : selected == 1
            ? 'email_error'
            : 'phone_error',
      );
      if (identity == null) {
        setState(() => _validationError = error);
      } else {
        showMessage(context, error);
      }
      return false;
    }
    final app = AppScope.of(context),
        generation = AppScope.of(context).api.sessionGeneration,
        revision = _revision;
    setState(() => _busy = true);
    try {
      final captcha = await showS86Captcha(context);
      if (captcha == null || !mounted || !_current(app, generation, revision)) {
        return false;
      }
      setState(() {
        _clearCountdown();
        _lookup = null;
        _expires = null;
        _sent = false;
        _verified = false;
        _step = 0;
        _code.clear();
        _password.clear();
        _confirm.clear();
        _validationError = null;
        _updating = true;
        _channel = selected;
        _drafts[selected] = value;
        _identity.text = value;
        _updating = false;
      });
      final startedAt = _now(),
          device = app.api.deviceId,
          package = app.runtime.packageName;
      final result = asMap(
        await app.api.post('/violet/api/account/reset_password/lookup', {
          ...captcha,
          if (selected == 0) ...{'tel': value, 'tel_area_code': dial},
          if (selected == 1) 'email': value.toLowerCase(),
          if (selected == 2) 'customer_number': value,
        }),
      );
      if (!mounted ||
          !_current(app, generation, revision) ||
          app.api.deviceId != device ||
          app.runtime.packageName != package) {
        return false;
      }
      if (result['status'] != 'FOUND') {
        final status = textValue(result['status']);
        if (['SHARED_PHONE', 'MULTIPLE'].contains(status)) {
          _restricted(
            selected == 1
                ? 'retrieveS86.emailRestricted'
                : 'retrieveS86.phoneRestricted',
          );
        } else {
          showMessage(
            context,
            _t(
              [
                    'NOT_FOUND',
                    'MIGRATION_PENDING',
                    'ACCOUNT_CLOSED',
                    'NO_METHOD',
                  ].contains(status)
                  ? 'retrieveS86.status$status'
                  : 'request_error',
            ),
          );
        }
        return false;
      }
      final methods = asMaps(
        result['methods'],
      ).where((m) => ['SMS', 'EMAIL'].contains(m['channel'])).toList();
      if (textValue(result['reset_ticket']).isEmpty ||
          textValue(result['customer_number']).isEmpty ||
          !['NATIVE', 'S86'].contains(result['account_source']) ||
          methods.any((m) => textValue(m['target_masked']).isEmpty)) {
        showMessage(context, _t('request_error'));
        return false;
      }
      if (methods.isEmpty) {
        showMessage(context, _t('retrieveS86.statusNO_METHOD'));
        return false;
      }
      methods.sort(
        (a, b) => (a['channel'] == 'EMAIL' ? 1 : 0).compareTo(
          b['channel'] == 'EMAIL' ? 1 : 0,
        ),
      );
      final seconds = (num.tryParse(textValue(result['expires_in'])) ?? 900)
          .clamp(0, 900);
      setState(() {
        _clearCountdown();
        _validationError = null;
        _code.clear();
        _password.clear();
        _confirm.clear();
        _sent = false;
        _verified = false;
        _updating = true;
        _channel = selected;
        _identity.text = value;
        _updating = false;
        _lookup = {...result, 'methods': methods};
        _method = textValue(methods.first['channel']);
        _expires = startedAt.add(
          Duration(milliseconds: (seconds * 1000).round()),
        );
        _ticketDevice = device;
        _ticketPackage = package;
        _step = 1;
      });
      onFound?.call();
      return true;
    } catch (e) {
      if (mounted && _current(app, generation, revision)) _failure(e, 'lookup');
      return false;
    } finally {
      if (_current(app, generation, revision)) setState(() => _busy = false);
    }
  }

  void _restricted(String message) {
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_t('retrieveS86.restrictedTitle')),
        content: Text(_t(message)),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialog);
              _contactService(context);
            },
            child: Text(_t('login2.customerService')),
          ),
          FilledButton(
            style: _primaryStyle,
            onPressed: () {
              Navigator.pop(dialog);
              setState(() {
                _restart();
                _channel = 2;
                _updating = true;
                _identity.text = _drafts[2]!;
                _updating = false;
              });
            },
            child: Text(_t('retrieveS86.useAccount')),
          ),
        ],
      ),
    );
  }

  bool _validTicket() {
    final app = AppScope.of(context);
    if (_lookup == null ||
        _expires == null ||
        !_expires!.isAfter(_now()) ||
        !identical(_owner, app) ||
        _ownerGeneration != app.api.sessionGeneration ||
        _ticketDevice != app.api.deviceId ||
        _ticketPackage != app.runtime.packageName) {
      setState(_restart);
      showMessage(context, _t('retrieveS86.sessionExpired'));
      return false;
    }
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasInBackground = true;
    } else if (state == AppLifecycleState.resumed && _wasInBackground) {
      _wasInBackground = false;
      _updateCountdown();
    }
  }

  void _clearCountdown() {
    _timer?.cancel();
    _timer = null;
    _resendDeadline = null;
    _countdown = 0;
  }

  void _updateCountdown({int? timerRemaining}) {
    final deadline = _resendDeadline;
    if (deadline == null) return;
    final remaining =
        (deadline.difference(_now()).inMicroseconds /
                Duration.microsecondsPerSecond)
            .ceil()
            .clamp(0, _countdown);
    final seconds = (timerRemaining ?? _countdown).clamp(0, remaining);
    if (seconds == _countdown) return;
    setState(() {
      if (seconds == 0) {
        _clearCountdown();
      } else {
        _countdown = seconds;
      }
    });
  }

  void _count(int seconds) {
    _clearCountdown();
    _resendDeadline = _now().add(Duration(seconds: seconds));
    setState(() => _countdown = seconds);
    final app = _owner!, generation = _ownerGeneration!, revision = _revision;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!_current(app, generation, revision)) {
        timer.cancel();
      } else {
        _updateCountdown(timerRemaining: seconds - timer.tick);
      }
    });
  }

  int? _integer(dynamic value, int minimum, int maximum) =>
      value is num &&
          value.isFinite &&
          value == value.floor() &&
          value >= minimum &&
          value <= maximum
      ? value.toInt()
      : null;
  void _failure(Object error, String action) {
    final e = error is ApiException ? error : null;
    if (e?.code == 20117) {
      setState(_restart);
      showMessage(context, _t('retrieveS86.sessionExpired'));
      return;
    }
    if (e?.code == 20002 && action == 'verify') {
      final left = _integer(
        asMap(e!.data)['remaining_attempts'],
        0,
        0x7fffffff,
      );
      setState(() {
        _code.clear();
        _validationError = left == null
            ? null
            : AppScope.of(
                context,
              ).t('retrieveS86.codeErrorRemaining', args: {'count': left});
      });
      if (left == null) showMessage(context, '$error');
      return;
    }
    if (e?.code == 20010 && action == 'send') {
      final seconds = _integer(asMap(e!.data)['retry_after_seconds'], 1, 3600);
      if (seconds != null) _count(seconds);
    }
    if (e?.code == 20097 && action == 'reset') {
      setState(() {
        _resetAttempted = false;
        _password.clear();
        _confirm.clear();
      });
    }
    if (action == 'reset') {
      setState(() => _validationError = '$error');
      return;
    }
    showMessage(context, '$error');
  }

  Future<void> _send() async {
    if (_busy || _countdown > 0 || !_validTicket()) return;
    final app = _owner!,
        generation = _ownerGeneration!,
        revision = _revision,
        ticket = _lookup!['reset_ticket'],
        method = _method;
    setState(() {
      _busy = true;
      _validationError = null;
    });
    try {
      await app.api.post('/violet/api/account/reset_password/send_code', {
        'reset_ticket': ticket,
        'channel': method,
      });
      if (!mounted ||
          !_current(app, generation, revision) ||
          method != _method) {
        return;
      }
      setState(() {
        _sent = true;
        _verified = false;
      });
      _count(60);
    } catch (e) {
      if (mounted && _current(app, generation, revision)) _failure(e, 'send');
    } finally {
      if (_current(app, generation, revision)) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_busy || !_validTicket()) return;
    if (!_sent) {
      showMessage(context, _t('retrieveS86.sendCodeFirst'));
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(_code.text)) return;
    final app = _owner!,
        generation = _ownerGeneration!,
        revision = _revision,
        ticket = _lookup!['reset_ticket'],
        code = _code.text;
    setState(() {
      _busy = true;
      _validationError = null;
    });
    try {
      await app.api.post('/violet/api/account/reset_password/verify_code', {
        'reset_ticket': ticket,
        'code': code,
      });
      if (!mounted || !_current(app, generation, revision)) return;
      setState(() {
        _verified = true;
        _code.clear();
        _step = 3;
      });
    } catch (e) {
      if (mounted && _current(app, generation, revision)) _failure(e, 'verify');
    } finally {
      if (_current(app, generation, revision)) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    if (_busy || _success || !_validTicket() || !_verified) return;
    setState(() {
      _resetAttempted = true;
      _validationError = null;
    });
    if (_newPasswordInvalid || _confirmPasswordInvalid) return;
    final app = _owner!,
        generation = _ownerGeneration!,
        revision = _revision,
        ticket = _lookup!['reset_ticket'];
    setState(() => _busy = true);
    try {
      await app.api.post('/violet/api/account/reset_password', {
        'reset_ticket': ticket,
        'new_password': app.api.hashPassword(_password.text),
        'confirm_password': app.api.hashPassword(_confirm.text),
      });
      if (!mounted || !_current(app, generation, revision)) return;
      setState(() {
        _completedAccount = textValue(_lookup?['customer_number']);
        _recoveredIdentity = LoginIdentity(
          channel: RememberedLoginChannel.values[_channel],
          account: _identity.text,
          dialCode: _dialCode,
        );
        _lookup = null;
        _expires = null;
        _verified = false;
        _sent = false;
        _resetAttempted = false;
        _password.clear();
        _confirm.clear();
        _clearCountdown();
        _success = true;
      });
      _showSuccess();
    } catch (e) {
      if (mounted && _current(app, generation, revision)) _failure(e, 'reset');
    } finally {
      if (_current(app, generation, revision)) setState(() => _busy = false);
    }
  }

  void _finish(BuildContext dialog) {
    final identity = _recoveredIdentity;
    Navigator.pop(dialog);
    if (widget.returnIdentity && Navigator.canPop(context)) {
      Navigator.pop(context, identity);
    } else {
      Navigator.pushReplacementNamed(
        context,
        '/mine/login_s86',
        arguments: {'recoveryIdentity': identity},
      );
    }
  }

  void _showSuccess() {
    final token = Object();
    _overlayToken = token;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) {
          _overlay = ModalRoute.of(dialog);
          _overlayNavigator = Navigator.of(dialog);
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _finish(dialog);
            },
            child: Dialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16),
              constraints: const BoxConstraints(maxWidth: 326 * _scale),
              backgroundColor: configuredColor(context, 'var(--color-bg)'),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  24 * _scale,
                  28 * _scale,
                  24 * _scale,
                  24 * _scale,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 55 * _scale,
                      height: 55 * _scale,
                      child: Center(
                        child: S86Image(
                          'assets/images/profile/success/check.png',
                          width: 50 * _scale,
                          height: 50 * _scale,
                        ),
                      ),
                    ),
                    const SizedBox(height: 13),
                    Text(
                      _t('retrieveS86.successTitle'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20 * _scale,
                        height: 32 / 20,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44 * _scale),
                      child: Center(
                        child: Text(
                          _t('retrieveS86.successHint'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14 * _scale,
                            height: 22 / 14,
                            color: configuredColor(
                              context,
                              'var(--color-text-2)',
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20 * _scale),
                    SizedBox(
                      width: double.infinity,
                      height: 48 * _scale,
                      child: FilledButton(
                        style: _primaryStyle,
                        onPressed: () => _finish(dialog),
                        child: Text(_t('retrieveS86.loginNow')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ).whenComplete(() {
        if (identical(_overlayToken, token)) {
          _overlay = null;
          _overlayToken = null;
        }
      }),
    );
  }

  Future<void> _changeAccount() async {
    final controller = TextEditingController(),
        app = AppScope.of(context),
        generation = AppScope.of(context).api.sessionGeneration;
    var invalid = false, working = false, accepted = false;
    ModalRoute<dynamic>? sheetRoute;
    final token = Object();
    _overlayToken = token;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: configuredColor(context, 'var(--color-bg)'),
      builder: (sheet) {
        _overlay = ModalRoute.of(sheet);
        sheetRoute = ModalRoute.of(sheet);
        _overlayNavigator = Navigator.of(sheet);
        return StatefulBuilder(
          builder: (sheet, setDraft) => PopScope(
            canPop: !working,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16 * _scale,
                  34 * _scale,
                  16 * _scale,
                  34 * _scale + MediaQuery.viewInsetsOf(sheet).bottom,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t('retrieveS86.changeAccount'),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _t('retrieveS86.changeAccountHint'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      key: const ValueKey('s86-change-account'),
                      controller: controller,
                      enabled: !working,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(12),
                      ],
                      decoration: InputDecoration(
                        hintText: _t('retrieveS86.placeholderACCOUNT'),
                        errorText: invalid
                            ? _t('loginS86.accountInvalid')
                            : null,
                      ),
                      onChanged: (_) => setDraft(() => invalid = false),
                    ),
                    const SizedBox(height: 40 * _scale),
                    Row(
                      children: [
                        Expanded(
                          child: TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 48 * _scale),
                              backgroundColor: configuredColor(
                                context,
                                'var(--color-bg-2)',
                              ),
                              foregroundColor: configuredColor(
                                context,
                                'var(--color-text-2)',
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8 * _scale),
                              ),
                            ),
                            onPressed: working
                                ? null
                                : () => Navigator.pop(sheet),
                            child: Text(_t('cancel')),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: FilledButton(
                            style: _primaryStyle,
                            onPressed: working
                                ? null
                                : () async {
                                    if (!_validIdentity(2, controller.text)) {
                                      setDraft(() => invalid = true);
                                      return;
                                    }
                                    if (!identical(app, AppScope.of(context)) ||
                                        generation !=
                                            app.api.sessionGeneration) {
                                      Navigator.pop(sheet);
                                      return;
                                    }
                                    setDraft(() => working = true);
                                    final found = await _find(
                                      channel: 2,
                                      identity: controller.text,
                                    );
                                    if (!sheet.mounted) return;
                                    if (found) {
                                      accepted = true;
                                      Navigator.pop(sheet);
                                    } else {
                                      setDraft(() => working = false);
                                    }
                                  },
                            child: Text(_t('confirm_other')),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (mounted && working && !accepted && identical(_overlayToken, token)) {
      setState(_restart);
    }
    if (identical(_overlayToken, token)) {
      _overlay = null;
      _overlayToken = null;
    }
    await sheetRoute?.completed;
    controller.dispose();
  }

  void _back() {
    if (_step == 0) {
      Navigator.maybePop(context);
      return;
    }
    setState(() {
      _revision++;
      _busy = false;
      if (_step == 1) {
        _restart();
      } else {
        _step--;
        _verified = false;
        _resetAttempted = false;
        _validationError = null;
        _password.clear();
        _confirm.clear();
      }
    });
  }

  ButtonStyle get _primaryStyle => FilledButton.styleFrom(
    textStyle: const TextStyle(
      fontFamily: 'packages/s86_app/SourceHanSansCN',
      fontSize: 16 * _scale,
      height: 22 / 16,
      fontWeight: FontWeight.w500,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8 * _scale),
    ),
  );
  InputDecoration _decoration() => _loginDecoration(context).copyWith(
    isDense: true,
    constraints: const BoxConstraints(minHeight: 48 * _scale),
    contentPadding: const EdgeInsets.symmetric(
      horizontal: 12 * _scale,
      vertical: 12 * _scale,
    ),
    fillColor: configuredColor(context, 'var(--color-bg-card)'),
  );
  Widget _passwordField(TextEditingController controller, bool confirm) {
    final invalid = confirm ? _confirmPasswordInvalid : _newPasswordInvalid;
    final decoration = _decoration();
    final invalidBorder = (decoration.border! as OutlineInputBorder).copyWith(
      borderSide: BorderSide(color: Theme.of(context).colorScheme.error),
    );
    return TextField(
      style: const TextStyle(fontSize: 14 * _scale, height: 22 / 14),
      key: ValueKey(confirm ? 's86-confirm' : 's86-password'),
      controller: controller,
      enabled: !_busy,
      obscureText: !(confirm ? _confirmVisible : _visible),
      autocorrect: false,
      enableSuggestions: false,
      inputFormatters: _passwordPolicy.formatters,
      onChanged: (_) {
        if (_resetAttempted || _validationError != null) {
          setState(() => _validationError = null);
        }
      },
      decoration: decoration.copyWith(
        enabledBorder: invalid ? invalidBorder : decoration.enabledBorder,
        focusedBorder: invalid ? invalidBorder : decoration.focusedBorder,
        hintText: _t(
          confirm ? 'retrieveS86.confirmPlaceholder' : 'new_password_input',
        ),
        suffixIcon: IconButton(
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.variant != LoginPageVariant.s86) {
      return _LegacyPasswordRecovery(
        variant: widget.variant,
        initialPhone: widget.initialPhone,
        initialEmail: widget.initialEmail,
        initialCountry: widget._countrySeed,
        verificationSender: widget.verificationSender,
      );
    }
    final app = AppScope.of(context), t = AppScope.of(context).t;
    final method =
        asMaps(
          _lookup?['methods'],
        ).where((m) => m['channel'] == _method).firstOrNull ??
        {};
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 65.384615,
          leading: BackButton(onPressed: _back),
          actions: [
            IconButton(
              onPressed: () => _contactService(context),
              tooltip: t('login2.customerService'),
              icon: Container(
                width: 36 * _scale,
                height: 36 * _scale,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: configuredColor(context, 'var(--color-bg-2)'),
                ),
                child: S86Image(
                  'assets/images/register2/service.svg',
                  width: 18,
                  height: 18,
                  color: Theme.of(context).brightness == Brightness.dark
                      ? Colors.white
                      : null,
                ),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16 * _scale, 0, 16 * _scale, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_step > 0) ...[
                  Row(
                    children: [
                      for (var i = 0; i < 3; i++)
                        Expanded(
                          child: Container(
                            height: 4 * _scale,
                            margin: EdgeInsets.only(
                              right: i == 2 ? 0 : 8 * _scale,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(2),
                              color: i < _step
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).dividerColor,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8 * _scale),
                ],
                Text(
                  t(
                    _step == 0
                        ? 'retrieveS86.title'
                        : _step == 1
                        ? 'retrieveS86.chooseMethod'
                        : _step == 2
                        ? _method == 'EMAIL'
                              ? 'retrieveS86.verifyEmail'
                              : 'retrieveS86.verifyPhone'
                        : 'retrieveS86.setPassword',
                  ),
                  style: const TextStyle(
                    fontSize: 28 * _scale,
                    height: 40 / 28,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  t(
                    _step == 0
                        ? 'retrieveS86.entryHint'
                        : _step == 1
                        ? 'retrieveS86.methodHint'
                        : _step == 2
                        ? 'retrieveS86.verifyHint'
                        : 'retrieveS86.passwordHint',
                  ),
                  style: TextStyle(
                    fontSize: 14 * _scale,
                    height: 22 / 14,
                    color: configuredColor(context, 'var(--color-text-2)'),
                  ),
                ),
                const SizedBox(height: 25 * _scale),
                if (_step == 0) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final i in [0, 2, 1])
                          Padding(
                            padding: const EdgeInsets.only(right: 35 * _scale),
                            child: _LoginTab(
                              t(
                                [
                                  'retrieveS86.channelPHONE',
                                  'retrieveS86.channelEMAIL',
                                  'retrieveS86.channelACCOUNT',
                                ][i],
                              ),
                              _channel == i,
                              () {
                                if (_busy) return;
                                setState(() {
                                  _restart();
                                  _channel = i;
                                  _updating = true;
                                  _identity.text = _drafts[i]!;
                                  _updating = false;
                                });
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_channel == 0)
                        SizedBox(
                          width: 100 * _scale,
                          height: 48 * _scale,
                          child: TextButton(
                            onPressed: _busy
                                ? null
                                : () async {
                                    final selected = await showCountryPicker(
                                      context,
                                      selected: _country,
                                      mode: CountryPickerMode.dial,
                                      rememberSelection: true,
                                    );
                                    if (selected != null && mounted) {
                                      setState(() {
                                        _restart();
                                        _country = selected;
                                        _dialCode = textValue(selected['code']);
                                      });
                                    }
                                  },
                            style: TextButton.styleFrom(
                              foregroundColor: configuredColor(
                                context,
                                'var(--color-text)',
                              ),
                              backgroundColor: configuredColor(
                                context,
                                'var(--color-bg-card)',
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8 * _scale),
                                side: BorderSide(
                                  color: Theme.of(context).dividerColor,
                                  width: .5,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                if (textValue(
                                  _country['flag_url'] ?? _country['flag'],
                                ).isNotEmpty) ...[
                                  ClipOval(
                                    child: S86Image(
                                      textValue(
                                        _country['flag_url'] ??
                                            _country['flag'],
                                      ),
                                      width: 20 * _scale,
                                      height: 20 * _scale,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                  const SizedBox(width: 6 * _scale),
                                ],
                                Expanded(child: Text(_dialCode)),
                                const Icon(
                                  Icons.keyboard_arrow_down,
                                  size: 16 * _scale,
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (_channel == 0) const SizedBox(width: 12 * _scale),
                      Expanded(
                        child: TextField(
                          style: const TextStyle(
                            fontSize: 14 * _scale,
                            height: 22 / 14,
                          ),
                          key: const ValueKey('s86-identity'),
                          controller: _identity,
                          enabled: !_busy,
                          keyboardType: _channel == 1
                              ? TextInputType.emailAddress
                              : TextInputType.number,
                          inputFormatters: _channel == 1
                              ? null
                              : [FilteringTextInputFormatter.digitsOnly],
                          decoration: _decoration().copyWith(
                            errorText: _validationError,
                            hintText: t(
                              _channel == 2
                                  ? 'loginS86.accountPlaceholder'
                                  : _channel == 1
                                  ? 'please_input_email'
                                  : 'input_phone_number',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 67 * _scale),
                  SizedBox(
                    width: double.infinity,
                    height: 48 * _scale,
                    child: FilledButton(
                      style: _primaryStyle,
                      onPressed: _busy ? null : () => _find(),
                      child: Text(t(_busy ? 'loading' : 'next')),
                    ),
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          app.t(
                            'retrieveS86.recoveringAccount',
                            args: {
                              'account': textValue(
                                _lookup?['customer_number'],
                                _completedAccount,
                              ),
                            },
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      if (_step == 1)
                        TextButton(
                          onPressed: _busy ? null : _changeAccount,
                          child: Text(t('retrieveS86.changeAccount')),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  if (_step == 1) ...[
                    for (final row in asMaps(_lookup?['methods']))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          minTileHeight: 88 * _scale,
                          tileColor: configuredColor(
                            context,
                            'var(--color-bg-card)',
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12 * _scale,
                          ),
                          minVerticalPadding: 12 * _scale,
                          titleTextStyle: TextStyle(
                            fontFamily: 'packages/s86_app/SourceHanSansCN',
                            fontSize: 14 * _scale,
                            height: 22 / 14,
                            fontWeight: FontWeight.w500,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          subtitleTextStyle: TextStyle(
                            fontFamily: 'packages/s86_app/SourceHanSansCN',
                            fontSize: 14 * _scale,
                            height: 22 / 14,
                            fontWeight: FontWeight.w500,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12 * _scale),
                            side: BorderSide(
                              color: _method == row['channel']
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).dividerColor,
                            ),
                          ),
                          title: Text(
                            t(
                              row['channel'] == 'EMAIL'
                                  ? 'retrieveS86.boundEmailMethod'
                                  : 'retrieveS86.boundPhoneMethod',
                            ),
                          ),
                          subtitle: Text(textValue(row['target_masked'])),
                          trailing: Icon(
                            _method == row['channel']
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          onTap: _busy
                              ? null
                              : () => setState(() {
                                  if (_method == row['channel']) return;
                                  _revision++;
                                  _method = textValue(row['channel']);
                                  _sent = false;
                                  _verified = false;
                                  _code.clear();
                                  _validationError = null;
                                  _clearCountdown();
                                }),
                        ),
                      ),
                    const SizedBox(height: 48 * _scale),
                    SizedBox(
                      width: double.infinity,
                      height: 48 * _scale,
                      child: FilledButton(
                        style: _primaryStyle,
                        onPressed: _busy || _method == null
                            ? null
                            : () => setState(() => _step = 2),
                        child: Text(t('next')),
                      ),
                    ),
                  ],
                  if (_step == 2) ...[
                    Text(
                      '${t(_method == 'EMAIL' ? 'retrieveS86.boundEmail' : 'retrieveS86.boundPhone')} ${textValue(method['target_masked'])}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 28),
                    Text(
                      t(
                        _method == 'EMAIL'
                            ? 'retrieveS86.emailCode'
                            : 'retrieveS86.smsCode',
                      ),
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    TextField(
                      style: const TextStyle(
                        fontSize: 14 * _scale,
                        height: 22 / 14,
                      ),
                      key: const ValueKey('s86-code'),
                      controller: _code,
                      enabled: !_busy,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      onChanged: (_) => setState(() => _validationError = null),
                      decoration: _decoration().copyWith(
                        hintText: t('retrieveS86.codePlaceholder'),
                        errorText: _validationError,
                        suffixIcon: TextButton(
                          onPressed: _busy || _countdown > 0 ? null : _send,
                          child: Text(
                            _countdown > 0
                                ? app.t(
                                    'retrieveS86.resendAfter',
                                    args: {'seconds': _countdown},
                                  )
                                : t('retrieveS86.getCode'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          t(
                            _method == 'EMAIL'
                                ? 'retrieveS86.noEmail'
                                : 'retrieveS86.noSms',
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        TextButton(
                          onPressed: () => _contactService(context),
                          child: Text(t('retrieveS86.contactService')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      height: 48 * _scale,
                      child: FilledButton(
                        style: _primaryStyle,
                        onPressed: _busy || _code.text.length != 6
                            ? null
                            : _verify,
                        child: Text(t(_busy ? 'loading' : 'next')),
                      ),
                    ),
                  ],
                  if (_step == 3) ...[
                    Text(
                      t('retrieveS86.newPassword'),
                      style: const TextStyle(
                        fontSize: 14 * _scale,
                        fontWeight: FontWeight.w500,
                        height: 22 / 14,
                      ),
                    ),
                    const SizedBox(height: 8 * _scale),
                    _passwordField(_password, false),
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: _newPasswordInvalid,
                      child: Text(
                        t(
                          _passwordPolicy == LoginPasswordPolicy.mt5
                              ? _passwordPolicy.errorKey
                              : 'retrieveS86.passwordRule',
                        ),
                        key: const ValueKey('s86-password-rule'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: _newPasswordInvalid
                              ? Theme.of(context).colorScheme.error
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24 * _scale),
                    Text(
                      t('retrieveS86.confirmPassword'),
                      style: const TextStyle(
                        fontSize: 14 * _scale,
                        fontWeight: FontWeight.w500,
                        height: 22 / 14,
                      ),
                    ),
                    const SizedBox(height: 8 * _scale),
                    _passwordField(_confirm, true),
                    if (_confirmPasswordInvalid || _validationError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _validationError ?? t('sum_password_not_same'),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 60 * _scale),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: _primaryStyle.copyWith(
                          minimumSize: const WidgetStatePropertyAll(
                            Size(0, 48 * _scale),
                          ),
                        ),
                        onPressed: _busy || _success ? null : _reset,
                        child: Text(
                          t(_busy ? 'loading' : 'retrieveS86.resetPassword'),
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LegacyPasswordRecovery extends StatefulWidget {
  const _LegacyPasswordRecovery({
    required this.variant,
    this.initialPhone,
    this.initialEmail,
    required this.initialCountry,
    this.verificationSender,
  });
  final LoginPageVariant variant;
  final NativeVerificationSender? verificationSender;
  final String? initialPhone, initialEmail;
  final Map<String, dynamic> initialCountry;
  @override
  State<_LegacyPasswordRecovery> createState() =>
      _LegacyPasswordRecoveryState();
}

class _LegacyPasswordRecoveryState extends State<_LegacyPasswordRecovery> {
  final _form = GlobalKey<FormState>();
  final _identity = TextEditingController(),
      _code = TextEditingController(),
      _password = TextEditingController(),
      _confirm = TextEditingController();
  int _channel = 0, _step = 0, _countdown = 0, _revision = 0;
  int _submitRevision = 0;
  bool _writingPassword = false;
  int? _owner;
  AppState? _stateOwner;
  bool _busy = false, _sent = false, _visible = false, _confirmVisible = false;
  bool _returningWithoutContact = false;
  Map<String, dynamic> _country = defaultPhoneCountry;
  Timer? _timer;
  IdentityCodeReceipt? _receipt;
  ({String code, int isGoogleJwt})? _verifiedCode;
  bool get _modern => widget.variant == LoginPageVariant.modern;
  LoginPasswordPolicy get _passwordPolicy {
    final state = AppScope.of(context);
    return state.loggedIn
        ? LoginPasswordPolicy.fromUser(state.user)
        : LoginPasswordPolicy.standard;
  }

  String get _dial => textValue(_country['code'], '+86');
  String get _target => _channel == 1
      ? _identity.text.trim().toLowerCase()
      : _dial + _identity.text.trim();
  @override
  void initState() {
    super.initState();
    _country = widget.initialCountry;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final first = _owner == null;
    final state = AppScope.of(context),
        owner = AppScope.of(context).api.sessionGeneration;
    final changed = _owner != owner || !identical(_stateOwner, state);
    if (!first && changed) {
      _clearCode();
      _submitRevision++;
      _writingPassword = false;
      _identity.clear();
      _password.clear();
      _confirm.clear();
      _step = 0;
      _busy = false;
      _returningWithoutContact = false;
      _country = defaultPhoneCountry;
    }
    _owner = owner;
    _stateOwner = state;
    if (_modern &&
        state.loggedIn &&
        ![
          [true, 1, '1'].contains(state.user['tel_bind_status']) &&
              textValue(state.user['tel']).isNotEmpty,
          [true, 1, '1'].contains(state.user['email_bind_status']) &&
              textValue(state.user['email']).isNotEmpty,
        ].contains(true)) {
      if (!_returningWithoutContact) {
        _returningWithoutContact = true;
        final revision = _revision;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_current(owner, revision)) {
            Navigator.pushReplacementNamed(context, '/mine');
          }
        });
      }
      return;
    }
    if (first &&
        !state.loggedIn &&
        (textValue(widget.initialEmail).isNotEmpty ||
            textValue(widget.initialPhone).isNotEmpty)) {
      _channel = textValue(widget.initialEmail).isNotEmpty ? 1 : 0;
      _identity.text = textValue(
        _channel == 1 ? widget.initialEmail : widget.initialPhone,
      );
      _step = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _send();
      });
    }
    if (state.loggedIn && _step == 0 && _identity.text.isEmpty) {
      _channel =
          [true, 1, '1'].contains(state.user['tel_bind_status']) &&
              textValue(state.user['tel']).isNotEmpty
          ? 0
          : 1;
      _identity.text = textValue(state.user[_channel == 0 ? 'tel' : 'email']);
      _country = {
        'key': textValue(state.user['country'], 'CN'),
        'code': textValue(state.user['tel_area_code'], '+86'),
      };
      _step = 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _send();
      });
    }
    if (changed && _step == 0 && identical(_country, defaultPhoneCountry)) {
      _loadDefaultCountry(state, owner, _revision);
    }
  }

  Future<void> _loadDefaultCountry(
    AppState app,
    int generation,
    int revision,
  ) async {
    final language = app.api.locale;
    final selected = await PhoneCountryPreferences(app.api).preferred();
    if (selected == null ||
        !_current(generation, revision) ||
        language != app.api.locale ||
        _step != 0 ||
        _busy) {
      return;
    }
    setState(() => _country = selected);
  }

  void _clearCode() {
    _revision++;
    _timer?.cancel();
    _receipt?.firebase?.cancel();
    _receipt = null;
    _sent = false;
    _countdown = 0;
    _code.clear();
    _verifiedCode = null;
  }

  bool _current(int owner, int revision) =>
      mounted &&
      identical(_stateOwner, AppScope.of(context)) &&
      _owner == owner &&
      AppScope.of(context).api.sessionGeneration == owner &&
      _revision == revision;

  bool get _automaticCode => _receipt?.canVerifyWithoutCode == true;

  bool get _canConfirmCode =>
      _sent && (_automaticCode || _code.text.length == 6);
  @override
  void dispose() {
    _timer?.cancel();
    _receipt?.firebase?.cancel();
    for (final c in [_identity, _code, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _next() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _clearCode();
      _step = 1;
    });
    await _send();
  }

  Future<void> _send() async {
    if (_busy || _countdown > 0) return;
    final state = AppScope.of(context),
        owner = AppScope.of(context).api.sessionGeneration,
        revision = _revision;
    setState(() => _busy = true);
    try {
      Map<String, dynamic>? result;
      if (state.loggedIn) {
        final captcha = await showS86Captcha(context);
        if (captcha == null || !mounted || !_current(owner, revision)) return;
        await state.api.post('/violet/api/user/send_vcode', {
          ...captcha,
          'code_type': 1,
        });
        result = {};
      } else {
        result = await (widget.verificationSender ?? sendNativeVerification)(
          context,
          email: _channel == 1 ? _identity.text.trim().toLowerCase() : null,
          phone: _channel == 0 ? _identity.text.trim() : null,
          dialCode: _dial,
          country: textValue(_country['key'], 'CN'),
          type: 1,
        );
      }
      if (result == null || !mounted || !_current(owner, revision)) return;
      _receipt?.firebase?.cancel();
      _receipt = result['identity_receipt'] as IdentityCodeReceipt?;
      _verifiedCode = null;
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
      if (mounted && _current(owner, revision)) {
        showMessage(context, _identityMessage(context, e));
      }
    } finally {
      if (_current(owner, revision)) setState(() => _busy = false);
    }
  }

  Future<void> _confirmVerification() async {
    if (_busy || !_canConfirmCode) return;
    final state = AppScope.of(context);
    final owner = state.api.sessionGeneration, revision = _revision;
    final line = state.api.accessLineGeneration;
    final route = ModalRoute.of(context);
    setState(() => _busy = true);
    try {
      final verified =
          _verifiedCode ??
          (_receipt?.firebase == null
              ? null
              : await _receipt!.verify(
                  _code.text.trim(),
                  target: _target,
                  generation: owner,
                  lineGeneration: line,
                ));
      if (!_current(owner, revision) ||
          (_receipt?.lineGeneration != null &&
              (route?.isCurrent == false ||
                  line != state.api.accessLineGeneration))) {
        return;
      }
      _verifiedCode = verified;
      setState(() => _step = 2);
    } catch (e) {
      if (mounted && _current(owner, revision)) {
        showMessage(context, _identityMessage(context, e));
      }
    } finally {
      if (_current(owner, revision)) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    final state = AppScope.of(context),
        owner = AppScope.of(context).api.sessionGeneration,
        revision = _revision;
    final line = state.api.accessLineGeneration;
    final route = ModalRoute.of(context);
    final receiptLine = _receipt?.lineGeneration;
    bool ownsNativeReceipt() =>
        receiptLine == null ||
        (route?.isCurrent != false &&
            receiptLine == state.api.accessLineGeneration);
    if (!_sent) {
      showMessage(context, state.t('send_verify_code_first'));
      return;
    }
    if (!ownsNativeReceipt()) {
      showMessage(context, state.t('send_verify_code_first'));
      return;
    }
    final submit = ++_submitRevision;
    bool current() =>
        submit == _submitRevision &&
        _current(owner, revision) &&
        ownsNativeReceipt();
    setState(() => _busy = true);
    try {
      final verified =
          _verifiedCode ??
          (_receipt == null
              ? (code: _code.text.trim(), isGoogleJwt: 0)
              : await _receipt!.verify(
                  _code.text.trim(),
                  target: _target,
                  generation: owner,
                  lineGeneration: line,
                ));
      if (!current()) return;
      _verifiedCode = verified;
      final newPassword = state.api.hashPassword(_password.text);
      if (state.loggedIn) {
        _writingPassword = true;
        await state.api.post('/violet/api/user/reset_password', {
          'new_password': newPassword,
          'confirm_password': state.api.hashPassword(_confirm.text),
          'code': verified.code,
        });
        if (!current()) return;
        await state.logout();
      } else {
        final identity = {
          'email': _channel == 1 ? _identity.text.trim().toLowerCase() : '',
          'tel': _channel == 0 ? _identity.text.trim() : '',
          'area_code': _dial,
          'code': verified.code,
          'is_google_jwt': verified.isGoogleJwt,
        };
        await state.api.post('/violet/api/account/validate/code', {
          ...identity,
          'type': _channel == 0 ? '1' : '2',
          'code_type': 1,
        });
        if (!current()) return;
        _writingPassword = true;
        await state.api.post('/violet/api/account/reset_password', {
          ...identity,
          'new_password': newPassword,
          'confirm_password': state.api.hashPassword(_confirm.text),
        });
        if (!current()) return;
      }
      if (!mounted) return;
      Navigator.pushReplacementNamed(
        context,
        '${_modern ? '/common2' : '/common'}?returnPath=%2Fmine%2Flogin',
      );
    } catch (e) {
      if (mounted && current()) {
        showMessage(context, _identityMessage(context, e));
      }
    } finally {
      if (mounted && submit == _submitRevision) {
        setState(() {
          _writingPassword = false;
          _busy = false;
        });
      }
    }
  }

  InputDecoration _decoration(String hint, {Widget? suffix}) =>
      _loginDecoration(context).copyWith(hintText: hint, suffixIcon: suffix);
  Widget _secret(TextEditingController c, bool confirm) => TextFormField(
    key: ValueKey(confirm ? 'legacy-confirm' : 'legacy-password'),
    controller: c,
    enabled: !_busy,
    obscureText: !(confirm ? _confirmVisible : _visible),
    autocorrect: false,
    enableSuggestions: false,
    inputFormatters: _passwordPolicy.formatters,
    onChanged: (_) => setState(() {}),
    decoration: _decoration(
      AppScope.of(
        context,
      ).t(confirm ? 'confirm_password_input' : 'new_password_input'),
      suffix: IconButton(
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
    ),
    validator: (v) => confirm
        ? (v == _password.text && v?.isNotEmpty == true
              ? null
              : AppScope.of(context).t('sum_password_not_same'))
        : (_passwordPolicy.accepts(v ?? '')
              ? null
              : AppScope.of(context).t(_passwordPolicy.errorKey)),
  );
  void _back() {
    if (_step > 0 && !AppScope.of(context).loggedIn) {
      setState(() {
        if (_step == 1) {
          _clearCode();
        }
        _step--;
        // Back can discard verification, but an issued write still owns Busy.
        if (!_writingPassword) {
          _submitRevision++;
          _busy = false;
        }
      });
    } else {
      Navigator.maybePop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_returningWithoutContact) return const SizedBox.shrink();
    final t = AppScope.of(context).t;
    final resend =
        t('verify_code_send_again') +
        (_countdown > 0 ? ' ($_countdown s)' : '');
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: _modern ? 57.69 : 50,
        leading: BackButton(onPressed: _back),
        actions: _modern
            ? [
                TextButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: Text(t('cancel')),
                ),
              ]
            : null,
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            _modern ? 16 : 14,
            10,
            _modern ? 16 : 14,
            24,
          ),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t(
                    _step == 2
                        ? 'reset_password'
                        : _step == 1
                        ? _channel == 1
                              ? 'email_verification'
                              : 'mobile_verification'
                        : 'retrieve_password',
                  ),
                  style: TextStyle(
                    fontSize: _modern ? 24 : 22,
                    fontWeight: _modern ? FontWeight.w400 : FontWeight.w700,
                  ),
                ),
                if (_step == 0) ...[
                  const SizedBox(height: 32),
                  Row(
                    children: [
                      _LoginTab(
                        t('phone_forget'),
                        _channel == 0,
                        () => setState(() {
                          _channel = 0;
                          _identity.clear();
                          _clearCode();
                        }),
                        variant: widget.variant,
                      ),
                      const SizedBox(width: 20),
                      _LoginTab(
                        t('email_forget'),
                        _channel == 1,
                        () => setState(() {
                          _channel = 1;
                          _identity.clear();
                          _clearCode();
                        }),
                        variant: widget.variant,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_channel == 0)
                        SizedBox(
                          width: 76,
                          height: 48,
                          child: TextButton(
                            onPressed: _busy
                                ? null
                                : () async {
                                    final country = await showCountryPicker(
                                      context,
                                      selected: _country,
                                      rememberSelection: true,
                                      mode: _modern
                                          ? CountryPickerMode.dial
                                          : CountryPickerMode.classic,
                                    );
                                    if (country != null && mounted) {
                                      setState(() {
                                        _country = country;
                                        _clearCode();
                                      });
                                    }
                                  },
                            child: Text('$_dial ▾'),
                          ),
                        ),
                      Expanded(
                        child: TextFormField(
                          key: const ValueKey('legacy-contact'),
                          controller: _identity,
                          enabled: !_busy,
                          keyboardType: _channel == 0
                              ? TextInputType.phone
                              : TextInputType.emailAddress,
                          inputFormatters: _channel == 0 && _modern
                              ? [FilteringTextInputFormatter.digitsOnly]
                              : null,
                          decoration: _decoration(
                            t(
                              _channel == 0
                                  ? 'phone_number'
                                  : 'please_input_email',
                            ),
                          ),
                          onChanged: (_) => setState(_clearCode),
                          validator: (v) {
                            final value = v?.trim() ?? '';
                            if (_channel == 0) {
                              if (value.isEmpty) return t('input_phone_number');
                              return isValidMobileNumber(
                                    value,
                                    textValue(_country['key']),
                                  )
                                  ? null
                                  : t('phone_error');
                            }
                            return RegExp(
                                  r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                ).hasMatch(value)
                                ? null
                                : t('email_error');
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 104),
                  Center(
                    child: SizedBox(
                      width: _modern ? double.infinity : 200,
                      height: 48,
                      child: FilledButton(
                        onPressed: _busy || _identity.text.isEmpty
                            ? null
                            : _next,
                        child: Text(t('next')),
                      ),
                    ),
                  ),
                ] else if (_step == 1) ...[
                  const SizedBox(height: 29),
                  Text(
                    t('verify_phone_or_email_to'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _channel == 1
                        ? _identity.text
                        : '($_dial) ${_identity.text.length > 5 ? '${_identity.text.substring(0, 2)}****${_identity.text.substring(_identity.text.length - 3)}' : _identity.text}',
                    style: const TextStyle(fontSize: 16),
                  ),
                  const SizedBox(height: 15),
                  if (_automaticCode)
                    Text(t('verification_success'))
                  else
                    VerificationCodeBoxes(
                      key: const ValueKey('legacy-code'),
                      controller: _code,
                      enabled: !_busy,
                      hint: t('loginS86.verificationPlaceholder'),
                      onChanged: (_) => setState(() => _verifiedCode = null),
                    ),
                  Center(
                    child: TextButton(
                      onPressed: _busy || _countdown > 0 ? null : _send,
                      child: Text(resend),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: _busy || !_canConfirmCode
                          ? null
                          : _confirmVerification,
                      child: Text(t('confirm_other')),
                    ),
                  ),
                  Center(
                    child: TextButton(
                      onPressed: () async {
                        final owner = _owner!, revision = _revision;
                        if (_modern) {
                          await showVerificationCodeHelp(
                            context,
                            email: _channel == 1,
                            isCurrent: () => _current(owner, revision),
                          );
                        } else {
                          await openLink(context, '/mine/service');
                        }
                      },
                      child: Text(t('verification_code_not_received')),
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 6),
                  Text(
                    t('login2.resetPasswordHint'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 28),
                  _secret(_password, false),
                  const SizedBox(height: 12),
                  _secret(_confirm, true),
                  const SizedBox(height: 18),
                  for (final check in _passwordPolicy.checklist(_password.text))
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
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: Text(t(_busy ? 'loading' : 'next')),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class VerificationCodeBoxes extends StatelessWidget {
  const VerificationCodeBoxes({
    super.key,
    required this.controller,
    required this.enabled,
    required this.onChanged,
    required this.hint,
    this.showInsertionPoint = false,
  });
  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final String hint;
  final bool showInsertionPoint;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 51,
    child: Stack(
      children: [
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) => Row(
            children: [
              for (var i = 0; i < 6; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: configuredColor(context, 'var(--color-bg-card)'),
                      border: Border.all(color: Theme.of(context).dividerColor),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child:
                        showInsertionPoint &&
                            enabled &&
                            controller.text.length == i
                        ? ColoredBox(
                            color: configuredColor(
                              context,
                              'var(--color-theme)',
                            ),
                            child: const SizedBox(width: 1, height: 22),
                          )
                        : Text(
                            controller.text.length > i
                                ? controller.text[i]
                                : '',
                            style: const TextStyle(fontSize: 24),
                          ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Semantics(
          label: hint,
          child: TextField(
            controller: controller,
            enabled: enabled,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            style: const TextStyle(color: Colors.transparent),
            cursorColor: Colors.transparent,
            showCursor: false,
            decoration: InputDecoration(
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              fillColor: Colors.transparent,
              filled: false,
              hintText: '',
              labelText: null,
              contentPadding: const EdgeInsets.all(12),
            ),
            onChanged: onChanged,
          ),
        ),
      ],
    ),
  );
}

class RegistrationFailurePage extends StatelessWidget {
  const RegistrationFailurePage({super.key, this.message = ''});
  final String message;
  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    return PageFrame(
      title: '',
      child: SingleChildScrollView(
        child: SizedBox(
          width: double.infinity,
          child: Column(
            children: [
              const SizedBox(height: 14),
              const S86Image(
                'assets/images/profile/alert_alpha.png',
                width: 54,
                height: 54,
              ),
              const SizedBox(height: 12),
              Text(
                t('account_register_fail'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  t('reason') + message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: configuredColor(context, 'var(--color-text-2)'),
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(height: 68),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 45),
                  shape: const StadiumBorder(),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontFamily: 'packages/s86_app/SourceHanSansCN',
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                onPressed: () => _contactService(context),
                child: Text(
                  t('contact_customer_service'),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 28),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xff60656d),
                  minimumSize: const Size(0, 20),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontFamily: 'packages/s86_app/SourceHanSansCN',
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    height: 20 / 14,
                  ),
                ),
                onPressed: () => Navigator.maybePop(context),
                child: Text(t('back')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
