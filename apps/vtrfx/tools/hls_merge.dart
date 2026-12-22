import 'dart:io';

import 'package:frame_ferry/hls.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln('Usage: dart tools/hls_merge.dart input.m3u8 output.mp4');
    exitCode = 64;
    return;
  }
  final source = File(args.first).absolute.path;
  final engine = HlsEngine();
  stdout.writeln(await engine.inspect(source));
  await engine.merge(
    source,
    args.last,
    0,
    (p) => stdout.writeln('${(p * 100).round()}%'),
  );
}
