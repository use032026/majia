import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_text.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  static const _sections = [
    ('policyRecords', 'policyRecordsBody'),
    ('policyNetwork', 'policyNetworkBody'),
    ('policyStorage', 'policyStorageBody'),
    ('policyClipboard', 'policyClipboardBody'),
    ('policyChildren', 'policyChildrenBody'),
    ('policyContact', 'policyContactBody'),
  ];

  @override
  Widget build(BuildContext context) {
    final text = AppText.of(context);
    final theme = Theme.of(context);
    final bodyStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.6,
    );

    return Scaffold(
      appBar: AppBar(title: Text(text.get('privacyPolicy'))),
      body: SafeArea(
        top: false,
        child: SelectionArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: <Widget>[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Icon(
                            CupertinoIcons.lock_shield,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(height: 12),
                          _heading(text.get('policyOverview'), theme),
                          const SizedBox(height: 8),
                          Text(
                            text.get('policyOverviewBody'),
                            style: bodyStyle,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            text.get('policyEffectiveDate'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  for (final (title, body) in _sections) ...<Widget>[
                    const SizedBox(height: 20),
                    _heading(text.get(title), theme),
                    const SizedBox(height: 6),
                    Text(text.get(body), style: bodyStyle),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String title, ThemeData theme) => Semantics(
    header: true,
    child: Text(title, style: theme.textTheme.titleMedium),
  );
}
