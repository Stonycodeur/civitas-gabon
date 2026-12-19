#!/usr/bin/env python3
"""Génère docs/RAPPORT_CONFORMITE.md : exécute TOUTES les vérifications et en tire les nombres (rien n'est recopié). Les statuts de chaque exigence sont une évaluation
écrite dans ce fichier, avec sa preuve ou son écart : à contre-vérifier. Usage : SUPER_PW=... PGPASSWORD=... python3 infra/scripts/gen_conformity_report.py"""
import re, subprocess, os, collections, datetime
R = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..')); os.chdir(R)
SU = os.environ.get('SUPER_PW', os.environ.get('PGPASSWORD', 'devtest_only_pw')); ENV = {**os.environ, 'SUPER_PW': SU, 'PGPASSWORD': SU}
def run(cmd, timeout=280): return subprocess.run(cmd, shell=True, capture_output=True, text=True, env=ENV, timeout=timeout)
def tally(out): m = re.findall(r'Résultat : (\d+) réussis, (\d+) échoués', out); return (int(m[-1][0]), int(m[-1][1])) if m else (0, -1)
M = {'Base PostgreSQL (isolation, immuabilité, audit, workflows, contexte scellé, post-exploitation)': tally(run('bash infra/tests/db/run.sh').stdout)}
for t, n in (('envelope', 'chiffrement'), ('signature', 'signature des appareils'), ('portal', 'portail'), ('intake', 'réception'), ('finance', 'paiement, stockage, géolocalisation'), ('hardening', 'en-têtes, limitation de débit'), ('context_seal', 'sceau du contexte')): M[f'Brique autonome : {n}'] = tally(run(f'php backend/tests/Standalone/{t}_test.php').stdout)
M['Banc d\'essai de bout en bout (vrais contrôleurs, vraie base)'] = tally(run('php infra/audit/e2e/harness.php').stdout)
att = run('php infra/audit/pentest/attacks.php').stdout
sections = collections.OrderedDict(); cur = None; kos = []
for l in att.split('\n'):
    if l.startswith('== A'): cur = l[3:].split(' ', 1); sections[cur[0]] = [cur[1][:90], 0, 0]
    elif cur and l.startswith('  ok'): sections[cur[0]][1] += 1
    elif cur and l.startswith('  FAIL'): sections[cur[0]][2] += 1; kos.append(l[:120])
