import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/app_scope.dart';
import 's86_widgets.dart';

class Mt5TerminalAccessCard extends StatelessWidget {
  const Mt5TerminalAccessCard({
    super.key,
    required this.account,
    this.compact = false,
  });

  final Map<String, dynamic> account;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final a = account;
    final t = AppScope.of(context).t, access = asMap(a['terminal_access']);
    final theme = Theme.of(context);
    final secondary = configuredColor(context, 'var(--color-text-2)');
    const accent = Color(0xff2d7aff);
    Widget row(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              t(label),
              style: TextStyle(color: secondary, fontSize: 13, height: 20 / 13),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            flex: 2,
            child: Align(alignment: Alignment.centerRight, child: value),
          ),
        ],
      ),
    );
    Widget copyValue(String value) => InkWell(
      onTap: value.isEmpty
          ? null
          : () async {
              await Clipboard.setData(ClipboardData(text: value));
              if (context.mounted) showMessage(context, t('copy_success'));
            },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              value.isEmpty ? '--' : value,
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 13, height: 20 / 13),
            ),
          ),
          if (value.isNotEmpty) ...[
            const SizedBox(width: 4),
            const Icon(Icons.description_outlined, size: 14),
          ],
        ],
      ),
    );
    final addresses = [
      if (access['addresses'] case final List addresses)
        for (final address in addresses)
          if (textValue(address).isNotEmpty) textValue(address),
    ];
    return Container(
      margin: compact
          ? const EdgeInsets.only(top: 12)
          : const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: compact
          ? const EdgeInsets.only(top: 12)
          : const EdgeInsets.all(14),
      decoration: compact
          ? BoxDecoration(
              border: Border(
                top: BorderSide(color: theme.dividerColor, width: .5),
              ),
            )
          : BoxDecoration(
              color: configuredColor(context, 'var(--color-bg-card-2)'),
              borderRadius: BorderRadius.circular(12),
            ),
      child: Column(
        children: [
          if (!compact)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                t('mt5Terminal.notice'),
                style: const TextStyle(color: accent),
              ),
            ),
          row(
            'mt5Terminal.login',
            copyValue(textValue(access['login'], textValue(a['id']))),
          ),
          row(
            'mt5Terminal.server',
            copyValue(textValue(access['server_name'])),
          ),
          if (addresses.isNotEmpty)
            row(
              'mt5Terminal.addresses',
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final address in addresses)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: copyValue(address),
                    ),
                ],
              ),
            ),
          for (final type in ['main', 'investor'])
            row(
              type == 'main'
                  ? 'mt5Terminal.mainPassword'
                  : 'mt5Terminal.investorPassword',
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                children: [
                  Text(
                    t(
                      access['${type}_password_set'] == true
                          ? 'mt5Terminal.passwordSet'
                          : 'mt5Terminal.passwordNotSet',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      height: 20 / 13,
                      color:
                          type == 'main' && access['main_password_set'] != true
                          ? const Color(0xffff8a00)
                          : null,
                    ),
                  ),
                  InkWell(
                    onTap: () => openLink(
                      context,
                      '/mine/mt5-terminal-password?account_id=${a['id']}&type=$type',
                    ),
                    child: Text(
                      t(
                        access['${type}_password_set'] == true
                            ? 'mt5Terminal.changePassword'
                            : 'mt5Terminal.setPassword',
                      ),
                      style: const TextStyle(
                        color: accent,
                        fontSize: 13,
                        height: 20 / 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 38,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => openLink(
                context,
                'https://www.metatrader5.com/en/download',
                params: {'presentation': 'h5'},
              ),
              child: Text(t('mt5Terminal.download')),
            ),
          ),
          if (!compact)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                t('mt5Terminal.dataHint'),
                style: TextStyle(color: secondary, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
