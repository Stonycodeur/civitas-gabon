import 'dart:convert';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.status, this.code, this.message);
  final int status; final String code, message;
  @override String toString() => message;
}

/// Erreur réseau (hors connexion, délai dépassé) : l'opération reste en file et sera rejouée.
class NetworkUnavailable implements Exception {}

abstract class SyncApi {
  Future<List<Map<String, dynamic>>> push(String deviceId, List<Map<String, dynamic>> ops);
  Future<({List<Map<String, dynamic>> changes, int nextSince})> pull(String deviceId, int since);
  Future<void> checkpoint(String deviceId, int seq);
  Future<bool> refresh();
}

class ApiClient implements SyncApi {
  ApiClient(this.baseUrl, {http.Client? client}) : _http = client ?? http.Client();
  final String baseUrl; final http.Client _http;
  String? accessToken, refreshToken;

  Future<Map<String, dynamic>> _call(String method, String path, {Map<String, dynamic>? body, Map<String, String>? query}) async {
    final uri = Uri.parse('$baseUrl/api/v1$path').replace(queryParameters: query);
    final headers = {'Content-Type': 'application/json', 'Accept': 'application/json', if (accessToken != null) 'Authorization': 'Bearer $accessToken'};
    http.Response r;
    try {
      r = method == 'GET' ? await _http.get(uri, headers: headers).timeout(const Duration(seconds: 30))
                          : await _http.post(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 60));
    } catch (_) { throw NetworkUnavailable(); }
    final json = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    if (r.statusCode >= 400) throw ApiException(r.statusCode, (json['code'] ?? 'ERREUR') as String, (json['message'] ?? 'Une erreur est survenue.') as String);
    return json;
  }

  Future<void> login(String email, String password, String totp) async {
    final j = await _call('POST', '/auth/login', body: {'email': email, 'password': password, 'totp': totp});
    accessToken = j['access_token'] as String; refreshToken = j['refresh_token'] as String;
  }

  @override
  Future<bool> refresh() async {
    if (refreshToken == null) return false;
    try {
      final j = await _call('POST', '/auth/refresh', body: {'refresh_token': refreshToken});
      accessToken = j['access_token'] as String; refreshToken = j['refresh_token'] as String;   // rotation : l'ancien jeton ne sert plus
      return true;
    } on ApiException { return false; }
  }

  Future<String> registerDevice(String label, String platform, String publicKeyB64) async =>
      ((await _call('POST', '/sync/register-device', body: {'label': label, 'platform': platform, 'public_key': publicKeyB64}))['data'] as Map)['device_id'] as String;

  @override
  Future<List<Map<String, dynamic>>> push(String deviceId, List<Map<String, dynamic>> ops) async =>
      ((await _call('POST', '/sync/push', body: {'device_id': deviceId, 'operations': ops}))['data'] as List).cast<Map<String, dynamic>>();

  @override
  Future<({List<Map<String, dynamic>> changes, int nextSince})> pull(String deviceId, int since) async {
    final j = await _call('GET', '/sync/pull', query: {'device_id': deviceId, 'since': '$since', 'limit': '100'});
    return (changes: (j['data'] as List).cast<Map<String, dynamic>>(), nextSince: j['next_since'] as int);
  }

  @override
  Future<void> checkpoint(String deviceId, int seq) async { await _call('POST', '/sync/checkpoint', body: {'device_id': deviceId, 'seq': seq}); }
}
