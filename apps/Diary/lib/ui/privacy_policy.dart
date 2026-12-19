import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_text.dart';

Future<void> openPrivacyPolicy(BuildContext context) async {
  final text = AppText.of(context);
  final url = Uri.parse(
    text.isZh
        ? 'https://www.diafx1.com/privacy.html?lang=zh'
        : 'https://www.diafx1.com/privacy.html?lang=en',
  );
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
  } on Exception {
    // A missing browser can throw or return false depending on the platform.
  }
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      title: Text(text.privacyPolicy),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text.privacyOpenFailed),
          const SizedBox(height: 12),
          SelectableText(url.toString()),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(text.dismiss),
        ),
      ],
    ),
  );
}
