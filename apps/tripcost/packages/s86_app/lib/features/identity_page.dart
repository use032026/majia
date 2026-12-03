import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import '../core/api_client.dart';
import '../core/app_scope.dart';
import '../core/file_upload.dart';
import '../core/owned_image_file.dart';
import '../core/phone_country_preferences.dart';
import '../widgets/s86_widgets.dart';
import 'funding_kyc.dart';

typedef _IdentityOwner = ({
  Object scope,
  Object api,
  String environment,
  String user,
  int generation,
});

_IdentityOwner _identityOwner(BuildContext context) {
  final app = AppScope.of(context);
  return (
    scope: app,
    api: app.api,
    environment: '${app.runtime.apiBaseUrl}|${app.runtime.packageName}',
    user: app.api.userId,
    generation: app.api.sessionGeneration,
  );
}

enum _IdentityStep { details, upload, confirm, result }

enum _PictureStatus { idle, kept, uploading, uploaded, failed }

class _IdentityPicture {
  _PictureStatus status = _PictureStatus.idle;
  String url = '';
  bool keptAvailable = false;
  double progress = 0;
  int generation = 0;
  http.Client? client;
  void cancel() {
    generation++;
    client?.close();
    client = null;
    url = '';
    progress = 0;
    status = keptAvailable ? _PictureStatus.kept : _PictureStatus.idle;
  }
}

/// 实名资料只保留在本页内存，不放入路由参数、日志或持久化缓存。
class IdentityPage extends StatefulWidget {
  const IdentityPage({super.key, this.path})
    : _fromAuthenticationCenter = false;

  const IdentityPage._fromCenter({required this.path})
    : _fromAuthenticationCenter = true;

  final String? path;
  final bool _fromAuthenticationCenter;
  @override
  State<IdentityPage> createState() => _IdentityPageState();
}

Future<void> openIdentityFromAuthenticationCenter(BuildContext context) async {
  final app = AppScope.of(context);
  final path = app.runtime.resolveClientEntryRoute('/mine/authentication/user');
  await Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      settings: RouteSettings(name: path),
      pageBuilder: (_, _, _) => IdentityPage._fromCenter(path: path),
    ),
  );
}

