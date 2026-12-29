import 'package:flutter_test/flutter_test.dart';
import 'package:jufu/photo/photo_app.dart';

void main() {
  test('effect strength scales the preset tint without changing its hue', () {
    for (final effect in PhotoEffect.values) {
      final tint = effect.tint;
      if (tint == null) continue;
      expect(effect.tintAt(1), tint, reason: effect.name);
      expect(
        effect.tintAt(.5),
        tint.withValues(alpha: tint.a / 2),
        reason: effect.name,
      );
      expect(effect.tintAt(0), isNull, reason: effect.name);
    }
  });

  test('original and monochrome never add a color overlay', () {
    expect(PhotoEffect.original.tintAt(1), isNull);
    expect(PhotoEffect.grayWhite.tintAt(1), isNull);
  });
}
