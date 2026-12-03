import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'app_state.dart';
import 'api_client.dart';

/// 复刻原上传协议。上传和业务写入均绑定发起时的会话，不记录文件或凭据。
Future<String> uploadImage(
  AppState state,
  XFile file, {
  void Function(double)? onProgress,
  http.Client? transport,
  bool Function()? isCancelled,
  Duration requestTimeout = const Duration(seconds: 60),
  List<Duration> retryDelays = const [
    Duration.zero,
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 5),
  ],
}) async {
  final generation = state.api.sessionGeneration;
  final token = state.api.token;
  final bytes = await file.readAsBytes();
  if (bytes.isEmpty) throw const ApiException('图片为空，请重新选择');
  final extension = file.name.split('.').last.toLowerCase();
  final mime =
      file.mimeType ??
      const {
        'png': 'image/png',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'webp': 'image/webp',
        'heic': 'image/heic',
      }[extension] ??
      'application/octet-stream';
  final client = transport ?? http.Client();
  Future<http.Response> send(
    String method,
    Uri uri,
    Map<String, String> headers, {
    List<int>? body,
  }) async {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll(headers);
    if (body != null) request.bodyBytes = body;
    return (() async => http.Response.fromStream(
      await client.send(request),
    ))().timeout(
      requestTimeout,
      onTimeout: () {
        abort.complete();
        throw TimeoutException('图片上传请求超时', requestTimeout);
      },
    );
  }

  void ensureCurrent() {
    if (isCancelled?.call() == true) throw const ApiException('已取消上传', -3);
    if (state.api.sessionGeneration != generation || state.api.token != token) {
      throw const ApiException('登录身份已变化，请重新选择图片');
    }
  }

  try {
    ensureCurrent();
    final endpoint = Uri.parse('${state.api.apiBaseUrl}/cape/v1/upload/');
    final headers = <String, String>{
      'Tus-Resumable': '1.0.0',
      'Authorization': token,
    };
    final metadata = {
      'filename': file.name,
      'filetype': mime,
      'platform': 'h5app',
    };
    final created = await send('POST', endpoint, {
      ...headers,
      'Upload-Length': '${bytes.length}',
      'Upload-Metadata': metadata.entries
          .map(
            (entry) => '${entry.key} ${base64Encode(utf8.encode(entry.value))}',
          )
          .join(','),
    });
    ensureCurrent();
    if (created.statusCode != 201 || created.headers['location'] == null) {
      throw const ApiException('创建上传任务失败，请稍后重试');
    }
    final target = endpoint.resolve(created.headers['location']!);
    if (target.scheme != 'https' ||
        target.host != endpoint.host ||
        target.port != endpoint.port) {
      throw const ApiException('上传地址不属于当前服务');
    }
    var offset = 0;
    var failedAttempts = 0;
    var probeOffset = false;
    var attemptedEnd = 0;
    while (offset < bytes.length) {
      ensureCurrent();
      try {
        if (probeOffset) {
          final head = await send('HEAD', target, headers);
          ensureCurrent();
          if (head.statusCode >= 500 || head.statusCode == 423) {
            throw const _UploadTransportFailure();
          }
          final confirmed = int.tryParse(head.headers['upload-offset'] ?? '');
          final length = int.tryParse(
            head.headers['upload-length'] ?? '${bytes.length}',
          );
          if (head.statusCode != 200 && head.statusCode != 204 ||
              confirmed == null ||
              confirmed < offset ||
              confirmed > attemptedEnd ||
              length != bytes.length) {
            throw const ApiException('无法确认上传进度，请重新选择图片');
          }
          offset = confirmed;
          onProgress?.call(offset / bytes.length);
          probeOffset = false;
          if (offset == bytes.length) break;
        }
        final end = min(offset + 5242880, bytes.length);
        attemptedEnd = end;
        final response = await send('POST', target, {
          ...headers,
          'X-HTTP-Method-Override': 'PATCH',
          'Upload-Offset': '$offset',
          'Content-Type': 'application/offset+octet-stream',
        }, body: bytes.sublist(offset, end));
        ensureCurrent();
        if (response.statusCode >= 500 ||
            response.statusCode == 409 ||
            response.statusCode == 423) {
          throw const _UploadTransportFailure();
        }
        final returnedOffset = int.tryParse(
          response.headers['upload-offset'] ?? '',
        );
        if (response.statusCode != 204 || returnedOffset != end) {
          throw const ApiException('图片上传未完成，请重试');
        }
        offset = end;
        failedAttempts = 0;
        onProgress?.call(offset / bytes.length);
      } catch (error) {
        ensureCurrent();
        if (error is! TimeoutException &&
            error is! http.ClientException &&
            error is! _UploadTransportFailure) {
          rethrow;
        }
        if (failedAttempts >= retryDelays.length) {
          throw const ApiException('图片上传中断，请稍后重试');
        }
        await Future<void>.delayed(retryDelays[failedAttempts++]);
        ensureCurrent();
        probeOffset = true;
      }
    }
    ensureCurrent();
    return target.toString();
  } finally {
    client.close();
  }
}

class _UploadTransportFailure implements Exception {
  const _UploadTransportFailure();
}