class _IdentityPageState extends State<IdentityPage>
    with RouteAware, WidgetsBindingObserver {
  final _name = TextEditingController(), _number = TextEditingController();
  final _numberFocus = FocusNode();
  final _pictures = {'front': _IdentityPicture(), 'back': _IdentityPicture()};
  Map<String, dynamic> _verification = {}, _prefill = {}, _document = {};
  List<String> _types = [];
  String _type = 'ID_CARD', _applyType = '', _country = '', _validDate = '';
  Map<String, dynamic>? _countryOption;
  _IdentityOwner? _owner;
  RouteObserver<PageRoute<dynamic>>? _pageRoutes;
  PageRoute<dynamic>? _pageRoute;
  ({int generation, bool syncUser, Future<void> future})? _resultRead;
  bool _wasInBackground = false;
  bool _collectCenterDetails = true;
  _IdentityStep _step = _IdentityStep.details;
  bool _loading = true,
      _busy = false,
      _keepNumber = false,
      _typeChanged = false,
      _numberChanged = false,
      _longTerm = false,
      _recognizing = false,
      _accepted = false,
      _reviewSheetVisible = false;
  String? _error, _refreshError, _centerDetailsError;
  String _checkedNumber = '';
  int _generation = 0, _numberCheckSequence = 0, _ocrSequence = 0;
  bool get _modernIdentity =>
      !(widget.path ?? '').startsWith('/mine/authentication/');
  String? get _expiryError => _modernIdentity
      ? null
      : identityValidityError(
          longTerm: _longTerm,
          date: _validDate,
          now: DateTime.now(),
        );
  bool get _renewing => _applyType == 'renew';
  bool get _submissionRoute =>
      (widget.path ?? '').split('?').first.endsWith('/result');
  bool get _isCn => _country == 'CN' && _type == 'ID_CARD';
  bool get _canProceedDetails =>
      _name.text.trim().isNotEmpty &&
      _type.isNotEmpty &&
      (_keepNumber || _normalizedNumber.isNotEmpty);
  List<String> get _sides =>
      _type == 'PASSPORT' ? ['front'] : ['front', 'back'];
  bool get _uploading =>
      _sides.any((side) => _pictures[side]!.status == _PictureStatus.uploading);
  bool get _picturesReady => _sides.every(
    (side) => [
      _PictureStatus.kept,
      _PictureStatus.uploaded,
    ].contains(_pictures[side]!.status),
  );
  String get _normalizedNumber =>
      _isCn ? _number.text.trim().replaceAll('x', 'X') : _number.text.trim();
  Map<String, dynamic> get _identityGate {
    for (final key in ['withdrawal', 'deposit', 'trading']) {
      final gate = asMap(_verification[key]);
      if (gate['required_verifications'] is List &&
          (gate['required_verifications'] as List).contains(
            'document_verify',
          )) {
        return gate;
      }
    }
    return {};
  }

  @override
  void initState() {
    super.initState();
    _numberFocus.addListener(_numberFocusChanged);
    if (!kIsWeb) WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!kIsWeb) {
      final routes = AppScope.pageRoutesOf(context);
      final route = ModalRoute.of(context);
      final page = route is PageRoute<dynamic> ? route : null;
      if (routes != _pageRoutes || page != _pageRoute) {
        _pageRoutes?.unsubscribe(this);
        _pageRoutes = routes;
        _pageRoute = page;
        if (page != null) routes?.subscribe(this, page);
      }
    }
    final state = AppScope.of(context), owner = _identityOwner(context);
    if ((owner == _owner && owner == _identityOwner(context))) return;
    _owner = owner;
    final arguments = <String, dynamic>{
      ...?Uri.tryParse(widget.path ?? '')?.queryParameters,
      ...asMap(ModalRoute.of(context)?.settings.arguments),
    };
    final mode = textValue(arguments['applyType'] ?? arguments['type']);
    _applyType = ['renew', 're-apply'].contains(mode) ? mode : '';
    _clearDraft();
    if (state.loggedIn && _submissionRoute) {
      _accepted = true;
      _step = _IdentityStep.result;
      _loading = false;
    } else if (state.loggedIn) {
      _load();
    } else {
      _loading = false;
    }
  }

  @override
  void didPopNext() => _refreshVisibleResult();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _wasInBackground = true;
    } else if (state == AppLifecycleState.resumed && _wasInBackground) {
      _wasInBackground = false;
      _refreshVisibleResult();
    }
  }

  void _refreshVisibleResult() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_wasInBackground &&
          !_busy &&
          !_loading &&
          !_accepted &&
          _step == _IdentityStep.result &&
          ModalRoute.isCurrentOf(context) != false &&
          AppScope.of(context).loggedIn &&
          _owner == _identityOwner(context)) {
        unawaited(_refreshResult(syncUser: false));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _pageRoutes?.unsubscribe(this);
    if (!kIsWeb) WidgetsBinding.instance.removeObserver(this);
    _numberFocus.removeListener(_numberFocusChanged);
    _numberFocus.dispose();
    _name.dispose();
    _number.dispose();
    _ocrSequence++;
    for (final picture in _pictures.values) {
      picture.cancel();
    }
    super.dispose();
  }

  void _clearDraft() {
    _generation++;
    _numberCheckSequence++;
    _ocrSequence++;
    _name.clear();
    _number.clear();
    _countryOption = null;
    _prefill = {};
    _document = {};
    _verification = {};
    _keepNumber = false;
    _typeChanged = false;
    _numberChanged = false;
    _checkedNumber = '';
    _longTerm = false;
    _validDate = '';
    _accepted = false;
    _reviewSheetVisible = false;
    _recognizing = false;
    _busy = false;
    _centerDetailsError = null;
    _step = _IdentityStep.details;
    for (final picture in _pictures.values) {
      picture.keptAvailable = false;
      picture.cancel();
    }
  }

  Future<void> _load({bool forceDetails = false}) async {
    final state = AppScope.of(context),
        generation = ++_generation,
        owner = _owner;
    setState(() {
      _loading = true;
      _error = null;
      _refreshError = null;
    });
    try {
      final results = await Future.wait<dynamic>([
        state.api.get('/violet/api/user/info'),
        readFundingVerification(state),
        state.api.get('/violet/api/user/get/identity_document/list'),
        state.api
            .get('/violet/api/user/identity_document/types')
            .catchError((_) => null),
      ]);
      if (!mounted ||
          (owner != _owner || owner != _identityOwner(context)) ||
          generation != _generation) {
        return;
      }
      final user = asMap(results[0]);
      _collectCenterDetails =
          widget._fromAuthenticationCenter &&
          !forceDetails &&
          [
            'name',
            'identity_type',
            'identity_value',
          ].any((field) => textValue(user[field]).trim().isEmpty);
      _country = textValue(user['country']).trim().toUpperCase();
      _countryOption = null;
      _verification = asMap(results[1]);
      _document =
          latestIdentityDocument(
            asMaps(asMap(results[2])['identity_documents']),
          ) ??
          {};
      if (_renewing && !isIdentityRenewable(_document)) _applyType = '';
      _prefill = _renewing
          ? <String, dynamic>{}
          : normalizeIdentityPrefill(_verification['identity_prefill']) ?? {};
      final configured = asMap(results[3])['document_types'];
      _types = identityAllowedTypes(
        country: _country,
        configured: configured,
        prefill: _prefill,
      );
      _type = textValue(
        _renewing
            ? _document['type']
            : _prefill['document_type'] ?? user['identity_type'],
      );
      if (_collectCenterDetails &&
          textValue(user['identity_type']).trim().isEmpty &&
          _types.length > 1 &&
          _prefill.isEmpty) {
        _type = '';
      } else if (!_types.contains(_type)) {
        _type = _types.contains('ID_CARD')
            ? 'ID_CARD'
            : _types.firstOrNull ?? '';
      }
      _name.text = textValue(
        _renewing ? _document['name'] : _prefill['name'] ?? user['name'],
      );
      _number.text = '';
      _keepNumber =
          !_renewing &&
          _prefill['has_id_number'] == true &&
          _prefill['document_type'] == _type;
      if (_keepNumber) {
        _number.text = textValue(
          _prefill['id_number_masked'],
          state.t('fundingKyc.existingIdNumber'),
        );
      }
      _typeChanged = false;
      _numberChanged = false;
      _checkedNumber = '';
      _longTerm = false;
      _validDate = '';
      for (final side in ['front', 'back']) {
        final slot = _pictures[side]!;
        slot.keptAvailable =
            !_renewing &&
            _prefill['document_type'] == _type &&
            _prefill['has_${side}_picture'] == true &&
            (_type != 'PASSPORT' || side == 'front');
        slot.cancel();
      }
      final status = int.tryParse(textValue(_document['status']));
      _step =
          !forceDetails &&
              !_renewing &&
              _applyType != 're-apply' &&
              [0, 1, 2].contains(status)
          ? _IdentityStep.result
          : _IdentityStep.details;
      _reviewSheetVisible = _modernIdentity && _step == _IdentityStep.result;
      setState(() => _loading = false);
      if (_step == _IdentityStep.details && _country.isNotEmpty) {
        unawaited(_loadCountryOption(generation));
      }
    } catch (e) {
      if (mounted &&
          (owner == _owner && owner == _identityOwner(context)) &&
          generation == _generation) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadCountryOption(int generation) async {
    final app = AppScope.of(context), locale = app.api.locale;
    try {
      final list = await PhoneCountryPreferences(app.api).directory();
      if (!mounted ||
          generation != _generation ||
          _owner != _identityOwner(context) ||
          locale != app.api.locale) {
        return;
      }
      final match = [
        ...list.countries,
        ...list.hot,
      ].where((country) => country['key'] == _country).firstOrNull;
      if (match != null) setState(() => _countryOption = match);
    } catch (_) {
      // 地区目录未返回时仍展示客户档案中的国家代码。
    }
  }

  void _numberFocusChanged() {
    if (_numberFocus.hasFocus && _keepNumber) {
      setState(() {
        _keepNumber = false;
        _number.clear();
        _invalidateNumber();
      });
    } else if (!_numberFocus.hasFocus) {
      _checkNumber();
    }
  }

  void _invalidateNumber() {
    _numberCheckSequence++;
    _numberChanged = false;
    _checkedNumber = '';
    _centerDetailsError = null;
  }

  Future<void> _checkNumber() async {
    if (_keepNumber) return;
    final number = _normalizedNumber;
    if (number.isEmpty || _isCn && !validIdentityCnNumber(number)) return;
    if (number == _checkedNumber) return;
    final sequence = ++_numberCheckSequence, owner = _owner;
    try {
      final data = asMap(
        await AppScope.of(context).api.post(
          '/violet/api/user/identity_document/check_match',
          {'id_number': number},
        ),
      );
      if (!mounted ||
          (owner != _owner || owner != _identityOwner(context)) ||
          sequence != _numberCheckSequence ||
          number != _normalizedNumber) {
        return;
      }
      setState(() {
        _checkedNumber = number;
        _numberChanged = data['number_changed'] == true;
      });
    } catch (_) {
      // 比对仅影响人工审核提示；最终变更判断由提交接口完成，不阻断客户继续。
      if (mounted &&
          (owner == _owner && owner == _identityOwner(context)) &&
          sequence == _numberCheckSequence) {
        setState(() => _checkedNumber = number);
      }
    }
  }

  void _selectType(String value) {
    if (_type == value || _busy || _uploading) return;
    setState(() {
      _type = value;
      _typeChanged = true;
      _keepNumber = false;
      _number.clear();
      _invalidateNumber();
      _ocrSequence++;
      _longTerm = false;
      _validDate = '';
      _recognizing = false;
      for (final slot in _pictures.values) {
        slot.keptAvailable = false;
        slot.cancel();
      }
    });
  }

  Future<void> _nextDetails() async {
    final state = AppScope.of(context);
    if (_busy) return;
    if (!_canProceedDetails) {
      showMessage(context, state.t('please_input'));
      return;
    }
    if (!_keepNumber && _isCn && !validIdentityCnNumber(_normalizedNumber)) {
      final message = state.t('id_card_format_error');
      if (_collectCenterDetails) {
        setState(() => _centerDetailsError = message);
      } else {
        showMessage(context, message);
      }
      return;
    }
    setState(() => _busy = true);
    final owner = _owner;
    await _checkNumber();
    if (mounted && (owner == _owner && owner == _identityOwner(context))) {
      setState(() {
        _busy = false;
        _step = _IdentityStep.upload;
      });
    }
  }

  Future<void> _pick(String side) async {
    if (_busy || _uploading) return;
    final owner = _owner;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: Text(AppScope.of(c).t('take_photo')),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(AppScope.of(c).t('from_album')),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null ||
        !mounted ||
        (owner != _owner || owner != _identityOwner(context))) {
      return;
    }
    XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: source,
        requestFullMetadata: source != ImageSource.gallery,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 90,
      );
      if (file == null ||
          !mounted ||
          (owner != _owner || owner != _identityOwner(context))) {
        return;
      }
      await _upload(side, file);
    } catch (e) {
      if (mounted && (owner == _owner && owner == _identityOwner(context))) {
        showMessage(context, '$e');
      }
    } finally {
      releaseOwnedImageFile(file);
    }
  }

  Future<void> _upload(String side, XFile file) async {
    final state = AppScope.of(context), slot = _pictures[side]!, owner = _owner;
    final sequence = ++slot.generation;
    if (side == 'back') {
      _ocrSequence++;
      _recognizing = false;
    }
    slot.client = http.Client();
    setState(() {
      slot.status = _PictureStatus.uploading;
      slot.progress = 0;
      slot.url = '';
    });
    try {
      final url = await uploadImage(
        state,
        file,
        transport: slot.client,
        isCancelled: () =>
            !mounted ||
            (owner != _owner || owner != _identityOwner(context)) ||
            sequence != slot.generation,
        onProgress: (value) {
          if (mounted &&
              (owner == _owner && owner == _identityOwner(context)) &&
              sequence == slot.generation) {
            setState(() => slot.progress = value);
          }
        },
      );
      if (!mounted ||
          (owner != _owner || owner != _identityOwner(context)) ||
          sequence != slot.generation) {
        return;
      }
      setState(() {
        slot.status = _PictureStatus.uploaded;
        slot.progress = 1;
        slot.url = url;
      });
      if (!_modernIdentity && side == 'back' && _type == 'ID_CARD') {
        _recognizeExpiry(url);
      }
    } catch (e) {
      if (mounted &&
          (owner == _owner && owner == _identityOwner(context)) &&
          sequence == slot.generation) {
        setState(() => slot.status = _PictureStatus.failed);
        showMessage(context, '$e');
      }
    } finally {
      if (sequence == slot.generation) slot.client = null;
    }
  }

  void _cancelUploads() {
    setState(() {
      _ocrSequence++;
      _recognizing = false;
      for (final slot in _pictures.values.where(
        (s) => s.status == _PictureStatus.uploading,
      )) {
        slot.cancel();
      }
    });
  }

  Future<void> _recognizeExpiry(String url) async {
    final sequence = ++_ocrSequence, owner = _owner;
    setState(() => _recognizing = true);
    try {
      final result = asMap(
        await AppScope.of(context).api.post(
          '/violet/api/user/ocr/id_document',
          {'type': 'ID_CARD', 'back_picture': url},
        ),
      );
      if (!mounted ||
          (owner != _owner || owner != _identityOwner(context)) ||
          sequence != _ocrSequence ||
          _step != _IdentityStep.upload) {
        return;
      }
      final recognized = identityValidityFromOcr(result);
      if (recognized != null) {
        setState(() {
          _longTerm = recognized['valid_long_term'] == true;
          _validDate = textValue(recognized['date']);
        });
      }
    } catch (_) {
      // OCR 失败或未配置时保留手工填写入口，不能改写客户已选的日期。
    } finally {
      if (mounted &&
          (owner == _owner && owner == _identityOwner(context)) &&
          sequence == _ocrSequence) {
        setState(() => _recognizing = false);
      }
    }
  }

  Future<void> _chooseDate() async {
    if (_busy || _uploading) return;
    final owner = _owner;
    final today = DateTime.now().toUtc();
    final first = DateTime(2000, 1, 1),
        last = DateTime(today.year + 50, 12, 31),
        current = DateTime(today.year, today.month, today.day),
        parsed = parseIdentityDate(_validDate),
        old = parsed == null
            ? null
            : DateTime(parsed.year, parsed.month, parsed.day);
    final selected = await showDatePicker(
      context: context,
      initialDate: old != null && !old.isBefore(first) && !old.isAfter(last)
          ? DateTime(old.year, old.month, old.day)
          : current,
      firstDate: first,
      lastDate: last,
    );
    if (selected == null ||
        !mounted ||
        (owner != _owner || owner != _identityOwner(context))) {
      return;
    }
    setState(() {
      _ocrSequence++;
      _recognizing = false;
      _longTerm = false;
      _validDate = identityDateString(selected);
    });
  }

  void _nextUpload() {
    final state = AppScope.of(context), error = _expiryError;
    if (!_picturesReady) {
      showMessage(context, state.t('card_upload_warn_tip'));
      return;
    }
    if (error != null) {
      showMessage(
        context,
        state.t(
          error == 'expired'
              ? 'fundingKyc.expiryExpiredDocument'
              : 'fundingKyc.expirySelect',
        ),
      );
      return;
    }
    setState(() {
      _ocrSequence++;
      _recognizing = false;
      _step = _IdentityStep.confirm;
    });
  }

  Future<void> _failure(String message) async {
    if (!mounted) return;
    final state = AppScope.of(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => AlertDialog(
        title: Text(state.t('identity_submit_failed_title')),
        content: Text(message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: Text(state.t('confirm')),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    if (_busy || _uploading) return;
    final state = AppScope.of(context), owner = _owner;
    final validity = _expiryError;
    if (validity != null) {
      await _failure(
        state.t(
          validity == 'expired'
              ? 'fundingKyc.expiryExpiredDocument'
              : 'fundingKyc.expirySelect',
        ),
      );
      if (mounted && (owner == _owner && owner == _identityOwner(context))) {
        setState(() => _step = _IdentityStep.upload);
      }
      return;
    }
    if (!_picturesReady) return;
    if (!_keepNumber && _isCn && !validIdentityCnNumber(_normalizedNumber)) {
      await _failure(state.t('id_card_format_error'));
      return;
    }
    final params = buildIdentitySubmission(
      name: _name.text.trim(),
      type: _type,
      number: _normalizedNumber,
      front: _pictures['front']!.url,
      back: _pictures['back']!.url,
      longTerm: _longTerm,
      date: _validDate,
      includeExpiry: !_modernIdentity,
      keepNumber: _keepNumber && !_typeChanged,
      keepFront:
          !_typeChanged && _pictures['front']!.status == _PictureStatus.kept,
      keepBack:
          !_typeChanged && _pictures['back']!.status == _PictureStatus.kept,
      prefill: _prefill,
      document: _document,
      renewing: _renewing,
    );
    setState(() => _busy = true);
    try {
      await state.api.post(
        params['id'] != null
            ? '/violet/api/user/update/identity_document'
            : '/violet/api/user/submit/identity_document',
        params,
      );
      if (!mounted || (owner != _owner || owner != _identityOwner(context))) {
        return;
      }
      setState(() {
        _busy = false;
        _accepted = true;
        _step = _IdentityStep.result;
      });
      _name.clear();
      _number.clear();
      _numberCheckSequence++;
      _ocrSequence++;
      await _refreshResult(afterChange: true);
    } on ApiException catch (e) {
      if (!mounted || (owner != _owner || owner != _identityOwner(context))) {
        return;
      }
      setState(() => _busy = false);
      await _failure(e.message);
      if (!mounted || (owner != _owner || owner != _identityOwner(context))) {
        return;
      }
      switch (e.code) {
        case 140034:
          _clearDraft();
          await _load(forceDetails: true);
          break;
        case 140035:
        case 140036:
          setState(() {
            _keepNumber = false;
            _typeChanged = true;
            _number.clear();
            _invalidateNumber();
            _longTerm = false;
            _validDate = '';
            for (final slot in _pictures.values) {
              slot.keptAvailable = false;
              slot.cancel();
            }
            _step = _IdentityStep.details;
          });
          break;
        case 140037:
          setState(() {
            _ocrSequence++;
            _recognizing = false;
            _validDate = '';
            _longTerm = false;
            _step = _IdentityStep.upload;
          });
          break;
        case 10007:
          setState(() => _step = _IdentityStep.upload);
          break;
      }
    } catch (e) {
      if (mounted && (owner == _owner && owner == _identityOwner(context))) {
        setState(() => _busy = false);
        await _failure('$e');
      }
    }
  }

  Future<void> _refreshResult({
    bool afterChange = false,
    bool syncUser = true,
  }) {
    final running = _resultRead;
    if (!afterChange &&
        running != null &&
        running.generation == _generation &&
        (!syncUser || running.syncUser)) {
      return running.future;
    }
    final generation = ++_generation;
    final future = _readResult(generation, syncUser: syncUser);
    _resultRead = (generation: generation, syncUser: syncUser, future: future);
    return future.whenComplete(() {
      if (_resultRead?.future == future) _resultRead = null;
    });
  }

  Future<void> _readResult(int generation, {required bool syncUser}) async {
    final state = AppScope.of(context), owner = _owner;
    try {
      final results = await Future.wait([
        readFundingVerification(state),
        state.api.get('/violet/api/user/get/identity_document/list'),
      ]);
      if (!mounted ||
          (owner != _owner || owner != _identityOwner(context)) ||
          generation != _generation) {
        return;
      }
      setState(() {
        _verification = asMap(results[0]);
        final previousStatus = textValue(_document['status']);
        _document =
            latestIdentityDocument(
              asMaps(asMap(results[1])['identity_documents']),
            ) ??
            {};
        final status = textValue(_document['status']);
        if (_modernIdentity &&
            !_accepted &&
            status != previousStatus &&
            ['0', '1', '2'].contains(status)) {
          _reviewSheetVisible = true;
        }
        _prefill =
            normalizeIdentityPrefill(_verification['identity_prefill']) ?? {};
        _refreshError = null;
      });
      if (syncUser) await state.refreshUser();
    } catch (e) {
      if (mounted &&
          (owner == _owner && owner == _identityOwner(context)) &&
          generation == _generation) {
        setState(() => _refreshError = '$e');
      }
    }
  }

  Future<void> _prepareReview() async {
    if (_busy) return;
    final state = AppScope.of(context), owner = _owner;
    final operation = textValue(_identityGate['operation']);
    if (!['DEPOSIT', 'WITHDRAWAL', 'TRADING'].contains(operation)) {
      showMessage(context, state.t('system_busy'));
      return;
    }
    setState(() => _busy = true);
    try {
      final result = asMap(
        await state.api.post('/violet/api/user/kyc/funding/prepare', {
          'operation': operation,
        }),
      );
      if (!mounted || (owner != _owner || owner != _identityOwner(context))) {
        return;
      }
      final message = textValue(asMap(result['entry'])['message']);
      if (message.isNotEmpty) await _failure(message);
      if (mounted && (owner == _owner && owner == _identityOwner(context))) {
        await _refreshResult(afterChange: true);
      }
    } catch (e) {
      if (mounted && (owner == _owner && owner == _identityOwner(context))) {
        await _failure('$e');
      }
    } finally {
      if (mounted && (owner == _owner && owner == _identityOwner(context))) {
        setState(() => _busy = false);
      }
    }
  }

  void _beginAgain({required bool renewal}) {
    _applyType = renewal ? 'renew' : 're-apply';
    _clearDraft();
    _load(forceDetails: true);
  }

  void _back({bool fromNavigation = false}) {
    if (_busy) return;
    if (fromNavigation &&
        widget.path == '/mine/authentication2/transit' &&
        _step == _IdentityStep.details) {
      final app = AppScope.of(context);
      if (app.tabs.any((tab) => configuredTabPath(tab) == '/mine')) {
        openLink(context, '/mine');
      } else {
        Navigator.of(context).pushReplacementNamed('/mine');
      }
      return;
    }
    if (_accepted || _modernIdentity && _step == _IdentityStep.result) {
      openLink(context, '/mine');
      return;
    }
    if (_step == _IdentityStep.confirm) {
      setState(() => _step = _IdentityStep.upload);
    } else if (_step == _IdentityStep.upload) {
      setState(() => _step = _IdentityStep.details);
    } else {
      Navigator.maybePop(context);
    }
  }

  String _typeLabel(String type) => AppScope.of(context).t(
    const {
          'ID_CARD': 'id_card',
          'PASSPORT': 'passport',
          'DRIVER_LICENSE': 'driver_license',
        }[type] ??
        type,
  );
  Widget _tip(String text, {bool notice = false}) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: (notice ? Colors.orange : Theme.of(context).colorScheme.primary)
          .withValues(alpha: .07),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline,
          size: 16,
          color: notice ? Colors.orange : Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 12, height: 1.5)),
        ),
      ],
    ),
  );
  Widget _field(String label, Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.loggedIn &&
        widget._fromAuthenticationCenter &&
        _collectCenterDetails &&
        _step == _IdentityStep.details) {
      return _centerDetailsSheet();
    }
    final modernDetails = _modernIdentity && _step == _IdentityStep.details;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: _step == _IdentityStep.details || _step == _IdentityStep.result,
      onPopInvokedWithResult: (popped, result) {
        if (!popped) _back();
      },
      child: Stack(
        children: [
          Scaffold(
            appBar: AppBar(
              toolbarHeight: _modernIdentity && _step == _IdentityStep.details
                  ? 60
                  : null,
              titleTextStyle: _modernIdentity && _step == _IdentityStep.details
                  ? Theme.of(context).appBarTheme.titleTextStyle?.copyWith(
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                    )
                  : null,
              title: Text(_accepted ? '' : state.t('real_name_identity')),
              leading: IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => _back(fromNavigation: true),
                icon: modernDetails
                    ? S86Image(
                        'assets/images/navBar/back_${dark ? 'white' : 'black'}.png',
                        width: 24,
                        height: 24,
                      )
                    : const Icon(Icons.chevron_left, size: 28),
              ),
              actions:
                  (!_modernIdentity &&
                      _step == _IdentityStep.result &&
                      !_accepted)
                  ? [
                      IconButton(
                        onPressed: _busy ? null : _refreshResult,
                        icon: const Icon(Icons.refresh),
                      ),
                    ]
                  : null,
            ),
            body: SafeArea(
              top: false,
              child: !state.loggedIn
                  ? Center(
                      child: primaryButton(
                        context,
                        state.t('login'),
                        () => openLink(context, '/mine/login'),
                      ),
                    )
                  : _loading
                  ? const LoadingView()
                  : _error != null
                  ? ErrorView(message: _error!, onRetry: _load)
                  : switch (_step) {
                      _IdentityStep.details => _details(),
                      _IdentityStep.upload => _uploadView(),
                      _IdentityStep.confirm => _confirmation(),
                      _IdentityStep.result => _resultView(),
                    },
            ),
          ),
          if (_modernIdentity &&
              !_accepted &&
              !_loading &&
              _step == _IdentityStep.result &&
              _reviewSheetVisible &&
              _owner == _identityOwner(context))
            Positioned.fill(child: _reviewSheet()),
        ],
      ),
    );
  }

  Widget _centerDetailsSheet() {
    final t = AppScope.of(context).t;
    final media = MediaQuery.of(context);
    final maxHeight =
        media.size.height - media.viewInsets.bottom - media.viewPadding.top;
    return Stack(
      key: const ValueKey('identity-center-details-sheet'),
      children: [
        Positioned.fill(
          child: ModalBarrier(
            dismissible: !_busy,
            onDismiss: _back,
            color: configuredColor(context, 'var(--color-popup-overlay)'),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 600),
              child: Material(
                color: configuredColor(context, 'var(--color-bg-card)'),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
                clipBehavior: Clip.antiAlias,
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
                        child: Text(
                          t('real_name_identity'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      Flexible(
                        child: _loading
                            ? const SizedBox(height: 100, child: LoadingView())
                            : _error != null
                            ? ErrorView(message: _error!, onRetry: _load)
                            : _details(inSheet: true),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _details({bool inSheet = false}) {
    final state = AppScope.of(context), gate = _identityGate;
    final modern = _modernIdentity;
    final primary = configuredColor(context, 'var(--color-theme)');
    final text = configuredColor(context, 'var(--color-text)');
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    final border = configuredColor(context, 'var(--color-border)');
    final background = configuredColor(context, 'var(--color-bg)');
    final surface = configuredColor(context, 'var(--color-bg-2)');
    const warning = Color(0xffff861d);
    final supplement =
        !_renewing && gate['kyc_action'] == 'SUPPLEMENT_REQUIRED';
    final resubmitting =
        _applyType == 're-apply' || _prefill['source'] == 'REJECTED_REVIEW';
    final rejection = resubmitting && gate['kyc_action'] == 'RESUBMIT_REQUIRED';
    final maskedNumber = textValue(_prefill['id_number_masked']).isNotEmpty
        ? textValue(_prefill['id_number_masked'])
        : supplement
        ? textValue(asMap(gate['prefill'])['id_number_masked'])
        : '';
    final missing = supplement && gate['missing_materials'] is List
        ? (gate['missing_materials'] as List)
              .map((v) {
                final key = 'fundingKyc.material.$v', translated = state.t(key);
                return translated == key ? '$v' : translated;
              })
              .join(state.t('fundingKyc.listSeparator'))
        : '';

    Widget notice(String message, {bool supplemental = false}) {
      final color = modern || supplemental ? warning : text;
      return Container(
        constraints: BoxConstraints(
          minHeight: modern && !supplemental ? 55 : 0,
        ),
        padding: supplemental
            ? const EdgeInsets.symmetric(vertical: 8)
            : EdgeInsets.only(top: modern ? 16 : 8, bottom: modern ? 0 : 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info, size: 12, color: color),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  height: modern && !supplemental ? 1 : 1.34,
                ),
              ),
            ),
          ],
        ),
      );
    }

    Widget field(
      String label,
      Widget child, {
      double top = 0,
      bool input = false,
    }) => Padding(
      padding: EdgeInsets.only(top: top),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: modern ? (input ? text : secondary) : muted,
              fontSize: 12,
              fontWeight: FontWeight.w400,
              height: 1.25,
            ),
          ),
          SizedBox(height: modern ? 6 : (top == 0 ? 8 : 5)),
          child,
        ],
      ),
    );

    InputDecoration inputDecoration(String hint) {
      final outline = OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: border),
      );
      return InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(fontSize: 14, color: secondary),
        filled: true,
        fillColor: background,
        constraints: const BoxConstraints(minHeight: 48),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
        border: outline,
        enabledBorder: outline,
        disabledBorder: outline,
        focusedBorder: outline.copyWith(
          borderSide: BorderSide(color: modern ? primary : border),
        ),
      );
    }

    Widget documentCard(String value) {
      final selected = value == _type;
      final recommended = value == 'ID_CARD' && (modern || selected);
      final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(modern ? 8 : 9),
        side: !modern || selected ? BorderSide(color: border) : BorderSide.none,
      );
      return Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: modern
              ? (selected ? background : surface)
              : configuredColor(
                  context,
                  selected ? 'var(--color-bg-card-2)' : 'var(--color-bg-card)',
                ),
          shape: shape,
          child: InkWell(
            key: ValueKey('identity-document-type-$value'),
            customBorder: shape,
            onTap: _busy ? null : () => _selectType(value),
            child: Container(
              constraints: BoxConstraints(
                minHeight: modern && selected ? 64 : 54,
              ),
              padding: EdgeInsets.fromLTRB(
                modern ? 16 : 14,
                4,
                modern ? 20 : 14,
                4,
              ),
              child: Row(
                children: [
                  S86Image(
                    'assets/images/common/${value == 'PASSPORT'
                        ? 'pass_icon'
                        : value == 'DRIVER_LICENSE'
                        ? 'license_icon'
                        : 'id_card'}.svg',
                    width: 24,
                    height: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _typeLabel(value),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: text,
                            height: 1.43,
                          ),
                        ),
                        if (recommended)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                            constraints: const BoxConstraints(minHeight: 16),
                            decoration: BoxDecoration(
                              color: modern
                                  ? configuredColor(
                                      context,
                                      'var(--color-success)',
                                    )
                                  : configuredColor(
                                      context,
                                      'var(--color-theme-soft)',
                                    ),
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(4),
                                topRight: Radius.circular(4),
                                bottomRight: Radius.circular(4),
                              ),
                            ),
                            child: Text(
                              state.t('recommendation'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                height: 1.6,
                                color: modern ? Colors.white : primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(
                    selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: selected ? primary : border,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final flag = textValue(_countryOption?['flag_url']);
    final children = <Widget>[
      if (!inSheet) notice(state.t('auth_top_tip')),
      if (_renewing) notice(state.t('fundingKyc.renewTip'), supplemental: true),
      if (missing.isNotEmpty)
        notice(
          state.t(
            'fundingKyc.supplementMaterials',
            args: {'materials': missing},
          ),
          supplemental: true,
        ),
      if (rejection && textValue(gate['rejection_reason']).isNotEmpty)
        notice(
          state.t(
            'fundingKyc.rejectionReason',
            args: {'reason': textValue(gate['rejection_reason'])},
          ),
          supplemental: true,
        ),
      if (!inSheet)
        field(
          state.t('country_region'),
          Container(
            key: const ValueKey('identity-country-field'),
            height: modern ? 50 : 44,
            padding: EdgeInsets.symmetric(horizontal: modern ? 15 : 10),
            decoration: BoxDecoration(
              color: modern ? surface : background,
              border: modern ? null : Border.all(color: border),
              borderRadius: BorderRadius.circular(8),
            ),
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
                  const SizedBox(width: 7),
                ],
                Expanded(
                  child: Text(
                    textValue(
                      _countryOption?['name'],
                      _country.isEmpty ? '--' : _country,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: secondary),
                  ),
                ),
                Icon(
                  modern
                      ? Icons.keyboard_arrow_down
                      : Icons.radio_button_unchecked,
                  color: modern ? secondary : border,
                  size: 16,
                ),
              ],
            ),
          ),
        ),
      field(
        state.t('card_type'),
        inSheet
            ? DropdownButton<String>(
                key: const ValueKey('identity-center-document-type'),
                value: _type.isEmpty ? null : _type,
                hint: Text(state.t('select_id_type')),
                isExpanded: true,
                onChanged: _busy
                    ? null
                    : (value) {
                        if (value != null) _selectType(value);
                      },
                items: [
                  for (final type in _types)
                    DropdownMenuItem(
                      value: type,
                      child: Text(_typeLabel(type)),
                    ),
                ],
              )
            : Column(
                spacing: modern ? 12 : 10,
                children: _types.map(documentCard).toList(),
              ),
        top: modern ? 12 : 20,
      ),
      field(
        state.t('name'),
        TextField(
          controller: _name,
          enabled: !_busy,
          style: TextStyle(color: text, fontSize: 14),
          autofillHints: const [AutofillHints.name],
          onChanged: (_) => setState(() {}),
          inputFormatters: [
            TextInputFormatter.withFunction((old, next) {
              if (_country != 'CN' || !next.composing.isCollapsed) {
                return next;
              }
              final value = next.text.replaceAll(RegExp(r'[^一-龥·•]'), '');
              return TextEditingValue(
                text: value,
                selection: TextSelection.collapsed(offset: value.length),
              );
            }),
          ],
          decoration: inputDecoration(
            '${state.t('please_input')}${state.t('name')}',
          ),
        ),
        top: modern ? 12 : 20,
        input: true,
      ),
      field(
        state.t('card_num'),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('identity-number-field'),
              controller: _number,
              focusNode: _numberFocus,
              enabled: !_busy,
              style: TextStyle(color: text, fontSize: 14),
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                TextInputFormatter.withFunction((old, next) {
                  if (!_isCn || _keepNumber) return next;
                  return next.copyWith(text: next.text.replaceAll('x', 'X'));
                }),
              ],
              onChanged: (_) => setState(_invalidateNumber),
              decoration: inputDecoration(
                maskedNumber.isEmpty
                    ? state.t('please_input_card_num')
                    : state.t(
                        'fundingKyc.idNumberMaskedHint',
                        args: {'masked': maskedNumber},
                      ),
              ),
            ),
            if (_keepNumber || _numberChanged)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  state.t(
                    _keepNumber
                        ? 'fundingKyc.idNumberKeptHint'
                        : 'fundingKyc.numberChangedHint',
                  ),
                  style: TextStyle(
                    color: _numberChanged ? warning : secondary,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        ),
        top: modern ? 10 : 20,
        input: true,
      ),
      if ((inSheet ? _centerDetailsError : null) case final message?)
        Semantics(
          liveRegion: true,
          child: Text(
            message,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
    ];
    final opacity = modern ? .35 : .5;
    final nextButton = Padding(
      padding: EdgeInsets.only(
        top: inSheet
            ? 16
            : modern
            ? 24
            : 44,
        bottom: modern ? 24 : 20,
      ),
      child: SizedBox(
        width: double.infinity,
        height: 48,
        child: FilledButton(
          key: const ValueKey('identity-details-next'),
          style: FilledButton.styleFrom(
            backgroundColor: primary,
            foregroundColor: Colors.white,
            disabledBackgroundColor: primary.withValues(alpha: opacity),
            disabledForegroundColor: Colors.white.withValues(alpha: opacity),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(modern ? 8 : 9),
            ),
            textStyle: TextStyle(
              fontFamily: 'packages/s86_app/SourceHanSansCN',
              fontSize: 16,
              fontWeight: modern ? FontWeight.w400 : FontWeight.w600,
            ),
          ),
          onPressed: _busy || !_canProceedDetails ? null : _nextDetails,
          child: Text(state.t('next')),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: modern && !inSheet ? bounds.maxHeight : 0,
              maxWidth: 600,
            ),
            child: Padding(
              padding: EdgeInsets.only(
                left: modern ? 16 : 15,
                right: modern ? 16 : 18,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: children,
                  ),
                  nextButton,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pictureCard(
    String side, {
    bool readonly = false,
    Map<String, dynamic>? document,
  }) {
    if (_modernIdentity || document != null) {
      return _modernPictureCard(side, readonly: readonly, document: document);
    }
    final state = AppScope.of(context),
        slot = _pictures[side]!,
        theme = Theme.of(context);
    final label = _type == 'ID_CARD'
        ? state.t(
            side == 'front'
                ? 'authentication2.idCardFrontLabel'
                : 'authentication2.idCardBackLabel',
          )
        : _typeLabel(_type);
    final image = slot.url.isNotEmpty
        ? slot.url
        : 'assets/images/register2/id-$side-placeholder.png';
    return InkWell(
      onTap: readonly || _busy || _uploading ? null : () => _pick(side),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 155,
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          border: Border.all(color: theme.dividerColor.withValues(alpha: .35)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  S86Image(image, width: 155, height: 110, fit: BoxFit.contain),
                  if (slot.status == _PictureStatus.idle)
                    const S86Image(
                      'assets/images/register2/upload-add.svg',
                      width: 32,
                      height: 32,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 18),
            Expanded(
              flex: 4,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 9),
                  if (slot.status == _PictureStatus.uploading) ...[
                    LinearProgressIndicator(value: slot.progress),
                    const SizedBox(height: 8),
                    Text(
                      '${state.t('authentication2.uploading')} ${(slot.progress * 100).clamp(0, 99).round()}%',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ] else
                    Text(
                      state.t(switch (slot.status) {
                        _PictureStatus.kept => 'fundingKyc.existingPhoto',
                        _PictureStatus.uploaded => 'authentication2.uploaded',
                        _PictureStatus.failed => 'upload_fail',
                        _ => 'click_upload',
                      }),
                      style: TextStyle(
                        fontSize: 12,
                        color: slot.status == _PictureStatus.failed
                            ? Colors.redAccent
                            : theme.disabledColor,
                      ),
                    ),
                  if (slot.status == _PictureStatus.kept && !readonly)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        state.t('fundingKyc.existingPhotoHint'),
                        style: TextStyle(
                          fontSize: 10,
                          color: theme.disabledColor,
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
  }

  Widget _modernPictureCard(
    String side, {
    required bool readonly,
    Map<String, dynamic>? document,
  }) {
    final state = AppScope.of(context);
    final type = document == null ? _type : textValue(document['type']);
    final slot = _pictures[side]!;
    final status = document == null ? slot.status : _PictureStatus.uploaded;
    final label = type == 'ID_CARD'
        ? state.t(
            side == 'front'
                ? 'authentication2.idCardFrontLabel'
                : 'authentication2.idCardBackLabel',
          )
        : _typeLabel(type);
    final url = document == null
        ? slot.url
        : textValue(document['${side}_picture']);
    final empty = status == _PictureStatus.idle;
    final danger = Theme.of(context).colorScheme.error;
    final secondary = configuredColor(context, 'var(--color-text-2)');
    final muted = configuredColor(context, 'var(--color-text-3)');
    final success = configuredColor(context, 'var(--color-success)');
    final shape = RoundedRectangleBorder(
      side: BorderSide(color: Theme.of(context).dividerColor),
      borderRadius: BorderRadius.circular(9.6154),
    );
    final photo = ClipRRect(
      borderRadius: BorderRadius.circular(5.7692),
      child: S86Image(
        url.isEmpty ? 'assets/images/register2/id-$side-placeholder.png' : url,
        width: 154.8077,
        height: 89.4231,
        fit: empty ? BoxFit.contain : BoxFit.cover,
      ),
    );
    return Material(
      key: ValueKey(
        document != null
            ? 'identity-review-photo-$side'
            : 'identity-photo-$side',
      ),
      color: configuredColor(context, 'var(--color-bg)'),
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: readonly || _busy || _uploading ? null : () => _pick(side),
        child: Container(
          constraints: BoxConstraints(minHeight: empty ? 161.5385 : 127.8846),
          padding: const EdgeInsets.all(18.2692),
          alignment: empty ? Alignment.center : Alignment.topLeft,
          child: empty
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        photo,
                        const S86Image(
                          'assets/images/register2/upload-add.svg',
                          width: 21.1538,
                          height: 21.1538,
                        ),
                      ],
                    ),
                    const SizedBox(height: 11.5385),
                    Text(
                      type != 'ID_CARD'
                          ? label
                          : state.t(
                              side == 'front'
                                  ? 'register2.uploadPortraitSide'
                                  : 'register2.uploadEmblemSide',
                            ),
                      style: TextStyle(fontSize: 13.4615, color: muted),
                      textAlign: TextAlign.center,
                    ),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: Align(alignment: Alignment.topLeft, child: photo),
                    ),
                    const SizedBox(width: 11.5385),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 13),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: TextStyle(
                                fontSize: 13.4615,
                                height: 1.4286,
                                color: secondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (status == _PictureStatus.uploading) ...[
                              Text(
                                '${state.t('authentication2.uploading')} ${(slot.progress * 100).clamp(0, 99).round()}%',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: secondary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              LinearProgressIndicator(value: slot.progress),
                            ] else
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    status == _PictureStatus.failed
                                        ? Icons.error
                                        : Icons.check_circle,
                                    size: 17.3077,
                                    color: status == _PictureStatus.failed
                                        ? danger
                                        : success,
                                  ),
                                  const SizedBox(width: 7.6923),
                                  Expanded(
                                    child: Text(
                                      state.t(switch (status) {
                                        _PictureStatus.kept =>
                                          'fundingKyc.existingPhoto',
                                        _PictureStatus.failed => 'upload_fail',
                                        _ => 'authentication2.uploaded',
                                      }),
                                      style: TextStyle(
                                        fontSize: 13.4615,
                                        color: muted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            if (status == _PictureStatus.kept && !readonly)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  state.t('fundingKyc.existingPhotoHint'),
                                  style: TextStyle(fontSize: 11, color: muted),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _uploadView() {
    final state = AppScope.of(context), validity = _expiryError;
    final modern = _modernIdentity;
    final failed = _sides
        .where((side) => _pictures[side]!.status == _PictureStatus.failed)
        .firstOrNull;
    final action = _uploading
        ? _cancelUploads
        : failed != null
        ? () => _pick(failed)
        : _picturesReady && validity == null
        ? _nextUpload
        : null;
    final actionLabel = state.t(
      _uploading
          ? 'cancel'
          : failed != null
          ? 'authentication2.retryUpload'
          : 'next',
    );
    final list = ListView(
      key: modern ? const ValueKey('identity-upload-scroll') : null,
      padding: modern
          ? const EdgeInsets.fromLTRB(15.3846, 15.3846, 15.3846, 12)
          : const EdgeInsets.all(20),
      children: [
        Text(
          _uploading
              ? state.t('authentication2.uploadingTitle')
              : state.t(
                  modern && _picturesReady
                      ? 'authentication2.uploadedDocumentTitle'
                      : 'authentication2.uploadDocumentTitle',
                  args: {'document': _typeLabel(_type)},
                ),
          style: modern
              ? const TextStyle(fontSize: 15.3846, height: 1.375)
              : const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        SizedBox(height: modern ? 0 : 10),
        Text(
          state.t(
            _uploading
                ? 'authentication2.uploadingHint'
                : 'card_upload_warn_tip',
          ),
          style: TextStyle(
            color: modern
                ? configuredColor(context, 'var(--color-text-3)')
                : Theme.of(context).disabledColor,
            fontSize: modern ? 11.5385 : 13,
          ),
        ),
        const SizedBox(height: 24),
        for (final side in _sides) ...[
          if (modern && side == 'back') const SizedBox(height: 19.2308),
          _pictureCard(side),
        ],
        const SizedBox(height: 8),
        if (!modern)
          _field(
            state.t('dead_line'),
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: const ValueKey('identity-expiry-date'),
                        onTap: _uploading ? null : _chooseDate,
                        child: InputDecorator(
                          decoration: InputDecoration(
                            suffixIcon: const Icon(
                              Icons.calendar_month_outlined,
                              size: 20,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(
                                color: validity == 'expired'
                                    ? Theme.of(context).colorScheme.error
                                    : Theme.of(context).dividerColor,
                              ),
                            ),
                          ),
                          child: Text(
                            _validDate.isEmpty
                                ? state.t('fundingKyc.expirySelect')
                                : _validDate,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Semantics(
                      button: true,
                      selected: _longTerm,
                      child: InkWell(
                        key: const ValueKey('identity-expiry-long-term'),
                        onTap: _uploading
                            ? null
                            : () => setState(() {
                                _ocrSequence++;
                                _recognizing = false;
                                _longTerm = !_longTerm;
                                _validDate = '';
                              }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _longTerm
                                    ? Icons.check_circle
                                    : Icons.circle_outlined,
                                size: 19,
                                color: _longTerm
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).disabledColor,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                state.t('fundingKyc.expiryLongTerm'),
                                style: const TextStyle(fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_recognizing)
                  Text(
                    state.t('fundingKyc.expiryRecognizing'),
                    style: TextStyle(
                      color: Theme.of(context).disabledColor,
                      fontSize: 12,
                    ),
                  ),
                if (validity == 'expired')
                  Text(
                    state.t('fundingKyc.expiryExpiredDocument'),
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
        if (!modern || !_uploading)
          TextButton(
            onPressed: _uploading
                ? null
                : () => showDialog<void>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: Text(state.t('see_an_example')),
                      content: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          S86Image(
                            'assets/images/register2/id-front-placeholder.png',
                            width: 200,
                            height: 120,
                          ),
                          SizedBox(height: 12),
                          S86Image(
                            'assets/images/register2/id-back-placeholder.png',
                            width: 200,
                            height: 120,
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: Text(state.t('confirm')),
                        ),
                      ],
                    ),
                  ),
            child: Text(state.t('see_an_example')),
          ),
        if (!modern) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
            child: primaryButton(context, actionLabel, action),
          ),
        ],
      ],
    );
    if (!modern) return list;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        Padding(
          key: const ValueKey('identity-upload-footer'),
          padding: const EdgeInsets.fromLTRB(15.3846, 12, 15.3846, 24),
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 46.1538),
              backgroundColor: _uploading
                  ? configuredColor(context, 'var(--color-bg-2)')
                  : null,
              foregroundColor: _uploading
                  ? configuredColor(context, 'var(--color-text-3)')
                  : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7.6923),
              ),
            ),
            onPressed: action,
            child: Text(actionLabel),
          ),
        ),
      ],
    );
  }

  Widget _confirmation() {
    final state = AppScope.of(context);
    final number = _keepNumber
        ? textValue(
            _prefill['id_number_masked'],
            state.t('fundingKyc.existingIdNumber'),
          )
        : maskIdentityNumber(_normalizedNumber);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                state.t('identify_info'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),
              _summary(state.t('card_type'), _typeLabel(_type)),
              _summary(state.t('card_num'), number),
              if (_numberChanged)
                _tip(state.t('fundingKyc.numberChangedHint'), notice: true),
              _summary(state.t('name'), _name.text),
              if (!_modernIdentity)
                _summary(
                  state.t('dead_line'),
                  _longTerm ? state.t('fundingKyc.expiryLongTerm') : _validDate,
                ),
              const SizedBox(height: 24),
              Text(
                state.t('card_photo'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              for (final side in _sides) ...[
                if (_modernIdentity && side == 'back')
                  const SizedBox(height: 11.5385),
                _pictureCard(side, readonly: true),
              ],
              if (_busy)
                const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _step = _IdentityStep.upload),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerLow,
                    foregroundColor: Theme.of(context).colorScheme.onSurface,
                  ),
                  child: Text(state.t('authentication2.modify')),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: primaryButton(
                  context,
                  state.t('authentication2.submitReview'),
                  _busy ? null : _submit,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _summary(String title, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 9),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).disabledColor,
            ),
          ),
        ),
        if (_modernIdentity) const SizedBox(width: 12),
        Flexible(
          fit: _modernIdentity ? FlexFit.tight : FlexFit.loose,
          child: Text(
            value.isEmpty ? '--' : value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 14),
          ),
        ),
      ],
    ),
  );

  bool _reviewCurrent(_IdentityOwner? owner) =>
      mounted &&
      owner == _owner &&
      owner == _identityOwner(context) &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  Widget _reviewSheet() {
    final state = AppScope.of(context), owner = _owner;
    final status = int.tryParse(textValue(_document['status']));
    final kind = status == 1
        ? 'approved'
        : status == 2
        ? 'rejected'
        : 'pending';
    final expiry = status == 1
        ? textValue(_document['expiry_status']).trim().toUpperCase()
        : '';
    final description = expiry == 'EXPIRED'
        ? 'fundingKyc.renewExpiredDescription'
        : expiry == 'EXPIRING'
        ? 'fundingKyc.renewExpiringDescription'
        : kind == 'approved'
        ? 'authentication2.reviewApprovedDescription'
        : kind == 'rejected'
        ? 'authentication2.reviewRejectedDescription'
        : 'authentication2.reviewPendingDescription';
    final title = kind == 'approved'
        ? 'authentication2.reviewApprovedTitle'
        : kind == 'rejected'
        ? 'authentication2.reviewRejectedTitle'
        : 'authentication2.reviewPendingTitle';
    return Stack(
      children: [
        ModalBarrier(
          dismissible: false,
          color: configuredColor(context, 'var(--color-popup-overlay)'),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Material(
            key: const ValueKey('identity-review-sheet'),
            color: configuredColor(context, 'var(--color-popup-bg)'),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(21.1538),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: SizedBox(
                width: double.infinity,
                height: 395.1923,
                child: Stack(
                  children: [
                    Positioned(
                      top: kind == 'pending' ? 62.5 : 60.5769,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: S86Image(
                          'assets/images/authentication2/result-$kind.svg',
                          width: 51.9231,
                          height: 51.9231,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 142.3077,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: SizedBox(
                          width: 250,
                          child: Text(
                            state.t(title),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15.3846,
                              fontWeight: FontWeight.w500,
                              height: 1.375,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 175,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: SizedBox(
                          width: 250,
                          child: Text(
                            state.t(description),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.4615,
                              height: 1.4286,
                              color: configuredColor(
                                context,
                                Theme.of(context).brightness == Brightness.dark
                                    ? 'var(--color-text-2)'
                                    : 'var(--color-text-3)',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 282.6923,
                      left: 0,
                      right: 0,
                      child: Center(
                        child: SizedBox(
                          width: 120.1923,
                          height: 38.4615,
                          child: FilledButton(
                            key: const ValueKey('identity-review-action'),
                            style: FilledButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: Size.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(7.6923),
                              ),
                            ),
                            onPressed: () {
                              if (!_reviewCurrent(owner) || _busy) return;
                              if (status == 2) {
                                _beginAgain(renewal: false);
                              } else {
                                setState(() => _reviewSheetVisible = false);
                              }
                            },
                            child: Text(
                              state.t(status == 2 ? 're_apply' : 'confirm'),
                              style: const TextStyle(
                                fontSize: 15.3846,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _reviewDocument() {
    final state = AppScope.of(context), owner = _owner;
    final type = textValue(_document['type']),
        expiry = textValue(_document['expiry_status']).trim().toUpperCase();
    final date = textValue(_document['expiry_date']).trim();
    final valid = _document['valid_long_term'] == true
        ? state.t('fundingKyc.expiryLongTerm')
        : parseIdentityDate(date) == null
        ? '--'
        : date;
    final documentName = textValue(_document['name']);
    final name = documentName.isNotEmpty
        ? documentName
        : textValue(state.user['name'], _name.text);
    final bg = configuredColor(context, 'var(--color-bg)'),
        secondary = configuredColor(context, 'var(--color-text-2)');
    Widget heading(String key, {bool photos = false}) => Container(
      constraints: BoxConstraints(minHeight: photos ? 46.1538 : 34.6154),
      padding: EdgeInsets.fromLTRB(
        15.3846,
        15.3846,
        15.3846,
        photos ? 11.5385 : 0,
      ),
      color: bg,
      child: Text(
        state.t(key),
        style: TextStyle(
          fontSize: 13.4615,
          fontWeight: FontWeight.w400,
          height: 1.4286,
          color: secondary,
        ),
      ),
    );
    Widget summary(String title, String value, {bool validity = false}) =>
        Container(
          constraints: BoxConstraints(minHeight: validity ? 20.1923 : 50.9615),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 14.4231, height: 1.4),
                ),
              ),
              const SizedBox(width: 15.3846),
              Flexible(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 5.7692,
                  runSpacing: 4,
                  children: [
                    Text(
                      value.isEmpty ? '--' : value,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 14.4231,
                        height: 1.4,
                        color: secondary,
                      ),
                    ),
                    if (validity && ['EXPIRING', 'EXPIRED'].contains(expiry))
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5.7692),
                        decoration: BoxDecoration(
                          color: expiry == 'EXPIRED'
                              ? configuredColor(context, 'var(--color-danger)')
                              : const Color(0xffff861d).withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(3.8462),
                        ),
                        child: Text(
                          state.t(
                            expiry == 'EXPIRED'
                                ? 'fundingKyc.expiryExpired'
                                : 'fundingKyc.expiryExpiring',
                          ),
                          style: TextStyle(
                            fontSize: 11.5385,
                            height: 1.5,
                            color: expiry == 'EXPIRED'
                                ? Colors.white
                                : const Color(0xffff861d),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
    return ColoredBox(
      color: configuredColor(context, 'var(--color-bg-2)'),
      child: CustomScrollView(
        key: const ValueKey('identity-review-document'),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading('identify_info'),
                Container(
                  color: bg,
                  padding: const EdgeInsets.fromLTRB(
                    15.3846,
                    11.5385,
                    15.3846,
                    15.3846,
                  ),
                  child: Column(
                    children: [
                      summary(state.t('card_type'), _typeLabel(type)),
                      summary(
                        state.t('card_num'),
                        maskIdentityNumber(
                          textValue(
                            _document['id_number_masked'] ??
                                _document['id_number'],
                          ),
                        ),
                      ),
                      summary(state.t('name'), name),
                      summary(state.t('dead_line'), valid, validity: true),
                    ],
                  ),
                ),
                const SizedBox(height: 7.6923),
                heading('card_photo', photos: true),
                Expanded(
                  child: Container(
                    color: bg,
                    padding: const EdgeInsets.fromLTRB(
                      15.3846,
                      0,
                      15.3846,
                      69.2308,
                    ),
                    child: Column(
                      children: [
                        for (final side
                            in type == 'PASSPORT'
                                ? ['front']
                                : ['front', 'back']) ...[
                          if (side == 'back') const SizedBox(height: 11.5385),
                          _pictureCard(
                            side,
                            readonly: true,
                            document: _document,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_refreshError != null) _tip(_refreshError!, notice: true),
                if (isIdentityRenewable(_document))
                  Container(
                    color: bg,
                    padding: const EdgeInsets.fromLTRB(
                      15.3846,
                      23.0769,
                      15.3846,
                      24,
                    ),
                    child: SizedBox(
                      height: 46.1538,
                      child: primaryButton(
                        context,
                        state.t('fundingKyc.renewDocument'),
                        _busy
                            ? null
                            : () {
                                if (_reviewCurrent(owner)) {
                                  _beginAgain(renewal: true);
                                }
                              },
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

  Widget _resultView() {
    if (_accepted) {
      final state = AppScope.of(context);
      final legacy = (widget.path ?? '').startsWith('/mine/authentication/');
      return ListView(
        padding: EdgeInsets.fromLTRB(16, legacy ? 20 : 43, 16, 24),
        children: [
          Center(
            child: legacy
                ? Container(
                    width: 54,
                    height: 54,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xffe5f8ef),
                    ),
                    child: const Icon(
                      Icons.check,
                      size: 30,
                      color: Color(0xff009e4a),
                    ),
                  )
                : const S86Image(
                    'assets/images/authentication2/result-approved.svg',
                    width: 52,
                    height: 52,
                  ),
          ),
          const SizedBox(height: 16),
          Text(
            state.t('identify_submit'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: legacy ? const Color(0xff009e4a) : null,
              fontSize: legacy ? 18 : 17.3,
              fontWeight: FontWeight.w600,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 11),
          Center(
            child: SizedBox(
              width: 214,
              child: Text(
                state.t('identity_submit_result_tip'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: configuredColor(context, 'var(--color-text-2)'),
                ),
              ),
            ),
          ),
          if (_refreshError != null)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: _tip(_refreshError!, notice: true),
            ),
          SizedBox(height: legacy ? 125 : 22),
          Center(
            child: SizedBox(
              width: legacy ? 151 : 154,
              height: legacy ? 45 : 39,
              child: FilledButton(
                key: const ValueKey('identity-submission-back'),
                style: FilledButton.styleFrom(
                  minimumSize: Size.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(legacy ? 41 : 8),
                  ),
                ),
                onPressed: () => openLink(context, '/mine'),
                child: Text(
                  state.t('back'),
                  style: TextStyle(
                    fontSize: legacy ? 16 : 13.5,
                    fontWeight: legacy ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (_modernIdentity) return _reviewDocument();
    final state = AppScope.of(context),
        status = int.tryParse(textValue(_document['status']));
    final recognized = [0, 1, 2].contains(status),
        pending = status == 0 || !recognized && _accepted;
    final image = status == 1
        ? 'approved'
        : status == 2
        ? 'rejected'
        : 'pending';
    final title = state.t(
      pending
          ? 'authentication2.reviewPendingTitle'
          : status == 1
          ? 'authentication2.reviewApprovedTitle'
          : status == 2
          ? 'authentication2.reviewRejectedTitle'
          : 'real_name_identity',
    );
    final expiry = status == 1
        ? textValue(_document['expiry_status']).trim().toUpperCase()
        : '';
    final description = recognized
        ? state.t(
            expiry == 'EXPIRED'
                ? 'fundingKyc.renewExpiredDescription'
                : expiry == 'EXPIRING'
                ? 'fundingKyc.renewExpiringDescription'
                : pending
                ? 'authentication2.reviewPendingDescription'
                : status == 1
                ? 'authentication2.reviewApprovedDescription'
                : 'authentication2.reviewRejectedDescription',
          )
        : '';
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 30),
        Center(
          child: S86Image(
            'assets/images/authentication2/result-$image.svg',
            width: 95,
            height: 95,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 14),
        if (description.isNotEmpty)
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: Theme.of(context).disabledColor,
            ),
          ),
        if (status == 2 &&
            textValue(
              _document['remark'] ??
                  _document['refuse_reason'] ??
                  _document['rejection_reason'],
            ).isNotEmpty)
          _tip(
            textValue(
              _document['remark'] ??
                  _document['refuse_reason'] ??
                  _document['rejection_reason'],
            ),
            notice: true,
          ),
        if (_refreshError != null) _tip(_refreshError!, notice: true),
        const SizedBox(height: 28),
        if (recognized) ...[
          _summary(state.t('name'), textValue(_document['name'])),
          _summary(
            state.t('card_type'),
            _typeLabel(textValue(_document['type'])),
          ),
          _summary(
            state.t('card_num'),
            maskIdentityNumber(
              textValue(
                _document['id_number_masked'] ?? _document['id_number'],
              ),
            ),
          ),
          _summary(
            state.t('dead_line'),
            _document['valid_long_term'] == true
                ? state.t('fundingKyc.expiryLongTerm')
                : parseIdentityDate(
                        textValue(_document['expiry_date']).trim(),
                      ) ==
                      null
                ? '--'
                : textValue(_document['expiry_date']).trim(),
          ),
        ],
        if (isIdentityRenewable(_document)) ...[
          _tip(
            state.t(
              textValue(_document['expiry_status']).trim().toUpperCase() ==
                      'EXPIRED'
                  ? 'fundingKyc.expiryExpired'
                  : 'fundingKyc.expiryExpiring',
            ),
            notice: true,
          ),
          SizedBox(
            height: 48,
            child: primaryButton(
              context,
              state.t('fundingKyc.renewDocument'),
              _busy ? null : () => _beginAgain(renewal: true),
            ),
          ),
        ],
        if (status == 2)
          SizedBox(
            height: 48,
            child: primaryButton(
              context,
              state.t('fundingKyc.resubmit'),
              _busy ? null : () => _beginAgain(renewal: false),
            ),
          ),
        if (_identityGate['kyc_action'] == 'REVIEW_AVAILABLE')
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: primaryButton(
              context,
              state.t('submit'),
              _busy ? null : _prepareReview,
            ),
          ),
        const SizedBox(height: 20),
        OutlinedButton(
          onPressed: _busy ? null : _refreshResult,
          child: Text(state.t('refresh')),
        ),
        TextButton(
          onPressed: () => openLink(context, '/mine'),
          child: Text(state.t('back')),
        ),
      ],
    );
  }
}

Map<String, dynamic>? normalizeIdentityPrefill(dynamic raw) {
  final value = asMap(raw),
      source = textValue(asMap(raw)['source']).trim(),
      version = textValue(asMap(raw)['prefill_version']).trim();
  if (!['MIGRATION', 'REJECTED_REVIEW'].contains(source) || version.isEmpty) {
    return null;
  }
  return {
    ...value,
    'source': source,
    'prefill_version': version,
    'document_type': textValue(value['document_type']).trim().toUpperCase(),
    'has_id_number': value['has_id_number'] == true,
    'has_front_picture': value['has_front_picture'] == true,
    'has_back_picture': value['has_back_picture'] == true,
  };
}

List<String> identityAllowedTypes({
  required String country,
  dynamic configured,
  Map<String, dynamic>? prefill,
}) {
  const all = ['ID_CARD', 'PASSPORT', 'DRIVER_LICENSE'];
  final allowed = configured is List
      ? configured.map((e) => '$e').toList()
      : <String>[];
  if (allowed.isEmpty) {
    return ['CN', 'VN'].contains(country) ? ['ID_CARD'] : List.from(all);
  }
  if (prefill?['has_id_number'] == true) {
    allowed.add(textValue(prefill?['document_type']));
  }
  return all
      .where(
        (type) =>
            allowed.contains(type) && (country != 'VN' || type == 'ID_CARD'),
      )
      .toList();
}

Map<String, dynamic>? latestIdentityDocument(List<Map<String, dynamic>> list) =>
    list
        .where((doc) => num.tryParse(textValue(doc['status'])) != 10)
        .firstOrNull;
bool isIdentityRenewable(Map<String, dynamic> document) =>
    num.tryParse(textValue(document['status'])) == 1 &&
    [
      'EXPIRING',
      'EXPIRED',
    ].contains(textValue(document['expiry_status']).toUpperCase());
DateTime? parseIdentityDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final parts = value.split('-').map(int.parse).toList();
  final date = DateTime.utc(parts[0], parts[1], parts[2]);
  return date.year == parts[0] && date.month == parts[1] && date.day == parts[2]
      ? date
      : null;
}

String identityDateString(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
String? identityValidityError({
  required bool longTerm,
  required String date,
  required DateTime now,
}) {
  if (longTerm) return null;
  final parsed = parseIdentityDate(date);
  if (parsed == null) return 'required';
  return date.compareTo(identityDateString(now.toUtc())) < 0 ? 'expired' : null;
}

Map<String, dynamic>? identityValidityFromOcr(Map<String, dynamic> data) {
  if (data['valid_long_term'] == true) {
    return {'valid_long_term': true, 'date': ''};
  }
  final seconds = num.tryParse(textValue(data['valid_date']));
  if (seconds == null || seconds <= 0) return null;
  return {
    'valid_long_term': false,
    'date': identityDateString(
      DateTime.fromMillisecondsSinceEpoch(
        (seconds * 1000).toInt(),
        isUtc: true,
      ),
    ),
  };
}

String maskIdentityNumber(String value) => value.length <= 4
    ? value
    : '${value.substring(0, 3)}****${value.substring(value.length - 1)}';
Map<String, dynamic> buildIdentitySubmission({
  required String name,
  required String type,
  required String number,
  required String front,
  required String back,
  required bool longTerm,
  required String date,
  bool includeExpiry = true,
  required bool keepNumber,
  required bool keepFront,
  required bool keepBack,
  Map<String, dynamic>? prefill,
  Map<String, dynamic>? document,
  bool renewing = false,
}) {
  final source = renewing ? null : normalizeIdentityPrefill(prefill),
      matches = source != null && source['document_type'] == type;
  final keepsNumber = matches && keepNumber,
      keepsFront = matches && keepFront,
      keepsBack = matches && keepBack && type != 'PASSPORT';
  final params = <String, dynamic>{
    'name': name,
    'type': type,
    'id_number': keepsNumber ? '' : number,
    'front_picture': keepsFront ? '' : front,
    'back_picture': type == 'PASSPORT' || keepsBack ? '' : back,
    if (includeExpiry) ...{
      'valid_date': longTerm
          ? 0
          : (parseIdentityDate(date)?.millisecondsSinceEpoch ?? 0) ~/ 1000,
      'valid_long_term': longTerm,
    },
  };
  if (source != null) {
    params['prefill_version'] = source['prefill_version'];
    if (keepsNumber) params['keep_id_number'] = true;
    if (keepsFront) params['keep_front_picture'] = true;
    if (keepsBack) params['keep_back_picture'] = true;
  }
  final rejectedId = int.tryParse(textValue(source?['document_id'])) ?? 0,
      docId = int.tryParse(textValue(document?['id'])) ?? 0;
  if (!renewing) {
    if (source?['source'] == 'REJECTED_REVIEW' &&
        rejectedId > 0 &&
        (keepsNumber || keepsFront || keepsBack)) {
      params['id'] = rejectedId;
    } else if (docId > 0 && num.tryParse(textValue(document?['status'])) != 1) {
      params['id'] = docId;
    }
  }
  return params;
}

bool validIdentityCnNumber(String raw) {
  final value = raw.trim().replaceAll('x', 'X');
  if (!RegExp(r'^\d{17}[\dX]$').hasMatch(value)) return false;
  const province = {
    '11',
    '12',
    '13',
    '14',
    '15',
    '21',
    '22',
    '23',
    '31',
    '32',
    '33',
    '34',
    '35',
    '36',
    '37',
    '41',
    '42',
    '43',
    '44',
    '45',
    '46',
    '50',
    '51',
    '52',
    '53',
    '54',
    '61',
    '62',
    '63',
    '64',
    '65',
    '71',
    '81',
    '82',
  };
  if (!province.contains(value.substring(0, 2))) return false;
  final birth =
      '${value.substring(6, 10)}-${value.substring(10, 12)}-${value.substring(12, 14)}';
  if (parseIdentityDate(birth) == null) return false;
  const weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2];
  var sum = 0;
  for (var i = 0; i < 17; i++) {
    sum += int.parse(value[i]) * weights[i];
  }
  return '10X98765432'[sum % 11] == value[17];
}
