import 'package:flutter/material.dart';

import 'ui.dart';

Future<void> openPrivacyPolicy(BuildContext context) async {
  final url = tr(
    context,
    'https://xdjfx1.com/privacy.html?lang=zh',
    'https://xdjfx1.com/privacy.html?lang=en',
  );
  final opened = await deviceRequest('openPrivacyPolicy', {'url': url});
  if (opened || !context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr(c, '隐私政策', 'Privacy policy')),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr(
              c,
              '无法打开浏览器。你可以复制下方链接，稍后查看隐私政策。',
              'Could not open a browser. Copy the link below to read the policy later.',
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
      ],
    ),
  );
}

class PrivacyPolicyButton extends StatelessWidget {
  const PrivacyPolicyButton({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => openPrivacyPolicy(context),
    icon: const Icon(Icons.open_in_new_rounded, size: 17),
    label: Text(tr(context, '隐私政策', 'Privacy policy')),
  );
}
