import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'comparison_summary.dart';
import 'domain.dart';
import 'words.dart';

const _reportInk = PdfColor.fromInt(0xff17191d);
const _reportAccent = PdfColor.fromInt(0xffd92432);

class ReportService {
  const ReportService();

  String buildSummary(
    List<Snapshot> snapshots, {
    List<SnapshotChange> changes = const [],
    required bool chinese,
  }) {
    _validate(snapshots);
    final words = Words(chinese);
    final comparison = snapshots.length == 2;
    final unknown = words('unknown');
    final lines = [
      'DDJFX · ${words(comparison ? 'compare' : 'snapshot')}',
      if (_summaryOrigin(snapshots.first.url) case final origin?) origin,
      for (final (index, snapshot) in snapshots.indexed) ...[
        [
          if (comparison) words(index == 0 ? 'previous' : 'current'),
          _date(snapshot.detectedAt),
          words(snapshot.status, fallback: unknown),
        ].join(' · '),
        '${words('statusCode')} ${snapshot.statusCode ?? unknown} · '
            '${words('durationMs')} ${_milliseconds(snapshot.durationMs, words)}',
        if (snapshot.error case final error?) _errorLabel(error, words),
      ],
      if (comparison)
        words.comparisonSummary(
          ComparisonSummary(_reportChanges(snapshots, changes)),
        ),
    ];
    return lines.join('\n');
  }

  static final _numericLabel = RegExp(
    r'^(?:\d+|0x[0-9a-f]+)$',
    caseSensitive: false,
  );
  static final _embeddedAddress = RegExp(r'\d{1,3}(?:[.-]\d{1,3}){3}');

  // Omit IP literals, numeric aliases and addresses embedded in DNS names.
  String? _summaryOrigin(String url) {
    final site = resolveHttpUri(url);
    if (site == null) return null;
    final host = site.host.replaceFirst(RegExp(r'\.$'), '');
    if (InternetAddress.tryParse(host) != null ||
        host.split('.').every(_numericLabel.hasMatch) ||
        _embeddedAddress.hasMatch(host)) {
      return null;
    }
    return site.origin;
  }

  Future<Uint8List> buildJson(
    List<Snapshot> snapshots, [
    List<SnapshotChange> changes = const [],
  ]) async {
    _validate(snapshots);
    final data = {
      'schemaVersion': 1,
      'product': 'DDJFX',
      'kind': snapshots.length == 1 ? 'snapshot' : 'comparison',
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'timingDefinition': 'request_start_to_response_headers',
      'snapshots': [for (final snapshot in snapshots) snapshot.toJson()],
      'changes': [
        for (final change in _reportChanges(snapshots, changes))
          {
            'group': change.group,
            'field': change.field,
            'kind': change.kind,
            'before': change.before,
            'after': change.after,
          },
      ],
    };
    return utf8.encode('${const JsonEncoder.withIndent('  ').convert(data)}\n');
  }

