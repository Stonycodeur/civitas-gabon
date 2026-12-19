import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'api_client.dart';
import 'canonical.dart';
import 'device_identity.dart';
import 'local_db.dart';

enum Link { online, offline, authRequired }

class SyncState {
  const SyncState(this.link, this.pending, this.blocked);
  final Link link; final int pending, blocked;
}

/// Moteur Offline-First : tout est écrit d'abord en local (base chiffrée) puis rejoué par opérations SIGNÉES, idempotentes, dans l'ordre.
/// Un appareil isolé ne produit que des brouillons et des soumissions (RG3) ; le serveur revalide tout et tranche les conflits (jamais de « dernier gagnant »).
class SyncEngine {
  SyncEngine({required this.db, required this.api, required this.identity, required this.deviceId, this.channel = 'MOBILE', this.zoneLevel = 2,
      DateTime Function()? clock, Random? random}) : _clock = clock ?? DateTime.now, _rnd = random ?? Random();
  final LocalDb db; final SyncApi api; final DeviceIdentity identity; final String deviceId, channel; final int zoneLevel;
  final DateTime Function() _clock; final Random _rnd;
  final state = ValueNotifier<SyncState>(const SyncState(Link.offline, 0, 0));
  static const _uuid = Uuid();
  static const batchSize = 100;
  bool _running = false;

  Future<void> _enqueue(String action, String entityId, int? base, Map<String, dynamic> payload) async {
    final opId = _uuid.v4(), idem = _uuid.v4(), nonce = _uuid.v4(), ts = utcStamp(_clock());
    final canon = canonicalOperation(opId: opId, deviceId: deviceId, idempotencyKey: idem, nonce: nonce, clientTs: ts, action: action,
        entityId: entityId, baseVersion: base, payload: payload);
    final sig = base64.encode(await identity.sign(utf8.encode(canon)));
    db.enqueue(OutboxOp(0, opId, idem, nonce, ts, action, entityId, base, payload, sig, 0));
  }

  Map<String, dynamic> _payload(String birthDate, Map<String, dynamic> content) =>
      {'channel': channel, 'zone_level': zoneLevel, 'birth_date': birthDate, 'content': content};

  Future<String> createDraft({required Map<String, dynamic> content, required String birthDate}) async {
    final id = _uuid.v4();
    await _enqueue('CREATE_DRAFT', id, null, _payload(birthDate, content));
    db.saveDraft(Draft(id, null, 'DRAFT', birthDate, content, 0, 1, true, null));   // version attendue après création : 1
    _refresh(); return id;
  }

  Future<void> updateDraft(String id, {required Map<String, dynamic> content, required String birthDate}) async {
    final d = db.draft(id);
    if (d == null || !(d.status == 'DRAFT' || d.status == 'INCOMPLETE') || d.flag != null) throw StateError('Ce dossier n\'est plus modifiable.');
    await _enqueue('UPDATE_DRAFT', id, d.expectedVersion, _payload(birthDate, content));
    db.saveDraft(Draft(id, d.reference, d.status, birthDate, content, d.confirmedVersion, d.expectedVersion + 1, true, null));
    _refresh();
  }

  Future<void> submit(String id) async {
    final d = db.draft(id);
    if (d == null || d.flag != null || !(d.status == 'DRAFT' || d.status == 'INCOMPLETE')) throw StateError('Ce dossier ne peut pas être soumis.');
    await _enqueue('SUBMIT', id, d.expectedVersion, <String, dynamic>{});
    db.saveDraft(Draft(id, d.reference, 'SUBMITTED', d.birthDate, d.content, d.confirmedVersion, d.expectedVersion + 1, true, null));
    _refresh();
  }

  void _refresh([Link? link]) => state.value = SyncState(link ?? state.value.link, db.pendingCount(), db.blockedCount());

