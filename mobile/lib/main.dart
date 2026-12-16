// ignore_for_file: deprecated_member_use
// TODO(migration) : package:flutter/material.dart est déprécié depuis Flutter 3.47 au profit de package:material_ui/material_ui.dart ; migration à faire et à tester avec le SDK (cf. docs/DECISIONS.md, D-078).
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'sync/api_client.dart';
import 'sync/device_identity.dart';
import 'sync/local_db.dart';
import 'sync/sync_engine.dart';
import 'ui/app.dart';

const _baseUrl = String.fromEnvironment('CIVITAS_API', defaultValue: 'https://api.civitas.ga');   // domaine à confirmer (cahier 8.1)

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const store = FlutterSecureStorage();
  final api = ApiClient(_baseUrl);

  Future<SyncEngine> engineFactory() async {
    // Clé de la base : 256 bits aléatoires, conservée dans le Keystore/Keychain, jamais écrite en clair sur le disque.
    var key = await store.read(key: 'db_key');
    if (key == null) {
      final r = Random.secure();
      key = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await store.write(key: 'db_key', value: key);
    }
    final dir = await getApplicationSupportDirectory();
    final db = LocalDb.openEncrypted(p.join(dir.path, 'civitas.db'), key);
    final identity = await DeviceIdentity.loadOrCreate(store);
    var deviceId = db.meta('device_id');
    if (deviceId == null) {   // enregistrement unique (exige le réseau) ; l'appareil reste inutilisable tant qu'un administrateur ne l'a pas approuvé
      deviceId = await api.registerDevice('Appareil agent', Theme.of(WidgetsBinding.instance.rootElement!).platform == TargetPlatform.iOS ? 'ios' : 'android', identity.publicKeyBase64);
      db.setMeta('device_id', deviceId);
    }
    return SyncEngine(db: db, api: api, identity: identity, deviceId: deviceId);
  }

  runApp(CivitasApp(api: api, engineFactory: engineFactory));
}
