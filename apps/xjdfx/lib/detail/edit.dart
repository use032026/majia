part of '../detail.dart';

enum _Edit { diagnosis, note, part, charge, payment, finalPrice, delivery }

/// Owns the form for the entire route, including during the pop animation.
/// Nothing is written until an explicit save or handover confirmation.
class _TicketEditor extends StatefulWidget {
  const _TicketEditor({
    required this.field,
    required this.ticket,
    required this.store,
    required this.onSave,
    required this.deliver,
    this.item,
  });

  final _Edit field;
  final RowData ticket;
  final Store store;
  final RowData? item;
  final bool deliver;
  final bool Function(RowData patch, String type, String content) onSave;

  @override
  State<_TicketEditor> createState() => _TicketEditorState();
}

class _TicketEditorState extends State<_TicketEditor> {
  static const _lineTotalLimit = 9007199254740991;

  final _form = GlobalKey<FormState>();
  final fields = <String, TextEditingController>{};
  late String category;
  late String date;
  bool saving = false;

  String l(String zh, String en) => tr(context, zh, en);
  RowData get t => widget.ticket;
  RowData get item => widget.item ?? {};
  bool get editing => widget.item != null;
  String value(String key) => fields[key]!.text.trim();

  @override
  void initState() {
    super.initState();
    category = editing
        ? item.s('type')
        : widget.field == _Edit.payment
        ? 'payment'
        : 'part';
    date = widget.field == _Edit.payment
        ? (editing ? item.s('paidAt') : now())
        : t.s('warrantyUntil');
  }

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String get title => switch (widget.field) {
    _Edit.diagnosis => l('检测与方案', 'Inspection'),
    _Edit.note => l('维修记录', 'Work note'),
    _Edit.part => l('配件使用', 'Part used'),
    _Edit.charge => editing ? l('编辑费用', 'Edit item') : l('添加费用', 'Add item'),
    _Edit.payment =>
      editing ? l('编辑收款', 'Edit payment') : l('记录收款', 'Log payment'),
    _Edit.finalPrice => l('最终金额', 'Final price'),
    _Edit.delivery =>
      widget.deliver ? l('核对交付', 'Handover') : l('保修与交付', 'Warranty'),
  };

