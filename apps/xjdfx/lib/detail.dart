import 'package:flutter/material.dart';

import 'editor.dart';
import 'media.dart';
import 'model.dart';
import 'receipt.dart';
import 'store.dart';
import 'settings.dart' show setReminders;
import 'ui.dart';

part 'detail/edit.dart';
part 'detail/ledger.dart';

class DetailPage extends StatefulWidget {
  const DetailPage({super.key, required this.store, required this.id});

  final Store store;
  final String id;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  int tab = 0;
  String filter = '';
  final scroll = ScrollController();
  final headerKey = GlobalKey();
  Store get store => widget.store;
  String l(String zh, String en) => tr(context, zh, en);

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void _select(int index) {
    if (tab == index) return;
    // Preserve the visible header, but never land mid-list on the next tab.
    final header = headerKey.currentContext?.size;
    if (header != null && scroll.hasClients && scroll.offset > header.height) {
      scroll.jumpTo(header.height);
    }
    setState(() => tab = index);
  }

  bool _commit(RowData patch, String type, String content) {
    // The receipt preview can mark photos as exported while the editor is open.
    // Merge only the edited fields onto the latest snapshot and event log.
    try {
      final current = store.ticket(widget.id);
      if (current == null || current.s('deletedAt').isNotEmpty) {
        toast(context, l('工单已移除', 'Ticket unavailable'));
        return false;
      }
      store.save({...current, ...patch}, type: type, content: content);
      return true;
    } catch (_) {
      toast(
        context,
        l('保存失败，请检查存储空间后重试', 'Could not save. Check storage and retry.'),
      );
      return false;
    }
  }

  Future<bool> _beforeEdit(RowData t) async {
    if (t.i('status') < 6) return true;
    return confirm(
      context,
      statusName(context, t.i('status')),
      l(
        '这张工单已结束，更正内容将记入时间线。继续吗？',
        'This ticket is closed. Corrections will appear in its history. Continue?',
      ),
    );
  }

  void _receipt(RowData t, int kind) {
    push<void>(
      context,
      ReceiptPage(store: store, ticket: t, initialKind: kind),
    );
  }

  Future<void> _sync() async {
    if (!mounted) return;
    final fresh = store.ticket(widget.id);
    if (fresh != null) await syncReminder(context, store, fresh);
  }

  Future<void> _changeStatus(RowData t, [int? next]) async {
    final old = t.i('status');
    if (next == null) {
      final choice = await choose(context, l('更新状态', 'Change status'), {
        for (int i = 0; i < 8; i++)
          if (i != old) '$i': statusName(context, i),
      }, destructive: old == 7 ? null : '7');
      if (!mounted || choice == null) return;
      next = int.parse(choice);
    }
    if (!await _beforeEdit(t) || !mounted) return;
    if (next == 6) {
      await _editor(t, _Edit.delivery, deliver: true, alreadyWarned: true);
      return;
    }
    if (next == 7 &&
        !await confirm(
          context,
          l('取消工单？', 'Cancel ticket?'),
          l('保留维修记录，停止本地提醒。', 'Keep the history and stop reminders.'),
          destructive: true,
        ))
      return;
    if (!mounted) return;
    final patch = <String, dynamic>{
      'status': next,
      'deliveredAt': '',
      'archived': false,
      if (next == 7) 'reminderAt': '',
    };
    if (_commit(patch, 'status', '')) await _sync();
  }

