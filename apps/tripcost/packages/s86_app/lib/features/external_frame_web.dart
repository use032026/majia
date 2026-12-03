import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

Uri externalAppBaseUri() => Uri.parse(web.document.baseURI);

void replaceWithExternalPage(Uri url) => web.window.location.replace('$url');

Widget externalFrame({
  required String url,
  required String title,
  String language = 'en-US',
  required bool bridgeAllowed,
  required String nonce,
  required Future<Map<String, dynamic>?> Function(Map<String, dynamic>)
  onMessage,
  ValueChanged<Object>? onFrameCreated,
  ValueChanged<void Function(Map<String, dynamic>)>? onBridgeSender,
}) => _WebFrame(
  url: url,
  title: title,
  language: language,
  bridgeAllowed: bridgeAllowed,
  nonce: nonce,
  onMessage: onMessage,
  onFrameCreated: onFrameCreated,
  onBridgeSender: onBridgeSender,
);

/// Frame-origin and direct source-window checks mirror the native bridge wrapper.
/// No token is sent proactively, and unrelated frames never reach the bridge.
class _WebFrame extends StatefulWidget {
  const _WebFrame({
    required this.url,
    required this.title,
    required this.language,
    required this.bridgeAllowed,
    required this.nonce,
    required this.onMessage,
    this.onFrameCreated,
    this.onBridgeSender,
  });
  final String url, title, nonce, language;
  final ValueChanged<Object>? onFrameCreated;
  final ValueChanged<void Function(Map<String, dynamic>)>? onBridgeSender;
  final bool bridgeAllowed;
  final Future<Map<String, dynamic>?> Function(Map<String, dynamic>) onMessage;
  @override
  State<_WebFrame> createState() => _WebFrameState();
}

class _WebFrameState extends State<_WebFrame> {
  web.HTMLIFrameElement? _frame;
  late final JSFunction _messages;
  JSFunction? _loaded;
  Object _frameKey = Object();
  bool _loading = true;
  String get _origin => Uri.parse(widget.url).origin;
  @override
  void initState() {
    super.initState();
    _messages = ((web.Event event) {
      unawaited(_message(event as web.MessageEvent));
    }).toJS;
    web.window.addEventListener('message', _messages);
  }

  Future<void> _message(web.MessageEvent event) async {
    final frame = _frame, nonce = widget.nonce, origin = _origin;
    if (!mounted ||
        !widget.bridgeAllowed ||
        nonce.isEmpty ||
        frame == null ||
        event.origin != origin) {
      return;
    }
    final source = event.source, target = frame.contentWindow;
    // Dart 的对象相等比较会访问跨域 WindowProxy 的受限属性。
    if (source == null ||
        target == null ||
        !source.strictEquals(target).toDart) {
      return;
    }
    try {
      final converted = event.data.dartify();
      final value = converted is String ? jsonDecode(converted) : converted;
      if (value is! Map || value['method'] is! String) return;
      final reply = await widget.onMessage({
        'nonce': nonce,
        'origin': origin,
        'message': Map<String, dynamic>.from(value),
      });
      if (reply == null ||
          !mounted ||
          !identical(frame, _frame) ||
          widget.nonce != nonce ||
          !widget.bridgeAllowed) {
        return;
      }
      frame.contentWindow?.postMessage(reply.jsify(), origin.toJS);
    } catch (_) {
      /* Invalid page messages are ignored without logging payloads. */
    }
  }

  void _detach() {
    final listener = _loaded;
    if (listener != null) _frame?.removeEventListener('load', listener);
    _loaded = null;
    _frame = null;
  }

  @override
  void didUpdateWidget(covariant _WebFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.nonce != widget.nonce ||
        oldWidget.bridgeAllowed != widget.bridgeAllowed) {
      _detach();
      _frameKey = Object();
      _loading = true;
    }
  }

  @override
  void dispose() {
    _detach();
    web.window.removeEventListener('message', _messages);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: HtmlElementView.fromTagName(
          key: ObjectKey(_frameKey),
          tagName: 'iframe',
          onElementCreated: (element) {
            final frame = element as web.HTMLIFrameElement;
            _frame = frame;
            frame.setAttribute(
              'title',
              widget.title.isEmpty ? 'Web content' : widget.title,
            );
            frame.setAttribute('referrerpolicy', 'no-referrer');
            // Cross-origin pages keep their own browser storage. Untrusted same-origin
            // pages remain opaque so they cannot read the parent application.
            final sameOrigin = _origin == web.window.location.origin;
            frame.setAttribute(
              'sandbox',
              'allow-scripts allow-forms allow-popups allow-downloads${widget.bridgeAllowed || !sameOrigin ? ' allow-same-origin' : ''}',
            );
            frame.setAttribute('allow', 'clipboard-write; fullscreen');
            frame.style.border = '0';
            frame.style.width = '100%';
            frame.style.height = '100%';
            _loaded = ((web.Event _) {
              if (!mounted || !identical(frame, _frame)) return;
              setState(() => _loading = false);
              if (widget.bridgeAllowed && widget.nonce.isNotEmpty) {
                frame.contentWindow?.postMessage(
                  {
                    'type': 'web-bridge-ready',
                    'language': widget.language,
                  }.jsify(),
                  _origin.toJS,
                );
                frame.contentWindow?.postMessage(
                  {'method': 'pageWillAppear'}.jsify(),
                  _origin.toJS,
                );
              }
            }).toJS;
            frame.addEventListener('load', _loaded);
            widget.onBridgeSender?.call((message) {
              if (!mounted ||
                  !identical(frame, _frame) ||
                  !widget.bridgeAllowed ||
                  widget.nonce.isEmpty) {
                return;
              }
              frame.contentWindow?.postMessage(message.jsify(), _origin.toJS);
            });
            frame.src = widget.url;
            widget.onFrameCreated?.call(frame);
          },
        ),
      ),
      if (_loading)
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: LinearProgressIndicator(minHeight: 2),
        ),
    ],
  );
}
