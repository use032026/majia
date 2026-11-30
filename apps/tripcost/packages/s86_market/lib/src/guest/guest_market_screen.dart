import 'package:flutter/material.dart';
import 'package:s86_market/src/chart/market_chart.dart';
import 'package:s86_market/src/guest/guest_market_controller.dart';
import 'package:s86_market/src/guest/guest_market_data.dart';
import 'package:s86_market/src/market_data.dart';

/// Owns the supplied guest controller until the market route is disposed.
class GuestMarketScreen extends StatefulWidget {
  const GuestMarketScreen({super.key, required this.controller});

  final GuestMarketController controller;

  @override
  State<GuestMarketScreen> createState() => _GuestMarketScreenState();
}

class _GuestMarketScreenState extends State<GuestMarketScreen>
    with WidgetsBindingObserver {
  GuestMarketController get _market => widget.controller;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final state = binding.lifecycleState;
    _market.setActive(state == null || state == AppLifecycleState.resumed);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _market.setActive(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _market.dispose();
    super.dispose();
  }

  Future<void> _openInstrument(GuestInstrument instrument) async {
    _market.selectInstrument(instrument);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) =>
            _GuestInstrumentScreen(market: _market, instrument: instrument),
      ),
    );
    if (mounted) _market.selectInstrument(null);
  }

  Future<void> _openNews() async {
    _market.setNewsVisible(true);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => _GuestNewsScreen(market: _market),
      ),
    );
    if (mounted) _market.setNewsVisible(false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _market,
    builder: (context, _) {
      final instruments = _market.instruments;
      final favorites = _market.favoritesOnly;
      final status = _market.catalogStatus;
      return Scaffold(
        appBar: AppBar(
          title: const Text('游客行情'),
          actions: [
            IconButton(
              tooltip: '资讯',
              onPressed: _openNews,
              icon: const Icon(Icons.article_outlined),
            ),
            IconButton(
              tooltip: '刷新行情',
              onPressed: _market.refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _MarketList(
          children: [
            _ConnectionNotice(status: _market.feedStatus),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('全部品种'),
                  selected: !favorites,
                  onSelected: (_) => _market.setFavoritesOnly(false),
                ),
                ChoiceChip(
                  label: const Text('本地自选'),
                  selected: favorites,
                  onSelected: (_) => _market.setFavoritesOnly(true),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (!favorites &&
                (status == GuestLoadStatus.loading ||
                    status == GuestLoadStatus.unavailable))
              _LoadMessage(
                status: status,
                failure: '品种目录暂不可用',
                retry: _market.refresh,
              ),
            if (instruments.isEmpty &&
                (favorites || status == GuestLoadStatus.ready))
              _LoadMessage(
                status: GuestLoadStatus.ready,
                empty: favorites ? '暂无自选品种' : '暂无可用的品种',
              ),
            for (final instrument in instruments)
              _InstrumentRow(
                market: _market,
                instrument: instrument,
                onTap: () => _openInstrument(instrument),
              ),
            if (!favorites && (_market.canGoPrevious || _market.canGoNext))
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: _market.canGoPrevious
                        ? _market.previousPage
                        : null,
                    child: const Text('上一页'),
                  ),
                  TextButton(
                    onPressed: _market.canGoNext ? _market.nextPage : null,
                    child: const Text('下一页'),
                  ),
                ],
              ),
          ],
        ),
      );
    },
  );
}

class _MarketList extends StatelessWidget {
  const _MarketList({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: children,
        ),
      ),
    ),
  );
}

class _ConnectionNotice extends StatelessWidget {
  const _ConnectionNotice({required this.status});

  final GuestFeedStatus status;

  @override
  Widget build(BuildContext context) {
    final (icon, text) = switch (status) {
      GuestFeedStatus.live => (Icons.sensors, '实时行情已连接'),
      GuestFeedStatus.connecting => (Icons.sync, '正在连接实时行情'),
      GuestFeedStatus.reconnecting => (Icons.cloud_off_outlined, '行情连接中断'),
      GuestFeedStatus.inactive => (Icons.info_outline, '等待行情连接'),
    };
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(icon, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Flexible(child: Text(text, style: theme.textTheme.bodySmall)),
          ],
        ),
      ),
    );
  }
}

class _InstrumentRow extends StatelessWidget {
  const _InstrumentRow({
    required this.market,
    required this.instrument,
    required this.onTap,
  });

  final GuestMarketController market;
  final GuestInstrument instrument;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final quote = market.quoteFor(instrument.symbol);
    final theme = Theme.of(context);
    final isRecent =
        quote?.price != null && !market.isLiveQuote(instrument.symbol);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: ListTile(
        onTap: onTap,
        contentPadding: EdgeInsets.zero,
        title: Text(instrument.symbol, style: theme.textTheme.titleMedium),
        subtitle: instrument.symbol == instrument.name
            ? null
            : Text(instrument.name),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(instrument.formatPrice(quote?.price)),
                if (isRecent)
                  Text('最近报价', style: theme.textTheme.labelSmall)
                else if (quote?.percentChange case final double change)
                  _PercentChange(change: change),
              ],
            ),
            _FavoriteButton(market: market, instrument: instrument),
          ],
        ),
      ),
    );
  }
}

class _FavoriteButton extends StatelessWidget {
  const _FavoriteButton({required this.market, required this.instrument});

  final GuestMarketController market;
  final GuestInstrument instrument;

