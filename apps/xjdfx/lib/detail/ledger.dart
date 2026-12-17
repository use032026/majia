part of '../detail.dart';

String _paymentType(BuildContext c, RowData p) =>
    p.s('type') == 'deposit' ? tr(c, '订金', 'Deposit') : tr(c, '收款', 'Payment');

Map<String, String> _chargeTypes(BuildContext c) => {
  'part': tr(c, '配件', 'Part'),
  'labor': tr(c, '人工', 'Labor'),
  'supply': tr(c, '耗材', 'Supply'),
  'other': tr(c, '其他', 'Other'),
};

Widget _amount(
  BuildContext c,
  String label,
  int value, {
  bool emphasis = false,
}) {
  final style = emphasis
      ? Theme.of(c).textTheme.titleLarge?.copyWith(
          color: Theme.of(c).colorScheme.primary,
          fontWeight: FontWeight.w700,
        )
      : null;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(label, style: emphasis ? Theme.of(c).textTheme.titleMedium : null),
        Text(money(value), style: style),
      ],
    ),
  );
}

Widget _balance(BuildContext c, RowData t) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    _amount(c, tr(c, '报价合计', 'Estimate'), quote(t)),
    if (t['finalPrice'] != null)
      _amount(c, tr(c, '最终金额', 'Final price'), total(t)),
    _amount(c, tr(c, '已收（含订金）', 'Paid incl. deposits'), paid(t)),
    _amount(
      c,
      due(t) < 0 ? tr(c, '多收', 'Overpaid') : tr(c, '待收', 'Balance due'),
      due(t).abs(),
      emphasis: true,
    ),
  ],
);

class _Ledger extends StatelessWidget {
  const _Ledger({
    required this.ticket,
    required this.onEdit,
    required this.onRemove,
    required this.onPreview,
  });
  final RowData ticket;
  final void Function(_Edit, RowData?) onEdit;
  final void Function(RowData, bool) onRemove;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) {
    final charges = ticket.rows('charges');
    final payments = ticket.rows('payments');
    final cost = charges.fold<int>(
      0,
      (n, line) => n + line.i('quantity') * line.i('cost'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        panel(context, [
          _balance(context, ticket),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: () => onEdit(_Edit.finalPrice, null),
                child: Text(tr(context, '调整最终金额', 'Final price')),
              ),
              TextButton(
                onPressed: onPreview,
                child: Text(tr(context, '预览报价单', 'Preview quote')),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceEvenly,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 18),
                onPressed: () => onEdit(_Edit.charge, null),
                label: Text(tr(context, '添加费用', 'Add item')),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 18),
                onPressed: () => onEdit(_Edit.payment, null),
                label: Text(tr(context, '记录收款', 'Log payment')),
              ),
            ],
          ),
        ]),
        heading(tr(context, '费用明细', 'Items')),
        panel(context, [
          if (charges.isEmpty)
            Text(
              tr(
                context,
                '添加配件、耗材或人工费即可生成报价。',
                'Add parts, supplies or labor to prepare a quote.',
              ),
            ),
          for (final item in charges) ...[
            _line(context, item, false),
            const Divider(height: 16),
          ],
          if (charges.isNotEmpty)
            _amount(context, tr(context, '成本合计（内部）', 'Internal cost'), cost),
        ]),
        heading(tr(context, '收款明细', 'Payments')),
        panel(context, [
          if (payments.isEmpty)
            Text(tr(context, '尚未记录订金或收款。', 'No payments or deposits yet.')),
          for (final (index, item) in payments.indexed) ...[
            if (index != 0) const Divider(height: 16),
            _line(context, item, true),
          ],
          const SizedBox(height: 10),
          Text(
            tr(
              context,
              '仅记录金额，不处理支付。',
              'For your records only. Payments are not processed.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ]),
      ],
    );
  }

  Widget _line(BuildContext context, RowData item, bool payment) {
    final name = payment ? _paymentType(context, item) : item.s('name');
    final amount = payment
        ? item.i('amount')
        : item.i('quantity') * item.i('price');
    final sub = payment
        ? [dateLabel(item.s('paidAt'), time: true), item.s('method')]
        : [
            _chargeTypes(context)[item.s('type')] ?? '',
            '${item.i("quantity")} × ${money(item.i("price"))}',
            if (item.i('cost') > 0)
              '${tr(context, "成本单价", "Unit cost")} ${money(item.i("cost"))}',
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _amount(context, name, amount),
        Text(
          sub.where((e) => e.isNotEmpty).join(' · '),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (item.s('note').isNotEmpty) Text(item.s('note')),
        Wrap(
          alignment: WrapAlignment.end,
          children: [
            TextButton(
              onPressed: () =>
                  onEdit(payment ? _Edit.payment : _Edit.charge, item),
              child: Text(tr(context, '编辑', 'Edit')),
            ),
            TextButton(
              onPressed: () => onRemove(item, payment),
              child: Text(
                tr(context, '删除', 'Delete'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
