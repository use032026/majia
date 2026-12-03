import 'package:flutter/services.dart';

enum LoginPasswordPolicy {
  standard,
  mt5;

  static LoginPasswordPolicy fromServer(
    Object? value, {
    bool fallbackMt5 = false,
  }) => switch (value) {
    'MT5' => mt5,
    null || '' when fallbackMt5 => mt5,
    _ => standard,
  };

  static LoginPasswordPolicy fromUser(Map<String, dynamic> user) => fromServer(
    user['password_policy'],
    fallbackMt5: user['mt5_terminal_customer'] == true,
  );

  static final _standardCharacters = RegExp(r'^[A-Za-z0-9]+$');
  static final _mt5Characters = RegExp(r'^[\x21-\x7E]+$');
  static final _letter = RegExp(r'[A-Za-z]');
  static final _digit = RegExp(r'[0-9]');
  static final _upper = RegExp(r'[A-Z]');
  static final _lower = RegExp(r'[a-z]');
  static final _symbol = RegExp(r'[^A-Za-z0-9]');

  int get maxLength => this == mt5 ? 16 : 20;

  String get errorKey =>
      this == mt5 ? 'passwordPolicy.mt5Rule' : 'password_error_format_tips';

  List<TextInputFormatter> get formatters => [
    FilteringTextInputFormatter.allow(
      this == mt5 ? RegExp(r'[\x21-\x7E]') : RegExp(r'[A-Za-z0-9]'),
    ),
    LengthLimitingTextInputFormatter(maxLength),
  ];

  bool _hasValidLength(String value) =>
      value.length >= 8 && value.length <= maxLength;

  bool _hasMt5Kinds(String value) =>
      _upper.hasMatch(value) &&
      _lower.hasMatch(value) &&
      _digit.hasMatch(value) &&
      _symbol.hasMatch(value);

  bool accepts(String value) =>
      _hasValidLength(value) &&
      (this == mt5
          ? _mt5Characters.hasMatch(value) && _hasMt5Kinds(value)
          : _standardCharacters.hasMatch(value) &&
                _letter.hasMatch(value) &&
                _digit.hasMatch(value));

  List<(String, bool)> checklist(String value) => this == mt5
      ? [
          ('passwordPolicy.mt5Length', _hasValidLength(value)),
          ('passwordPolicy.mt5Kinds', _hasMt5Kinds(value)),
        ]
      : [
          ('login2.passwordLengthRule', _hasValidLength(value)),
          ('at_least_one_let', _letter.hasMatch(value)),
          ('at_least_one_num', _digit.hasMatch(value)),
        ];
}
