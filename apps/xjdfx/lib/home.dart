import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'model.dart';
import 'store.dart';
import 'ui.dart';
import 'detail.dart';
import 'editor.dart';
import 'settings.dart';
import 'welcome.dart';
part 'directory.dart';

enum _Scope { all, today, overdue, archived }

class Home extends StatefulWidget {
  const Home({super.key, required this.store});
  final Store store;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int index = 0, revision = 0;
  int? filter;
  _Scope initialScope = _Scope.all;
  bool search = false;
  Timer? clock;
  late final AppLifecycleListener lifecycle;
  Store get store => widget.store;
  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: _refreshClock);
    _scheduleClock();
  }

  void _scheduleClock() {
    final now = DateTime.now();
    final untilNextMinute = Duration(
      seconds: 60 - now.second,
      milliseconds: -now.millisecond,
    );
    clock?.cancel();
    clock = Timer(untilNextMinute, _refreshClock);
  }

  void _refreshClock() {
    if (index != 2) setState(() {});
    _scheduleClock();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    clock?.cancel();
    super.dispose();
  }

  void records({int? status, bool focus = false, _Scope scope = _Scope.all}) =>
      setState(() {
        index = 1;
        filter = status;
        initialScope = scope;
        search = focus;
        revision++;
      });
  String l(String z, String e) => tr(context, z, e);
  Future<void> create({bool resume = false}) async {
    final row = await editTicket(context, store, resume: resume);
    if (row != null && mounted)
      await push(context, DetailPage(store: store, id: row.s('id')));
  }

  @override
  Widget build(BuildContext c) => ListenableBuilder(
    listenable: store,
    builder: (c, _) {
      final showAction = index != 2;
      return Scaffold(
        body: SafeArea(
          bottom: false,
          child: centered(switch (index) {
            0 => desk(),
            1 => _Records(
              key: ValueKey(revision),
              store: store,
              initial: filter,
              initialScope: initialScope,
              focus: search,
            ),
            _ => SettingsPage(store: store),
          }),
        ),
        bottomNavigationBar: Material(
          color: Theme.of(c).colorScheme.surface,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showAction)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 714),
                    child: primary(
                      l('新建接机单', 'New ticket'),
                      () => create(),
                      icon: Icons.add_rounded,
                      key: const Key('new-ticket'),
                    ),
                  ),
                ),
              NavigationBar(
                selectedIndex: index,
                onDestinationSelected: (value) {
                  if (value == 1) {
                    records();
                  } else {
                    setState(() => index = value);
                  }
                },
                destinations: [
                  NavigationDestination(
                    icon: const Icon(Icons.space_dashboard_outlined),
                    selectedIcon: const Icon(Icons.space_dashboard_rounded),
                    label: l('工作台', 'Desk'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.folder_open_rounded),
                    selectedIcon: const Icon(Icons.folder_rounded),
                    label: l('记录', 'Records'),
                  ),
                  NavigationDestination(
                    icon: const Icon(Icons.settings_outlined),
                    selectedIcon: const Icon(Icons.settings_rounded),
                    label: l('设置', 'Settings'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  Widget desk() {
    final colors = Theme.of(context).colorScheme;
    final shop = store.settings.s('shop');
    final today = DateTime.now();
    final counts = store.counts(at: today);
    final recent = store.find(archived: false, limit: 8);
    final draft = store.draft;
    final late = store.find(late: true, sort: 'due', limit: 3);
    final empty = recent.isEmpty;
    return ListView(
      key: const PageStorageKey('desk'),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    DateFormat(
                      l('M月d日  EEEE', 'EEEE, MMM d'),
                      l('zh', 'en'),
                    ).format(today),
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    shop.isEmpty ? 'XJDFX' : shop,
                    style: const TextStyle(
                      fontSize: 31,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.8,
                    ),
                  ),
                ],
              ),
            ),
            IconButton.filledTonal(
              tooltip: l('搜索工单', 'Search tickets'),
              style: IconButton.styleFrom(
                backgroundColor: colors.surface,
                foregroundColor: colors.onSurface,
                minimumSize: const Size.square(48),
              ),
              onPressed: () => records(focus: true),
              icon: const Icon(Icons.search_rounded, size: 26),
            ),
          ],
        ),
        if (draft != null) ...[
          const SizedBox(height: 14),
          panel(context, [
            ListTile(
              leading: Icon(Icons.edit_note_rounded, color: colors.primary),
              title: Text(l('继续填写草稿', 'Continue draft')),
              subtitle: Text(
                [
                  deviceName(context, draft),
                  draft.s('problem'),
                ].where((s) => s.isNotEmpty).join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => create(resume: true),
            ),
          ], padding: 0),
        ],
        if (empty) ...[
          SizedBox(height: MediaQuery.sizeOf(context).height * .07),
          const TicketArt(size: 196),
          const SizedBox(height: 14),
          Text(
            draft != null
                ? l('草稿已保存在本机', 'Draft saved on this device')
                : l('还没有工单', 'No active tickets'),
            style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          Text(
            draft != null
                ? l('点击上方草稿继续接机。', 'Tap your draft to continue intake.')
                : l(
                    '选好设备类型，写下故障现象\n就能创建第一张接机单。',
                    'Choose a device and describe the issue\nto start your first ticket.',
                  ),
            textAlign: TextAlign.center,
            style: TextStyle(
              height: 1.6,
              color: colors.onSurfaceVariant,
              fontSize: 15,
            ),
          ),
        ] else ...[
          const SizedBox(height: 16),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: const LinearGradient(
                colors: [Color(0xff315ff3), Color(0xff193fc4)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l('待处理工单', 'Open tickets'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      TextButton.icon(
                        onPressed: () => records(scope: _Scope.today),
                        icon: const Icon(Icons.today_rounded, size: 18),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        label: Text(
                          '${l("今日到期", "Due today")} ${counts[Store.dueTodayCount]}',
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => records(scope: _Scope.overdue),
                        icon: const Icon(Icons.schedule_rounded, size: 18),
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xffffde9f),
                        ),
                        label: Text(
                          '${l("逾期", "Overdue")} ${counts[Store.overdueCount]}',
                        ),
                      ),
                    ],
                  ),
                  const Divider(color: Color(0x33ffffff)),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (c, b) {
                      final cols =
                          b.maxWidth < 360 ||
                              MediaQuery.textScalerOf(c).scale(14) > 17
                          ? 2
                          : 4;
                      return Wrap(
                        runSpacing: 12,
                        children: [
                          for (final i in [2, 3, 4, 5])
                            SizedBox(
                              width: b.maxWidth / cols,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => records(status: i),
                                child: Semantics(
                                  button: true,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${counts[i]}',
                                        style: const TextStyle(
                                          fontSize: 28,
                                          fontWeight: FontWeight.bold,
                                          height: 1.2,
                                          color: Colors.white,
                                        ),
                                      ),
                                      Text(
                                        statusName(c, i),
                                        style: const TextStyle(
                                          color: Color(0xffedf2ff),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          if (late.isNotEmpty) ...[
            heading(l('优先跟进', 'Needs attention')),
            for (final t in late) _ticket(context, store, t),
          ],
          Row(
            children: [
              Expanded(child: heading(l('最近更新', 'Recent updates'))),
              TextButton(onPressed: records, child: Text(l('查看全部', 'See all'))),
            ],
          ),
          for (final t in recent) _ticket(context, store, t),
        ],
      ],
    );
  }
}

Widget _ticket(BuildContext c, Store store, RowData t, {bool showDue = false}) {
  final colors = Theme.of(c).colorScheme;
  final late = overdue(t);
  final archived = t.flag('archived');
  final stamp = [
    if (archived) tr(c, '已归档', 'Archived'),
    if (late)
      '${tr(c, "已逾期", "Overdue")} · ${dateLabel(t.s("expectedAt"), time: true)}'
    else if (showDue)
      t.s('expectedAt').isEmpty
          ? tr(c, '未设预计时间', 'No due date')
          : '${tr(c, "预计完成", "Due")} · ${dateLabel(t.s("expectedAt"), time: true)}'
    else if (!archived)
      dateLabel(t.s('updatedAt'), time: true),
  ].join(' · ');
  final owner = [
    t.s('customer'),
    displayPhone(store, t),
  ].where((x) => x.isNotEmpty).join(' · ');
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      borderRadius: BorderRadius.circular(18),
      color: colors.surface,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => push(c, DetailPage(store: store, id: t.s('id'))),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '#${t.s("number")}',
                    style: TextStyle(
                      fontSize: 13,
                      letterSpacing: .4,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  badge(c, t),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                deviceName(c, t),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                t.s('problem'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              if (owner.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(owner, style: const TextStyle(fontSize: 14)),
              ],
              const SizedBox(height: 10),
              const Divider(),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 4,
                children: [
                  Text(
                    stamp,
                    style: TextStyle(
                      fontSize: 13,
                      color: late ? colors.error : colors.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    money(total(t)),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Records extends StatefulWidget {
  const _Records({
    super.key,
    required this.store,
    this.initial,
    required this.initialScope,
    this.focus = false,
  });
  final Store store;
  final int? initial;
  final _Scope initialScope;
  final bool focus;
  @override
  State<_Records> createState() => _RecordsState();
}

class _RecordsState extends State<_Records> {
  final _inputs = List.generate(3, (_) => TextEditingController());
  TextEditingController get input => _inputs[tab];
  Store get store => widget.store;
  int tab = 0, limit = 50;
  late int? status = widget.initial;
  late _Scope scope = widget.initialScope;
  String? type;
  DateTime? start, end;
  String sort = 'updated';
  String l(String z, String e) => tr(context, z, e);
  @override
  void dispose() {
    for (final controller in _inputs) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get filtering =>
      status != null ||
      scope != _Scope.all ||
      type != null ||
      start != null ||
      end != null ||
      sort != 'updated';
  void clearSearch() {
    setState(() {
      input.clear();
      limit = 50;
    });
  }

  void resetFilters({bool clearQuery = false}) {
    setState(() {
      if (clearQuery) input.clear();
      limit = 50;
      status = null;
      scope = _Scope.all;
      type = null;
      start = null;
      end = null;
      sort = 'updated';
    });
  }

  Widget chip(String label, VoidCallback fn, bool active) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ActionChip(
      label: Text(label),
      avatar: Icon(
        Icons.expand_more,
        size: 17,
        color: active ? Theme.of(context).colorScheme.primary : null,
      ),
      onPressed: fn,
      backgroundColor: active
          ? Theme.of(context).colorScheme.primary.withValues(alpha: .13)
          : Theme.of(context).colorScheme.surface,
    ),
  );
  Widget filters() {
    final sorts = {
      'updated': l('最近更新', 'Updated'),
      'newest': l('最新接机', 'Newest'),
      'oldest': l('最早接机', 'Oldest'),
      'due': l('预计完成', 'Due date'),
    };
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          if (filtering)
            IconButton(
              tooltip: l('重置筛选', 'Reset filters'),
              onPressed: resetFilters,
              icon: const Icon(Icons.filter_alt_off_outlined),
            ),
          for (final (value, label) in [
            (_Scope.today, l('今日到期', 'Due today')),
            (_Scope.overdue, l('仅逾期', 'Overdue')),
            (_Scope.archived, l('已归档', 'Archived')),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilterChip(
                label: Text(label),
                selected: scope == value,
                onSelected: (selected) => setState(() {
                  scope = selected ? value : _Scope.all;
                  limit = 50;
                }),
              ),
            ),
          chip(
            status == null ? l('状态', 'Status') : statusName(context, status!),
            () async {
              final v = await choose(context, l('状态', 'Status'), {
                'all': l('全部', 'All'),
                for (var i = 0; i < 8; i++) '$i': statusName(context, i),
              });
              if (mounted && v != null)
                setState(() => status = int.tryParse(v));
            },
            status != null,
          ),
          chip(
            type == null ? l('设备', 'Device') : typeName(context, type!),
            () async {
              final v = await choose(context, l('设备类型', 'Device type'), {
                '': l('全部', 'All'),
                for (final k in [
                  'phone',
                  'tablet',
                  'computer',
                  'other',
                  ...templates(store, 'type'),
                ])
                  k: typeName(context, k),
              });
              if (mounted && v != null)
                setState(() => type = v.isEmpty ? null : v);
            },
            type != null,
          ),
          chip(
            start == null
                ? l('接机日期', 'Date')
                : '${dateLabel(start!.toIso8601String())} – ${dateLabel(end!.toIso8601String())}',
            () async {
              final a = await pickDate(
                context,
                initial: start ?? DateTime.now(),
              );
              if (!mounted || a == null) return;
              final b = await pickDate(context, initial: end ?? a);
              if (mounted && b != null)
                setState(() {
                  start = a.isBefore(b) ? a : b;
                  end = a.isBefore(b) ? b : a;
                });
            },
            start != null,
          ),
          chip(sorts[sort]!, () async {
            final v = await choose(context, l('排序', 'Sort'), sorts);
            if (v != null && mounted) setState(() => sort = v);
          }, sort != 'updated'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final titles = [l('工单', 'Tickets'), l('客户', 'Clients'), l('设备', 'Devices')];
    final kind = tab == 1 ? 'customer' : 'device';
    final q = input.text.trim().toLowerCase();
    final rows = tab == 0
        ? store.find(
            search: q,
            status: status,
            deviceType: type,
            start: start,
            end: end,
            dueOn: scope == _Scope.today ? DateTime.now() : null,
            late: scope == _Scope.overdue,
            archived: scope == _Scope.archived ? true : null,
            sort: sort,
            limit: limit + 1,
          )
        : store.directory(kind, search: q, limit: limit + 1);
    return CustomScrollView(
      key: ValueKey(tab),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(17, 16, 17, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        l('记录', 'Records'),
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (tab != 0)
                      IconButton(
                        tooltip: l('新增资料', 'Add record'),
                        onPressed: () =>
                            push(c, _ContactForm(store: store, kind: kind)),
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<int>(
                  segments: [
                    for (int i = 0; i < 3; i++)
                      ButtonSegment(value: i, label: Text(titles[i])),
                  ],
                  selected: {tab},
                  showSelectedIcon: false,
                  onSelectionChanged: (value) => setState(() {
                    tab = value.first;
                    limit = 50;
                  }),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: input,
                  autofocus: widget.focus && tab == 0,
                  decoration: InputDecoration(
                    fillColor: Theme.of(c).colorScheme.surface,
                    hintText: tab == 0
                        ? l('工单号、客户、设备或电话', 'Ticket, client, device or phone')
                        : l('搜索资料', 'Search records'),
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: input.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: l('清除搜索', 'Clear search'),
                            onPressed: clearSearch,
                            icon: const Icon(Icons.clear),
                          ),
                  ),
                  onChanged: (_) => setState(() => limit = 50),
                ),
                if (tab == 0) ...[const SizedBox(height: 6), filters()],
                if (rows.isEmpty) ...[
                  const SizedBox(height: 36),
                  const Icon(Icons.manage_search, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    l('没有匹配的记录', 'No matching records'),
                    textAlign: TextAlign.center,
                  ),
                  if (tab == 0 && filtering)
                    TextButton(
                      onPressed: () => resetFilters(clearQuery: true),
                      child: Text(l('清除搜索和筛选', 'Clear search and filters')),
                    )
                  else if (q.isNotEmpty)
                    TextButton(
                      onPressed: clearSearch,
                      child: Text(l('清除搜索', 'Clear search')),
                    )
                  else if (tab != 0)
                    TextButton(
                      onPressed: () =>
                          push(c, _ContactForm(store: store, kind: kind)),
                      child: Text(l('新增资料', 'Add record')),
                    ),
                ],
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(17, 0, 17, 20),
          sliver: SliverList.builder(
            itemCount: rows.length > limit ? limit + 1 : rows.length,
            itemBuilder: (c, i) {
              if (i == limit)
                return TextButton(
                  onPressed: () => setState(() => limit += 50),
                  child: Text(l('加载更多', 'Load more')),
                );
              final row = rows[i];
              return tab == 0
                  ? _ticket(
                      c,
                      store,
                      row,
                      showDue: scope == _Scope.today || sort == 'due',
                    )
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: panel(c, [
                        ListTile(
                          leading: Icon(
                            tab == 1
                                ? Icons.person_outline_rounded
                                : Icons.devices_outlined,
                          ),
                          title: Text(_contactLabel(c, store, row, kind)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => push(
                            c,
                            _ContactHistory(
                              store: store,
                              kind: kind,
                              id: row.s('id'),
                            ),
                          ),
                        ),
                      ], padding: 0),
                    );
            },
          ),
        ),
      ],
    );
  }
}