rec = tally(run('bash infra/tests/recovery_test.sh').stdout)
aud = {k: int(re.search(r'RÉSULTAT : (\d+)', run(c).stdout).group(1)) for k, c in (('PHP ↔ base', 'python3 infra/audit/integration_audit.py'), ('PHP statique et vues', 'python3 infra/audit/php_static_audit.py'), ('portail', 'python3 infra/audit/portal_audit.py'))}
ia = run('python3 infra/audit/integration_audit.py').stdout; pa = run('python3 infra/audit/portal_audit.py').stdout
calls = int(re.search(r'fonctions SQL vérifiés : (\d+)', ia).group(1)); cols = sum(eval(re.search(r'colonnes vérifiées : (\{.*?\})', ia).group(1)).values()); routes = int(re.search(r'routes vérifiées : (\d+)', ia).group(1)); weight = int(re.search(r'visite \(HTML le plus lourd \+ CSS \+ JS\) : (\d+)', pa).group(1))
att_ok = sum(v[1] for v in sections.values()); att_ko = sum(v[2] for v in sections.values())
T, E, S, P, N, H = 'Fait et testé', 'Écrit, non exécuté', 'Simulé', 'Partiel', 'Non fait', 'Décision humaine'
sec = [
 ('S-01', 'Double authentification ; clé matérielle (sensibles)', P, 'TOTP écrit (AuthController, Pest) : connexion, verrouillage et énumération exécutés par le banc d\'essai avec un TOTP simulé ; WebAuthn non fait'),
 ('S-02', 'Permission vérifiée côté serveur', T, f'Permissions et périmètre imposés par la base (T6, T47) ; {att_ok} attaques applicatives défendues (accès inter-établissements, élévation de privilèges…). L\'intergiciel de route n\'a pas tourné sous Laravel'),
 ('S-03', 'RLS activée, forcée, échec fermé', T, 'T1-T4, mutations ; conservée après restauration (R9). Contexte SCELLÉ (D-071) : usurpation par SQL démontrée (0 → 232 dossiers visibles, droits du super-administrateur) puis corrigée ; 12 tests d\'usurpation, 7 sur le secret et 6 mutations'),
 ('S-04', 'Compte applicatif non propriétaire, sans contournement', T, 'T4, T50 : 36 opérations de post-exploitation refusées (désactiver la RLS, vider l\'audit, lire des fichiers du serveur, devenir superutilisateur…) ; R9'),
 ('S-05', 'Chiffrement des champs, fichiers, sauvegardes, bases locales', P, 'Champs : AES-256-GCM par enveloppe (contenu chiffré en base vérifié, charges hostiles restituées à l\'identique). Disques, fichiers, sauvegardes, SQLCipher : non fait / non testé'),
 ('S-06', 'Clés dans un KMS/HSM', S, 'Adapter simulé, refusé en production ; KMS/HSM réel à raccorder'),
 ('S-07', 'Clés de signature non exportables', S, 'Signature simulée via adapter ; HSM et prestataire qualifié à raccorder'),
 ('S-08', 'Identité cryptographique des appareils, approbation, révocation', P, 'Côté serveur testé (T20, E4, E8, attaques) : signature Ed25519, approbation par un tiers, appareil volé inutilisable par un autre établissement. Attestation matérielle non faite'),
 ('S-09', 'Quarantaine d\'un appareil révoqué', T, 'T21 ; E8 : opérations d\'un appareil révoqué mises en quarantaine, aucun dossier créé'),
 ('S-10', 'Protection contre le rejeu', T, 'Synchronisation (nonce, fenêtre de temps) ; retours de paiement (HMAC + 5 min) ; sessions USSD'),
 ('S-11', 'Dernière modification gagnante interdite', T, 'T21, T23 ; E8 : conflit détecté, aucun écrasement silencieux, résolution humaine'),
 ('S-12', 'Acte inscrit immuable', T, 'T12b, mutations ; R9 ; attaques : un acte inscrit ne peut être ni réinscrit ni modifié'),
 ('S-13', 'Séparation des tâches ; habilitation nominative (super-admin inclus)', T, 'T6, T12, T18, T35 ; attaques : un utilisateur « officier » créé sans habilitation ne peut rien inscrire (RG14), aucune auto-attribution de rôle, permission ou habilitation'),
 ('S-14', 'Audit en ajout seul, chaîné, copie externe, ≥ 10 ans', P, 'Ajout seul et chaîne testés (T9), chaîne INTACTE après toutes les attaques et après restauration (R9) ; blocage d\'écriture corrigé (D-065). Copie SIEM/WORM, ancrage externe, conservation 10 ans : non fait'),
 ('S-15', 'Motif sur toute consultation nominative', T, 'T14, T33, T42 ; E1, E5 : motif inconnu refusé (422), consultations journalisées'),
 ('S-16', 'Accès d\'urgence (break-glass)', N, 'Non implémenté'),
 ('S-17', 'ClamAV obligatoire, liens signés à courte durée', P, 'Preuves : analyse exigée avant consultation (une preuve infectée ou en attente n\'est jamais téléchargeable), type réel et contenu actif contrôlés, fichiers piégés refusés. ClamAV réel, liens signés : non faits'),
 ('S-18', 'Limitation de débit, anti-énumération', P, 'Limiteurs par IP, compte et route écrits et branchés ; clés testées ; code SMS plafonné à 5 essais par code ; énumération de comptes impossible (banc d\'essai). Limiteurs jamais exécutés sous Laravel'),
 ('S-19', 'Conformité OWASP ASVS 2/3', N, 'Aucune vérification ASVS formelle ; contrôles partiels seulement'),
 ('S-20', 'Aucune cryptographie ou authentification maison', T, 'Contrôle automatique : fonctions faibles interdites, primitives limitées aux modules prévus ; validé par injection'),
 ('S-21', 'Dépendances épinglées, SBOM, analyse continue', N, 'Aucun composer.lock (squelette Laravel généré en CI) : analyse et SBOM ajoutés à la CI, jamais exécutés'),
 ('S-22', 'Revue de code, tests d\'isolation en CI', P, 'Tests d\'isolation, audits, banc d\'essai et attaques dans la CI ; la CI n\'a jamais tourné sur GitHub ; revue par un second développeur : à organiser'),
 ('S-23', 'Test d\'intrusion externe, revue indépendante', P, f'Intrusion INTERNE réalisée (voir §6) : {att_ok} attaques défendues, 1 vulnérabilité critique trouvée et corrigée. Intrusion EXTERNE et revue indépendante : non faites (à commander)'),
 ('S-24', 'Aucune donnée réelle hors production ; pas de démo en production', P, 'Données fictives uniquement ; adapters simulés refusent de démarrer en production (testé)'),
 ('S-25', 'WAF, anti-DDoS, VPN, segmentation réseau', N, 'Infrastructure : non faite'),
 ('S-26', 'Supervision 24 h/24, scénarios d\'incident joués', N, 'Non fait'),
 ('S-27', 'Sauvegardes immuables hors site, restauration testée, bascule', P, f'Restauration complète testée (R9, {rec[0]} contrôles). Sauvegardes immuables hors site, bascule : non faits'),
 ('S-28', 'AIPD et formalités APDPVP avant le pilote', H, 'Démarches juridiques de la maîtrise d\'ouvrage'),
 ('S-29', 'Aucun contenu sensible dans les SMS', T, 'T27 (gabarits fermés) ; USSD signé, rejeu, limitation par numéro'),
 ('S-30', 'Aucune donnée personnelle superflue dans les journaux', P, 'Simulateurs masqués et testés ; échecs de connexion journalisés sans le mot de passe (testé) ; pas de contrôle automatique des journaux applicatifs'),
]
crit = [
 (1, 'Portail, applications des agents et poste fixe fonctionnels', N, 'Portail écrit non rendu ; Flutter jamais compilé ; console Filament non faite'),
 (2, 'Création d\'établissements à chaque niveau (R11, R12)', P, 'Hiérarchie, création, suspension testées en base (T2, T8) ; contrôleurs d\'établissement non exécutés'),
 (3, 'Fonctions essentielles sans Internet (R1, R2, R3)', P, 'Serveur : 100 opérations signées, lot ancien de 5 jours, renvoi complet. Client hors connexion (R2) : non compilé'),
 (4, 'Aucun doublon par retransmission ; conflits traités (R4, R5)', T, 'E4, E8 : DUPLICATE sans second dossier ; CONFLICT sans écrasement, arbitrage et résolution'),
 (5, 'Habilitations et cloisonnement, y compris contournement de la RLS (R7, R8, R13, R14)', P, 'Atteint pour R7, R8, R13, y compris contre un attaquant disposant du SQL (contexte scellé). R14 (export nominatif sans permission) : exports non faits'),
 (6, 'Opérations sensibles auditables ; rupture de chaîne détectée en moins de 15 minutes', P, 'Altération détectée à la demande (T9, R9) ; chaîne intacte après les attaques. Détection automatique en 15 min : surveillance non faite'),
 (7, 'Sauvegardes restaurables dans les objectifs RPO/RTO (R9)', P, 'Restauration complète vérifiée. RPO 15 min (archivage des journaux, restauration à un instant) non démontré ; volume non représentatif'),
 (8, 'Aucune vulnérabilité critique ou élevée après test d\'intrusion externe', N, 'Test d\'intrusion externe non réalisé (l\'intrusion interne, §6, ne le remplace pas)'),
 (9, 'Appareil volé simulé : révocation, données locales inexploitables, quarantaine', P, 'Révocation et quarantaine testées. Données locales (SQLCipher) : non testé'),
 (10, 'Performances conformes aux budgets du chapitre 9', P, f'Poids de la première visite : {weight} octets pour 153 600 (mesure statique). Contexte scellé mesuré : aussi rapide que l\'ancienne méthode avec index (300 000 lignes). Affichage 3G, API P95 : non mesurés'),
 (11, 'Accessibilité WCAG 2.2 AA ; 90 % des usagers terminent sans aide', P, 'Audit statique : contrastes clair et sombre, étiquettes, cibles ≥ 48 px, CSP. Audit complet, lecteurs d\'écran, tests utilisateurs : non faits'),
 (12, 'Procédures légales approuvées ; formalités APDPVP accomplies', H, 'Valeurs légales volontairement vides ; validations à obtenir'),
 (13, 'Utilisateurs pilotes formés', N, 'Non fait'),
]
rc = [('R1', '100 déclarations sans connexion', P, 'Serveur : 100 opérations signées, toutes APPLIED. Saisie sur l\'appareil : non compilé'), ('R2', 'Redémarrer un appareil avant synchronisation', N, 'Client Flutter jamais compilé'),
 ('R3', 'Synchroniser après plusieurs jours hors connexion', T, 'Lot de 5 jours accepté, 31 jours et futur rejetés'), ('R4', 'Envoyer deux fois la même opération', T, 'DUPLICATE'), ('R5', 'Modifier simultanément sur deux appareils', T, 'CONFLICT, contenu du premier conservé, résolution humaine'),
 ('R6', 'Révoquer un appareil perdu', T, 'Quarantaine, aucun dossier créé'), ('R7', 'Consulter les données d\'un autre établissement', T, f'T2, E1 et {sections["A1"][1]} attaques de la catégorie A1'), ('R8', 'Signer un acte sans habilitation', T, 'T6, T18, E1, E2, attaques'),
 ('R9', 'Restaurer une base après panne', P, f'recovery_test.sh : {rec[0]} contrôles (chaîne intacte, RLS, isolation) ; RPO non démontré'), ('R10', 'Cohérence registre local et central', P, 'Tirage paginé complet, contenu identique (brouillons) ; registre inscrit à compléter'),
 ('R11', 'Créer un établissement et vérifier le cloisonnement', T, 'T2, T3, T8'), ('R12', 'Suspendre un établissement', T, 'T8'), ('R13', 'Super-administrateur : signer sans habilitation', T, 'T6, T35'),
 ('R14', 'Export nominatif sans permission', N, 'Exports non implémentés'), ('R15', 'Notifications, liens profonds, rafraîchissement silencieux', N, 'Non implémenté')]
