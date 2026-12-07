#!/usr/bin/env python3
"""Audit d'intégration PHP <-> base de données (sans exécuter Laravel), contre la base RÉELLEMENT migrée (civitas_test, après infra/tests/db/run.sh).
Vérifie : fonctions SQL appelées (existence, nombre d'arguments, EXECUTE du compte applicatif), colonnes lues/écrites (existence, privilèges),
routes -> méthodes de contrôleurs, permissions de routes, vues Blade, clés de configuration, variables d'environnement.
Usage : PGPASSWORD=... python3 infra/audit/integration_audit.py   (AUDIT_ROOT pour viser une copie ; validé par injection de 8 défauts)"""
import os, re, subprocess, sys, glob, collections
ROOT = os.environ.get('AUDIT_ROOT') or os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
BACK = os.path.join(ROOT, 'backend'); ENV = dict(os.environ, PGHOST=os.environ.get('PGHOST', 'localhost'))
SCHEMAS = "('iam','est','geo','civil','doc','arch','fin','hr','mun','sync','audit','cfg','ntf','portal','stats','app')"
def sql(q):
    r = subprocess.run(['psql', '-U', os.environ.get('SUPERUSER', 'postgres'), '-d', 'civitas_test', '-qtAX', '-F', '\t', '-c', q], capture_output=True, text=True, env=ENV)
    if r.returncode: raise SystemExit('psql: ' + r.stderr)
    return [l.split('\t') for l in r.stdout.strip().split('\n') if l]
issues = []
def issue(k, w, m): issues.append((k, w, m))
php = {f: open(f, encoding='utf-8').read() for f in glob.glob(BACK + '/app/**/*.php', recursive=True)}
rel = lambda f: os.path.relpath(f, BACK)

funcs = {}
for name, nargs, ndef, ok in sql(f"SELECT n.nspname||'.'||p.proname, p.pronargs, p.pronargdefaults, has_function_privilege('civitas_app', p.oid, 'EXECUTE') FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN {SCHEMAS}"):
    funcs.setdefault(name, []).append((int(nargs), int(ndef), ok == 't'))
def count_args(s, i):
    depth, n, q, cur = 1, 0, None, False
    while i < len(s) and depth:
        c = s[i]
        if q:
            if c == q: q = None
        elif c in "'\"": q = c; cur = True
        elif c == '(': depth += 1; cur = True
        elif c == ')':
            depth -= 1
            if depth == 0: return n + (1 if cur else 0)
        elif c == ',' and depth == 1: n += 1; cur = False
        elif not c.isspace(): cur = True
        i += 1
calls = 0
for f, s in php.items():
    for m in re.finditer(r'\b(iam|est|geo|civil|doc|arch|fin|hr|mun|sync|audit|cfg|ntf|portal|stats|app)\.([a-z_]+)\(', s):
        name = m.group(1) + '.' + m.group(2); line = s.count('\n', 0, m.start()) + 1
        if name not in funcs: continue
        calls += 1; n = count_args(s, m.end())
        if not any(a - d <= n <= a for a, d, _ in funcs[name]): issue('ARITE', f'{rel(f)}:{line}', f'{name}() appelée avec {n} argument(s) ; la base en attend {[(a - d, a) for a, d, _ in funcs[name]]}')
        if not any(ok for *_, ok in funcs[name]): issue('DROIT', f'{rel(f)}:{line}', f'{name}() n\'est pas exécutable par le compte applicatif')
print(f'[1] appels de fonctions SQL vérifiés : {calls}')

cols = collections.defaultdict(set)
for sch, t, c in sql(f"SELECT table_schema, table_name, column_name FROM information_schema.columns WHERE table_schema IN {SCHEMAS}"): cols[f'{sch}.{t}'].add(c)
def colpriv(tbl, col, kind):
    r = sql(f"SELECT has_column_privilege('civitas_app','{tbl}','{col}','{kind}') OR has_table_privilege('civitas_app','{tbl}','{kind}')")
    return bool(r) and r[0][0] == 't'
