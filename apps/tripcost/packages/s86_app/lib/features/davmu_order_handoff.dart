import 'dart:convert';

import '../core/app_state.dart';

/// 只给对应的 Davmu 跟随者页面提供它实际读取的订单字段。
class DavmuOrderHandoff {
  DavmuOrderHandoff._(
    this._owner,
    this._generation,
    this._h5Base,
    this.url,
    this._order,
  );

  static DavmuOrderHandoff? forOrder(
    AppState app,
    Map<String, dynamic> order, {
    required bool historical,
  }) {
    final rawId = order['position_id'];
    final id = rawId is int || rawId is String ? '$rawId' : '';
    final deployment = Uri.tryParse(app.runtime.h5BaseUrl);
    final lines = app.accessLines;
    final h5 =
        deployment != null && lines?.isSharedWebOrigin(deployment) == true
        ? Uri.tryParse(lines!.directH5Base)
        : deployment;
    if (!app.loggedIn ||
        !app.api.isCustomer ||
        !RegExp(r'^[1-9][0-9]{0,15}$').hasMatch(id) ||
        BigInt.parse(id) > BigInt.from(9007199254740991) ||
        h5 == null ||
        !h5.isScheme('https') ||
        h5.host.isEmpty ||
        h5.userInfo.isNotEmpty ||
        h5.hasQuery ||
        h5.hasFragment) {
      return null;
    }
    final root = h5.path
        .replaceFirst(RegExp(r'/polymer/?$'), '')
        .replaceFirst(RegExp(r'/+$'), '');
    final url = h5.replace(
      path: '$root/davmu/documentary/detail/profitOrder',
      queryParameters: {'position_id': id, 'active': historical ? '1' : '0'},
    );
    final provider = order['sp_info'];
    Object? scalar(dynamic value) =>
        value is String || value is bool || (value is num && value.isFinite)
        ? value
        : null;
    return DavmuOrderHandoff._(
      app,
      app.api.sessionGeneration,
      app.h5BaseUrl,
      url,
      jsonEncode({
        for (final field in [
          'symbol',
          'symbol_alias',
          'symbol_group',
          'direction',
          'lots',
          'open_price',
          'close_price',
        ])
          field: scalar(order[field]),
        'position_id': rawId,
        'sp_info': {
          'share_profit': provider is Map
              ? scalar(provider['share_profit'])
              : null,
        },
      }),
    );
  }

  final AppState _owner;
  final int _generation;
  final String _h5Base;
  final Uri url;
  String? _order;

  bool matches(AppState app, String target) =>
      identical(_owner, app) &&
      app.loggedIn &&
      app.api.isCustomer &&
      app.api.sessionGeneration == _generation &&
      app.h5BaseUrl == _h5Base &&
      Uri.tryParse(target) == url;

  String? read(AppState app, String target) =>
      matches(app, target) ? _order : null;

  void clear(AppState app, String target) {
    if (matches(app, target)) _order = null;
  }
}
