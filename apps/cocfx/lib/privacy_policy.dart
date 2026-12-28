import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ui.dart';

Future<void> openPrivacyPolicy(BuildContext context) async {
  final url = tr(
    context,
    'https://cocfx.com/privacy.html?lang=zh',
    'https://cocfx.com/privacy.html?lang=en',
  );
  try {
    if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
      return;
    }
  } on Exception {
    // Some devices have no available browser. Keep the link accessible.
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      scrollable: true,
      title: Text(tr(c, '隐私政策', 'Privacy policy')),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              c,
              '无法打开浏览器。请复制链接后在浏览器中查看。',
              'Couldn’t open a browser. Copy the link and open it in a browser.',
            ),
          ),
          const SizedBox(height: 12),
          SelectableText(url),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: Text(tr(c, '关闭', 'Close')),
        ),
        TextButton(
          onPressed: () async {
            try {
              await Clipboard.setData(ClipboardData(text: url));
            } on Exception {
              if (c.mounted) {
                toast(
                  c,
                  tr(c, '请长按链接复制。', 'Touch and hold the link to copy it.'),
                );
              }
              return;
            }
            if (c.mounted) Navigator.pop(c);
            if (context.mounted) {
              toast(context, tr(context, '链接已复制', 'Link copied'));
            }
          },
          child: Text(tr(c, '复制链接', 'Copy link')),
        ),
      ],
    ),
  );
}
