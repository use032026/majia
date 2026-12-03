import 'api_client.dart';

const agentApiPrefix = '/violet/api/taskcenter/agent';

typedef AgentOwner = ({String userId, String epoch, int line});

class AgentService {
  AgentService(this.api);

  final ApiClient api;
  (AgentOwner, String)? _overviewOwner;
  Future<Map<String, dynamic>>? _pending;
  Map<String, dynamic>? _overview;
  DateTime? _loadedAt;

  AgentOwner get owner => (
    userId: api.userId,
    epoch: api.customerSessionEpoch,
    line: api.accessLineGeneration,
  );

  Future<Map<String, dynamic>> read(
    String endpoint, {
    Map<String, dynamic>? query,
  }) async => _map(await api.get('$agentApiPrefix/$endpoint', query: query));

  Future<Map<String, dynamic>> write(
    String endpoint,
    Map<String, dynamic> payload,
  ) async => _map(await api.post('$agentApiPrefix/$endpoint', payload));

  Future<Map<String, dynamic>> overview({bool refresh = false}) async {
    if (!api.isCustomer) return {};
    final key = (owner, api.locale);
    if (_overviewOwner != key) {
      _overviewOwner = key;
      _overview = null;
      _pending = null;
      _loadedAt = null;
    }
    if (!refresh &&
        _loadedAt != null &&
        DateTime.now().difference(_loadedAt!) < const Duration(seconds: 30)) {
      return _overview!;
    }
    if (_pending != null) return _pending!;
    final request = read('overview').onError<ApiException>((error, stack) {
      if (error.code == 190301) return {'enabled': false};
      Error.throwWithStackTrace(error, stack);
    });
    _pending = request;
    try {
      final data = await request;
      if (_overviewOwner == key && (owner, api.locale) == key) {
        _overview = data;
        _loadedAt = DateTime.now();
      }
      return data;
    } finally {
      if (identical(_pending, request)) _pending = null;
    }
  }

  Future<({bool valid, String name})> checkCode(String code) async {
    final data = await read('check_invite_code', query: {'code': code});
    return (
      valid: data['valid'] == true,
      name: '${data['inviter_name'] ?? ''}',
    );
  }
}

Map<String, dynamic> _map(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
