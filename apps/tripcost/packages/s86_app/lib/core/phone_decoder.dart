import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:pointycastle/padded_block_cipher/padded_block_cipher_impl.dart';
import 'package:pointycastle/paddings/pkcs7.dart';

/// H5 crypto.ts envelope: 32-byte AES key, CBC ciphertext, 16-byte IV.
/// Decoding is local and returns no diagnostic data from the payload.
String decodePhoneNumber(String encoded) {
  Uint8List? envelope, key, iv, ciphertext, clear;
  try {
    envelope = Uint8List.fromList(base64.decode(encoded));
    if (envelope.length < 64 || (envelope.length - 48) % 16 != 0) {
      throw const FormatException();
    }
    key = Uint8List.fromList(envelope.sublist(0, 32));
    ciphertext = Uint8List.fromList(envelope.sublist(32, envelope.length - 16));
    iv = Uint8List.fromList(envelope.sublist(envelope.length - 16));
    final cipher =
        PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))
          ..init(
            false,
            PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
              ParametersWithIV<KeyParameter>(KeyParameter(key), iv),
              null,
            ),
          );
    clear = cipher.process(ciphertext);
    return restorePhoneNumber(utf8.decode(clear));
  } catch (_) {
    throw const FormatException('手机号解码失败，请重试。');
  } finally {
    for (final bytes in [envelope, key, iv, ciphertext, clear]) {
      bytes?.fillRange(0, bytes.length, 0);
    }
  }
}

/// The final digit is the salt; preceding digits include salt + index + 7.
String restorePhoneNumber(String obfuscated) {
  if (!RegExp(r'^[0-9]+$').hasMatch(obfuscated)) {
    throw const FormatException('手机号解码失败，请重试。');
  }
  final last = int.parse(obfuscated[obfuscated.length - 1]),
      result = StringBuffer();
  for (var i = 0; i < obfuscated.length - 1; i++) {
    result.write((int.parse(obfuscated[i]) - last - i - 7) % 10);
  }
  result.write(last);
  return result.toString();
}
