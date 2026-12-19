import 'dart:convert';
import 'package:crypto/crypto.dart';

/// Format canonique PARTAGÉ avec le serveur (backend DeviceSignature.php). Vecteurs : docs/sync-test-vectors.json.
Object? _sort(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => k.toString()).toList()..sort();
    return {for (final k in keys) k: _sort(v[k])};
  }
  if (v is List) return v.map(_sort).toList();
  return v;
}

String canonicalJson(Object? v) => jsonEncode(_sort(v));
String payloadSha256(Object payload) => sha256.convert(utf8.encode(canonicalJson(payload))).toString();

String canonicalOperation({
  required String opId, required String deviceId, required String idempotencyKey, required String nonce,
  required String clientTs, required String action, String? entityId, int? baseVersion, required Object payload,
}) =>
    ['CIVITAS-OP-V1', opId, deviceId, idempotencyKey, nonce, clientTs, action, entityId ?? '-', baseVersion?.toString() ?? '-', payloadSha256(payload)].join('\n');

/// Horodatage au format du serveur : AAAA-MM-JJTHH:MM:SSZ (UTC, sans fraction).
String utcStamp(DateTime t) => '${t.toUtc().toIso8601String().split('.').first}Z';
