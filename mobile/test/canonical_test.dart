import 'dart:convert';
import 'dart:io';
import 'package:civitas_agent/sync/canonical.dart';
import 'package:civitas_agent/sync/device_identity.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> hex(String s) => [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];

void main() {
  // Vecteurs produits par le serveur (backend/tests/Standalone/signature_test.php --write-vectors)
  final v = jsonDecode(File('../docs/sync-test-vectors.json').readAsStringSync()) as Map<String, dynamic>;
  final op = v['op'] as Map<String, dynamic>;

  test('forme canonique identique à celle du serveur (PHP)', () {
    expect(canonicalOperation(opId: op['op_id'] as String, deviceId: op['device_id'] as String, idempotencyKey: op['idempotency_key'] as String,
        nonce: op['nonce'] as String, clientTs: op['client_ts'] as String, action: op['action'] as String, entityId: op['entity_id'] as String?,
        baseVersion: op['base_version'] as int?, payload: op['payload'] as Object), v['canonical']);
  });

  test('clé publique et signature Ed25519 identiques (déterministes)', () async {
    final id = await DeviceIdentity.fromSeed(hex(v['seed_hex'] as String));
    expect(base64.encode(id.publicKey), v['public_key_b64']);
    expect(base64.encode(await id.sign(utf8.encode(v['canonical'] as String))), v['signature_b64']);
  });

  test('payload vide = objet vide, comme le serveur', () {
    expect(canonicalJson(<String, dynamic>{}), '{}');
    expect(payloadSha256(<String, dynamic>{}), sha256.convert(utf8.encode('{}')).toString());
  });

  test('ordre des clés sans effet, caractères accentués conservés', () {
    expect(canonicalJson({'b': 1, 'a': {'y': 'é', 'x': 2}}), '{"a":{"x":2,"y":"é"},"b":1}');
  });

  test('horodatage au format du serveur', () {
    expect(utcStamp(DateTime.utc(2026, 11, 18, 10, 0, 0, 123)), '2026-11-18T10:00:00Z');
  });
}
