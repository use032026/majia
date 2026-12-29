import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'comparison_summary.dart';
import 'domain.dart';
import 'repository.dart';
import 'words.dart';

typedef ShareReport =
    Future<void> Function(
      BuildContext context,
      List<Snapshot> snapshots,
      List<SnapshotChange> changes,
    );

class PageList extends StatelessWidget {
  const PageList({
    super.key,
    required this.children,
    this.hasNavigation = false,
  });

  final List<Widget> children;
  final bool hasNavigation;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            10,
            16,
            hasNavigation
                ? 18
                : math.max(24.0, MediaQuery.viewPaddingOf(context).bottom),
          ),
          children: children,
        ),
      ),
    ),
  );
}

class Block extends StatelessWidget {
  const Block({super.key, required this.child, this.padding = 16});

  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(padding: EdgeInsets.all(padding), child: child),
  );
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/brand/app-icon.png',
    width: size,
    height: size,
    excludeFromSemantics: true,
  );
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.headlineMedium),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 7),
            Text(
              subtitle!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class ResultBadge extends StatelessWidget {
  const ResultBadge(this.snapshot, {super.key});

  final Snapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final words = Words.of(context);
    final badResponse = (snapshot.statusCode ?? 0) >= 400;
    final (surface, ink) = switch (snapshot.status) {
      'failed' => (colors.errorContainer, colors.onErrorContainer),
      'partial' => (colors.tertiaryContainer, colors.onTertiaryContainer),
      _ when badResponse => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      _ => (colors.primaryContainer, colors.onPrimaryContainer),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        child: Text(
          snapshot.statusCode?.toString() ?? words(snapshot.status),
          style: TextStyle(color: ink, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

class DetailBlock extends StatelessWidget {
  const DetailBlock({
    super.key,
    required this.title,
    required this.children,
    this.open = false,
  });

  final String title;
  final List<Widget> children;
  final bool open;

  @override
  Widget build(BuildContext context) => Block(
    padding: 0,
    child: ExpansionTile(
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      initiallyExpanded: open,
      shape: const Border(),
      collapsedShape: const Border(),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

class ValueLine extends StatelessWidget {
  const ValueLine(this.label, this.value, {super.key, this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 3),
        SelectableText(
          value,
          style: TextStyle(fontFamily: mono ? 'monospace' : null),
        ),
      ],
    ),
  );
}

List<Widget> _headerRows(Words words, Map<String, List<String>> headers) =>
    headers.isEmpty
    ? [Text(words('emptyHeaders'))]
    : [
        for (final entry in headers.entries)
          ValueLine(entry.key, entry.value.join('\n'), mono: true),
      ];

class ResultPage extends StatefulWidget {
  const ResultPage({
    super.key,
    required this.snapshot,
    required this.previous,
    required this.saved,
    required this.save,
    required this.recheck,
    required this.share,
    required this.onReminder,
    required this.reminders,
  });

  final Snapshot snapshot;
  final Snapshot? previous;
  final bool saved;
  final Future<bool> Function(Snapshot) save;
  final void Function(Snapshot) recheck;
  final ShareReport share;
  final Future<ReminderRecord?> Function(BuildContext, CertificateInfo)
  onReminder;
  final List<ReminderRecord> reminders;

  @override
  State<ResultPage> createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage> {
  late bool _saved = widget.saved;
  bool _saving = false;
  bool _sharing = false;
  bool _settingReminder = false;
  late final _reminders = {
    for (final reminder in widget.reminders) reminder.host: reminder,
  };

  Future<void> _save() async {
    setState(() => _saving = true);
    final saved = await widget.save(widget.snapshot);
    if (!mounted) return;
    setState(() {
      _saved = saved;
      _saving = false;
    });
  }

  Future<void> _share() async {
    setState(() => _sharing = true);
    try {
      await widget.share(context, [widget.snapshot], []);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<void> _remind(CertificateInfo certificate) async {
    setState(() => _settingReminder = true);
    try {
      final reminder = await widget.onReminder(context, certificate);
      if (mounted && reminder != null) _reminders[reminder.host] = reminder;
    } finally {
      if (mounted) setState(() => _settingReminder = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = Words.of(context);
    final theme = Theme.of(context);
    final snapshot = widget.snapshot;
    final duration = snapshot.durationMs;
    final remaining = snapshot.certificates.map(
      (item) => item.expiresAt.difference(DateTime.now()),
    );
    final expiry = remaining.isEmpty
        ? null
        : remaining.reduce((a, b) => a < b ? a : b);
    final expiresIn = expiry == null
        ? '—'
        : '${math.max(0, (expiry.inSeconds / 86400).ceil())} ${words('days')}';
    final fallback = words('unknown');
    final error = switch (snapshot.error) {
      'dns' => 'dnsError',
      'tls' => 'tlsError',
      'http' => 'httpError',
      final error => error,
    };
    return Scaffold(
      appBar: AppBar(title: Text(words('snapshot'))),
      body: PageList(
        children: [
          Block(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ResultBadge(snapshot),
                    Text(words.date(snapshot.detectedAt)),
                    Text(words(_saved ? 'saved' : 'saveFailed')),
                  ],
                ),
                const SizedBox(height: 14),
                ValueLine(words('inputUrl'), snapshot.url, mono: true),
                if (snapshot.finalUrl case final url?)
                  ValueLine(words('finalUrl'), url, mono: true),
                if (snapshot.hasQuery) Text(words('queryHidden')),
                const SizedBox(height: 6),
                LayoutBuilder(
                  builder: (context, bounds) {
                    final scaler = MediaQuery.textScalerOf(context);
                    final count = bounds.maxWidth >= scaler.scale(300) ? 3 : 1;
                    final width = (bounds.maxWidth - (count - 1) * 7) / count;
                    return Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: [
                        _Metric(
                          words('statusCode'),
                          snapshot.statusCode?.toString() ?? '—',
                          width,
                        ),
                        _Metric(
                          words('durationMs'),
                          duration == null ? '—' : '$duration ms',
                          width,
                        ),
                        _Metric(words('certificateDays'), expiresIn, width),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 6),
                Text(words('durationNote'), style: theme.textTheme.bodySmall),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    words(error),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (widget.previous case final previous?)
                      FilledButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ComparePage(
                              older: previous,
                              newer: snapshot,
                              share: widget.share,
                            ),
                          ),
                        ),
                        child: Text(words('comparePrevious')),
                      ),
                    OutlinedButton(
                      onPressed: _sharing ? null : _share,
                      child: Text(words('export')),
                    ),
                    OutlinedButton(
                      onPressed: () => widget.recheck(snapshot),
                      child: Text(words('retry')),
                    ),
                    if (!_saved)
                      OutlinedButton(
                        onPressed: _saving ? null : _save,
                        child: Text(words('saveRetry')),
                      ),
                  ],
                ),
              ],
            ),
          ),
          DetailBlock(
            title: words('dns'),
            open: true,
            children: [
              for (final (family, addresses) in [
                ('IPv4', snapshot.ipv4),
                ('IPv6', snapshot.ipv6),
              ])
                ValueLine(
                  family,
                  !snapshot.dnsObserved
                      ? fallback
                      : addresses.isEmpty
                      ? words('absent')
                      : addresses.join('\n'),
                  mono: true,
                ),
            ],
          ),
          DetailBlock(
            title: words('tls'),
            open: true,
            children: [
              if (snapshot.certificates.isEmpty) Text(words('noCertificate')),
              for (final cert in snapshot.certificates)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValueLine(words('host'), cert.host, mono: true),
                      ValueLine(words('issuer'), cert.issuer),
                      ValueLine(words('expiresAt'), words.date(cert.expiresAt)),
                      if (_reminders[cert.host] case final saved?) ...[
                        ValueLine(
                          words('expected'),
                          words.date(saved.scheduledAt),
                        ),
                        if (!saved.expiresAt.isAtSameMomentAs(cert.expiresAt))
                          ValueLine(
                            words('reminderOldExpiry'),
                            words.date(saved.expiresAt),
                          ),
                      ],
                      OutlinedButton(
                        onPressed: _settingReminder
                            ? null
                            : () => _remind(cert),
                        child: Text(
                          words(
                            _reminders.containsKey(cert.host)
                                ? 'editReminder'
                                : 'setReminder',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          DetailBlock(
            title: words('redirects'),
            open: true,
            children: [
              if (snapshot.hops.isEmpty) Text(fallback),
              for (final (index, hop) in snapshot.hops.indexed)
                Padding(
                  padding: const EdgeInsetsDirectional.only(
                    start: 10,
                    top: 6,
                    bottom: 8,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(
                          color: theme.colorScheme.outlineVariant,
                          width: 2,
                        ),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ValueLine(
                            '${index + 1}.  ${hop.statusCode}  ·  ${hop.durationMs} ms',
                            hop.url,
                            mono: true,
                          ),
                          if (hop.location case final location?)
                            ValueLine(words('to'), location, mono: true),
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: Text(words('hopHeaders')),
                            expandedCrossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: _headerRows(words, hop.headers),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          DetailBlock(
            title: words('headers'),
            children: _headerRows(words, snapshot.headers),
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, this.width);

  final String label;
  final String value;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: width,
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class ComparePage extends StatefulWidget {
  const ComparePage({
    super.key,
    required this.older,
    required this.newer,
    required this.share,
  });

  final Snapshot older;
  final Snapshot newer;
  final ShareReport share;

  @override
  State<ComparePage> createState() => _ComparePageState();
}

class _ComparePageState extends State<ComparePage> {
  late final changes = compareSnapshots(widget.older, widget.newer);
  late final summary = ComparisonSummary(changes);
  bool sharing = false;

  Future<void> _share() async {
    setState(() => sharing = true);
    try {
      await widget.share(context, [widget.older, widget.newer], changes);
    } finally {
      if (mounted) setState(() => sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = Words.of(context);
    final groups = <String, List<SnapshotChange>>{};
    for (final change in summary.differences) {
      (groups[change.group] ??= []).add(change);
    }
    return Scaffold(
      appBar: AppBar(title: Text(words('compare'))),
      body: PageList(
        children: [
          Block(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(words.comparisonSummary(summary)),
                const SizedBox(height: 12),
                SelectableText(
                  widget.newer.url,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
                const SizedBox(height: 12),
                _ComparedValues(
                  words.date(widget.older.detectedAt),
                  words.date(widget.newer.detectedAt),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: sharing ? null : _share,
                  child: Text(words('export')),
                ),
              ],
            ),
          ),
          for (final entry in groups.entries)
            Block(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    words(entry.key),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (final change in entry.value)
                    _ChangeRow(change, widget.older, widget.newer),
                ],
              ),
            ),
          if (summary.unavailable.isNotEmpty)
            DetailBlock(
              title: words('unavailableFields'),
              children: [
                for (final change in summary.unavailable)
                  _ChangeRow(change, widget.older, widget.newer),
              ],
            ),
          if (summary.unchanged.isNotEmpty)
            DetailBlock(
              title: words('sameFields'),
              children: [
                for (final change in summary.unchanged)
                  _ChangeRow(change, widget.older, widget.newer),
              ],
            ),
        ],
      ),
    );
  }
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow(this.change, this.older, this.newer);

  final Snapshot older;
  final Snapshot newer;

  final SnapshotChange change;

  @override
  Widget build(BuildContext context) {
    final words = Words.of(context);
    final separator = change.field.indexOf(':');
    final field = separator < 0
        ? change.field
        : change.field.substring(0, separator);
    final suffix = separator < 0 ? '' : change.field.substring(separator + 1);
    final name = suffix.isEmpty ? words(field) : '${words(field)} · $suffix';
    final before = int.tryParse(change.before ?? '');
    final after = int.tryParse(change.after ?? '');
    final delta =
        change.field == 'durationMs' &&
            change.kind == 'changed' &&
            before != null &&
            after != null
        ? ' · ${after >= before ? '+' : ''}${after - before} ms'
        : '';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$name · ${words(change.kind)}$delta',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          _ComparedValues(
            words.comparisonValue(change, older, change.before),
            words.comparisonValue(change, newer, change.after),
          ),
        ],
      ),
    );
  }
}

class _ComparedValues extends StatelessWidget {
  const _ComparedValues(this.before, this.after);

  final String before;
  final String after;

  @override
  Widget build(BuildContext context) {
    final words = Words.of(context);
    Widget cell(String label, String value) => Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 0),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: ValueLine(label, value),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final first = cell(words('previous'), before);
        final second = cell(words('current'), after);
        if (bounds.maxWidth < MediaQuery.textScalerOf(context).scale(270)) {
          return Column(children: [first, const SizedBox(height: 6), second]);
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: 7),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String text,
  String action,
) async {
  final words = Words.of(context);
  return await showCupertinoDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dialog) => CupertinoAlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(dialog),
              child: Text(words('cancel')),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}
