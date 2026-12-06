#!/usr/bin/env python3
"""Audit statique PHP/Blade (sans Laravel) : classes non importées, méthodes $this->x() inexistantes, conflits trait/classe, variables de vues non transmises.
Complète `php -l` (syntaxe seulement). Validé par injection de défauts. Usage : python3 infra/audit/php_static_audit.py   (AUDIT_ROOT pour viser une copie)"""
import os, re, glob, subprocess, sys
ROOT = os.environ.get('AUDIT_ROOT') or os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
BACK = os.path.join(ROOT, 'backend'); issues = []
def issue(k, w, m): issues.append((k, w, m))
files = {f: open(f, encoding='utf-8').read() for f in glob.glob(BACK + '/app/**/*.php', recursive=True) + glob.glob(BACK + '/tests/Standalone/*.php')}
rel = lambda f: os.path.relpath(f, BACK)
strip = lambda s: re.sub(r"//[^\n]*|/\*.*?\*/|#[^\n]*", '', re.sub(r"'(?:\\.|[^'\\])*'|\"(?:\\.|[^\"\\])*\"", "''", s, flags=re.S), flags=re.S)
app_classes = {}
for f, s in files.items():
    ns = re.search(r'^namespace\s+([\w\\]+);', s, re.M)
    for kind, name in re.findall(r'^(?:final\s+|abstract\s+)?(class|interface|trait)\s+(\w+)', s, re.M):
        if ns: app_classes[ns.group(1) + '\\' + name] = (f, kind)
by_ns = {}
for fq in app_classes: by_ns.setdefault(fq.rsplit('\\', 1)[0], set()).add(fq.rsplit('\\', 1)[1])
cand, per_file = set(), {}
for f, s in files.items():
    code = strip(s); ns = (re.search(r'^namespace\s+([\w\\]+);', s, re.M) or [None, ''])[1]; uses = {}
    for m in re.finditer(r'\buse\s+([\w\\]+)(?:\s+as\s+(\w+))?;', s): uses[m.group(2) or m.group(1).split('\\')[-1]] = m.group(1)
    for grp in re.finditer(r'\buse\s+([\w\\]+)\\\{([^}]+)\}', s):
        for n in grp.group(2).split(','): uses[n.strip().split()[-1]] = grp.group(1) + '\\' + n.strip().split()[0]
    own = set(re.findall(r'^(?:final\s+|abstract\s+)?(?:class|interface|trait)\s+(\w+)', s, re.M)); refs = set()
    for pat in (r'\bnew\s+(?!\\)([A-Z]\w+)', r'(?<![\\\w$>:])([A-Z]\w+)::', r'catch\s*\(\s*(?!\\)([A-Z]\w+)', r'\(\s*(?:private\s+|public\s+|protected\s+|readonly\s+)*\??(?!\\)([A-Z]\w+)\s+\$', r',\s*(?:private\s+|public\s+|protected\s+)*\??(?!\\)([A-Z]\w+)\s+\$',
                r'\)\s*:\s*\??(?!\\)([A-Z]\w+)', r'instanceof\s+(?!\\)([A-Z]\w+)', r'implements\s+(?!\\)([A-Z]\w+)', r'extends\s+(?!\\)([A-Z]\w+)', r'^\s*use\s+(?!\\)([A-Z]\w+);'):
        for m in re.finditer(pat, code, re.M): refs.add((m.group(1), code.count('\n', 0, m.start()) + 1))
    per_file[f] = (ns, uses, own, refs); cand |= {r for r, _ in refs}
builtin = {}
if cand:
    out = subprocess.run(['php', '-r', 'foreach (explode(",", $argv[1]) as $c) echo $c, ":", (class_exists($c) || interface_exists($c) ? 1 : 0), "\n";', ','.join(sorted(cand))], capture_output=True, text=True).stdout
    builtin = {l.split(':')[0]: l.split(':')[1] == '1' for l in out.split('\n') if ':' in l}
nref = 0
for f, (ns, uses, own, refs) in per_file.items():
    for name, line in sorted(refs):
        nref += 1
        if name in ('self', 'static', 'parent', 'Closure') or name in own or name in uses or builtin.get(name) or name in by_ns.get(ns, ()): continue
        issue('CLASSE', f'{rel(f)}:{line}', f'« {name} » n\'est ni importée (use), ni dans le même espace de noms, ni native')
