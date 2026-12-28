const int maxMoneyCents = 999999999999;

final _moneyPattern = RegExp(
  r'^(\d{1,10}|\d{1,3}(?:,\d{3}){1,3})(?:\.(\d{1,2}))?$',
);

int? parseMoneyToCents(String raw, {bool allowZero = false}) {
  final match = _moneyPattern.firstMatch(raw.trim());
  if (match == null) return null;
  final digits = match.group(1)!.replaceAll(',', '');
  if (digits.length > 10) return null;
  final whole = int.parse(digits);
  final fractionRaw = match.group(2) ?? '';
  final fraction = fractionRaw.isEmpty
      ? 0
      : int.parse(fractionRaw.padRight(2, '0'));
  final cents = whole * 100 + fraction;
  if (cents > maxMoneyCents || (!allowZero && cents == 0)) return null;
  return cents;
}

String formatMoney(int cents, String currency) {
  final negative = cents < 0;
  final absolute = cents.abs();
  final whole = absolute ~/ 100;
  final fraction = (absolute % 100).toString().padLeft(2, '0');
  final digits = whole.toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return '${negative ? '−' : ''}$currency${buffer.toString()}.$fraction';
}
