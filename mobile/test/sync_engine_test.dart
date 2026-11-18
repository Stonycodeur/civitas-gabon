import 'dart:convert';
import 'package:civitas_agent/sync/api_client.dart';
import 'package:civitas_agent/sync/canonical.dart';
import 'package:civitas_agent/sync/device_identity.dart';
import 'package:civitas_agent/sync/local_db.dart';
import 'package:civitas_agent/sync/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class FakeApi implements SyncApi {
  final pushed = <List<Map<String, dynamic>>>[];
  bool offline = false;
  String Function(Map<String, dynamic> op) statusFor = (_) => 'APPLIED';
  @override Future<List<Map<String, dynamic>>> push(String deviceId, List<Map<String, dynamic>> ops) async {
    if (offline) throw NetworkUnavailable();
    pushed.add(ops);
    return [for (final o in ops) {'op_id': o['op_id'], 'status': statusFor(o), 'detail': null, 'server_version': (o['base_version'] as int? ?? 0) + 1}];
  }
  @override Future<({List<Map<String, dynamic>> changes, int nextSince})> pull(String deviceId, int since) async => (changes: <Map<String, dynamic>>[], nextSince: since);
  @override Future<void> checkpoint(String deviceId, int seq) async {}
  @override Future<bool> refresh() async => false;
}

Map<String, dynamic> content(String n) => {'child': {'first_name': 'Zoé', 'last_name': n, 'sex': 'F', 'birth_place': 'Lieu'}, 'mother': {'first_name': 'M', 'last_name': 'F'},
    'declarant': {'first_name': 'M', 'last_name': 'F', 'relation': 'mère'}};

Future<(SyncEngine, FakeApi, DeviceIdentity, DateTime Function())> setup() async {
  var now = DateTime.utc(2026, 11, 18, 10);
  final api = FakeApi();
  final id = await DeviceIdentity.fromSeed(List.generate(32, (i) => i));
  final engine = SyncEngine(db: LocalDb(sqlite3.openInMemory()), api: api, identity: id, deviceId: '22222222-2222-4222-8222-222222222222', clock: () => now);
  return (engine, api, id, () => now);
}

void main() {
  test('hors connexion : tout reste en file, avec attente exponentielle', () async {
    final (e, api, _, _) = await setup(); api.offline = true;
    for (var i = 0; i < 3; i++) { await e.createDraft(content: content('N$i'), birthDate: '2026-11-10'); }
    await e.syncOnce();
    expect(e.state.value.link, Link.offline);
    expect(e.state.value.pending, 3);
    api.offline = false; await e.syncOnce();                 // l'attente n'est pas écoulée : rien n'est renvoyé immédiatement
    expect(api.pushed, isEmpty);
  });

  test('au retour du réseau : toutes les opérations sont envoyées puis la file est vide', () async {
    final (e, api, _, now) = await setup();
    for (var i = 0; i < 3; i++) { await e.createDraft(content: content('N$i'), birthDate: '2026-11-10'); }
    await e.syncOnce();
    expect(api.pushed.single.length, 3);
    expect(e.state.value.pending, 0);
    expect(e.state.value.link, Link.online);
    expect(e.db.drafts().every((d) => d.confirmedVersion == 1 && !d.dirty), isTrue);
    expect(now(), isNotNull);
  });

  test('R1 : 250 déclarations envoyées par lots de 100 maximum', () async {
    final (e, api, _, _) = await setup();
    for (var i = 0; i < 250; i++) { await e.createDraft(content: content('N$i'), birthDate: '2026-11-10'); }
    await e.syncOnce();
    expect(api.pushed.map((b) => b.length).toList(), [100, 100, 50]);
    expect(e.state.value.pending, 0);
  });

  test('les opérations sont signées et vérifiables avec la clé publique de l\'appareil', () async {
    final (e, api, id, _) = await setup();
    await e.createDraft(content: content('Sig'), birthDate: '2026-11-10');
    await e.syncOnce();
    final o = api.pushed.single.single;
    final canon = canonicalOperation(opId: o['op_id'] as String, deviceId: '22222222-2222-4222-8222-222222222222', idempotencyKey: o['idempotency_key'] as String,
        nonce: o['nonce'] as String, clientTs: o['client_ts'] as String, action: o['action'] as String, entityId: o['entity_id'] as String?,
        baseVersion: o['base_version'] as int?, payload: o['payload'] as Object);
    expect(base64.encode(await id.sign(utf8.encode(canon))), o['signature']);   // Ed25519 est déterministe
    expect(o['nonce'], isNot(o['idempotency_key']));
  });

  test('conflit : le dossier est signalé et ses opérations suivantes ne sont PAS envoyées', () async {
    final (e, api, _, _) = await setup();
    final id = await e.createDraft(content: content('C'), birthDate: '2026-11-10');
    await e.updateDraft(id, content: content('C2'), birthDate: '2026-11-10');
    api.statusFor = (op) => op['action'] == 'CREATE_DRAFT' ? 'CONFLICT' : 'APPLIED';
    await e.syncOnce();
    expect(e.db.draft(id)!.flag, 'CONFLICT');
    expect(api.pushed.expand((b) => b).where((o) => o['action'] == 'UPDATE_DRAFT'), isEmpty);
    expect(e.state.value.blocked, 1);
    expect(() => e.updateDraft(id, content: content('C3'), birthDate: '2026-11-10'), throwsStateError);
  });

  test('versions attendues : création (1), modification (base 1), soumission (base 2)', () async {
    final (e, api, _, _) = await setup();
    final id = await e.createDraft(content: content('V'), birthDate: '2026-11-10');
    await e.updateDraft(id, content: content('V2'), birthDate: '2026-11-10');
    await e.submit(id);
    await e.syncOnce();
    final ops = api.pushed.expand((b) => b).toList();
    expect(ops.map((o) => o['action']), ['CREATE_DRAFT', 'UPDATE_DRAFT', 'SUBMIT']);
    expect(ops.map((o) => o['base_version']), [null, 1, 2]);
  });

  test('rejet : le dossier est signalé, jamais perdu', () async {
    final (e, api, _, _) = await setup();
    final id = await e.createDraft(content: content('R'), birthDate: '2026-11-10');
    api.statusFor = (_) => 'REJECTED';
    await e.syncOnce();
    expect(e.db.draft(id)!.flag, 'REJECTED');
    expect(e.db.draft(id)!.content['child'], isNotNull);
  });
}