  Widget _input(
    String key,
    String label, {
    String initial = '',
    bool required = false,
    bool amount = false,
    bool quantity = false,
    bool multiline = false,
    String? hint,
  }) {
    final control = fields.putIfAbsent(
      key,
      () => TextEditingController(text: initial),
    );
    final numeric = amount || quantity;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        key: ValueKey('ticket-$key'),
        autovalidateMode: widget.field == _Edit.payment && key == 'amount'
            ? AutovalidateMode.onUserInteractionIfError
            : AutovalidateMode.disabled,
        controller: control,
        minLines: multiline ? 2 : 1,
        maxLines: multiline ? 6 : 1,
        keyboardType: numeric
            ? TextInputType.numberWithOptions(decimal: amount)
            : multiline
            ? TextInputType.multiline
            : TextInputType.text,
        textInputAction: multiline
            ? TextInputAction.newline
            : TextInputAction.done,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          errorMaxLines: 4,
          prefixText: amount ? '¥ ' : '',
          suffixIcon: numeric
              ? IconButton(
                  tooltip: l('完成', 'Done'),
                  onPressed: () => FocusScope.of(context).unfocus(),
                  icon: const Icon(Icons.done_rounded),
                )
              : null,
        ),
        validator: (raw) {
          final text = raw?.trim() ?? '';
          if (text.isEmpty) return required ? l('请填写此项', 'Required') : null;
          if (amount && cents(text) == null)
            return l(
              '请输入非负金额，整数最多 12 位，小数最多 2 位',
              'Enter a non-negative amount, up to 12 digits and 2 decimals.',
            );
          if (quantity &&
              (!RegExp(r'^\d{1,9}$').hasMatch(text) || int.parse(text) == 0))
            return l(
              '请输入 1 至 999999999 的整数',
              'Enter a whole number from 1 to 999999999.',
            );
          return null;
        },
      ),
    );
  }

  Widget _types(Map<String, String> names) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final pair in names.entries)
          ChoiceChip(
            label: Text(pair.value),
            selected: category == pair.key,
            showCheckmark: false,
            onSelected: (_) => setState(() => category = pair.key),
          ),
      ],
    ),
  );

  Widget _templates(String kind) {
    final records = widget.store.settings
        .rows('templates')
        .where(
          (r) =>
              r.s('category') == kind &&
              r['enabled'] != false &&
              r['isEnabled'] != false,
        );
    if (records.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final record in records)
            ActionChip(
              label: Text(record.s('name')),
              onPressed: () {
                final content = record.s('content').trim();
                final name = record.s('name');
                if (kind == 'warranty') {
                  fields['warranty']!.text = content.isEmpty ? name : content;
                } else {
                  fields['name']!.text = name;
                  if (cents(content) != null) {
                    fields['price']!.text = content;
                  } else if (content.isNotEmpty) {
                    fields['note']!.text = content;
                  }
                }
              },
            ),
        ],
      ),
    );
  }

  Widget _selectDate({bool payment = false}) {
    final name = payment ? l('收款时间', 'Paid on') : l('保修截止', 'Warranty until');
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          onPressed: () async {
            FocusScope.of(context).unfocus();
            final next = await pickDate(
              context,
              initial: DateTime.tryParse(date),
              time: payment,
            );
            if (mounted && next != null)
              setState(() => date = next.toIso8601String());
          },
          icon: const Icon(Icons.calendar_today_outlined, size: 18),
          label: Text(
            date.isEmpty ? name : '$name · ${dateLabel(date, time: payment)}',
          ),
        ),
        if (!payment && date.isNotEmpty)
          IconButton(
            onPressed: () => setState(() => date = ''),
            tooltip: l('清除截止日', 'Clear date'),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }

  List<Widget> _paymentFields() {
    // Editing replaces this entry, so only the other payments reduce the balance.
    final otherPayments = paid(t) - item.i('amount');
    final balance = total(t) - otherPayments;
    final paymentRoom = _lineTotalLimit - otherPayments;
    final amount = decimal(balance);
    final canFill =
        category == 'payment' &&
        balance > 0 &&
        balance <= paymentRoom &&
        cents(amount) != null;
    final input = _input(
      'amount',
      l('金额', 'Amount'),
      initial: editing ? decimal(item.i('amount')) : '',
      amount: true,
      required: true,
      hint: canFill ? amount : '0.00',
    );
    final control = fields['amount']!;
    return [
      _types({'deposit': l('订金', 'Deposit'), 'payment': l('收款', 'Payment')}),
      if (canFill)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: () {
              control.value = TextEditingValue(
                text: amount,
                selection: TextSelection.collapsed(offset: amount.length),
              );
            },
            child: Text('${l("填入待收金额", "Fill balance")} · ${money(balance)}'),
          ),
        ),
      input,
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: control,
        builder: (context, entry, _) {
          final entered = cents(entry.text);
          if (entered == null || entered > paymentRoom) {
            return const SizedBox.shrink();
          }
          final remaining = balance - entered;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _amount(
              context,
              remaining < 0
                  ? l('保存后多收', 'Overpaid after saving')
                  : l('保存后待收', 'Balance after saving'),
              remaining.abs(),
            ),
          );
        },
      ),
    ];
  }

  List<Widget> _contents() => switch (widget.field) {
    _Edit.diagnosis => [
      Text(t.s('problem'), style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 18),
      _input(
        'checks',
        l('检测项目', 'Checks'),
        initial: t.s('checks'),
        multiline: true,
      ),
      _input(
        'diagnosis',
        l('检测结论', 'Findings'),
        initial: t.s('diagnosis'),
        multiline: true,
      ),
      _input(
        'solution',
        l('维修方案', 'Repair plan'),
        initial: t.s('solution'),
        multiline: true,
      ),
    ],
    _Edit.note || _Edit.part => [
      _input('content', l('内容', 'Details'), required: true, multiline: true),
      Text(
        widget.field == _Edit.part
            ? l(
                '此记录不计费，收费项目请在「费用」添加。',
                'This note does not change the quote. Add billable parts under Costs.',
              )
            : l(
                '记录会保留在时间线，请勿输入密码。',
                'Saved in the history. Never enter a password.',
              ),
      ),
    ],
    _Edit.charge => [
      _types(_chargeTypes(context)),
      _templates('charge'),
      _input(
        'name',
        l('项目名称', 'Item name'),
        initial: item.s('name'),
        required: true,
      ),
      _input(
        'quantity',
        l('数量', 'Quantity'),
        initial: editing ? item.s('quantity') : '1',
        quantity: true,
        required: true,
      ),
      _input(
        'price',
        l('报价单价', 'Unit price'),
        initial: editing ? decimal(item.i('price')) : '',
        amount: true,
        required: true,
      ),
      _input(
        'cost',
        l('成本单价（内部）', 'Unit cost (private)'),
        initial: editing ? decimal(item.i('cost')) : '',
        amount: true,
      ),
      _input(
        'note',
        l('项目备注', 'Item note'),
        initial: item.s('note'),
        multiline: true,
      ),
    ],
    _Edit.payment => [
      ..._paymentFields(),
      _input('method', l('收款方式', 'Method'), initial: item.s('method')),
      _input('note', l('备注', 'Note'), initial: item.s('note'), multiline: true),
      _selectDate(payment: true),
      Text(
        l(
          '仅作记录，请勿录入银行卡号或付款凭证。',
          'Record only. Omit card numbers and payment credentials.',
        ),
      ),
    ],
    _Edit.finalPrice => [
      _amount(context, l('报价合计', 'Estimate'), quote(t)),
      const SizedBox(height: 16),
      _input(
        'finalPrice',
        l('最终金额', 'Final price'),
        initial: t['finalPrice'] != null ? decimal(t.i('finalPrice')) : '',
        amount: true,
      ),
      Text(
        l(
          '留空时随报价合计更新。填写后以此金额计算待收。',
          'Leave blank to follow the estimate. Enter an amount to fix the final price.',
        ),
      ),
    ],
    _Edit.delivery => [
      if (widget.deliver) ...[
        Text(
          deviceName(context, t),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        for (final line in t.rows('charges'))
          _amount(
            context,
            '${line.s("name")} × ${line.i("quantity")}',
            line.i('price') * line.i('quantity'),
          ),
        const Divider(height: 22),
        _balance(context, t),
        const Divider(height: 26),
      ],
      _templates('warranty'),
      _input(
        'warranty',
        l('保修期限与说明', 'Warranty terms'),
        initial: t.s('warranty'),
        multiline: true,
      ),
      _selectDate(),
      const SizedBox(height: 12),
      _input(
        'deliveryNote',
        l('交付备注', 'Handover notes'),
        initial: t.s('deliveryNote'),
        multiline: true,
      ),
      OutlinedButton(
        onPressed: () => push<void>(
          context,
          ReceiptPage(
            store: widget.store,
            ticket: {...widget.store.ticket(t.s('id')) ?? t, ..._handover()},
            initialKind: 2,
          ),
        ),
        child: Text(l('预览交付单', 'Preview handover')),
      ),
    ],
  };

  RowData _handover({bool confirmed = false}) => {
    'warranty': value('warranty'),
    'warrantyUntil': date,
    'deliveryNote': value('deliveryNote'),
    if (confirmed) ...{
      'status': 6,
      'deliveredAt': now(),
      'reminderAt': '',
      'archived': false,
    },
  };

  bool _saveLine(bool payment) {
    final key = payment ? 'payments' : 'charges';
    final line = <String, dynamic>{
      ...item,
      'id': editing ? item.s('id') : uid(),
      'type': category,
      'note': value('note'),
      if (payment) ...{
        'amount': cents(value('amount'))!,
        'method': value('method'),
        'paidAt': date,
      } else ...{
        'name': value('name'),
        'price': cents(value('price'))!,
        'cost': cents(value('cost')) ?? 0,
        'quantity': int.parse(value('quantity')),
      },
    };
    final lines = [...t.rows(key)];
    if (editing) {
      lines[lines.indexWhere((r) => r.s('id') == line.s('id'))] = line;
    } else {
      lines.add(line);
    }
    // Reject overflow before multiplication, including totals across rows.
    for (final amount in payment ? ['amount'] : ['price', 'cost']) {
      var remaining = _lineTotalLimit;
      for (final row in lines) {
        final count = payment ? 1 : row.i('quantity');
        if (count <= 0 || row.i(amount) > remaining ~/ count) {
          toast(
            context,
            l(
              '合计超出范围，请减少金额或数量',
              'Total too large. Reduce the amount or quantity.',
            ),
          );
          return false;
        }
        remaining -= row.i(amount) * count;
      }
    }
    final name = payment ? _paymentType(context, line) : line.s('name');
    int sum(RowData r) =>
        payment ? r.i('amount') : r.i('quantity') * r.i('price');
    final text = [
      editing ? l('修改', 'Updated') : l('添加', 'Added'),
      name,
      if (editing) money(sum(item)),
      money(sum(line)),
    ].join(' · ');
    return widget.onSave({key: lines}, payment ? 'payment' : 'charge', text);
  }

  Future<void> _submit() async {
    if (saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => saving = true);
    try {
      if (widget.deliver) {
        final balance = due(t) < 0
            ? l('多收', 'Overpaid')
            : l('待收', 'Balance due');
        if (!await confirm(
              context,
              l('确认已交付？', 'Confirm handover?'),
              '${t.s("number")}\n$balance ${money(due(t).abs())}\n${l("交付会记录时间并停止提醒，不会自动收款。", "Records the time and stops reminders. No payment will be recorded.")}',
            ) ||
            !mounted)
          return;
      }
      final saved = switch (widget.field) {
        _Edit.diagnosis => widget.onSave(
          {
            for (final key in ['checks', 'diagnosis', 'solution'])
              key: value(key),
          },
          'edit',
          l('更新检测与维修方案', 'Inspection and repair plan updated'),
        ),
        _Edit.note => widget.onSave({}, 'note', value('content')),
        _Edit.part => widget.onSave(
          {},
          'note',
          '${l("配件使用", "Part used")} · ${value("content")}',
        ),
        _Edit.finalPrice => widget.onSave(
          {'finalPrice': cents(value('finalPrice'))},
          'charge',
          value('finalPrice').isEmpty
              ? l('恢复按报价合计计费', 'Final price follows the estimate')
              : '$title · ${money(cents(value("finalPrice"))!)}',
        ),
        _Edit.delivery => widget.onSave(
          _handover(confirmed: widget.deliver),
          'delivery',
          widget.deliver ? '' : l('更新保修与交付资料', 'Warranty and handover updated'),
        ),
        _Edit.charge => _saveLine(false),
        _Edit.payment => _saveLine(true),
      };
      if (saved && mounted) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Form(
        key: _form,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(16, 12, 16, tail(context)),
              child: panel(context, [
                ..._contents(),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: saving ? null : _submit,
                  child: Text(
                    widget.deliver
                        ? l('确认交付', 'Confirm handover')
                        : l('保存', 'Save'),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
