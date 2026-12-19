import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Identité cryptographique de l'appareil (Ed25519). La graine est dans le Keystore/Keychain, jamais dans la base ni dans un fichier.
class DeviceIdentity {
  DeviceIdentity._(this._keyPair, this.publicKey);
  final SimpleKeyPair _keyPair;
  final List<int> publicKey;
  static final _alg = Ed25519();

  static Future<DeviceIdentity> fromSeed(List<int> seed) async {
    final kp = await _alg.newKeyPairFromSeed(seed);
    return DeviceIdentity._(kp, (await kp.extractPublicKey()).bytes);
  }

  static Future<DeviceIdentity> loadOrCreate(FlutterSecureStorage store) async {
    var hex = await store.read(key: 'device_seed');
    if (hex == null) {
      final r = Random.secure();
      hex = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await store.write(key: 'device_seed', value: hex);
    }
    return fromSeed([for (var i = 0; i < 64; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);
  }

  String get publicKeyBase64 => base64.encode(publicKey);
  Future<List<int>> sign(List<int> message) async => (await _alg.sign(message, keyPair: _keyPair)).bytes;
}
