import 'package:flutter/material.dart';
import 'package:s86_market/src/chart/market_chart.dart';
import 'package:s86_market/src/market_data.dart';

/// The read-only market route. The caller owns its navigator and data source.
class MarketScreen extends StatelessWidget {
  const MarketScreen({super.key, required this.dataSource});

  final MarketDataSource dataSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quotes = dataSource.quotes;
    return Scaffold(
      appBar: AppBar(title: const Text('离线行情')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                const _SampleNotice(),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('品种', style: theme.textTheme.labelMedium),
                    Text('最新价 / 涨跌幅', style: theme.textTheme.labelMedium),
                  ],
                ),
                const SizedBox(height: 8),
                if (quotes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Text('暂无行情', style: theme.textTheme.bodyMedium),
                  ),
                for (final quote in quotes)
                  _QuoteRow(
                    quote: quote,
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) =>
                            _MarketDetail(quote: quote, dataSource: dataSource),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SampleNotice extends StatelessWidget {
  const _SampleNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.cloud_off_outlined, size: 18, color: colors.primary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '样例数据 · 无需联网',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuoteRow extends StatelessWidget {
  const _QuoteRow({required this.quote, required this.onTap});

  final MarketQuote quote;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        title: Text(quote.symbol, style: theme.textTheme.titleMedium),
        subtitle: Text(quote.name),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  quote.formatPrice(quote.last),
                  style: theme.textTheme.titleMedium,
                ),
                _ChangeLabel(quote: quote),
              ],
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 20, color: colors.outline),
          ],
        ),
      ),
    );
  }
}

class _MarketDetail extends StatefulWidget {
  const _MarketDetail({required this.quote, required this.dataSource});

  final MarketQuote quote;
  final MarketDataSource dataSource;

  @override
  State<_MarketDetail> createState() => _MarketDetailState();
}

class _MarketDetailState extends State<_MarketDetail> {
  MarketPeriod _period = MarketPeriod.fiveMinutes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final quote = widget.quote;
    final candles = widget.dataSource.candlesFor(quote.symbol, _period);
    return Scaffold(
      appBar: AppBar(title: Text(quote.symbol)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                const _SampleNotice(),
                const SizedBox(height: 20),
                Text(
                  quote.name,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      quote.formatPrice(quote.last),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    _ChangeLabel(quote: quote, showAmount: true),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _Price(
                        label: '买价',
                        value: quote.formatPrice(quote.bid),
                      ),
                    ),
                    Expanded(
                      child: _Price(
                        label: '卖价',
                        value: quote.formatPrice(quote.ask),
                      ),
                    ),
                    Expanded(
                      child: _Price(
                        label: '昨收',
                        value: quote.formatPrice(quote.previousClose),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text('K 线', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final period in MarketPeriod.values)
                      ChoiceChip(
                        label: Text(period.label),
                        selected: _period == period,
                        onSelected: (selected) {
                          if (selected) setState(() => _period = period);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                MarketChart(
                  key: ValueKey(_period),
                  candles: candles,
                  priceDigits: quote.priceDigits,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Price extends StatelessWidget {
  const _Price({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 3),
        Text(value, style: theme.textTheme.bodyMedium),
      ],
    );
  }
}

class _ChangeLabel extends StatelessWidget {
  const _ChangeLabel({required this.quote, this.showAmount = false});

  final MarketQuote quote;
  final bool showAmount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String signed(double value, int digits) =>
        '${value > 0 ? '+' : ''}${value.toStringAsFixed(digits)}';
    final color = switch (quote.change.compareTo(0)) {
      1 =>
        theme.brightness == Brightness.dark
            ? const Color(0xff6bdc9a)
            : const Color(0xff087941),
      -1 =>
        theme.brightness == Brightness.dark
            ? const Color(0xffff8b96)
            : const Color(0xffc63043),
      _ => theme.colorScheme.onSurfaceVariant,
    };
    final percent = '${signed(quote.changePercent, 2)}%';
    return Text(
      showAmount
          ? '${signed(quote.change, quote.priceDigits)} ($percent)'
          : percent,
      style: theme.textTheme.bodySmall?.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}