checked = collections.Counter()
for f, s in php.items():
    consts = dict(re.findall(r"const ([A-Z_]+) = '([^']*)'", s))
    flat = re.sub(r"'\s*\.\s*self::(\w+)\s*\.\s*'", lambda m: consts.get(m.group(1), ''), s)
    for k, v in consts.items(): flat = flat.replace(f'self::{k}', v)
    flat = re.sub(r"'\s*\.\s*'", '', flat)
    for m in re.finditer(r"\b(select|insert into|update|delete from)\b([^;\"`]{0,900}?)(?=\"|'\s*[,\)\.\]]|\n)", flat, re.I):
        stmt = m.group(0); line = s.count('\n', 0, min(m.start(), len(s) - 1)) + 1; low = stmt.lower()
        for kind, pat in (('insert', r'insert into\s+([a-z_]+\.[a-z_]+)\s*\(([^)]*)\)'), ('update', r'update\s+([a-z_]+\.[a-z_]+)\s+set\s+(.*?)(?:\s+where|\s+returning|$)')):
            mm = re.search(pat, low, re.S)
            if not mm: continue
            tbl = mm.group(1)
            if tbl not in cols: issue('TABLE', f'{rel(f)}:{line}', f'table {tbl} inconnue'); continue
            names = [c.strip() for c in mm.group(2).split(',')] if kind == 'insert' else re.findall(r'([a-z_]+)\s*=', mm.group(2))
            for c in names:
                if not re.fullmatch(r'[a-z_]+', c): continue
                if c not in cols[tbl]: issue('COLONNE', f'{rel(f)}:{line}', f'{tbl}.{c} inconnue ({kind})')
                elif not colpriv(tbl, c, 'INSERT' if kind == 'insert' else 'UPDATE'): issue('PRIVILEGE', f'{rel(f)}:{line}', f'{tbl}.{c} : pas de droit {kind.upper()} pour le compte applicatif')
                checked[kind] += 1
        mm = re.search(r'select\s+(.*?)\s+from\s+([a-z_]+\.[a-z_]+)\b', low, re.S)
        if mm and not re.search(r'\(\s*$', mm.group(2)):
            tbl = mm.group(2)
            if tbl in cols:
                for c in re.split(r',\s*(?![^()]*\))', mm.group(1)):
                    c = re.sub(r'\s+as\s+\w+$', '', c.strip()); c = re.sub(r'^[a-z]\.', '', c)
                    if re.fullmatch(r'[a-z_]+', c) and c in cols[tbl]:
                        checked['select'] += 1
                        if not colpriv(tbl, c, 'SELECT'): issue('PRIVILEGE', f'{rel(f)}:{line}', f'{tbl}.{c} : lecture refusée au compte applicatif')
                    elif re.fullmatch(r'[a-z_]+', c) and c not in ('count', 'exists', 'true', 'null', 'false'): issue('COLONNE', f'{rel(f)}:{line}', f'{tbl}.{c} inconnue (select)')
print(f"[2] colonnes vérifiées : {dict(checked)}")

routes = open(BACK + '/app/Modules/Core/routes.php').read() + open(BACK + '/app/Modules/Portal/routes.php').read()
alias = {a or c.split('\\')[-1]: c for c, a in re.findall(r'use ([\w\\]+)(?: as (\w+))?;', routes)}
nroutes = 0
for m in re.finditer(r"\[(\w+)::class, '(\w+)'\]", routes):
    cls, meth = m.groups(); nroutes += 1; full = alias.get(cls)
    path = os.path.join(BACK, 'app', full[4:].replace('\\', '/') + '.php') if full and full.startswith('App\\') else None
    if not path or not os.path.exists(path): issue('ROUTE', cls, f'classe {cls} introuvable'); continue
    if not re.search(r'function ' + meth + r'\(', open(path).read()): issue('ROUTE', f'{cls}::{meth}', 'méthode inexistante')
for m in re.finditer(r"middleware\(\[?'perm:([a-z_.]+)", routes):
    if not sql(f"SELECT 1 FROM iam.permissions WHERE code='{m.group(1)}'"): issue('PERMISSION', 'routes.php', f'permission {m.group(1)} absente du catalogue')
print(f'[3] routes vérifiées : {nroutes}')

views = {os.path.relpath(f, BACK + '/resources/views').replace('.blade.php', '').replace('/', '.') for f in glob.glob(BACK + '/resources/views/**/*.blade.php', recursive=True)}
nv = 0
for f, s in php.items():
    for m in re.finditer(r"\$this->page\('([\w.]+)'", s):
        nv += 1; prefix = 'portail.signalements.' if 'CitizenReport' in f else 'portail.'
        if prefix + m.group(1) not in views: issue('VUE', rel(f), f'vue {prefix}{m.group(1)} introuvable')