print(f'[a] références de classes vérifiées : {nref}')
def methods_of(fq, seen=None):
    seen = seen or set()
    if fq in seen or fq not in app_classes: return set()
    seen.add(fq); f, _ = app_classes[fq]; s = files[f]
    ns = re.search(r'^namespace\s+([\w\\]+);', s, re.M).group(1); m = set(re.findall(r'function\s+(\w+)\s*\(', s))
    for t in re.findall(r'^\s+use\s+([A-Z]\w+);', s, re.M):
        im = re.search(r'^use\s+([\w\\]+\\' + t + r');', s, re.M); m |= methods_of(im.group(1) if im else ns + '\\' + t, seen)
    return m
ALLOWED = {'validate', 'middleware', 'authorize', 'callAction', 'getMiddleware', 'validateWith', 'authorizeResource', 'dispatch', 'info', 'error', 'option', 'argument', 'line', 'comment', 'ask', 'confirm', 'table', 'call', 'handle'}
ncall = 0
for fq, (f, kind) in app_classes.items():
    if kind != 'class': continue
    s = files[f]; code = strip(s); have = methods_of(fq)
    for m in re.finditer(r'\$this->(\w+)\(', code):
        ncall += 1
        if m.group(1) not in have and m.group(1) not in ALLOWED: issue('METHODE', f'{rel(f)}:{code.count(chr(10), 0, m.start()) + 1}', f'$this->{m.group(1)}() introuvable dans {fq} ni ses traits')
    own = re.findall(r'^\s+(?:public|private|protected)?\s*(?:static\s+)?function\s+(\w+)\s*\(', code, re.M)
    for t in re.findall(r'^\s+use\s+([A-Z]\w+);', s, re.M):
        im = re.search(r'^use\s+([\w\\]+\\' + t + r');', s, re.M)
        if im and im.group(1) in app_classes:
            dup = set(own) & methods_of(im.group(1))
            if dup: issue('TRAIT', rel(f), f'méthodes définies dans la classe ET dans le trait {t} : {sorted(dup)}')
print(f'[b] appels $this->méthode() vérifiés : {ncall}')
calls = {}
for f, s in files.items():
    for m in re.finditer(r"\$this->page\(\s*'([\w.]+)'\s*(?:,\s*)?", s):
        i = m.end(); name = ('portail.signalements.' if 'CitizenReport' in f else 'portail.') + m.group(1); keys = None
        while i < len(s) and s[i] in ' \n': i += 1
        if i < len(s) and s[i] == '[':
            depth, j, keys = 0, i, set()
            while j < len(s):
                c = s[j]
                if c in '[(': depth += 1
                elif c in '])':
                    depth -= 1
                    if depth == 0: break
                elif depth == 1 and c == "'":
                    km = re.match(r"'(\w+)'\s*=>", s[j:])
                    if km: keys.add(km.group(1))
                j += 1
        calls.setdefault(name, []).append((rel(f), keys))
nv = 0
for v in glob.glob(BACK + '/resources/views/**/*.blade.php', recursive=True):
    name = os.path.relpath(v, BACK + '/resources/views').replace('.blade.php', '').replace('/', '.'); s = open(v).read(); nv += 1
    if name == 'portail.layout': continue
    defined = {x for t in re.findall(r'@(?:foreach|forelse)\s*\(.*?\bas\s+(?:\$(\w+)\s*=>\s*)?\$(\w+)\)', s, re.S) for x in t if x}
    for t in re.findall(r'@php\(\[?(.*?)\]?\s*=', s): defined |= set(re.findall(r'\$(\w+)', t))
    used = set(re.findall(r'\$(\w+)', re.sub(r'@php\(.*?\)\n', '', s)))
    if name not in calls: issue('VUE', name, 'aucun contrôleur ne rend cette vue'); continue
    ks = [k for _, k in calls[name]]
    if any(k is None for k in ks): continue
    provided = {'errors', 'kiosk', 'loop', 'this'}
    for k in ks: provided |= k
    for var in sorted(used - defined - provided): issue('VARIABLE', name, f'${var} utilisée dans la vue mais transmise par aucun contrôleur')
print(f'[c] vues Blade vérifiées : {nv}')
# ---- (d) S-20 : aucune cryptographie maison ----
WEAK = ('md5', 'sha1', 'crc32', 'rand', 'mt_rand', 'srand', 'mt_srand', 'uniqid', 'str_shuffle', 'array_rand', 'shuffle', 'crypt', 'mcrypt_encrypt', 'openssl_encrypt_ecb')
ALLOWED_PRIMS = ('Modules/Crypto/', 'Modules/Sync/DeviceSignature.php', 'Modules/Payment/WebhookSignature.php', 'Modules/Payment/SimulatedPayment.php', 'Modules/Portal/OtpService.php',
                 'Modules/Signature/', 'Modules/Storage/EvidenceValidator.php', 'Modules/Core/RateLimitKeys.php', 'Modules/Finance/Http/FinanceController.php', 'Modules/Portal/Http/UssdController.php', 'Modules/Iam/')
