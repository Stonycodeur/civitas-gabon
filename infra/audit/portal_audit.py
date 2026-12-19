#!/usr/bin/env python3
"""Audit statique du portail citoyen (sans navigateur) : budget de poids (cahier 9.6), compatibilité avec la CSP stricte, accessibilité (étiquettes, langue, titres, cibles tactiles),
contrastes WCAG 2.2 calculés en thème clair ET sombre, attribut `hidden` non écrasé par le CSS. Validé par injection de défauts. Usage : python3 infra/audit/portal_audit.py   (AUDIT_ROOT)"""
import os, re, glob, sys
ROOT = os.environ.get('AUDIT_ROOT') or os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
B = os.path.join(ROOT, 'backend'); issues = []
def issue(k, w, m): issues.append((k, w, m))
views = {os.path.relpath(f, B + '/resources/views'): open(f, encoding='utf-8').read() for f in glob.glob(B + '/resources/views/portail/**/*.blade.php', recursive=True)}
css = open(B + '/public/portail/portail.css', encoding='utf-8').read(); js = open(B + '/public/portail/portail.js', encoding='utf-8').read()
layout = views.get('portail/layout.blade.php', '')

# 1. Budget de poids : première visite = HTML (vue la plus lourde + gabarit) + CSS + JS (hors images)
static = sum(os.path.getsize(B + '/public/portail/' + n) for n in ('portail.css', 'portail.js'))
heaviest = max(len(v) + len(layout) for n, v in views.items() if n != 'portail/layout.blade.php')
total = static + heaviest
print(f'[1] poids de la première visite (HTML le plus lourd + CSS + JS) : {total} octets (budget 150 Ko = 153600)')
if total > 153600: issue('POIDS', 'portail', f'{total} octets > 150 Ko')

# 2. Compatibilité CSP : style-src 'self', script-src 'self' (aucun en ligne)
n2 = 0
for n, v in views.items():
    n2 += 1
    if re.search(r'<script(?![^>]*\bsrc=)', v): issue('CSP', n, '<script> en ligne : bloqué par script-src \'self\'')
    if re.search(r'\son[a-z]+\s*=', v): issue('CSP', n, 'gestionnaire d\'événement en ligne (onclick…) : bloqué')
    if re.search(r'\sstyle\s*=', v): issue('CSP', n, 'attribut style en ligne : bloqué par style-src \'self\'')
    if re.search(r'<style\b', v): issue('CSP', n, '<style> en ligne : bloqué')
    for u in re.findall(r'(?:src|href|action)\s*=\s*"(https?://[^"]+)"', v): issue('EXTERNE', n, f'ressource externe {u} (aucune dépendance externe autorisée)')
for u in re.findall(r'https?://[^\s"\')]+', css + js):
    if 'w3.org' not in u: issue('EXTERNE', 'css/js', f'URL externe {u}')
print(f'[2] vues vérifiées pour la CSP : {n2}')

# 3. Accessibilité des vues
n3 = 0
for n, v in views.items():
    n3 += 1
    if n != 'portail/layout.blade.php' and len(re.findall(r'<h1\b', v)) != 1: issue('TITRE', n, f'{len(re.findall(chr(60)+"h1", v))} balise(s) h1 (une seule attendue)')
    for m in re.finditer(r'<(input|select|textarea)\b([^>]*)>', v):
        a = m.group(2)
        if re.search(r'type="(hidden|submit)"', a): continue
        iid = re.search(r'\bid="([^"]+)"', a)
        before = v[:m.start()]; wrapped = before.rfind('<label') > before.rfind('</label>')
        if not wrapped and not (iid and re.search(r'<label[^>]*\bfor="' + re.escape(iid.group(1)) + '"', v)) and 'aria-label' not in a: issue('ETIQUETTE', n, f'champ sans étiquette : <{m.group(1)} {a.strip()[:60]}>')
    for m in re.finditer(r'<form\b([^>]*)>(.*?)</form>', v, re.S):
        if 'method="post"' in m.group(1).lower() and '@csrf' not in m.group(2): issue('CSRF', n, 'formulaire POST sans @csrf')
    for m in re.finditer(r'<img\b([^>]*)>', v):
        if 'alt=' not in m.group(1): issue('ALT', n, 'image sans alt')
    for m in re.finditer(r'<button\b[^>]*>\s*</button>', v): issue('BOUTON', n, 'bouton sans texte')
