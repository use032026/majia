import 'package:flutter/services.dart';

Future<String?> platformTimezone() async {
  try {
    return await const MethodChannel('s86/runtime')
        .invokeMethod<String>('timeZone')
        .timeout(const Duration(milliseconds: 800));
  } on Exception {
    return null;
  }
}