  Future<void> _reminder(RowData t) async {
    final saved = DateTime.tryParse(t.s('reminderAt'));
    if (saved != null) {
      final action = await choose(context, l('本地提醒', 'Reminder'), {
        'time': l('修改提醒时间', 'Change time'),
        'clear': l('移除提醒', 'Remove reminder'),
      }, destructive: 'clear');
      if (!mounted || action == null) return;
      if (action == 'clear') {
        if (await confirm(
              context,
              l('移除提醒？', 'Remove reminder?'),
              dateLabel(t.s('reminderAt'), time: true),
              destructive: true,
            ) &&
            mounted &&
            _commit({'reminderAt': ''}, 'edit', l('移除提醒', 'Reminder removed')))
          await _sync();
        return;
      }
    }
    final nowTime = DateTime.now();
    final expected = saved ?? DateTime.tryParse(t.s('expectedAt'));
    final chosen = await pickDate(
      context,
      initial: expected != null && expected.isAfter(nowTime)
          ? expected
          : nowTime.add(const Duration(hours: 1)),
      time: true,
    );
    if (!mounted || chosen == null) return;
    if (!chosen.isAfter(DateTime.now())) {
      toast(context, l('请选择未来的提醒时间', 'Choose a future time.'));
      return;
    }
    if (!store.settings.flag('reminders')) {
      if (!await confirm(
            context,
            l('启用本地提醒？', 'Enable reminders?'),
            l(
              '允许 XJDFX 在预计完成或取机时通知你。',
              'Allow XJDFX to notify you of deadlines or pickups.',
            ),
          ) ||
          !mounted)
        return;
      await setReminders(context, store, true);
      if (!mounted || !store.settings.flag('reminders')) return;
    } else {
      final allowed = await deviceRequest('authorize');
      if (!mounted) return;
      if (!allowed) {
        toast(context, l('请在系统设置中允许通知。', 'Enable notifications in Settings.'));
        return;
      }
    }
    final time = chosen.toIso8601String();
    if (_commit(
      {'reminderAt': time},
      'edit',
      '${l("提醒", "Reminder")} · ${dateLabel(time, time: true)}',
    ))
      await _sync();
  }