if 'lang="fr"' not in layout: issue('LANGUE', 'layout', 'attribut lang manquant')
if 'name="viewport"' not in layout: issue('VIEWPORT', 'layout', 'meta viewport manquante')
print(f'[3] vues vérifiées pour l\'accessibilité : {n3}')

# 4. Contrastes WCAG calculés (clair et sombre)
def lum(h):
    h = h.lstrip('#'); h = ''.join(c * 2 for c in h) if len(h) == 3 else h
    r, g, b = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    f = lambda c: c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
def ratio(a, b): la, lb = sorted((lum(a), lum(b)), reverse=True); return (la + 0.05) / (lb + 0.05)
light = dict(re.findall(r'--(\w+):(#[0-9a-fA-F]{3,6})', re.search(r':root\{([^}]*)\}', css).group(1)))
dm = re.search(r'prefers-color-scheme:dark\)\{:root\{([^}]*)\}', css); dark = {**light, **dict(re.findall(r'--(\w+):(#[0-9a-fA-F]{3,6})', dm.group(1)))} if dm else light
n4 = 0
for theme, c in (('clair', light), ('sombre', dark)):
    pairs = [('texte', 'fg', 'bg', 4.5), ('texte atténué', 'mute', 'bg', 4.5), ('message d\'erreur', 'err', 'bg', 4.5), ('lien/bouton fantôme (texte vert)', 'gt' if 'gt' in c else 'g', 'bg', 4.5), ('bordure des champs', 'line', 'bg', 3.0), ('bordure vert (fantôme)', 'gt' if 'gt' in c else 'g', 'bg', 3.0)]
    for label, f, b, need in pairs:
        n4 += 1; r = ratio(c[f], c[b])
        if r < need: issue('CONTRASTE', f'thème {theme}', f'{label} : {r:.2f}:1 < {need}:1 ({c[f]} sur {c[b]})')
    n4 += 1
    if ratio('#ffffff', c['g']) < 4.5: issue('CONTRASTE', f'thème {theme}', f'texte blanc sur bouton vert : {ratio("#ffffff", c["g"]):.2f}:1')
print(f'[4] couples de couleurs vérifiés : {n4}')

# 5. Cibles tactiles et attribut hidden
m = re.search(r'html\{font-size:(\d+(?:\.\d+)?)%', css); base = 16 * float(m.group(1)) / 100 if m else 16
for sel in ('button', 'input:not([type=radio])'):
    mm = re.search(re.escape(sel) + r'[^{]*\{[^}]*min-height:([\d.]+)rem', css)
    if not mm or float(mm.group(1)) * base < 48: issue('CIBLE', 'css', f'{sel} : cible tactile < 48 px (WCAG 2.2, cahier 9.6)')
if any('hidden' in re.findall(r'\bhidden\b(?=[\s>])', v) for v in views.values()) and not re.search(r'\[hidden\]\s*\{[^}]*display:\s*none', css): issue('HIDDEN', 'css', 'des éléments utilisent l\'attribut hidden mais le CSS (button{display:block}…) l\'écrase : ils resteraient visibles')
if not re.search(r'(^|[}\s])a\{[^}]*color:', css): issue('LIEN', 'css', 'couleur des liens non définie : le bleu par défaut du navigateur est illisible en thème sombre')
print('[5] cibles tactiles et attribut hidden vérifiés')
print('\n=== RÉSULTAT : %d problème(s) ===' % len(issues))
for k, w, m in issues: print(f'  [{k}] {w} — {m}')
sys.exit(1 if issues else 0)