  Future<void> syncOnce() async {
    if (_running) return;
    _running = true;
    try {
      while (true) {
        final batch = db.pending(_clock().millisecondsSinceEpoch, batchSize);
        if (batch.isEmpty) break;
        List<Map<String, dynamic>> acks;
        try {
          acks = await _push(batch);
        } on NetworkUnavailable {
          _backoff(batch); _refresh(Link.offline); return;
        } on ApiException catch (e) {
          if (e.status == 401) { _refresh(Link.authRequired); return; }
          if (e.status >= 500 || e.status == 429) { _backoff(batch); _refresh(Link.offline); return; }
          for (final o in batch) { db.markBlocked(o.opId, 'REJECTED', e.message); _flag(o.entityId, 'REJECTED'); }
          continue;
        }
        final byId = {for (final a in acks) a['op_id'] as String: a};
        var progress = false;
        for (final op in batch) {
          final a = byId[op.opId];
          if (a != null) { _applyAck(op, a); progress = true; }
        }
        if (!progress) { _backoff(batch); break; }
      }
      await _pull();
      _refresh(Link.online);
    } on NetworkUnavailable {
      _refresh(Link.offline);
    } on ApiException catch (e) {
      _refresh(e.status == 401 ? Link.authRequired : Link.offline);
    } finally {
      _running = false;
    }
  }

  Future<List<Map<String, dynamic>>> _push(List<OutboxOp> batch) async {
    try {
      return await api.push(deviceId, batch.map((o) => o.toWire()).toList());
    } on ApiException catch (e) {
      if (e.status == 401 && await api.refresh()) return api.push(deviceId, batch.map((o) => o.toWire()).toList());
      rethrow;
    }
  }

  void _applyAck(OutboxOp op, Map<String, dynamic> a) {
    final status = a['status'] as String, version = a['server_version'] as int?, detail = a['detail'] as String?;
    final d = db.draft(op.entityId);
    switch (status) {
      case 'APPLIED':
      case 'DUPLICATE':
        db.markDone(op.opId);
        if (d != null && status == 'APPLIED') {
          db.saveDraft(Draft(d.entityId, d.reference, d.status, d.birthDate, d.content, version ?? d.confirmedVersion, d.expectedVersion, db.hasPending(d.entityId), d.flag));
        }
      case 'CONFLICT':
        db.markBlocked(op.opId, 'CONFLICT', detail); _flag(op.entityId, 'CONFLICT');
      default:   // REJECTED, QUARANTINED
        db.markBlocked(op.opId, status == 'QUARANTINED' ? 'QUARANTINED' : 'REJECTED', detail); _flag(op.entityId, 'REJECTED');
    }
  }

  void _flag(String entityId, String flag) {
    final d = db.draft(entityId);
    if (d != null) db.saveDraft(Draft(d.entityId, d.reference, d.status, d.birthDate, d.content, d.confirmedVersion, d.expectedVersion, d.dirty, flag));
  }

  /// Reprise avec attente exponentielle plafonnée (5 s, 10 s, 20 s… 15 min) + aléa : pas de saturation du serveur au retour du réseau.
  void _backoff(List<OutboxOp> batch) {
    final attempts = batch.map((o) => o.attempts).reduce(max);
    final seconds = min(5 * pow(2, min(attempts, 10)).toInt(), 900);
    db.scheduleRetry(batch.map((o) => o.opId).toList(), _clock().millisecondsSinceEpoch + seconds * 1000 + _rnd.nextInt(1000));
  }

  Future<void> _pull() async {
    var since = int.parse(db.meta('checkpoint') ?? '0');
    while (true) {
      final r = await api.pull(deviceId, since);
      for (final c in r.changes) { _merge(c); }
      if (r.changes.isEmpty) break;
      since = r.nextSince; db.setMeta('checkpoint', '$since');
      await api.checkpoint(deviceId, since);
      if (r.changes.length < 100) break;
    }
  }

  void _merge(Map<String, dynamic> c) {
    final id = c['entity_id'] as String, v = c['version'] as int, status = c['status'] as String;
    final content = c['content'] as Map<String, dynamic>?;
    final d = db.draft(id);
    if (d == null) {
      if (content != null) db.saveDraft(Draft(id, c['reference'] as String?, status, c['birth_date'] as String, content, v, v, false, null));
      return;
    }
    if (d.dirty) return;   // des opérations locales attendent : le serveur tranchera à l'envoi (aucun écrasement silencieux)
    db.saveDraft(Draft(id, (c['reference'] as String?) ?? d.reference, status, (c['birth_date'] as String?) ?? d.birthDate, content ?? d.content, v, v, false, d.flag));
  }
}