  Future<void> _more(RowData t) async {
    final archived = t.flag('archived');
    final action = await choose(context, t.s('number'), {
      'edit': l('编辑工单', 'Edit ticket'),
      'copy': l('复制为新工单', 'Duplicate ticket'),
      'status': l('更新状态', 'Change status'),
      'receipt': l('导出单据', 'Export documents'),
      if (t.i('status') >= 6 || archived)
        'archive': archived
            ? l('取消归档', 'Unarchive')
            : l('归档工单', 'Archive ticket'),
      'delete': l('删除工单', 'Delete ticket'),
    }, destructive: 'delete');
    if (!mounted || action == null) return;
    switch (action) {
      case 'edit':
        await editTicket(context, store, ticket: t);
      case 'copy':
        final copy = await editTicket(
          context,
          store,
          ticket: t,
          duplicate: true,
        );
        if (mounted && copy != null)
          await push<void>(context, DetailPage(store: store, id: copy.s('id')));
      case 'status':
        await _changeStatus(t);
      case 'receipt':
        await _documents(t);
      case 'archive':
        _commit(
          {'archived': !archived},
          'edit',
          archived ? l('取消归档', 'Unarchived') : l('归档', 'Archived'),
        );
      case 'delete':
        if (!await confirm(
              context,
              l('删除工单？', 'Delete ticket?'),
              l(
                '30 天内可从「最近删除」恢复。',
                'Recover it from Recently deleted for 30 days.',
              ),
              destructive: true,
            ) ||
            !mounted)
          return;
        try {
          store.remove('ticket', widget.id);
        } catch (_) {
          toast(context, l('删除失败，请重试', 'Could not delete. Try again.'));
          return;
        }
        await syncReminder(context, store, {
          ...t,
          'reminderAt': '',
          'deletedAt': now(),
        });
        if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _documents(RowData t) async {
    final kind = await choose(context, l('预览与导出', 'Preview & export'), {
      '0': l('接机单', 'Intake slip'),
      '1': l('报价单', 'Estimate'),
      '2': l('交付单', 'Handover receipt'),
    });
    if (mounted && kind != null) _receipt(t, int.parse(kind));
  }

  Future<void> _editor(
    RowData t,
    _Edit field, {
    RowData? item,
    bool deliver = false,
    bool alreadyWarned = false,
  }) async {
    if (!alreadyWarned && !await _beforeEdit(t) || !mounted) return;
    final done = await push<bool>(
      context,
      _TicketEditor(
        field: field,
        ticket: t,
        store: store,
        item: item,
        deliver: deliver,
        onSave: _commit,
      ),
    );
    if (!mounted || done != true) return;
    if (deliver) {
      _select(0);
      await _sync();
    }
    if ((field == _Edit.note || field == _Edit.part) && mounted) {
      setState(() => filter = '');
    }
  }

  Future<void> _deleteLine(RowData t, RowData item, bool payment) async {
    if (!await _beforeEdit(t) || !mounted) return;
    final key = payment ? 'payments' : 'charges';
    final amount = payment
        ? item.i('amount')
        : item.i('price') * item.i('quantity');
    final description = [
      payment ? _paymentType(context, item) : item.s('name'),
      money(amount),
    ].join(' · ');
    if (!await confirm(
          context,
          payment
              ? l('删除收款记录？', 'Delete payment?')
              : l('删除费用项目？', 'Delete item?'),
          description,
          destructive: true,
        ) ||
        !mounted)
      return;
    final lines = t
        .rows(key)
        .where((line) => line.s('id') != item.s('id'))
        .toList();
    _commit(
      {key: lines},
      payment ? 'payment' : 'charge',
      '${l("删除", "Deleted")} · $description',
    );
  }

  Future<void> _mediaChanged(RowData t, RowData updated) async {
    if (!mounted) return;
    if (await _beforeEdit(t) && mounted) {
      _commit(
        {
          'photos': updated.rows('photos'),
          'attachments': updated.rows('attachments'),
        },
        'photo',
        l('更新照片或附件', 'Photos or files updated'),
      );
    }
    if (mounted) store.pruneFiles();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final t = store.ticket(widget.id);
      if (t == null || t.s('deletedAt').isNotEmpty) {
        return Scaffold(
          appBar: AppBar(),
          body: Center(child: Text(l('工单已移除', 'Ticket unavailable'))),
        );
      }
      return Scaffold(
        appBar: AppBar(
          title: Text(l('工单详情', 'Ticket')),
          actions: [
            IconButton(
              tooltip: l('导出单据', 'Export documents'),
              icon: const Icon(Icons.ios_share_rounded),
              onPressed: () => _documents(t),
            ),
            IconButton(
              tooltip: l('更多', 'More'),
              icon: const Icon(Icons.more_horiz_rounded),
              onPressed: () => _more(t),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CustomScrollView(
              controller: scroll,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  sliver: SliverToBoxAdapter(
                    child: KeyedSubtree(key: headerKey, child: _header(t)),
                  ),
                ),
                PinnedHeaderSliver(child: _switches()),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, tail(context)),
                  sliver: switch (tab) {
                    1 => _history(t),
                    2 => SliverToBoxAdapter(
                      child: EvidencePanel(
                        store: store,
                        ticket: t,
                        stage: switch (t.i('status')) {
                          5 || 6 => 2,
                          0 => 0,
                          _ => 1,
                        },
                        onChanged: (RowData updated) =>
                            _mediaChanged(t, updated),
                      ),
                    ),
                    3 => SliverToBoxAdapter(
                      child: _Ledger(
                        ticket: t,
                        onEdit: (field, item) => _editor(t, field, item: item),
                        onRemove: (item, payment) =>
                            _deleteLine(t, item, payment),
                        onPreview: () => _receipt(t, 1),
                      ),
                    ),
                    _ => SliverToBoxAdapter(child: _overview(t)),
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _header(RowData t) {
    final status = t.i('status');
    final color = statusColor(context, status);
    final next = [1, 2, 4, 4, 5, 6, 6, 0][status];
    final action = switch (status) {
      0 => l('开始检测', 'Start inspection'),
      1 => l('等待客户确认', 'Await approval'),
      2 || 3 => l('开始维修', 'Start repair'),
      4 => l('标记待取机', 'Ready for pickup'),
      5 => l('核对并交付', 'Review handover'),
      6 => l('查看交付单', 'View handover'),
      _ => l('重新接机', 'Reopen ticket'),
    };
    return panel(context, [
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '# ${t.s("number")}',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              letterSpacing: .6,
            ),
          ),
          if (t.flag('archived')) Text(l('已归档', 'Archived')),
          if (overdue(t))
            Text(
              l('已逾期', 'Overdue'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        deviceName(context, t),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.headlineSmall
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, box) {
          final stacked =
              box.maxWidth < MediaQuery.textScalerOf(context).scale(295) ||
              Localizations.localeOf(context).languageCode != 'zh' &&
                  box.maxWidth < 360;
          final state = TextButton(
            onPressed: () => _changeStatus(t),
            style: TextButton.styleFrom(
              foregroundColor: color,
              backgroundColor: color.withValues(alpha: .11),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    statusName(context, status),
                    textAlign: TextAlign.center,
                  ),
                ),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
              ],
            ),
          );
          final primary = FilledButton(
            onPressed: () =>
                status == 6 ? _receipt(t, 2) : _changeStatus(t, next),
            child: Text(action, textAlign: TextAlign.center),
          );
          if (stacked)
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [state, const SizedBox(height: 6), primary],
            );
          return Row(
            children: [
              Flexible(flex: 5, child: state),
              const SizedBox(width: 10),
              Expanded(flex: 6, child: primary),
            ],
          );
        },
      ),
    ]);
  }

  Widget _switches() {
    final labels = [
      l('概览', 'Overview'),
      l('记录', 'History'),
      l('照片', 'Photos'),
      l('费用', 'Costs'),
    ];
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.onSurface.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: LayoutBuilder(
              builder: (context, box) {
                final columns =
                    box.maxWidth <
                        MediaQuery.textScalerOf(context).scale(
                          Localizations.localeOf(context).languageCode == 'zh'
                              ? 198
                              : 276,
                        )
                    ? 2
                    : 4;
                return Wrap(
                  children: [
                    for (int i = 0; i < 4; i++)
                      SizedBox(
                        width: box.maxWidth / columns,
                        child: Semantics(
                          selected: tab == i,
                          child: TextButton(
                            onPressed: () => _select(i),
                            style: TextButton.styleFrom(
                              backgroundColor: tab == i ? scheme.surface : null,
                              foregroundColor: tab == i
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              minimumSize: const Size(0, 44),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              labels[i],
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _overview(RowData t) {
    final accessories = (t['accessories'] as List? ?? const []).join(' · ');
    final closed = t.i('status') >= 6;
    final reminder = dateLabel(t.s('reminderAt'), time: true);
    final hidden = store.settings['mask'] != false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel(context, [
          _sectionTitle(
            context,
            l('故障与检测', 'Inspection'),
            l('填写检测', 'Edit findings'),
            () => _editor(t, _Edit.diagnosis),
          ),
          Text(t.s('problem'), style: Theme.of(context).textTheme.titleMedium),
          _field(context, l('检测项目', 'Checks'), t.s('checks')),
          _field(context, l('检测结论', 'Findings'), t.s('diagnosis')),
          _field(context, l('维修方案', 'Repair plan'), t.s('solution')),
          _field(context, l('内部备注', 'Private note'), t.s('note')),
          const Divider(height: 26),
          _balance(context, t),
          TextButton(
            onPressed: () => _select(3),
            child: Text(l('查看费用明细', 'View breakdown')),
          ),
        ]),
        const SizedBox(height: 12),
        panel(context, [
          Text(
            l('时间安排', 'Schedule'),
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          _field(
            context,
            l('接机时间', 'Received at'),
            dateLabel(t.s('createdAt'), time: true),
          ),
          _field(
            context,
            l('预计完成', 'Due'),
            dateLabel(t.s('expectedAt'), time: true),
          ),
          _field(
            context,
            l('交付时间', 'Delivered at'),
            dateLabel(t.s('deliveredAt'), time: true),
          ),
          if (!closed) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _reminder(t),
              icon: const Icon(Icons.notifications_none_rounded),
              label: Text(
                t.s('reminderAt').isEmpty
                    ? l('设置提醒', 'Set reminder')
                    : '${l("提醒", "Reminder")} · $reminder',
              ),
            ),
          ],
        ]),
        const SizedBox(height: 12),
        panel(context, [
          _sectionTitle(
            context,
            l('设备与客户', 'Device & contact'),
            l('编辑', 'Edit'),
            () => editTicket(context, store, ticket: t),
          ),
          _field(
            context,
            l('设备类型', 'Device type'),
            typeName(context, t.s('type')),
          ),
          if (t.s('brand').isNotEmpty || t.s('model').isNotEmpty)
            _field(context, l('品牌型号', 'Brand & model'), deviceName(context, t)),
          _field(context, l('颜色', 'Color'), t.s('color')),
          _field(context, l('设备编号', 'Serial'), t.s('serial')),
          _field(context, 'IMEI', t.s('imei')),
          _field(context, l('随附配件', 'Accessories'), accessories),
          _field(context, l('设备备注', 'Device note'), t.s('deviceNote')),
          _field(context, l('客户', 'Customer'), t.s('customer')),
          if (t.s('phone').isNotEmpty)
            _Phone(phone: t.s('phone'), hidden: hidden),
          _field(context, l('客户备注', 'Contact note'), t.s('customerNote')),
        ]),
        const SizedBox(height: 12),
        panel(context, [
          _sectionTitle(
            context,
            l('交付与保修', 'Handover'),
            l('编辑', 'Edit'),
            () => _editor(t, _Edit.delivery),
          ),
          _field(context, l('保修说明', 'Warranty'), t.s('warranty')),
          _field(
            context,
            l('保修截止', 'Valid until'),
            dateLabel(t.s('warrantyUntil')),
          ),
          _field(context, l('交付备注', 'Handover notes'), t.s('deliveryNote')),
          TextButton(
            onPressed: () => _receipt(t, 2),
            child: Text(l('预览交付单', 'Preview handover')),
          ),
        ]),
      ],
    );
  }

  Widget _history(RowData t) {
    final names = <String, String>{
      '': l('全部记录', 'All entries'),
      'create': l('接机', 'Intake'),
      'status': l('状态', 'Status'),
      'note': l('维修记录', 'Work notes'),
      'photo': l('照片与附件', 'Evidence'),
      'charge': l('费用', 'Charges'),
      'payment': l('收款', 'Payments'),
      'delivery': l('交付', 'Handover'),
      'edit': l('修改', 'Edits'),
      'delete': l('删除', 'Deleted'),
      'restore': l('恢复', 'Restored'),
      'other': l('其他', 'Other'),
    };
    final events = t
        .rows('events')
        .where(
          (e) =>
              filter.isEmpty ||
              e.s('type') == filter ||
              filter == 'status' && e.i('from') != e.i('to'),
        )
        .toList();
    return SliverList.builder(
      itemCount: events.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: () => _editor(t, _Edit.note),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(l('维修记录', 'Work note')),
                  ),
                  TextButton.icon(
                    onPressed: () => _editor(t, _Edit.part),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(l('配件使用', 'Part used')),
                  ),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () async {
                    final result = await choose(
                      context,
                      l('筛选记录', 'Filter activity'),
                      names,
                    );
                    if (result != null && mounted)
                      setState(() => filter = result);
                  },
                  icon: const Icon(Icons.filter_list_rounded),
                  label: Text(names[filter]!),
                ),
              ),
              if (events.isEmpty)
                TextButton(
                  onPressed: () => setState(() => filter = ''),
                  child: Text(l('暂无记录，查看全部', 'No matches. Show all')),
                ),
            ],
          );
        }
        final event = events[i - 1];
        final changed =
            event.i('from') != event.i('to') && event.s('type') != 'create';
        final scheme = Theme.of(context).colorScheme;
        final accent = changed
            ? statusColor(context, event.i('to'))
            : scheme.primary;
        return Stack(
          children: [
            if (i > 1)
              Positioned(
                top: 0,
                left: 5,
                width: 2,
                height: 24,
                child: ColoredBox(color: scheme.outlineVariant),
              ),
            if (i < events.length)
              Positioned(
                top: 24,
                left: 5,
                width: 2,
                bottom: 0,
                child: ColoredBox(color: scheme.outlineVariant),
              ),
            Positioned(
              top: 18,
              left: 0,
              width: 12,
              height: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 24, bottom: 8),
              child: panel(context, [
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      names[event.s('type')] ?? names['other']!,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                    Text(
                      dateLabel(event.s('createdAt'), time: true),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                if (changed)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '${statusName(context, event.i("from"))}  →  ${statusName(context, event.i("to"))}',
                    ),
                  ),
                if (event.s('content').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(event.s('content')),
                  ),
              ]),
            ),
          ],
        );
      },
    );
  }
}

class _Phone extends StatefulWidget {
  const _Phone({required this.phone, required this.hidden});
  final String phone;
  final bool hidden;
  @override
  State<_Phone> createState() => _PhoneState();
}

class _PhoneState extends State<_Phone> {
  bool revealed = false;
  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(!widget.hidden || revealed ? widget.phone : masked(widget.phone)),
      if (widget.hidden)
        IconButton(
          onPressed: () => setState(() => revealed = !revealed),
          tooltip: revealed
              ? tr(context, '隐藏电话', 'Hide phone')
              : tr(context, '显示电话', 'Show phone'),
          icon: Icon(
            revealed
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            size: 20,
          ),
        ),
    ],
  );
}

Widget _field(BuildContext context, String name, String value) {
  if (value.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        Text(
          name,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w500)),
      ],
    ),
  );
}

Widget _sectionTitle(
  BuildContext c,
  String title,
  String action,
  VoidCallback onTap,
) => Wrap(
  alignment: WrapAlignment.spaceBetween,
  crossAxisAlignment: WrapCrossAlignment.center,
  children: [
    Text(
      title,
      style: Theme.of(c).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
    TextButton(onPressed: onTap, child: Text(action)),
  ],
);
