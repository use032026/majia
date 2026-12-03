import 'dart:convert';
import 'package:flutter/material.dart';
import '../widgets/article_view.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/app_scope.dart';
import '../widgets/s86_widgets.dart';
import 'configured_page.dart';
import 'external_page.dart';

class DiscoveryPage extends StatefulWidget {
  const DiscoveryPage({
    super.key,
    this.page,
    this.initialTabIndex,
    this.pageTabToken,
    this.showNavigation = true,
    this.configurationIndex,
  });
  final Map<String, dynamic>? page;
  final int? initialTabIndex;
  final Object? pageTabToken;
  final bool showNavigation;
  final int? configurationIndex;
  @override
  State<DiscoveryPage> createState() => _DiscoveryPageState();
}

class _DiscoveryPageState extends State<DiscoveryPage> {
  int _selected = 0;
  Object? _lastPage;
  int? _lastRequestedTab;
  bool _monthView = false;
  bool _monthCollapsed = false;
  bool _showBackTop = false;
  final _scroll = ScrollController();
  (int, int)? _calendarWindow;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final visible = _scroll.offset >= 200;
      if (visible != _showBackTop) setState(() => _showBackTop = visible);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    if (index == _selected) return;
    setState(() => _selected = index);
    _syncContent();
  }

  int _generation = 0;
  int _offset = 0;
  int _newsZone = 8;
  bool _busy = true;
  bool _loadingMore = false;
  bool _finished = false;
  String? _error;
  String? _language;
  Object? _ownerState;
  int _ownerGeneration = -1;
  (String, String, String)? _contentSource;
  DateTime _date = DateTime.now();
  List<Map<String, dynamic>> _items = [];
  Object? get _pageSource {
    final index = widget.configurationIndex;
    if (index == null) return widget.page;
    final entries = AppScope.of(context).tabs;
    final entry = index >= 0 ? entries.elementAtOrNull(index) : null;
    return entry != null && configuredTabPath(entry) == '/tab'
        ? entry['page']
        : null;
  }

  Map<String, dynamic> get _nav {
    final configured = asMap(
      configurationForCurrentCustomer(context, _pageSource),
    );
    return asMap(configured['nav']);
  }

  List<Map<String, dynamic>> get _tabs => asMaps(_nav['tabs']);
  String get _navStyle {
    final nav = _nav;
    return textValue(nav['nav_style'] ?? nav['navStyle']);
  }

  bool get _hasNavigation =>
      _navStyle.startsWith('nav_') || _navStyle.startsWith('tab_nav_');

  Map<String, dynamic> get _currentTab =>
      _tabs.elementAtOrNull(_selected) ?? {};

  String get _route =>
      textValue(_currentTab['router'] ?? asMap(_currentTab['page'])['router']);
  String get _link =>
      textValue(_currentTab['link'] ?? asMap(_currentTab['page'])['link']);
  bool get _flash2 => _matchesFlashRoute(_route.trim(), '/flash2');

  bool _matchesFlashRoute(String route, String prefix) =>
      route == prefix ||
      route.startsWith('$prefix/') ||
      route.startsWith('$prefix?') ||
      route.startsWith('$prefix#');

  String get _kind {
    if (widget.showNavigation && !_hasNavigation) return 'web';
    final route = _route.trim();
    if (route.startsWith('/calendar')) return 'calendar';
    if (_flash2 || _matchesFlashRoute(route, '/flash')) return 'flash';
    if (route.startsWith('/news')) return 'news';
    return 'web';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncContent();
  }

  @override
  void didUpdateWidget(covariant DiscoveryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncContent(
      replaySelection: oldWidget.pageTabToken != widget.pageTabToken,
    );
  }

  void _syncContent({bool replaySelection = false}) {
    final page = _pageSource, requested = widget.initialTabIndex;
    if (replaySelection ||
        !identical(page, _lastPage) ||
        requested != _lastRequestedTab) {
      if (requested != null && requested >= 0 && requested < _tabs.length) {
        _selected = requested;
      }
      _lastPage = page;
      _lastRequestedTab = requested;
    }
    final app = AppScope.of(context);
    final kind = _kind;
    final source = (
      kind,
      kind == 'web'
          ? _route
          : kind == 'flash' && _flash2
          ? '/flash2'
          : '',
      kind == 'web' && _route == '/web' ? _link : '',
    );
    if (_contentSource != source ||
        _language != app.locale ||
        !identical(_ownerState, app) ||
        _ownerGeneration != app.api.sessionGeneration) {
      if (kind == 'calendar' &&
          _contentSource != null &&
          _contentSource!.$1 != 'calendar') {
        _date = DateTime.now();
        _monthView = false;
        _monthCollapsed = false;
      }
      _contentSource = source;
      _language = app.locale;
      _ownerState = app;
      _ownerGeneration = app.api.sessionGeneration;
      _load();
    }
  }

  Future<void> _load({bool more = false, bool keepItems = false}) async {
    if (more && (_busy || _loadingMore || _finished)) return;
    final generation = more ? _generation : ++_generation;
    final kind = _kind;
    final state = AppScope.of(context);
    final sessionGeneration = state.api.sessionGeneration;
    final language = state.locale == 'zh-TW'
        ? 'zh-Hant'
        : kind == 'calendar' && state.locale == 'zh-CN'
        ? 'zh-Hans'
        : state.locale;
    if (!mounted) return;
    setState(() {
      _error = null;
      if (more) {
        _loadingMore = true;
      } else {
        _busy = true;
        _offset = 0;
        _finished = false;
        _loadingMore = false;
        if (!keepItems) {
          _items = [];
          if (_scroll.hasClients) _scroll.jumpTo(0);
        }
      }
    });
    if (kind == 'web') {
      setState(() => _busy = false);
      return;
    }
    try {
      var newsZone = _newsZone;
      if (kind == 'news') {
        final preferences = await SharedPreferences.getInstance();
        newsZone = preferences.getInt('s86.timezone') ?? 8;
        if (!mounted ||
            generation != _generation ||
            !identical(AppScope.of(context), state) ||
            state.api.sessionGeneration != sessionGeneration) {
          return;
        }
      }
      final params = <String, dynamic>{
        'offset': more ? _offset : 0,
        'limit': 20,
        'lang': language,
      };
      if (kind == 'calendar') {
        if (!more) {
          final start = DateTime(_date.year, _date.month, _date.day);
          final nowExclusive =
              DateTime.now().millisecondsSinceEpoch ~/ 1000 + 1;
          final nextDay =
              DateTime(
                _date.year,
                _date.month,
                _date.day + 1,
              ).millisecondsSinceEpoch ~/
              1000;
          _calendarWindow = (
            start.millisecondsSinceEpoch ~/ 1000,
            nextDay < nowExclusive ? nextDay : nowExclusive,
          );
        }
        params.addAll({
          'start_time': _calendarWindow!.$1,
          'end_time': _calendarWindow!.$2,
          'event_type': 'all',
        });
      }
      final result = asMap(
        await state.api.get('/violet/api/content/$kind/list', query: params),
      );
      if (!mounted ||
          generation != _generation ||
          !identical(AppScope.of(context), state) ||
          state.api.sessionGeneration != sessionGeneration) {
        return;
      }
      final rows = asMaps(result['list']);
      setState(() {
        final combined = more ? [..._items, ...rows] : rows;
        if (kind == 'flash') {
          final groups = <String, List<Map<String, dynamic>>>{};
          for (final item in combined) {
            (groups[_formatDate(item['publish_time'])] ??= []).add(item);
          }
          _items = groups.values.expand((group) => group).toList();
        } else {
          _items = combined;
        }
        if (kind == 'news') {
          _newsZone = newsZone;
        }
        _offset = _items.length;
        final count = int.tryParse(textValue(result['count'])) ?? _items.length;
        _finished = rows.length < 20 || _items.length >= count;
      });
    } catch (e) {
      if (mounted &&
          generation == _generation &&
          identical(AppScope.of(context), state) &&
          state.api.sessionGeneration == sessionGeneration) {
        setState(() => _error = '$e');
      }
    } finally {
      if (mounted &&
          generation == _generation &&
          identical(AppScope.of(context), state) &&
          state.api.sessionGeneration == sessionGeneration) {
        setState(() {
          _busy = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.showNavigation && !_hasNavigation) {
      return const SizedBox.shrink();
    }
    final state = AppScope.of(context);
    final t = state.t;
    final flashIndices = _kind == 'flash'
        ? {
            for (final (index, item) in _items.indexed)
              _flashItemKey(item): index,
          }
        : null;
    final background = configuredColor(context, 'var(--color-bg-2)');
    final nav = _nav;
    final activeButtons = configuredNavigationButtons(_currentTab['buttons']);
    final buttons = activeButtons.isNotEmpty
        ? activeButtons
        : configuredNavigationButtons(nav['buttons']);
    return Column(
      children: [
        if (widget.showNavigation && _navStyle.startsWith('nav_'))
          ConfiguredNav(nav: nav)
        else if (widget.showNavigation)
          Container(
            height: 40,
            decoration: BoxDecoration(
              color: configuredColor(context, 'var(--color-bg-card-2)'),
              border: Border(
                bottom: BorderSide(
                  color: configuredColor(context, 'var(--color-border)'),
                  width: .5,
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    itemCount: _tabs.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 22),
                    itemBuilder: (context, index) => InkWell(
                      onTap: () => _selectTab(index),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Text(
                            textValue(_tabs[index]['title']),
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: index == _selected
                                  ? Theme.of(context).colorScheme.onSurface
                                  : configuredColor(
                                      context,
                                      'var(--color-text-3)',
                                    ),
                            ),
                          ),
                          if (index == _selected)
                            Positioned(
                              bottom: 0,
                              child: Container(
                                width: 24,
                                height: 2,
                                decoration: BoxDecoration(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                for (final button in buttons)
                  ConfiguredNavAction(
                    item: button,
                    tabNavigation: true,
                    compact: true,
                  ),
                if (buttons.isNotEmpty) const SizedBox(width: 10),
              ],
            ),
          ),
        Expanded(
          child: _kind == 'web'
              ? _webContent()
              : Stack(
                  children: [
                    ColoredBox(
                      color:
                          _kind == 'calendar' || (_kind == 'flash' && !_flash2)
                          ? background
                          : Theme.of(context).scaffoldBackgroundColor,
                      child: _contentList(
                        NotificationListener<ScrollNotification>(
                          onNotification: (notice) {
                            if (notice.metrics.extentAfter < 240 &&
                                !_finished &&
                                _error == null) {
                              _load(more: true);
                            }
                            return false;
                          },
                          child: ListView.builder(
                            controller: _scroll,
                            padding: _kind == 'calendar'
                                ? const EdgeInsets.only(bottom: 32)
                                : EdgeInsets.zero,
                            findChildIndexCallback: flashIndices == null
                                ? null
                                : (key) => flashIndices[key],
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemCount:
                                _items.length +
                                1 +
                                (_kind == 'calendar' ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (_kind == 'calendar') {
                                if (index == 0) return _calendarHeader(context);
                                index--;
                              }
                              if (index == _items.length) {
                                if (_busy && _items.isEmpty) {
                                  return const SizedBox(
                                    height: 220,
                                    child: LoadingView(),
                                  );
                                }
                                if (_error != null) {
                                  return ErrorView(
                                    message: _error!,
                                    onRetry: () => _load(
                                      more: _offset > 0,
                                      keepItems: _items.isNotEmpty,
                                    ),
                                  );
                                }
                                if (_items.isEmpty) {
                                  if (_kind == 'news' ||
                                      _kind == 'flash' && !_flash2) {
                                    return const SizedBox.shrink();
                                  }
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 120),
                                    child: Column(
                                      children: [
                                        const S86Image(
                                          'assets/images/common/empty.png',
                                          width: 120,
                                          height: 120,
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          t('noData'),
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: configuredColor(
                                              context,
                                              'var(--color-text-3)',
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }
                                if (_kind == 'calendar' && !_loadingMore) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Center(
                                    child: _loadingMore
                                        ? const CircularProgressIndicator(
                                            strokeWidth: 2,
                                          )
                                        : Text(
                                            _finished ? t('no_more') : '',
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodySmall,
                                          ),
                                  ),
                                );
                              }
                              return switch (_kind) {
                                'calendar' => _calendarItem(
                                  context,
                                  _items[index],
                                ),
                                'flash' => _flashItem(
                                  context,
                                  _items[index],
                                  index,
                                ),
                                _ => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 15,
                                  ),
                                  child: _newsItem(
                                    context,
                                    _items[index],
                                    index,
                                  ),
                                ),
                              };
                            },
                          ),
                        ),
                      ),
                    ),
                    if (_showBackTop && (_kind != 'flash' || _flash2))
                      Positioned(
                        right: 20,
                        bottom: 36,
                        child: Material(
                          color: configuredColor(
                            context,
                            'var(--color-bg-card-2)',
                          ),
                          shape: CircleBorder(
                            side: BorderSide(
                              color: Theme.of(context).dividerColor,
                              width: .5,
                            ),
                          ),
                          elevation: 2,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              if (MediaQuery.disableAnimationsOf(context)) {
                                _scroll.jumpTo(0);
                              } else {
                                _scroll.animateTo(
                                  0,
                                  duration: const Duration(milliseconds: 250),
                                  curve: Curves.easeOut,
                                );
                              }
                            },
                            child: SizedBox(
                              width: 32,
                              height: 32,
                              child: Icon(
                                Icons.vertical_align_top,
                                size: 14,
                                semanticLabel: t('top'),
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _contentList(Widget list) => _kind == 'flash'
      ? list
      : RefreshIndicator(onRefresh: () => _load(keepItems: true), child: list);

  Widget _webContent() {
    final cards = asMaps(asMap(_currentTab['page'])['cards']);
    if (_route.trim().isEmpty && cards.isNotEmpty) {
      return ConfiguredPage(
        key: ValueKey(_selected),
        page: asMap(_currentTab['page']),
        showNavigation: false,
        preferRootCards: true,
      );
    }
    var link = _route == '/web' ? _link : '';
    if (link.isEmpty) {
      final path = switch (_route) {
        '/davmu' => '/davmu/documentary/home',
        '/davmu/documentary/statement' => '/davmu/documentary/statement',
        '/davmu/documentary/plan' => '/davmu/exam',
        _ => _route,
      };
      final uri = Uri.tryParse(path);
      if (uri?.hasAuthority == true) {
        link = path;
      } else if (path.isNotEmpty) {
        final root = AppScope.of(context).h5BaseUrl.replaceFirst(
          RegExp(r'/polymer/?$', caseSensitive: false),
          '',
        );
        link = '$root${path.startsWith('/') ? '' : '/'}$path';
      }
    }
    return link.isEmpty
        ? const SizedBox.shrink()
        : ExternalPage(
            key: ValueKey(link),
            url: link,
            title: textValue(_currentTab['title']),
            embedded: true,
            isChild: true,
          );
  }

  Widget _calendarHeader(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final first = DateTime(_date.year, _date.month, 1);
    final monday = _date.day - _date.weekday + 1;
    final monthStart = 2 - first.weekday;
    final daysInMonth = DateTime(_date.year, _date.month + 1, 0).day;
    final cellCount = ((first.weekday - 1 + daysInMonth) / 7).ceil() * 7;
    final showWholeMonth = _monthView && !_monthCollapsed;
    final days = List.generate(
      showWholeMonth ? cellCount : 7,
      (index) => DateTime(
        _date.year,
        _date.month,
        (showWholeMonth ? monthStart : monday) + index,
      ),
    );
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      padding: EdgeInsets.only(top: 16, bottom: _monthView ? 8 : 21),
      margin: const EdgeInsets.only(bottom: 6),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 27),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    DateFormat(
                      _monthView ? 'yyyy-MM-dd' : 'MM-dd',
                    ).format(_date),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xfff6f7f7),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final month in [false, true])
                        InkWell(
                          onTap: () => setState(() => _monthView = month),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: _monthView == month
                                  ? Colors.white
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: Text(
                              AppScope.of(context).t(month ? 'month' : 'week'),
                              style: TextStyle(
                                fontSize: 12,
                                height: 1,
                                color: _monthView == month
                                    ? Theme.of(context).colorScheme.primary
                                    : const Color(0xffa9b1bb),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Row(
            children: [
              for (final weekday in const ['一', '二', '三', '四', '五', '六', '日'])
                Expanded(
                  child: Center(
                    child: Text(
                      weekday,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1,
                        color: configuredColor(context, 'var(--color-text-3)'),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          for (var row = 0; row < days.length ~/ 7; row++)
            Padding(
              padding: EdgeInsets.symmetric(vertical: _monthView ? 4 : 0),
              child: Row(
                children: [
                  for (final day in days.skip(row * 7).take(7))
                    Expanded(child: Center(child: _calendarDay(day, today))),
                ],
              ),
            ),
          if (_monthView) ...[
            const SizedBox(height: 10),
            InkWell(
              key: const ValueKey('calendar-month-collapse'),
              onTap: () => setState(() => _monthCollapsed = !_monthCollapsed),
              child: Container(
                height: 4,
                width: 56,
                decoration: BoxDecoration(
                  color: const Color(0xfff6f7f7),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _calendarDay(DateTime day, DateTime today) {
    final blank = _monthView && day.month != _date.month;
    final future = day.isAfter(today);
    final selected = DateUtils.isSameDay(day, _date);
    return InkWell(
      key: ValueKey('calendar-day-${DateFormat('yyyy-MM-dd').format(day)}'),
      onTap: blank || future
          ? null
          : () {
              setState(() => _date = day);
              _load();
            },
      child: Container(
        width: 24,
        height: 24,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: !blank && selected
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          blank ? '' : '${day.day}',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            height: 1,
            color: future
                ? configuredColor(context, 'var(--color-text-3)')
                : selected
                ? Colors.white
                : DateUtils.isSameDay(day, today)
                ? Theme.of(context).colorScheme.primary
                : null,
          ),
        ),
      ),
    );
  }

  Widget _newsItem(BuildContext context, Map<String, dynamic> item, int index) {
    final picture = textValue(item['pic_url']);
    final publishTime = _newsTime(item['publish_time'], _newsZone);
    return InkWell(
      onTap: () {
        final id = num.tryParse(textValue(item['id']));
        final target = id == null || !id.isFinite || id == 0
            ? '$index'
            : id == id.truncateToDouble()
            ? '${id.toInt()}'
            : '$id';
        Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => NewsDetailPage(id: target)),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: configuredColor(context, 'var(--color-bg-2)'),
            ),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: picture.isEmpty ? 0 : 70,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        textValue(item['title']),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, height: 1.2),
                      ),
                      const SizedBox(height: 6),
                      if (publishTime.isNotEmpty)
                        Text(
                          publishTime,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xffa9b1bb),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (picture.isNotEmpty) ...[
                const SizedBox(width: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: S86Image(
                    picture,
                    width: constraints.maxWidth * .3,
                    height: 70,
                    fit: BoxFit.cover,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _flashItem(
    BuildContext context,
    Map<String, dynamic> item,
    int index,
  ) {
    final date = _formatDate(item['publish_time']);
    final showDate =
        index == 0 || _formatDate(_items[index - 1]['publish_time']) != date;
    final lastInGroup =
        index == _items.length - 1 ||
        _formatDate(_items[index + 1]['publish_time']) != date;
    final important = item['is_important'] == true || item['is_important'] == 1;
    final display = [item['display_text'], item['title'], item['content']]
        .map(textValue)
        .firstWhere((value) => value.trim().isNotEmpty, orElse: () => '');
    final content = textValue(item['content']).trim();
    final today = date == DateFormat('yyyy-MM-dd').format(DateTime.now());
    final background = Theme.of(context).scaffoldBackgroundColor;
    return Container(
      key: _flashItemKey(item),
      color: background,
      margin: EdgeInsets.only(bottom: lastInGroup && !_flash2 ? 6 : 0),
      padding: EdgeInsets.fromLTRB(
        _flash2 ? 13 : 14,
        0,
        18,
        lastInGroup ? 23 : 0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showDate)
            SizedBox(
              height: _flash2 ? 58 : 62,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      today
                          ? AppScope.of(context).t('program_today')
                          : date.length >= 10
                          ? date.substring(5)
                          : date,
                      style: TextStyle(
                        fontSize: _flash2 ? 18 : 20,
                        fontWeight: _flash2 ? FontWeight.w700 : FontWeight.w500,
                        height: _flash2 ? 26 / 18 : 1.5,
                        letterSpacing: 0,
                      ),
                    ),
                  ),
                  if (today)
                    SizedBox.square(
                      dimension: 32,
                      child: IconButton(
                        tooltip: AppScope.of(context).t('refresh'),
                        padding: EdgeInsets.zero,
                        alignment: _flash2
                            ? Alignment.center
                            : Alignment.centerRight,
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          minimumSize: Size.zero,
                        ),
                        onPressed: _busy ? null : () => _load(keepItems: true),
                        icon: _busy && !MediaQuery.disableAnimationsOf(context)
                            ? SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.5,
                                  color: configuredColor(
                                    context,
                                    'var(--color-text-3)',
                                  ),
                                ),
                              )
                            : Icon(
                                Icons.replay,
                                size: 16,
                                color: configuredColor(
                                  context,
                                  'var(--color-text-3)',
                                ),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          Stack(
            children: [
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                width: _flash2 ? 20 : 10,
                child: Column(
                  children: [
                    SizedBox(height: _flash2 ? 7 : 4),
                    Container(
                      width: _flash2 ? 6 : 9,
                      height: _flash2 ? 6 : 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _flash2
                            ? important
                                  ? Theme.of(context).colorScheme.error
                                  : configuredColor(
                                      context,
                                      'var(--color-text-3)',
                                    )
                            : Colors.white,
                        border: _flash2
                            ? null
                            : Border.all(
                                color: important
                                    ? Theme.of(context).colorScheme.error
                                    : Theme.of(context).colorScheme.primary,
                                width: 2.1,
                              ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: lastInGroup ? 6 : 0),
                        child: CustomPaint(
                          painter: _TimelinePainter(
                            configuredColor(context, 'var(--color-border)'),
                          ),
                          child: const SizedBox(width: 1),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.only(left: _flash2 ? 28 : 22),
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: lastInGroup
                        ? 0
                        : _flash2
                        ? 14
                        : 15,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _formatTime(item['publish_time'], timeOnly: true),
                        style: TextStyle(
                          fontSize: _flash2 ? 14 : 12,
                          color: configuredColor(
                            context,
                            'var(--color-text-3)',
                          ),
                          height: _flash2 ? 20 / 14 : 1.5,
                          letterSpacing: 0,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _plainText(display),
                        style: TextStyle(
                          fontSize: _flash2 ? 16 : 14,
                          height: _flash2 ? 1.5 : 1.2,
                          letterSpacing: 0,
                          fontWeight: important
                              ? FontWeight.w600
                              : _flash2
                              ? FontWeight.w500
                              : FontWeight.w400,
                        ),
                      ),
                      if (content.isNotEmpty && content != display.trim()) ...[
                        const SizedBox(height: 4),
                        _ExpandableText(
                          _plainText(content),
                          showChevron: _flash2,
                          fontSize: _flash2 ? 14 : 12,
                          lineHeight: _flash2
                              ? 20 / 14
                              : [
                                  'zh-CN',
                                  'zh-TW',
                                ].contains(AppScope.of(context).locale)
                              ? 1.4
                              : 1.2,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _calendarItem(
    BuildContext context,
    Map<String, dynamic> item,
  ) => Container(
    margin: const EdgeInsets.only(bottom: 1),
    color: Theme.of(context).scaffoldBackgroundColor,
    padding: const EdgeInsets.fromLTRB(14, 20, 14, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              _formatTime(item['event_time'], timeOnly: true),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 12,
                color: configuredColor(context, 'var(--color-text-2)'),
              ),
            ),
            const SizedBox(width: 12),
            if (textValue(item['country_flag']).isNotEmpty) ...[
              S86Image(
                textValue(item['country_flag']),
                width: 25,
                height: 20,
                fit: BoxFit.contain,
              ),
              const SizedBox(width: 12),
            ],
            for (var i = 0; i < 5; i++)
              Padding(
                padding: const EdgeInsets.only(right: 1.7),
                child: S86Image(
                  'assets/images/calendar/start_${i < (int.tryParse(textValue(item['importance'])) ?? 0).clamp(0, 5) ? 'active' : 'normal'}.png',
                  width: 12,
                  height: 12,
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 43),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 5),
              Text(
                textValue(item['title']),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 20,
                runSpacing: 6,
                children: [
                  for (final key in ['previous', 'forecast', 'actual'])
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${AppScope.of(context).t('${key}_value')}  ',
                            style: TextStyle(
                              color: configuredColor(
                                context,
                                'var(--color-text-2)',
                              ),
                            ),
                          ),
                          TextSpan(
                            text: textValue(item[key]).isEmpty
                                ? '--'
                                : textValue(item[key]),
                          ),
                        ],
                      ),
                      style: const TextStyle(fontSize: 12),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ExpandableText extends StatefulWidget {
  const _ExpandableText(
    this.text, {
    required this.showChevron,
    this.fontSize = 12,
    this.lineHeight = 1.4,
  });
  final String text;
  final bool showChevron;
  final double fontSize, lineHeight;
  @override
  State<_ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<_ExpandableText> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
        fontSize: widget.fontSize,
        height: widget.lineHeight,
        color: configuredColor(context, 'var(--color-text-3)'),
      );
      final painter = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        maxLines: 3,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final expandable = painter.didExceedMaxLines;
      painter.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.text,
            maxLines: _expanded ? null : 3,
            overflow: _expanded ? null : TextOverflow.ellipsis,
            style: style,
          ),
          if (expandable)
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      AppScope.of(context).t(_expanded ? 'pack_up' : 'expand'),
                      style: style,
                    ),
                    if (widget.showChevron)
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        size: 14,
                        color: style.color,
                      ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _TimelinePainter extends CustomPainter {
  const _TimelinePainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double y = 0; y < size.height; y += 5) {
      canvas.drawLine(
        Offset(size.width / 2, y),
        Offset(size.width / 2, (y + 3).clamp(0, size.height)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter oldDelegate) =>
      color != oldDelegate.color;
}

String _newsTime(
  dynamic value,
  int zone, {
  String format = 'yyyy-MM-dd HH:mm',
}) {
  final raw = num.tryParse(textValue(value));
  if (raw == null || !raw.isFinite || raw <= 0) return '';
  final milliseconds = raw > 1000000000000
      ? (raw / 1000).floor() * 1000
      : (raw * 1000).toInt();
  return DateFormat(format).format(
    DateTime.fromMillisecondsSinceEpoch(
      milliseconds,
      isUtc: true,
    ).add(Duration(hours: zone)),
  );
}

Key _flashItemKey(Map<String, dynamic> item) {
  final id = textValue(item['id']);
  return id.isEmpty
      ? ObjectKey(item)
      : ValueKey('flash-${_formatDate(item['publish_time'])}-$id');
}

String _formatDate(dynamic value) {
  final timestamp = num.tryParse(textValue(value));
  if (timestamp == null) return '';
  return DateFormat(
    'yyyy-MM-dd',
  ).format(DateTime.fromMillisecondsSinceEpoch((timestamp * 1000).round()));
}

String _formatTime(dynamic value, {bool timeOnly = false}) {
  final timestamp = num.tryParse(textValue(value));
  if (timestamp == null) return textValue(value);
  return DateFormat(
    timeOnly ? 'HH:mm' : 'MM-dd HH:mm',
  ).format(DateTime.fromMillisecondsSinceEpoch((timestamp * 1000).round()));
}

String _plainText(String html) => html
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .trim();

class NewsDetailPage extends StatefulWidget {
  const NewsDetailPage({super.key, required this.id});
  final String id;
  @override
  State<NewsDetailPage> createState() => _NewsDetailPageState();
}

class _NewsDetailPageState extends State<NewsDetailPage> {
  Map<String, dynamic>? _data;
  String? _error;
  String? _requestOwner;
  Object? _appOwner;
  int _generation = 0, _zone = 8;
  bool _loading = true;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    final owner = '${widget.id}:${app.locale}:${app.api.sessionGeneration}';
    if (_requestOwner != owner || !identical(_appOwner, app)) {
      _requestOwner = owner;
      _appOwner = app;
      _load();
    }
  }

  @override
  void didUpdateWidget(covariant NewsDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _requestOwner = null;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _error = null;
      _data = null;
      _loading = true;
    });
    if (widget.id.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    final state = AppScope.of(context);
    final sessionGeneration = state.api.sessionGeneration;
    final language = state.locale == 'zh-TW' ? 'zh-Hant' : state.locale;
    try {
      final preferences = await SharedPreferences.getInstance();
      final zone = preferences.getInt('s86.timezone') ?? 8;
      if (!mounted ||
          generation != _generation ||
          !identical(AppScope.of(context), state) ||
          state.api.sessionGeneration != sessionGeneration) {
        return;
      }
      final data = asMap(
        await state.api.get(
          '/violet/api/content/news/${Uri.encodeComponent(widget.id)}',
          query: {'lang': language},
        ),
      );
      if (!mounted ||
          generation != _generation ||
          !identical(AppScope.of(context), state) ||
          state.api.sessionGeneration != sessionGeneration) {
        return;
      }
      setState(() {
        _zone = zone;
        _data = data.isEmpty ? null : data;
      });
    } catch (e) {
      if (mounted &&
          generation == _generation &&
          identical(AppScope.of(context), state) &&
          state.api.sessionGeneration == sessionGeneration) {
        setState(() => _error = '$e');
      }
    } finally {
      if (mounted &&
          generation == _generation &&
          identical(AppScope.of(context), state) &&
          state.api.sessionGeneration == sessionGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  String _published() =>
      _newsTime(_data?['publish_time'], _zone, format: 'MM-dd HH:mm:ss');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      toolbarHeight: configuredNavigationHeight(context),
      leadingWidth: 54,
      leading: IconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () => Navigator.maybePop(context),
        icon: S86Image(
          Theme.of(context).brightness == Brightness.dark
              ? 'assets/images/navBar/back_white.png'
              : 'assets/images/navBar/back_black.png',
          width: 24,
          height: 24,
        ),
      ),
    ),
    body: SafeArea(
      top: false,
      child: _error != null
          ? ErrorView(message: _error!, onRetry: _load)
          : _loading
          ? const LoadingView()
          : _data == null
          ? const SizedBox.shrink()
          : Column(
              children: [
                Expanded(
                  child: S86ArticleView(
                    title: textValue(_data!['title']),
                    metadata:
                        '<span>${const HtmlEscape().convert(_published())}</span><span>${const HtmlEscape().convert('${AppScope.of(context).t('works_views')}： ${_data!['view_count'] ?? 0}')}</span>',
                    html: textValue(_data!['content']),
                    fallback: ListView(
                      padding: const EdgeInsets.fromLTRB(15, 12, 15, 16),
                      children: [
                        SelectableText(
                          textValue(_data!['title']),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _published(),
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).textTheme.bodySmall?.color,
                              ),
                            ),
                            Text(
                              '${AppScope.of(context).t('works_views')}： ${_data!['view_count'] ?? 0}',
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).textTheme.bodySmall?.color,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        ..._article(context, textValue(_data!['content'])),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(15, 8, 15, 16),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: configuredColor(context, 'var(--color-bg-card)'),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Text(
                        AppScope.of(context).t('news_detail_disclaimer'),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: Theme.of(context).textTheme.bodySmall?.color,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    ),
  );
  List<Widget> _article(BuildContext context, String html) {
    final imagePattern = RegExp(
      r'''<img[^>]+src=["']([^"']+)["'][^>]*>''',
      caseSensitive: false,
    );
    final result = <Widget>[];
    var last = 0;
    for (final image in imagePattern.allMatches(html)) {
      final text = _plainText(html.substring(last, image.start));
      if (text.isNotEmpty) {
        result.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: SelectableText(
              text,
              style: const TextStyle(fontSize: 14, height: 1.6),
            ),
          ),
        );
      }
      result.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: S86Image(image.group(1)!, fit: BoxFit.fitWidth),
          ),
        ),
      );
      last = image.end;
    }
    final tail = _plainText(html.substring(last));
    if (tail.isNotEmpty) {
      result.add(
        SelectableText(tail, style: const TextStyle(fontSize: 14, height: 1.6)),
      );
    }
    return result;
  }
}
