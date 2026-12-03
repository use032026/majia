part 'phone_metadata.g.dart';

/// 兼容早期记住账号记录中仅保存区号的手机号。
String? primaryPhoneRegion(String dialCode) =>
    _regionsByCode[dialCode.replaceFirst('+', '')]?.first;

String? phoneRegionDialCode(String region) {
  final code = _regions[region]?.callingCode;
  return code == null ? null : '+$code';
}

/// 使用 H5 锁定的 mobile 号码规则校验输入。地区是本地号码的默认解释，
/// 带国际前缀的号码按其实际区号校验。仅校验，不修改表单或接口参数。
bool isValidMobileNumber(String value, String countryKey) {
  if (countryKey.isEmpty) return false;
  final digits = _parsePhoneDigits(value);
  if (digits == null) return false;
  if (digits.startsWith('+')) return _validInternational(digits.substring(1));

  final plan = _regions[countryKey];
  if (plan == null) return false;
  final idd = _matchPrefix(digits, plan.idd);
  if (idd != null && idd.end < digits.length && digits[idd.end] != '0') {
    return _validInternational(digits.substring(idd.end));
  }

  final national = _stripNationalPrefix(digits, plan, countryKey);
  final code = plan.callingCode;
  if (digits.startsWith(code)) {
    final shorter = digits.substring(code.length);
    final shorterNational = _stripNationalPrefix(shorter, plan);
    if (national.length > plan.lengths.last ||
        (!_matches(national, plan.pattern) &&
            _matches(shorterNational, plan.pattern))) {
      return _validInternational(digits);
    }
  }
  final detected = _detectRegion(code, national);
  return _validNational(national, _regions[detected] ?? plan);
}

final _start = RegExp(_phoneStart);
final _trailing = RegExp(_phoneTrailing);
final _shape = RegExp('^$_phonePattern\$', caseSensitive: false);
final _extension = RegExp(_phoneExtension, caseSensitive: false);
final _contextNumber = RegExp(
  '^\\+[()$_phoneDigits.\\-]*[$_phoneDigits][()$_phoneDigits.\\-]*\$',
);
final _contextDomain = RegExp(
  '^(?:[$_phoneDigits]+(?:-+[$_phoneDigits]+)*\\.)*'
  '[a-zA-Z]+(?:-+[$_phoneDigits]+)*\\.?\$',
);

String? _parsePhoneDigits(String value) {
  if (value.isEmpty || value.length > 250) return null;
  const contextMarker = ';phone-context=';
  final contextStart = value.indexOf(contextMarker);
  String number;
  if (contextStart >= 0) {
    final phoneContext = value
        .substring(contextStart + contextMarker.length)
        .split(';')
        .first;
    if (!_contextNumber.hasMatch(phoneContext) &&
        !_contextDomain.hasMatch(phoneContext)) {
      return null;
    }
    final tel = value.indexOf('tel:');
    if (tel >= contextStart) return null;
    number =
        (phoneContext.startsWith('+') ? phoneContext : '') +
        value.substring(tel < 0 ? 0 : tel + 4, contextStart);
  } else {
    final start = _start.firstMatch(value)?.start;
    if (start == null) return null;
    number = value.substring(start).replaceFirst(_trailing, '');
  }
  final subaddress = number.indexOf(';isub=');
  if (subaddress > 0) number = number.substring(0, subaddress);
  if (!_shape.hasMatch(number)) return null;
  final extension = _extension.firstMatch(number);
  if (extension != null) number = number.substring(0, extension.start);

  final normalized = StringBuffer();
  if (number.startsWith('+')) normalized.write('+');
  for (final char in number.codeUnits) {
    for (final zero in const [0x30, 0xff10, 0x0660, 0x06f0]) {
      final digit = char - zero;
      if (digit < 0 || digit > 9) continue;
      normalized.write(digit);
      break;
    }
  }
  return normalized.toString();
}

bool _validInternational(String digits) {
  for (var length = 1; length <= 3 && length < digits.length; length++) {
    final code = digits.substring(0, length);
    final primary =
        _regions[_regionsByCode[code]?.first] ?? _nonGeographic[code];
    if (primary == null) continue;
    final national = _stripNationalPrefix(digits.substring(length), primary);
    final detected = _detectRegion(code, national);
    return _validNational(national, _regions[detected] ?? primary);
  }
  return false;
}

String _stripNationalPrefix(String digits, _PhonePlan plan, [String? region]) {
  final prefix = _matchPrefix(digits, plan.nationalPrefix);
  if (prefix == null) return digits;
  final rest = digits.substring(prefix.end);
  final replacement = plan.transform;
  final transformed =
      replacement != null &&
          prefix.groupCount > 0 &&
          (prefix[prefix.groupCount]?.isNotEmpty ?? false)
      ? replacement.replaceAllMapped(
              RegExp(r'\$(\d+)'),
              (match) => prefix[int.parse(match[1]!)] ?? '',
            ) +
            rest
      : rest;
  if (_matches(digits, plan.pattern) && !_matches(transformed, plan.pattern)) {
    return digits;
  }
  final detected = region ?? _detectRegion(plan.callingCode, transformed);
  final lengths = (_regions[detected] ?? plan).lengths;
  return lengths.contains(transformed.length) ||
          transformed.length > lengths.last
      ? transformed
      : digits;
}

String? _detectRegion(String code, String national) {
  final regions = _regionsByCode[code];
  if (regions == null) return null;
  if (regions.length == 1) return regions.single;
  for (final region in regions) {
    final plan = _regions[region]!;
    final leading = plan.leading;
    if (leading != null
        ? _matchPrefix(national, leading) != null
        : plan.types != null && _validNational(national, plan)) {
      return region;
    }
  }
  return null;
}

bool _validNational(String number, _PhonePlan plan) {
  if (number.length < 2 ||
      number.length > 17 ||
      !_matches(number, plan.pattern)) {
    return false;
  }
  return plan.types?.any(
        (type) =>
            (type.lengths?.contains(number.length) ?? true) &&
            _matches(number, type.pattern),
      ) ??
      true;
}

RegExpMatch? _matchPrefix(String value, String? pattern) =>
    pattern == null || pattern.isEmpty
    ? null
    : RegExp('^(?:$pattern)').firstMatch(value);

bool _matches(String value, String pattern) =>
    _matchPrefix(value, '(?:$pattern)\$') != null;

class _PhonePlan {
  const _PhonePlan(
    this.callingCode,
    this.idd,
    this.pattern,
    this.lengths, {
    this.nationalPrefix,
    this.transform,
    this.leading,
    this.types,
  });

  final String callingCode, idd, pattern;
  final List<int> lengths;
  final String? nationalPrefix, transform, leading;
  final List<_PhoneType>? types;
}

class _PhoneType {
  const _PhoneType(this.pattern, [this.lengths]);

  final String pattern;
  final List<int>? lengths;
}
