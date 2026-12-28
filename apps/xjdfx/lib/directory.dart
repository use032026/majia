part of 'home.dart';

String _contactLabel(BuildContext c, Store store, RowData row, String kind) {
  final parts = kind == 'customer'
      ? [row.s('customer'), displayPhone(store, row)]
      : [deviceName(c, row), row.s('serial'), row.s('imei')];
  final text = parts.where((s) => s.isNotEmpty).join(' · ');
  return text.isEmpty ? tr(c, '未命名', 'Unnamed') : text;
}

class _ContactHistory extends StatefulWidget {
  const _ContactHistory({
    required this.store,
    required this.kind,
    required this.id,
  });
  final Store store;
  final String kind, id;
  @override
  State<_ContactHistory> createState() => _ContactHistoryState();
}

class _ContactHistoryState extends State<_ContactHistory> {
  int historyLimit = 40, deviceLimit = 20;
  Store get store => widget.store;
  String get kind => widget.kind;
  String get id => widget.id;
  @override
  Widget build(BuildContext c) => ListenableBuilder(
    listenable: store,
    builder: (c, _) {
      final row = store.activeContact(kind, id);
      if (row == null) return const SizedBox();
      final client = kind == 'customer';
      String l(String z, String e) => tr(c, z, e);
      final history = store.find(
        customerId: client ? id : null,
        deviceId: client ? null : id,
        limit: historyLimit + 1,
      );
      final devices = client
          ? store.directory('device', customerId: id, limit: deviceLimit + 1)
          : <RowData>[];
      return Scaffold(
        appBar: AppBar(
          title: Text(client ? l('客户档案', 'Client') : l('设备档案', 'Device')),
          actions: [
            IconButton(
              tooltip: l('编辑', 'Edit'),
              onPressed: () => push(
                c,
                _ContactForm(store: store, kind: kind, existing: row),
              ),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: l('删除', 'Delete'),
              onPressed: () async {
                if (await confirm(
                      c,
                      l('移至最近删除？', 'Move to Recently deleted?'),
                      l(
                        '工单内的历史资料将保留，30 天内可恢复档案。',
                        'Ticket snapshots will remain. The record can be restored for 30 days.',
                      ),
                      destructive: true,
                    ) &&
                    c.mounted) {
                  try {
                    store.remove(kind, id);
                    Navigator.pop(c);
                  } catch (_) {
                    toast(
                      c,
                      l(
                        '删除失败，请检查可用空间后重试。',
                        'Could not delete. Check storage and retry.',
                      ),
                    );
                  }
                }
              },
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        body: centered(
          ListView.builder(
            padding: EdgeInsets.fromLTRB(16, 10, 16, tail(c)),
            itemCount: history.length + 1,
            itemBuilder: (c, i) {
              if (i > historyLimit) {
                return TextButton(
                  onPressed: () => setState(() => historyLimit += 40),
                  child: Text(l('加载更多工单', 'Load more tickets')),
                );
              }
              if (i > 0) return _ticket(c, store, history[i - 1]);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  panel(c, [
                    Text(
                      _contactLabel(c, store, row, kind),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    for (final k
                        in client ? ['customerNote'] : ['color', 'deviceNote'])
                      if (row.s(k).isNotEmpty) Text(row.s(k)),
                    if (devices.isNotEmpty) ...[
                      heading(l('关联设备', 'Devices')),
                      for (final d in devices.take(deviceLimit))
                        ListTile(
                          title: Text(_contactLabel(c, store, d, 'device')),
                          onTap: () => push(
                            c,
                            _ContactHistory(
                              store: store,
                              kind: 'device',
                              id: d.s('id'),
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right),
                        ),
                      if (devices.length > deviceLimit)
                        TextButton(
                          onPressed: () => setState(() => deviceLimit += 20),
                          child: Text(l('加载更多设备', 'Load more devices')),
                        ),
                    ],
                  ]),
                  heading(
                    history.length > historyLimit
                        ? l('维修历史', 'Repair history')
                        : '${l("维修历史", "Repair history")} · ${history.length}',
                  ),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}

class _ContactForm extends StatefulWidget {
  const _ContactForm({required this.store, required this.kind, this.existing});
  final Store store;
  final String kind;
  final RowData? existing;
  @override
  State<_ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends State<_ContactForm> {
  late final row = widget.existing?.copy() ?? <String, dynamic>{};
  @override
  Widget build(BuildContext c) {
    String l(String z, String e) => tr(c, z, e);
    final person = widget.kind == 'customer';
    final names = person
        ? {
            'customer': l('称呼', 'Name'),
            'phone': l('联系方式', 'Phone'),
            'customerNote': l('备注', 'Notes'),
          }
        : {
            'brand': l('品牌', 'Brand'),
            'model': l('型号', 'Model'),
            'serial': l('序列号', 'Serial'),
            'imei': 'IMEI',
            'color': l('颜色', 'Color'),
            'deviceNote': l('备注', 'Notes'),
          };
    final owner = person
        ? null
        : widget.store.activeContact('customer', row.s('customerId'));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          person ? l('客户资料', 'Client details') : l('设备资料', 'Device details'),
        ),
      ),
      body: centered(
        ListView(
          padding: EdgeInsets.fromLTRB(16, 12, 16, tail(c)),
          children: [
            panel(c, [
              if (!person) ...[
                Wrap(
                  spacing: 6,
                  children: [
                    for (final type in {
                      'phone',
                      'tablet',
                      'computer',
                      'other',
                      ...templates(widget.store, 'type'),
                      if (row.s('type').isNotEmpty) row.s('type'),
                    })
                      ChoiceChip(
                        label: Text(typeName(c, type)),
                        selected: row.s('type') == type,
                        onSelected: (_) => setState(() => row['type'] = type),
                      ),
                  ],
                ),
                ListTile(
                  title: Text(l('所属客户', 'Client')),
                  subtitle: Text(
                    owner == null
                        ? l('未关联', 'Unassigned')
                        : _contactLabel(c, widget.store, owner, 'customer'),
                  ),
                  trailing: owner == null
                      ? null
                      : IconButton(
                          tooltip: l('解除关联', 'Unassign client'),
                          onPressed: () async {
                            if (await confirm(
                                  c,
                                  l('解除客户关联？', 'Unassign client?'),
                                  l(
                                    '保存后生效，不影响工单快照。',
                                    'Takes effect on save. Ticket snapshots stay unchanged.',
                                  ),
                                ) &&
                                mounted) {
                              // Store.put merges edits with the saved device.
                              setState(() => row['customerId'] = '');
                            }
                          },
                          icon: const Icon(Icons.link_off_rounded),
                        ),
                  onTap: () async {
                    final chosen = await push<RowData>(
                      c,
                      DirectoryPicker(store: widget.store, kind: 'customer'),
                    );
                    if (chosen != null && mounted)
                      setState(() => row['customerId'] = chosen.s('id'));
                  },
                ),
              ],
              for (final e in names.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: TextFormField(
                    initialValue: row.s(e.key),
                    decoration: InputDecoration(labelText: e.value),
                    onChanged: (v) => row[e.key] = v.trim(),
                  ),
                ),
            ]),
          ],
        ),
      ),
      bottomNavigationBar: actionBar(
        c,
        primary(l('保存', 'Save'), () {
          if (person
              ? row.s('customer').isEmpty && row.s('phone').isEmpty
              : row.s('type').isEmpty) {
            toast(
              c,
              person
                  ? l('请填写称呼或联系方式', 'Add a name or phone')
                  : l('请选择设备类型', 'Choose a device type'),
            );
            return;
          }
          try {
            widget.store.put(widget.kind, row);
            Navigator.pop(c);
          } catch (_) {
            toast(
              c,
              l('保存失败，请检查可用空间后重试。', 'Could not save. Check storage and retry.'),
            );
          }
        }),
      ),
    );
  }
}