nd = 0
for f, s_ in files.items():
    code = strip(s_)
    if 'tests/' in f: continue
    for fn in WEAK:
        for m in re.finditer(r'(?<![\w>:$])' + fn + r'\s*\(', code):
            nd += 1; issue('CRYPTO', f'{rel(f)}:{code.count(chr(10), 0, m.start()) + 1}', f'{fn}() interdite (non cryptographique ou obsolète) : utiliser random_bytes / hash_hmac / bibliothèque standard')
    for m in re.finditer(r'(?<![\w>:$])(openssl_(?:encrypt|decrypt|sign|verify|private_encrypt|public_decrypt)|sodium_crypto_\w+|hash_pbkdf2|password_hash|mcrypt_\w+)\s*\(', code):
        nd += 1
        if not any(a in f for a in ALLOWED_PRIMS): issue('CRYPTO', f'{rel(f)}:{code.count(chr(10), 0, m.start()) + 1}', f'{m.group(1)}() utilisée hors des modules prévus pour la cryptographie (S-20)')
print(f'[d] appels cryptographiques ou de hasard contrôlés : {nd}')
# ---- (e) constructions dangereuses (SAST) ----
DANGER = r'\b(eval|exec|shell_exec|system|passthru|proc_open|popen|unserialize|extract|assert|fsockopen|curl_init|create_function)\s*\(|\$\$\w'
ne = 0
for f, s_ in files.items():
    if 'tests/' in f: continue
    code = strip(s_)
    for m in re.finditer(DANGER, code):
        ne += 1; issue('DANGER', f'{rel(f)}:{code.count(chr(10), 0, m.start()) + 1}', f'construction dangereuse « {m.group(0).strip()} »')
    for m in re.finditer(r'(?<![\w>:$])env\s*\(', code):
        if '/Console/' not in f or True: ne += 1; issue('ENV', f'{rel(f)}:{code.count(chr(10), 0, m.start()) + 1}', 'env() hors config/ : renvoie null quand la configuration est mise en cache (production) — utiliser config()')
    for m in re.finditer(r"include(_once)?\s*\(?\s*\$|require(_once)?\s*\(?\s*\$", code): ne += 1; issue('DANGER', f'{rel(f)}:{code.count(chr(10), 0, m.start()) + 1}', 'inclusion de fichier dynamique')
    # SQL dynamique : toute requête dont le texte contient une variable PHP doit être justifiée (// sql-dynamique-ok: raison) sur la ligne ou la précédente
    for m in re.finditer(r'DB::(?:select|selectOne|insert|update|statement|unprepared)\(\s*', s_):
        i, depth, q, j = m.end(), 0, None, m.end()
        while j < len(s_):
            c = s_[j]
            if q:
                if c == '\\': j += 1
                elif c == q: q = None
            elif c in "'\"": q = c
            elif c in '([': depth += 1
            elif c in ')]':
                if depth == 0: break
                depth -= 1
            elif c == ',' and depth == 0: break
            j += 1
        arg = s_[i:j]; flat = re.sub(r"'(?:\\.|[^'\\])*'", '', arg)
        if '$' in flat or re.search(r'"[^"]*\$[^"]*"', arg):
            ne += 1; ln = s_.count('\n', 0, m.start()); lines = s_.split('\n')
            if 'sql-dynamique-ok:' not in ' '.join(lines[max(0, ln - 3):ln + 1]): issue('SQL', f'{rel(f)}:{ln + 1}', 'SQL construit dynamiquement sans justification (« // sql-dynamique-ok: raison » : le texte SQL ne doit jamais contenir de donnée utilisateur)')
for f, s_ in files.items():
    for m in re.finditer(r"cookie\(\s*'civitas_portal'\s*,[^;]*;", s_):
        ne += 1
        if not re.search(r",\s*true\s*,\s*true\s*,\s*false\s*,\s*'(Lax|Strict)'", m.group(0)): issue('COOKIE', rel(f), 'cookie de session sans Secure + HttpOnly + SameSite')
for v in glob.glob(BACK + '/resources/views/**/*.blade.php', recursive=True):
    t = open(v).read()
    for m in re.finditer(r'\{!!|<script(?![^>]*\bsrc=)[^>]*>\s*\S', t): ne += 1; issue('XSS', os.path.relpath(v, BACK), 'sortie non échappée ({!! !!}) ou script en ligne')
print(f'[e] constructions dangereuses, SQL dynamique, cookies, échappement contrôlés : {ne}')
print('\n=== RÉSULTAT : %d problème(s) ===' % len(issues))
for k, w, m in issues: print(f'  [{k}] {w} — {m}')
sys.exit(1 if issues else 0)
