import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';

class OutboxOp {
  OutboxOp(this.seq, this.opId, this.idempotencyKey, this.nonce, this.clientTs, this.action, this.entityId, this.baseVersion, this.payload, this.signature, this.attempts);
  final int seq; final String opId, idempotencyKey, nonce, clientTs, action, entityId, signature; final int? baseVersion; final Map<String, dynamic> payload; final int attempts;
  Map<String, dynamic> toWire() => {'op_id': opId, 'idempotency_key': idempotencyKey, 'nonce': nonce, 'client_ts': clientTs, 'action': action,
      'entity_id': entityId, 'base_version': baseVersion, 'payload': payload, 'signature': signature};
}

class Draft {
  Draft(this.entityId, this.reference, this.status, this.birthDate, this.content, this.confirmedVersion, this.expectedVersion, this.dirty, this.flag);
  final String entityId; final String? reference; final String status, birthDate; final Map<String, dynamic> content;
  final int confirmedVersion, expectedVersion; final bool dirty; final String? flag;   // flag : null | CONFLICT | REJECTED
}

/// Base locale. En production, ouverte UNIQUEMENT via [openEncrypted] (SQLCipher) ; le constructeur sert aux tests.
class LocalDb {
  LocalDb(this.db) { _migrate(); }
  final Database db;

  static LocalDb openEncrypted(String path, String hexKey) {
    final db = sqlite3.open(path);
    if (db.select('PRAGMA cipher_version;').isEmpty) {
      db.dispose();
      throw StateError('SQLCipher indisponible : refus d\'ouvrir une base non chiffrée.');
    }
    db.execute("PRAGMA key = \"x'$hexKey'\";");
    db.select('SELECT count(*) FROM sqlite_master;');   // échoue si la clé est incorrecte
    return LocalDb(db);
  }

  void _migrate() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT, op_id TEXT UNIQUE NOT NULL, idempotency_key TEXT NOT NULL, nonce TEXT NOT NULL,
        client_ts TEXT NOT NULL, action TEXT NOT NULL, entity_id TEXT NOT NULL, base_version INTEGER, payload TEXT NOT NULL, signature TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'PENDING', detail TEXT, attempts INTEGER NOT NULL DEFAULT 0, next_attempt_at INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS drafts (entity_id TEXT PRIMARY KEY, reference TEXT, status TEXT NOT NULL, birth_date TEXT NOT NULL, content TEXT NOT NULL,
        confirmed_version INTEGER NOT NULL DEFAULT 0, expected_version INTEGER NOT NULL DEFAULT 0, dirty INTEGER NOT NULL DEFAULT 1, flag TEXT);
      CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);''');
  }

  void enqueue(OutboxOp o) => db.execute(
      'INSERT INTO outbox(op_id, idempotency_key, nonce, client_ts, action, entity_id, base_version, payload, signature) VALUES (?,?,?,?,?,?,?,?,?)',
      [o.opId, o.idempotencyKey, o.nonce, o.clientTs, o.action, o.entityId, o.baseVersion, jsonEncode(o.payload), o.signature]);

  /// Opérations à envoyer, dans l'ordre ; les dossiers en conflit/rejet bloquent leurs opérations suivantes (jamais d'écrasement silencieux).
  /// Au plus UNE opération par dossier et par lot, la plus ancienne : un conflit signalé par le serveur sur la première retient les suivantes (jamais envoyées),
  /// et une opération en attente d'un nouvel essai retient les suivantes du même dossier (ordre préservé).
  List<OutboxOp> pending(int nowMs, int limit) => db.select('''
      SELECT o.* FROM outbox o WHERE o.status = 'PENDING' AND o.next_attempt_at <= ?
        AND o.entity_id NOT IN (SELECT entity_id FROM outbox WHERE status IN ('CONFLICT','REJECTED','QUARANTINED'))
        AND o.seq = (SELECT MIN(p.seq) FROM outbox p WHERE p.entity_id = o.entity_id AND p.status = 'PENDING')
      ORDER BY o.seq LIMIT ?''', [nowMs, limit]).map((r) => OutboxOp(r['seq'] as int, r['op_id'] as String, r['idempotency_key'] as String, r['nonce'] as String,
      r['client_ts'] as String, r['action'] as String, r['entity_id'] as String, r['base_version'] as int?,
      jsonDecode(r['payload'] as String) as Map<String, dynamic>, r['signature'] as String, r['attempts'] as int)).toList();

  int pendingCount() => db.select("SELECT count(*) c FROM outbox WHERE status = 'PENDING'").first['c'] as int;
  int blockedCount() => db.select("SELECT count(*) c FROM outbox WHERE status IN ('CONFLICT','REJECTED','QUARANTINED')").first['c'] as int;
  bool hasPending(String entityId) => db.select("SELECT 1 FROM outbox WHERE entity_id = ? AND status = 'PENDING' LIMIT 1", [entityId]).isNotEmpty;
  void markDone(String opId) => db.execute("UPDATE outbox SET status = 'DONE' WHERE op_id = ?", [opId]);
  void markBlocked(String opId, String status, String? detail) => db.execute('UPDATE outbox SET status = ?, detail = ? WHERE op_id = ?', [status, detail, opId]);
  void scheduleRetry(List<String> opIds, int nextMs) {
    for (final id in opIds) { db.execute('UPDATE outbox SET attempts = attempts + 1, next_attempt_at = ? WHERE op_id = ?', [nextMs, id]); }
  }

  String? meta(String k) { final r = db.select('SELECT v FROM meta WHERE k = ?', [k]); return r.isEmpty ? null : r.first['v'] as String; }
  void setMeta(String k, String v) => db.execute('INSERT INTO meta(k, v) VALUES (?, ?) ON CONFLICT(k) DO UPDATE SET v = excluded.v', [k, v]);

  Draft? draft(String id) {
    final r = db.select('SELECT * FROM drafts WHERE entity_id = ?', [id]);
    return r.isEmpty ? null : _draft(r.first);
  }
  List<Draft> drafts() => db.select('SELECT * FROM drafts ORDER BY rowid DESC').map(_draft).toList();
  Draft _draft(Row r) => Draft(r['entity_id'] as String, r['reference'] as String?, r['status'] as String, r['birth_date'] as String,
      jsonDecode(r['content'] as String) as Map<String, dynamic>, r['confirmed_version'] as int, r['expected_version'] as int, (r['dirty'] as int) == 1, r['flag'] as String?);

  void saveDraft(Draft d) => db.execute('''
      INSERT INTO drafts(entity_id, reference, status, birth_date, content, confirmed_version, expected_version, dirty, flag) VALUES (?,?,?,?,?,?,?,?,?)
      ON CONFLICT(entity_id) DO UPDATE SET reference = excluded.reference, status = excluded.status, birth_date = excluded.birth_date, content = excluded.content,
        confirmed_version = excluded.confirmed_version, expected_version = excluded.expected_version, dirty = excluded.dirty, flag = excluded.flag''',
      [d.entityId, d.reference, d.status, d.birthDate, jsonEncode(d.content), d.confirmedVersion, d.expectedVersion, d.dirty ? 1 : 0, d.flag]);
}
