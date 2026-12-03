import 'package:flutter/material.dart';

import '../core/app_scope.dart';
import 's86_widgets.dart';

typedef AccountSafetyOption = ({
  String icon,
  String label,
  String action,
  String? destination,
});

Future<String?> showAccountSafetySheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<AccountSafetyOption> options,
}) {
  final t = AppScope.of(context).t;
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: configuredColor(context, 'var(--color-bg-card)'),
    barrierColor: configuredColor(context, 'var(--color-popup-overlay)'),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheet) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.topRight,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: Column(
                    children: [
                      const S86Image(
                        'assets/images/profile/infoNu.svg',
                        width: 108,
                        height: 108,
                      ),
                      Text(
                        t(title),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (subtitle != null)
                        Text(
                          t(subtitle),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: configuredColor(
                              sheet,
                              'var(--color-text-2)',
                            ),
                            fontSize: 12,
                          ),
                        ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: t('close'),
                  onPressed: () => Navigator.pop(sheet),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: configuredColor(sheet, 'var(--color-bg)'),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  for (final option in options)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          S86Image(
                            'assets/images/profile/${option.icon}.svg',
                            width: 24,
                            height: 24,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              t(option.label),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Flexible(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                minimumSize: const Size(0, 32),
                                shape: const StadiumBorder(),
                                textStyle: Theme.of(
                                  sheet,
                                ).textTheme.labelLarge?.copyWith(fontSize: 13),
                              ),
                              onPressed: option.destination == null
                                  ? null
                                  : () => Navigator.pop(
                                      sheet,
                                      option.destination,
                                    ),
                              child: Text(
                                t(option.action),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: 48,
                minWidth: double.infinity,
              ),
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: configuredColor(sheet, 'var(--color-text)'),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(sheet),
                child: Text(t('cancel')),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
