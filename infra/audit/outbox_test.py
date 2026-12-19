#!/usr/bin/env python3
"""Test de la file d'envoi hors connexion (Flutter) SANS Flutter : la requête `pending()` et le schéma `outbox` sont LUS dans mobile/lib/sync/local_db.dart puis exécutés avec SQLite.
Garantit les règles du moteur : un conflit retient les opérations suivantes du dossier ; une opération en attente de nouvel essai retient les suivantes ; au plus une opération par dossier et par lot.
Ce test ne remplace pas `flutter test` (CI), il protège la requête quand le SDK n'est pas disponible. Usage : python3 infra/audit/outbox_test.py"""
import re, sqlite3, os, sys
ROOT = os.environ.get('AUDIT_ROOT') or os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
src = open(os.path.join(ROOT, 'mobile/lib/sync/local_db.dart'), encoding='utf-8').read()
schema = re.search(r"CREATE TABLE IF NOT EXISTS outbox \(.*?\);", src, re.S).group(0)
query = re.search(r"List<OutboxOp> pending\(int nowMs, int limit\) => db\.select\('''(.*?)'''", src, re.S).group(1)
ok = ko = 0
def check(name, cond, detail=''):
    global ok, ko
    ok += bool(cond); ko += not cond; print(('  ok   ' if cond else '  FAIL ') + name + ('' if cond else f' : {detail}'))
def fresh():
    c = sqlite3.connect(':memory:'); c.row_factory = sqlite3.Row; c.execute(schema); return c
def add(c, op, ent, action, status='PENDING', nxt=0):
    c.execute("INSERT INTO outbox(op_id, idempotency_key, nonce, client_ts, action, entity_id, payload, signature, status, next_attempt_at) VALUES (?,?,?,?,?,?,?,?,?,?)", (op, 'k' + op, 'n' + op, '2026-11-18T10:00:00Z', action, ent, '{}', 's', status, nxt))
def pending(c, now=1000, limit=100): return [r['op_id'] for r in c.execute(query, [now, limit])]

c = fresh(); [add(c, f'a{i}', f'E{i}', 'CREATE_DRAFT') for i in range(3)]
check('dossiers distincts : tous dans le même lot', pending(c) == ['a0', 'a1', 'a2'], pending(c))
c = fresh(); add(c, 'c', 'E', 'CREATE_DRAFT'); add(c, 'u', 'E', 'UPDATE_DRAFT'); add(c, 's', 'E', 'SUBMIT')
check('même dossier : UNE seule opération par lot (la plus ancienne)', pending(c) == ['c'], pending(c))
c.execute("UPDATE outbox SET status='APPLIED' WHERE op_id='c'"); check('après accusé de la première : la suivante part', pending(c) == ['u'], pending(c))
c.execute("UPDATE outbox SET status='APPLIED' WHERE op_id='u'"); check('puis la dernière, dans l\'ordre', pending(c) == ['s'], pending(c))
c = fresh(); add(c, 'c', 'E', 'CREATE_DRAFT'); add(c, 'u', 'E', 'UPDATE_DRAFT'); c.execute("UPDATE outbox SET status='CONFLICT' WHERE op_id='c'")
check('CONFLIT sur la première : les suivantes ne sont PAS envoyées', pending(c) == [], pending(c))
for st in ('REJECTED', 'QUARANTINED'):
    c = fresh(); add(c, 'c', 'E', 'CREATE_DRAFT'); add(c, 'u', 'E', 'UPDATE_DRAFT'); c.execute("UPDATE outbox SET status=? WHERE op_id='c'", (st,))
    check(f'{st} sur la première : les suivantes retenues', pending(c) == [], pending(c))
c = fresh(); add(c, 'c', 'E', 'CREATE_DRAFT', nxt=5000); add(c, 'u', 'E', 'UPDATE_DRAFT', nxt=0)
check('première en attente d\'un nouvel essai : la suivante NE la double PAS (ordre préservé)', pending(c, now=1000) == [], pending(c, now=1000))
check('l\'attente écoulée : la première repart seule', pending(c, now=6000) == ['c'], pending(c, now=6000))
c = fresh(); add(c, 'c', 'E', 'CREATE_DRAFT'); add(c, 'x', 'F', 'CREATE_DRAFT'); c.execute("UPDATE outbox SET status='CONFLICT' WHERE op_id='c'")
check('un conflit sur un dossier ne bloque pas les AUTRES dossiers', pending(c) == ['x'], pending(c))
c = fresh(); [add(c, f'd{i}', f'E{i}', 'CREATE_DRAFT') for i in range(250)]
check('250 dossiers distincts, lots de 100 : 100 puis 100 puis 50', [len(pending(c)), (c.execute("UPDATE outbox SET status='APPLIED' WHERE seq<=100"), len(pending(c)))[1], (c.execute("UPDATE outbox SET status='APPLIED' WHERE seq<=200"), len(pending(c)))[1]] == [100, 100, 50])
c = fresh(); add(c, 'c1', 'E', 'CREATE_DRAFT'); add(c, 'u1', 'E', 'UPDATE_DRAFT'); add(c, 'c2', 'F', 'CREATE_DRAFT'); add(c, 'u2', 'F', 'UPDATE_DRAFT')
check('ordre global préservé entre dossiers', pending(c) == ['c1', 'c2'], pending(c))
print(f'\nRésultat : {ok} réussis, {ko} échoués'); sys.exit(1 if ko else 0)
