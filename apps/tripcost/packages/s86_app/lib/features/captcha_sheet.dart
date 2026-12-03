import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';

/// 仅在服务端 check-data 确认通过后返回凭证，业务请求复用同一组坐标与凭证。
Future<Map<String, String>?> showS86Captcha(BuildContext context) =>
    showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _CaptchaDialog(),
    );

class _CaptchaDialog extends StatefulWidget {
  const _CaptchaDialog();
  @override
  State<_CaptchaDialog> createState() => _CaptchaDialogState();
}

class _CaptchaDialogState extends State<_CaptchaDialog> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _verifying = false;
  double _x = 0, _y = 0;
  int _version = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  double _number(String key, [double fallback = 0]) =>
      double.tryParse(textValue(_data?[key])) ?? fallback;
  Uint8List _bytes(String key) {
    final value = textValue(_data?[key]);
    return base64Decode(
      value.contains(',') ? value.substring(value.indexOf(',') + 1) : value,
    );
  }

  Future<void> _load() async {
    final version = ++_version;
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final data = asMap(
        await AppScope.of(context).api.get(
          '/captcha/api/v1/public/get-data',
          query: {'id': 'slide-default'},
        ),
      );
      if (!mounted || version != _version) return;
      if (textValue(data['master_image_base64']).isEmpty ||
          textValue(data['thumb_image_base64']).isEmpty ||
          textValue(data['captcha_key']).isEmpty) {
        throw StateError('安全验证图片无效，请刷新重试');
      }
      setState(() {
        _data = data;
        _x = _number('display_x');
        _y = _number('display_y');
      });
    } catch (e) {
      if (mounted && version == _version) setState(() => _error = '$e');
    }
  }

  Future<void> _verify() async {
    if (_data == null || _verifying) return;
    final t = AppScope.of(context).t;
    final credentials = {
      'id': textValue(_data!['id']),
      'captchaKey': textValue(_data!['captcha_key']),
      'value': '${_x.round()},${_y.round()}',
    };
    setState(() => _verifying = true);
    try {
      final result = await AppScope.of(
        context,
      ).api.post('/captcha/api/v1/public/check-data', credentials);
      if (!mounted) return;
      if (result != 'ok') throw StateError(t('verifyCaptchaFail'));
      Navigator.pop(context, {
        'captcha_id': credentials['id']!,
        'captcha_key': credentials['captchaKey']!,
        'captcha_value': credentials['value']!,
      });
    } catch (e) {
      if (!mounted) return;
      showMessage(context, '$e');
      await _load();
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppScope.of(context).t;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('captchaTitle'),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _verifying ? null : _load,
                  icon: const Icon(Icons.refresh, size: 22),
                ),
                IconButton(
                  onPressed: _verifying ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close, size: 22),
                ),
              ],
            ),
            if (_error != null)
              SizedBox(
                height: 200,
                child: ErrorView(message: _error!, onRetry: _load),
              )
            else if (_data == null)
              const SizedBox(height: 200, child: LoadingView())
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = _number('master_width', 300),
                      height = _number('master_height', 200);
                  final thumbWidth = _number('thumb_width', 60),
                      thumbHeight = _number('thumb_height', 60);
                  final scale = constraints.maxWidth / width;
                  return Column(
                    children: [
                      SizedBox(
                        width: constraints.maxWidth,
                        height: height * scale,
                        child: Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            Positioned.fill(
                              child: Image.memory(
                                _bytes('master_image_base64'),
                                fit: BoxFit.fill,
                                gaplessPlayback: true,
                              ),
                            ),
                            Positioned(
                              left: _x * scale,
                              top: _y * scale,
                              width: thumbWidth * scale,
                              height: thumbHeight * scale,
                              child: GestureDetector(
                                onPanUpdate: _verifying
                                    ? null
                                    : (details) => setState(() {
                                        _x = (_x + details.delta.dx / scale)
                                            .clamp(0, width - thumbWidth);
                                        _y = (_y + details.delta.dy / scale)
                                            .clamp(0, height - thumbHeight);
                                      }),
                                onPanEnd: _verifying ? null : (_) => _verify(),
                                child: Image.memory(
                                  _bytes('thumb_image_base64'),
                                  fit: BoxFit.fill,
                                  gaplessPlayback: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (_verifying)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        Slider(
                          value: _x.clamp(0, width - thumbWidth),
                          min: 0,
                          max: width - thumbWidth,
                          onChanged: (value) => setState(() => _x = value),
                          onChangeEnd: (_) => _verify(),
                        ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