bf = [('BF-01', P, 'API testée (E1) ; écrans du portail non rendus'), ('BF-02', N, 'Aucune pièce jointe de naissance (permission créée, pas de service)'), ('BF-03', P, 'Empreinte de doublon et recherche en base ; alerte à l\'instruction non branchée'), ('BF-04', P, 'Serveur testé ; client non compilé'),
 ('BF-05', T, 'USSD signé, rejeu, limitation — avec simulateur d\'opérateur'), ('BF-06', T, 'Consentement exigé'), ('BF-07', T, 'Numéro de dossier et accusé SMS'), ('BF-08', T, 'Workflow, rejet motivé, complément'), ('BF-09', S, 'Signature via adapter simulé'),
 ('BF-10', T, 'Numérotation sous concurrence (T13)'), ('BF-11', P, 'Vérification publique ; image du QR code non générée'), ('BF-12', P, 'SMS pour pré-déclarations et signalements ; pas pour les dossiers de naissance'), ('BF-13', P, 'Catalogue de documents ; autres démarches non faites'),
 ('BF-14', N, 'Formulaire dynamique non fait'), ('BF-15', S, 'Paiement simulé'), ('BF-16', P, 'Signalements, messages, avertissements ; pas de tableau de bord unifié'), ('BF-17', P, 'Filtres par statut et retard seulement'),
 ('BF-18', P, 'Recherche citoyen par empreinte du nom ; recherche de dossier limitée'), ('BF-19', P, 'Naissances et supervision seulement ; pas d\'interface'), ('BF-20', N, 'Exports non faits'), ('BF-21', T, 'Audit de chaque action'),
 ('BF-22', P, 'Écrit (SQLCipher), jamais compilé ni testé'), ('BF-23', P, 'Serveur testé ; client non compilé'), ('BF-24', N, 'Tournées : non faites'), ('BF-25', P, 'Mode kiosque (session courte) ; pas de mode local dégradé'),
 ('BF-26', S, 'SMS simulés, gabarits fermés'), ('BF-27', N, 'Push et notifications dans l\'application : non faits'), ('BF-28', P, 'Courriel de la mairie simulé ; pas de récapitulatif par étape'), ('BF-29', T, 'Comptes, rôles, permissions'),
 ('BF-30', T, 'Rattachement et cloisonnement'), ('BF-31', N, 'Workflows paramétrables : non faits'), ('BF-32', P, 'Agrégats et supervision en API ; pas d\'interface')]