  @override
  Widget build(BuildContext context) {
    final selected = market.isFavorite(instrument.symbol);
    return IconButton(
      tooltip: selected
          ? '从自选移除 ${instrument.symbol}'
          : '加入自选 ${instrument.symbol}',
      icon: Icon(selected ? Icons.star : Icons.star_outline),
      onPressed: market.savingFavorite
          ? null
          : () async {
              try {
                await market.toggleFavorite(instrument);
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('自选保存失败，请重试')));
                }
              }
            },
    );
  }
}

class _GuestInstrumentScreen extends StatelessWidget {
  const _GuestInstrumentScreen({
    required this.market,
    required this.instrument,
  });

  final GuestMarketController market;
  final GuestInstrument instrument;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: market,
    builder: (context, _) {
      final quote = market.quoteFor(instrument.symbol);
      final theme = Theme.of(context);
      return Scaffold(
        appBar: AppBar(
          title: Text(instrument.symbol),
          actions: [_FavoriteButton(market: market, instrument: instrument)],
        ),
        body: _MarketList(
          children: [
            _ConnectionNotice(status: market.feedStatus),
            const SizedBox(height: 16),
            if (instrument.name != instrument.symbol) Text(instrument.name),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  instrument.formatPrice(quote?.price),
                  style: theme.textTheme.headlineMedium,
                ),
                if (quote?.percentChange case final double change)
                  _PercentChange(change: change),
                if (quote?.price != null &&
                    !market.isLiveQuote(instrument.symbol))
                  const Text('最近报价'),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                Text('买价 ${instrument.formatPrice(quote?.bid)}'),
                Text('卖价 ${instrument.formatPrice(quote?.ask)}'),
                Text('昨收 ${instrument.formatPrice(quote?.previousClose)}'),
              ],
            ),
            const SizedBox(height: 24),
            Text('K 线', style: theme.textTheme.titleMedium),
            Wrap(
              spacing: 8,
              children: [
                for (final period in MarketPeriod.values)
                  ChoiceChip(
                    label: Text(period.label),
                    selected: period == market.period,
                    onSelected: (selected) {
                      if (selected) market.selectPeriod(period);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (market.candlesStatus != GuestLoadStatus.ready)
              _LoadMessage(
                status: market.candlesStatus,
                failure: 'K 线暂不可用',
                retry: market.refresh,
              ),
            if (market.candles.isNotEmpty ||
                market.candlesStatus == GuestLoadStatus.ready)
              MarketChart(
                key: ValueKey(market.period),
                candles: market.candles,
                priceDigits: instrument.priceDigits,
              ),
          ],
        ),
      );
    },
  );
}

class _PercentChange extends StatelessWidget {
  const _PercentChange({required this.change});

  final double change;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      '${change > 0 ? '+' : ''}${change.toStringAsFixed(2)}%',
      style: theme.textTheme.bodySmall?.copyWith(
        color: change < 0 ? theme.colorScheme.error : theme.colorScheme.primary,
      ),
    );
  }
}

class _GuestNewsScreen extends StatelessWidget {
  const _GuestNewsScreen({required this.market});

  final GuestMarketController market;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: market,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: const Text('资讯'),
        actions: [
          IconButton(
            tooltip: '刷新资讯',
            onPressed: market.refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _MarketList(
        children: [
          if (market.newsStatus != GuestLoadStatus.ready || market.news.isEmpty)
            _LoadMessage(
              status: market.newsStatus,
              empty: '暂无资讯',
              failure: '资讯暂不可用',
              retry: market.refresh,
            ),
          for (final article in market.news)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(article.title),
              subtitle: switch (article.publishedAt) {
                final DateTime date => Text(
                  MaterialLocalizations.of(
                    context,
                  ).formatShortDate(date.toLocal()),
                ),
                null => null,
              },
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (context) =>
                      _GuestArticleScreen(market: market, article: article),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _GuestArticleScreen extends StatefulWidget {
  const _GuestArticleScreen({required this.market, required this.article});

  final GuestMarketController market;
  final GuestNewsArticle article;

  @override
  State<_GuestArticleScreen> createState() => _GuestArticleScreenState();
}

class _GuestArticleScreenState extends State<_GuestArticleScreen> {
  late Future<GuestNewsArticle> _article;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() => _article = widget.market.loadNewsDetail(widget.article.id);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('资讯详情')),
    body: FutureBuilder<GuestNewsArticle>(
      future: _article,
      builder: (context, snapshot) {
        final article = snapshot.data;
        final content = article?.content ?? '';
        return _MarketList(
          children: [
            Text(
              article?.title ?? widget.article.title,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (article == null)
              _LoadMessage(
                status: snapshot.hasError
                    ? GuestLoadStatus.unavailable
                    : GuestLoadStatus.loading,
                failure: '资讯详情暂不可用',
                retry: () => setState(_load),
              )
            else if (content.isNotEmpty)
              SelectableText(content)
            else
              Text(article.summary.isEmpty ? '暂无正文' : article.summary),
          ],
        );
      },
    ),
  );
}

class _LoadMessage extends StatelessWidget {
  const _LoadMessage({
    required this.status,
    this.empty,
    this.failure,
    this.retry,
  });

  final GuestLoadStatus status;
  final String? empty;
  final String? failure;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => switch (status) {
    GuestLoadStatus.idle => const SizedBox.shrink(),
    GuestLoadStatus.loading => const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: LinearProgressIndicator(),
    ),
    GuestLoadStatus.ready => Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Text(empty ?? ''),
    ),
    GuestLoadStatus.unavailable => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(failure ?? '暂不可用'),
      trailing: retry == null
          ? null
          : TextButton(onPressed: retry, child: const Text('重试')),
    ),
  };
}