  Future<Uint8List> buildPdf(
    List<Snapshot> snapshots, {
    List<SnapshotChange> changes = const [],
    required bool chinese,
  }) async {
    _validate(snapshots);
    final words = Words(chinese);
    final comparison = snapshots.length == 2;
    final title = comparison
        ? (chinese ? 'DDJFX 诊断对比报告' : 'DDJFX comparison report')
        : (chinese ? 'DDJFX 诊断报告' : 'DDJFX diagnostic report');
    final generated = chinese ? '生成时间' : 'Generated';
    final detected = chinese ? '检测时间' : 'Checked';
    final font = pw.Font.ttf(
      await rootBundle.load('assets/fonts/NotoSansSC-Regular.ttf'),
    );
    final document = pw.Document(title: title, creator: 'DDJFX');
    final panels = <pw.Widget>[
      pw.Text(
        title,
        style: const pw.TextStyle(fontSize: 23, color: _reportInk),
      ),
      _line(generated, _date(DateTime.now())),
      _line(words('durationMs'), words('durationNote')),
      if (snapshots.any((snapshot) => snapshot.hasQuery))
        _text(words('queryHidden')),
    ];
    for (var index = 0; index < snapshots.length; index++) {
      final snapshot = snapshots[index];
      final label = comparison
          ? words(index == 0 ? 'previous' : 'current')
          : words('snapshot');
      panels.addAll([
        _heading(label),
        _line(detected, _date(snapshot.detectedAt)),
        _line(words('inputUrl'), snapshot.url),
        _line(words('finalUrl'), snapshot.finalUrl ?? words('unknown')),
        _line(
          words('statusCode'),
          snapshot.statusCode?.toString() ?? words('unknown'),
        ),
        _line(words('durationMs'), _milliseconds(snapshot.durationMs, words)),
        _text(words(snapshot.status)),
        if (snapshot.error case final error?) _text(_errorLabel(error, words)),
        ..._snapshotDetails(snapshot, words),
      ]);
    }
    if (comparison) {
      panels.addAll(
        _comparisonDetails(
          snapshots,
          _reportChanges(snapshots, changes),
          words,
        ),
      );
    }
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(42, 42, 42, 48),
        theme: pw.ThemeData.withFont(base: font, bold: font),
        maxPages: 150,
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'DDJFX  ·  v1  ·  ${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: _reportInk),
          ),
        ),
        build: (_) => panels,
      ),
    );
    return document.save();
  }

  Future<void> share(
    List<Snapshot> snapshots, {
    required bool pdf,
    required bool chinese,
    List<SnapshotChange> changes = const [],
    Rect? origin,
  }) async {
    final bytes = pdf
        ? await buildPdf(snapshots, changes: changes, chinese: chinese)
        : await buildJson(snapshots, changes);
    final host = snapshots.last.host.replaceAll(RegExp(r'[^a-zA-Z0-9.-]'), '-');
    final prefix = host.length <= 64 ? host : host.substring(0, 64);
    final kind = snapshots.length == 1 ? 'check' : 'comparison';
    final name = 'DDJFX-$prefix-$kind.${pdf ? 'pdf' : 'json'}';
    final directory = await (await getTemporaryDirectory()).createTemp(
      'ddjfx-report-',
    );
    try {
      final file = await File(
        '${directory.path}/$name',
      ).writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          sharePositionOrigin: origin,
          files: [
            XFile(
              file.path,
              mimeType: pdf ? 'application/pdf' : 'application/json',
            ),
          ],
        ),
      );
    } finally {
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        // The platform can also evict this directory from its temporary cache.
      }
    }
  }

  void _validate(List<Snapshot> snapshots) {
    if (snapshots.isEmpty || snapshots.length > 2) {
      throw ArgumentError.value(
        snapshots.length,
        'snapshots.length',
        'Expected one or two',
      );
    }
  }

  List<SnapshotChange> _reportChanges(
    List<Snapshot> snapshots,
    List<SnapshotChange> changes,
  ) {
    if (snapshots.length == 2 && changes.isEmpty) {
      return compareSnapshots(snapshots.first, snapshots.last);
    }
    return changes;
  }

  List<pw.Widget> _snapshotDetails(Snapshot snapshot, Words words) {
    return [
      _heading(words('dns'), small: true),
      _line('IPv4', _addresses(snapshot.ipv4, snapshot.dnsObserved, words)),
      _line('IPv6', _addresses(snapshot.ipv6, snapshot.dnsObserved, words)),
      _heading(words('tls'), small: true),
      if (snapshot.certificates.isEmpty) _text(words('noCertificate')),
      for (final certificate in snapshot.certificates) ...[
        _line(words('host'), certificate.host),
        _line(words('issuer'), certificate.issuer),
        _line(words('expiresAt'), _date(certificate.expiresAt)),
      ],
      _heading(words('redirects'), small: true),
      if (snapshot.hops.isEmpty) _text(words('unknown')),
      for (var index = 0; index < snapshot.hops.length; index++) ...[
        pw.SizedBox(height: 5),
        _line('${index + 1}', snapshot.hops[index].url),
        _line(words('statusCode'), '${snapshot.hops[index].statusCode}'),
        _line(
          words('durationMs'),
          _milliseconds(snapshot.hops[index].durationMs, words),
        ),
        if (snapshot.hops[index].location case final location?)
          _line(words('to'), location),
        ..._headers(snapshot.hops[index].headers),
      ],
      if (snapshot.hops.isEmpty && snapshot.headers.isNotEmpty) ...[
        _heading(words('headers'), small: true),
        ..._headers(snapshot.headers),
      ],
    ];
  }

  List<pw.Widget> _headers(Map<String, List<String>> headers) => [
    for (final entry in headers.entries)
      _line(entry.key, entry.value.join('\n')),
  ];

  List<pw.Widget> _comparisonDetails(
    List<Snapshot> snapshots,
    List<SnapshotChange> changes,
    Words words,
  ) {
    final before = words.chinese ? '原值' : 'Before';
    final after = words.chinese ? '新值' : 'After';
    final summary = ComparisonSummary(changes);
    return [
      _heading(words('compare')),
      _text(words.comparisonSummary(summary)),
      for (final change in summary.differences.followedBy(
        summary.unavailable,
      )) ...[
        _heading(
          '${words(change.group)}  ·  ${_changeField(change.field, words)}  ·  ${words(change.kind)}',
          small: true,
        ),
        _line(
          before,
          words.comparisonValue(
            change,
            snapshots.first,
            change.before,
            formatDate: _date,
          ),
        ),
        _line(
          after,
          words.comparisonValue(
            change,
            snapshots.last,
            change.after,
            formatDate: _date,
          ),
        ),
      ],
    ];
  }

  String _changeField(String field, Words words) {
    final separator = field.indexOf(':');
    if (separator == -1) return words(field);
    return '${words(field.substring(0, separator))}  ·  ${field.substring(separator + 1)}';
  }

  String _date(DateTime value) {
    final local = value.toLocal();
    final offset = local.timeZoneOffset;
    final difference = offset.inMinutes.abs();
    final hours = (difference ~/ 60).toString().padLeft(2, '0');
    final minutes = (difference % 60).toString().padLeft(2, '0');
    final date = local
        .toIso8601String()
        .split('.')
        .first
        .replaceFirst('T', ' ');
    return '$date UTC${offset.isNegative ? '-' : '+'}$hours:$minutes';
  }

  String _addresses(List<String> values, bool observed, Words words) {
    if (!observed) return words('unknown');
    return values.isEmpty ? words('absent') : values.join('\n');
  }

  String _milliseconds(int? value, Words words) =>
      value == null ? words('unknown') : '$value ms';

  String _errorLabel(String error, Words words) => words(switch (error) {
    'dns' => 'dnsError',
    'tls' => 'tlsError',
    'http' => 'httpError',
    _ => error,
  }, fallback: words('unknown'));

  pw.Widget _heading(String text, {bool small = false}) => pw.Container(
    margin: pw.EdgeInsets.only(top: small ? 9 : 15, bottom: 4),
    child: pw.Text(
      text,
      style: pw.TextStyle(fontSize: small ? 11 : 15, color: _reportAccent),
    ),
  );

  pw.Widget _line(String label, String value) => _text('$label  $value');

  pw.Widget _text(String text) => pw.Text(
    text,
    overflow: pw.TextOverflow.span,
    style: const pw.TextStyle(fontSize: 9.5, lineSpacing: 3, color: _reportInk),
  );
}