cnt = lambda rows, i: collections.Counter(r[i] for r in rows)
def table(head, rows): return '\n'.join(['| ' + ' | '.join(head) + ' |', '|' + '---|' * len(head)] + ['| ' + ' | '.join(str(c).replace('|', '/') for c in r) + ' |' for r in rows])
def summ(c): return ' · '.join(f'{k} : **{c[k]}**' for k in (T, P, S, E, N, H) if c.get(k))
tot = sum(v[0] for v in M.values())
md = f'''# Rapport de conformité — CIVITAS-GABON

Généré le {datetime.date.today().isoformat()} par `infra/scripts/gen_conformity_report.py`. Les nombres de tests et d'écarts sont **mesurés à la génération** ; les statuts de chaque exigence sont une **évaluation** écrite avec sa preuve ou son écart, à contre-vérifier par la maîtrise d'ouvrage.

## 1. Verdict

**Le projet n'est pas recevable : la mise en production est impossible en l'état.** Le noyau de sécurité et de données (isolation, immuabilité, audit, séparation des tâches, synchronisation, paiement, signalements) est solide **côté serveur et base de données**, et démontré par des tests, y compris contre un attaquant qui dispose d'un accès SQL. Mais :

- **Laravel n'a jamais tourné.** Routage, intergiciels, Blade, Filament et Pest sont écrits mais jamais exécutés. Le banc d'essai exécute les vrais contrôleurs avec une mini-simulation de Laravel, qui n'est pas Laravel.
- **Flutter n'a jamais été compilé** : toute la partie hors connexion côté appareil est non testée.
- **Console Filament, exports, notifications temps réel, infrastructure, test d'intrusion externe, accessibilité complète** : non faits.
- **Les valeurs légales sont volontairement vides** et plusieurs prestataires sont simulés.

## 2. Ce qui est mesuré

{table(['Contrôle', 'Réussis'], [(k, v[0]) for k, v in M.items()] + [('Test d\'intrusion interne (attaques défendues)', att_ok), ('Restauration après sinistre (R9)', rec[0]), ('**Total**', f'**{tot + att_ok + rec[0]}**')])}

Échecs : **{sum(1 for v in list(M.values()) + [rec] if v[1] != 0) + att_ko}**. Audits : accord PHP ↔ base ({calls} appels de fonctions, {cols} colonnes, {routes} routes : **{aud['PHP ↔ base']} écart**), audit statique PHP et vues (**{aud['PHP statique et vues']} écart**), audit du portail (**{aud['portail']} écart**). Chaque outil a été validé en y injectant des défauts connus ; les mutations (affaiblissement volontaire d'un contrôle de sécurité) ont toutes été détectées à chaque étape.

## 3. Critères de réception (chapitre 17)

{table(['N°', 'Critère', 'Statut', 'Preuve / écart'], crit)}

Bilan : {summ(cnt(crit, 2))}.

## 4. Exigences de sécurité (annexe C, S-01 à S-30)

{table(['Réf.', 'Exigence', 'Statut', 'Preuve / écart'], sec)}

Bilan : {summ(cnt(sec, 2))}.

## 5. Scénarios de recette (R1 à R15)

{table(['Réf.', 'Scénario', 'Statut', 'Preuve / écart'], rc)}

Bilan : {summ(cnt(rc, 2))}.

## 6. Test d'intrusion interne

Réalisé par l'équipe de développement contre les vrais contrôleurs et la vraie base, avec des données victimes réelles : un second établissement hostile (agents, officier habilité, caissier, archiviste) et un second citoyen attaquent l'établissement A. **Ce n'est pas un test d'intrusion externe certifié** : il ne couvre ni l'infrastructure, ni le réseau, ni Laravel réel, et l'attaquant connaît le code.

{table(['Catégorie', 'Défenses démontrées', 'Brèches'], [(k + ' — ' + v[0], v[1], v[2]) for k, v in sections.items()])}

**Total : {att_ok} défendues, {att_ko} brèche(s).** À cela s'ajoutent les attaques au niveau de la base (T49-T50 : 12 tentatives d'usurpation du contexte, 7 contrôles sur le secret de scellement, 5 sur la forme des politiques, 36 opérations de post-exploitation refusées).

**Vulnérabilité critique trouvée et corrigée.** Avec le seul accès SQL du compte applicatif, sans authentification, un attaquant écrivait lui-même les variables de session qui portent l'isolation (`app.est_path`, `app.user_id`) et obtenait **232 dossiers au lieu de 0** ainsi que les droits du super-administrateur. Correctif : contexte scellé par HMAC-SHA256 vérifié par la base avec un secret que le compte applicatif ne peut ni lire, ni écrire, ni installer ; échec fermé sans signature valide (D-071). Les politiques ont été réécrites sous une forme exploitable par le planificateur : sans cette précaution le correctif aurait rendu les lectures 75 fois plus lentes ; mesuré après correction, elles sont aussi rapides qu'avant.

**Limites** : intrusion externe, test de charge, déni de service volumétrique, ingénierie sociale, chaîne d'approvisionnement, configuration réelle de l'infrastructure : non couverts.

## 7. Exigences fonctionnelles e-Naissance (BF-01 à BF-32)

{table(['Code', 'Statut', 'Preuve / écart'], bf)}

Bilan : {summ(cnt(bf, 1))}.

## 8. Défauts réels trouvés par la vérification (corrigés)

- **Usurpation du contexte d'isolation** (critique, D-071) : voir §6.
- **Blocage de l'audit** (D-065) : fermer une caisse avec écart, vérifier une identité ou éliminer une archive suspendait la requête indéfiniment.
- **Cohérence contexte / utilisateur** (D-064) : un utilisateur identifié sous le contexte d'un autre établissement conservait ses droits dans les fonctions sensibles.
- **`env()` hors configuration** (D-073) : la connexion de migration et le service d'analyse antivirus auraient reçu `null` dès la mise en cache de la configuration en production.
- **Portail** (D-068) : contraste insuffisant en thème sombre, bordures de champs trop pâles, bouton de géolocalisation visible sans GPS, liens non stylés.
- **API** (D-067) : aucune limitation de débit sur les routes authentifiées, aucun en-tête de sécurité.
- **Tests eux-mêmes** : la chaîne d'audit restait cassée à la fin de T9 (suppression volontaire non réparée) et les contrôles de restauration ne vérifiaient pas qu'elle était intacte ; corrigé.

## 9. Ce qui bloque la mise en production

1. **Validation juridique** : valeurs légales (âge minimal de mariage, délais de décès, conservation des archives, délai de réclamation) ; textes en évolution (signature qualifiée, archivage électronique).
2. **Décisions de la maîtrise d'ouvrage** : hébergement national, HSM et signature qualifiée, opérateurs SMS/USSD, prestataire de paiement, objectifs RPO/RTO, plan comptable, catégories de signalement, seuil des statistiques.
3. **Formalités APDPVP** et analyse d'impact avant le pilote.
4. **Exécution réelle** : première CI sur GitHub (Laravel, Pest, PHPStan, Flutter), puis recette sur terminaux réels en 2G/3G.
5. **Sécurité externe** : test d'intrusion externe, revue indépendante du cloisonnement et de la cryptographie, ASVS.

## 10. Reproduire cette vérification

```
SUPER_PW=... bash infra/tests/db/run.sh                      # base : isolation, immuabilité, audit, contexte scellé, post-exploitation
for t in envelope signature portal intake finance hardening context_seal; do php backend/tests/Standalone/${{t}}_test.php; done
PGPASSWORD=... python3 infra/audit/integration_audit.py      # PHP <-> base, routes, configuration
python3 infra/audit/php_static_audit.py                      # classes, méthodes, vues, S-20, SQL dynamique, cookies
python3 infra/audit/portal_audit.py                          # poids, CSP, accessibilité, contrastes
PGPASSWORD=... php infra/audit/e2e/harness.php               # vrais contrôleurs contre la vraie base
PGPASSWORD=... php infra/audit/pentest/attacks.php           # test d'intrusion interne
SUPER_PW=... bash infra/tests/recovery_test.sh               # R9
SUPER_PW=... python3 infra/scripts/gen_conformity_report.py  # régénère ce rapport
```
'''
open('docs/RAPPORT_CONFORMITE.md', 'w', encoding='utf-8').write(md)
print(f'rapport généré : {tot + att_ok + rec[0]} contrôles ; attaques {att_ok}/{att_ok + att_ko} ; échecs {att_ko}'); [print('  ', k) for k in kos]
