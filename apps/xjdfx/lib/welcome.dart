import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'privacy_policy.dart';
import 'store.dart';
import 'ui.dart';
import 'settings.dart';

class TicketArt extends StatelessWidget {
  const TicketArt({super.key, this.size = 216});
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: size,
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: 310,
          height: 226,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(child: CustomPaint(painter: _Sketch())),
              Transform.translate(
                offset: const Offset(8, -4),
                child: Transform.rotate(
                  angle: -.12,
                  child: Container(
                    width: 144,
                    height: 184,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 17,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(17),
                      boxShadow: const [
                        BoxShadow(
                          blurRadius: 24,
                          offset: Offset(0, 8),
                          color: Color(0x33233482),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Icon(
                              Icons.home_repair_service_rounded,
                              color: blue,
                              size: 34,
                            ),
                            Text(
                              'XJDFX',
                              style: TextStyle(
                                color: blue,
                                fontWeight: FontWeight.w900,
                                fontSize: 11,
                                letterSpacing: 1,
                              ),
                              textScaler: TextScaler.noScaling,
                            ),
                          ],
                        ),
                        for (final width in [102.0, 78.0, 90.0])
                          Container(
                            height: 7,
                            width: width,
                            margin: const EdgeInsets.only(top: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xffdbe5fa),
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: List.generate(
                            13,
                            (_) => Container(
                              width: 5,
                              height: 2,
                              color: const Color(0xffc9dafa),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            for (final width in [
                              4.0,
                              2.0,
                              5.0,
                              3.0,
                              2.0,
                              4.0,
                              6.0,
                              2.0,
                              2.0,
                              5.0,
                              2.0,
                              4.0,
                              2.0,
                              5.0,
                            ])
                              Container(
                                height: 18,
                                width: width,
                                color: blue,
                                margin: const EdgeInsets.only(right: 2.7),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 40,
                bottom: 22,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xff08ad91),
                    border: Border.all(
                      color: const Color(0xffddfff5),
                      width: 4,
                    ),
                  ),
                  padding: const EdgeInsets.all(9),
                  child: const Icon(
                    Icons.check_rounded,
                    size: 43,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Sketch extends CustomPainter {
  @override
  void paint(Canvas c, Size size) {
    final paint = Paint()..color = const Color(0x1976a1ff);
    c.drawOval(const Rect.fromLTWH(16, 34, 278, 174), paint);
    c.save();
    c.translate(121, 110);
    c.rotate(-.32);
    paint.shader = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xff548fff), Color(0xff123ec6)],
    ).createShader(const Rect.fromLTWH(-80, -90, 150, 178));
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-72, -86, 141, 175),
        const Radius.circular(16),
      ),
      paint,
    );
    c.restore();
    paint.shader = null;
    for (int i = 0; i < 4; i++) {
      c.save();
      c.translate(
        [34, 251, 74, 270][i].toDouble(),
        [108, 45, 195, 112][i].toDouble(),
      );
      c.rotate(.17);
      paint.color = i.isEven
          ? const Color(0xff6998f9)
          : const Color(0xffffb443);
      final r = i == 1 ? 13.0 : 7.0;
      final path = Path();
      for (int p = 0; p < 8; p++) {
        final theta = p * math.pi / 4;
        final rad = p.isEven ? r : r * .34;
        path.lineTo(math.cos(theta) * rad, math.sin(theta) * rad);
      }
      path.close();
      c.drawPath(path, paint);
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_Sketch old) => false;
}

class Welcome extends StatelessWidget {
  const Welcome({super.key, required this.store, this.replay = false});
  final Store store;
  final bool replay;
  @override
  Widget build(BuildContext c) {
    String l(String z, String e) => tr(c, z, e);
    void enter() {
      if (replay) {
        Navigator.pop(c);
        return;
      }
      try {
        store.configure({'onboarded': true});
      } catch (_) {
        toast(
          c,
          l('保存失败，请检查存储空间并重试。', 'Could not save. Check free space and retry.'),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: replay,
        title: const Text(
          'XJDFX',
          style: TextStyle(letterSpacing: 1.5, fontWeight: FontWeight.w900),
        ),
        actions: [
          if (!replay)
            TextButton(onPressed: enter, child: Text(l('跳过', 'Skip'))),
        ],
      ),
      body: centered(
        ListView(
          padding: EdgeInsets.fromLTRB(24, 12, 24, tail(c)),
          children: [
            const TicketArt(),
            const SizedBox(height: 18),
            Text(
              l('从接机到交付', 'From intake to pickup'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: -.6,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l('一张工单，记清每次维修。', 'Keep every repair on one ticket.'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Theme.of(c).colorScheme.onSurfaceVariant,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 26),
            panel(c, [
              for (final item in [
                (
                  Icons.add_box_outlined,
                  l('选设备、写故障即可接机', 'Start with the device and issue'),
                ),
                (
                  Icons.photo_camera_outlined,
                  l('标记损伤，核对报价和交付单', 'Mark damage, quote and issue receipts'),
                ),
                (
                  Icons.lock_outline_rounded,
                  l(
                    '资料仅存本机，请定期备份',
                    'Stored on this device. Back up regularly.',
                  ),
                ),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Row(
                    children: [
                      Icon(item.$1, color: Theme.of(c).colorScheme.primary),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Text(
                          item.$2,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ]),
            if (!replay)
              TextButton(
                onPressed: () => push(c, ShopPage(store: store)),
                child: Text(l('填写店铺资料（选填）', 'Add shop details (optional)')),
              ),
          ],
        ),
      ),
      bottomNavigationBar: actionBar(
        c,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            primary(
              replay ? l('完成', 'Done') : l('进入工作台', 'Get started'),
              enter,
            ),
            const PrivacyPolicyButton(),
          ],
        ),
      ),
    );
  }
}