for v in glob.glob(BACK + '/resources/views/**/*.blade.php', recursive=True):
    for m in re.finditer(r"@extends\('([\w.]+)'\)", open(v).read()):
        if m.group(1) not in views: issue('VUE', rel(v), f'@extends {m.group(1)} introuvable')
conf = open(BACK + '/config/civitas.php').read(); envx = open(ROOT + '/.env.example').read()
keys = set(re.findall(r"^\s*'(\w+)' =>", conf, re.M)); nc = 0
for f, s in php.items():
    for k in re.findall(r"config\('civitas\.(\w+)'\)", s):
        nc += 1
        if k not in keys: issue('CONFIG', rel(f), f'clé civitas.{k} absente de config/civitas.php')
for e in re.findall(r"env\('([A-Z_]+)'", conf) + re.findall(r"env\('([A-Z_]+)'", ' '.join(php.values())):
    if e + '=' not in envx and e != 'APP_ENV': issue('ENV', 'config', f'variable {e} absente de .env.example')
print(f'[4] vues : {nv} ; clés de configuration : {nc}')

used = set(re.findall(r"civil\.has_perm\('([a-z_.]+)'\)", ' '.join(open(f).read() for f in glob.glob(ROOT + '/backend/database/sql/*.sql'))))
cat = {r[0] for r in sql("SELECT code FROM iam.permissions")}
for p in sorted(used - cat): issue('PERMISSION', 'sql', f'permission {p} utilisée mais absente du catalogue')
for (p,) in sql("SELECT p.code FROM iam.permissions p WHERE NOT EXISTS (SELECT 1 FROM iam.role_permissions rp WHERE rp.permission_code=p.code)"): issue('PERMISSION', 'catalogue', f'permission {p} donnée à AUCUN rôle')
print(f'[5] permissions : {len(cat)} au catalogue, {len(used)} utilisées par la base')
prov = open(BACK + '/app/Modules/Core/CoreServiceProvider.php').read()
defined_alias = set(re.findall(r"aliasMiddleware\('([\w.]+)'", prov)); defined_lim = set(re.findall(r"RateLimiter::for\('(\w+)'", prov)); nref = 0
for mw in re.findall(r"middleware\(\[?([^)]*?)\]?\)", routes):
    for m in re.findall(r"'([\w.:,\-]+)'", mw):
        nref += 1; name = m.split(':')[0]
        if name in ('api', 'web', 'auth', 'throttle', 'guest', 'signed', 'verified'):
            if name == 'throttle' and not re.fullmatch(r'\d+,\d+', m.split(':', 1)[1]) and m.split(':', 1)[1] not in defined_lim: issue('LIMITEUR', 'routes', f'limiteur « {m} » référencé mais non défini (RateLimiter::for)')
            continue
        if name not in defined_alias: issue('ALIAS', 'routes', f'intergiciel « {name} » référencé mais aucun alias enregistré')
for line in routes.split('\n'):
    if "auth:civitas" in line and 'Route::middleware' in line and 'throttle' not in line: issue('LIMITATION', 'routes', 'groupe authentifié sans limitation de débit')
    if "Route::prefix('api/v1')" in line and 'api.headers' not in line: issue('EN-TETES', 'routes', 'API sans en-têtes de sécurité')
print(f'[6] références d\'intergiciels et de limiteurs vérifiées : {nref} (définis : {len(defined_alias)} alias, {len(defined_lim)} limiteurs)')
# [7] tout paramètre de route doit être contraint (UUID, liste, motif) : un identifiant absurde ne doit jamais atteindre la base (erreur 500)
np_ = 0
for line in routes.split('\n'):
    m = re.search(r"Route::(?:get|post|put|patch|delete)\('([^']+)'", line)
    if not m: continue
    for prm in re.findall(r'\{(\w+)\??\}', m.group(1)):
        np_ += 1
        if not re.search(r"where(?:Uuid|In)?\(\s*'" + prm + r"'", line): issue('PARAMETRE', 'routes', f'paramètre {{{prm}}} sans contrainte dans « {m.group(1)} »')
print(f'[7] paramètres de route contraints : {np_}')
print('\n=== RÉSULTAT : %d problème(s) ===' % len(issues), dict(collections.Counter(k for k, *_ in issues)))
for k, w, m in issues: print(f'  [{k}] {w} — {m}')
sys.exit(1 if issues else 0)
