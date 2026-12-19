# Architecture (synthèse, cahier chap. 6–7)
- Trois niveaux : national (API centrale, PostgreSQL, Filament, S3, HSM), établissement (serveur local), terminal (Flutter/PWA/kiosque).
- Monolithe modulaire Laravel par domaines : iam, geo, est, civil, doc, arch, fin, hr, mun, sync, audit, cfg, fm, ntf.
- Double verrou d'isolation : policies Laravel + RLS PostgreSQL (activée, forcée, échec fermé ; ltree sur le chemin hiérarchique).
- Synchronisation par opérations signées (outbox/inbox, idempotence, anti-rejeu, conflits, quarantaine) ; LWW interdit pour l'état civil.
- Services périphériques en adapters : USSD/SMS, paiement, signature, notifications (simulateurs en dev).

## Étape 1 — contexte, isolation et identité
1. Requête → guard `civitas-token` : l'empreinte SHA-256 du jeton est résolue par `iam.authenticate_token()` (fonction d'avant-authentification, propriétaire `civitas_auth`).
2. Intergiciel `ctx` : ouvre UNE transaction, positionne `app.est_path` (et `app.nominative_scope` si permission + motif), puis exécute la requête avec le compte `civitas_app`. Statut ≥ 400 => annulation.
3. Chaque table sensible porte `establishment_path` (ltree) rempli par la base à partir de `establishment_id` (non falsifiable) ; la politique RLS appelle `app.in_scope()`. Sans contexte : aucune ligne.
4. Audit : `audit.logs` en ajout seul ; chaque ligne contient l'empreinte de la précédente ; `audit.verify_chain()` renvoie la première rupture.
5. Permissions : `iam.effective_permissions()` — une permission « légale » n'est accordée qu'avec une habilitation nominative valide, super-administrateur compris.
Migrations : `backend/database/sql/000…004` (000 par un superutilisateur, le reste par `civitas_migrator`).

## Étape 2 — naissance de bout en bout
`DRAFT → SUBMITTED → UNDER_REVIEW ⇄ INCOMPLETE → APPROVED → REGISTERED` (+ `REJECTED`, `CANCELLED`). Chaque transition est validée par le déclencheur
`civil.birth_workflow()` (droit, habilitation légale, séparation des tâches, motif obligatoire). À l'inscription, `civil.birth_after()` (SECURITY DEFINER)
crée l'acte sous verrou de registre (numérotation sans trou ni doublon). `civil.birth_acts` est en ajout seul ; une rectification approuvée ajoute une version
(`supersedes_id`) sans toucher à l'ancienne. Le contenu nominatif est chiffré par l'application (AES-256-GCM, clé par établissement enveloppée par le KMS) ;
la base ne le restitue que via `civil.read_*_content(id, motif)`. Délais, format de numéro et motifs viennent de `cfg.legal_rules` (versionné, daté, citant le texte).

## Étape 3 — documents
`doc.requests` (REQUESTED → IN_REVIEW → APPROVED → ISSUED, ou REJECTED) est gouvernée par `doc.request_workflow()` : droits, auteur ≠ instructeur ≠ délivreur,
acte non remplacé, empreinte obligatoire. À la délivrance, `doc.request_after()` crée `doc.issued` (ajout seul, numéro DOC-CODE-AAAA-000001, code de vérification de 80 bits).
`doc.sign()` exige l'habilitation légale et la séparation des tâches, et écrit `doc.signatures` (ajout seul) ; le prestataire de signature est un adapter (simulé).
`doc.verify(code)` est publique, sans donnée personnelle ; un document dont l'acte a été rectifié devient REMPLACE.

## Étape 4 — synchronisation Offline-First
Appareil : saisie locale chiffrée (SQLCipher) → file `outbox` d'opérations signées (Ed25519) → `POST /sync/push` par lots de 100 maximum, attente exponentielle hors connexion.
Serveur : l'API vérifie la signature, chiffre le contenu, puis `sync.apply_operation()` revalide tout : idempotence (clé et UUID), anti-rejeu (valeur unique), appareil approuvé et non révoqué
(sinon quarantaine), horodatage borné, actions limitées à brouillon/soumission, version de base (sinon CONFLICT + file d'arbitrage), droits et périmètre par les déclencheurs de l'état civil.
Tirage : `sync.changes` filtré sur l'utilisateur ; point de contrôle monotone par appareil. Journal `sync.operations` en ajout seul.

## Étape 5 — portail citoyen
Avant connexion, seules des fonctions SECURITY DEFINER du schéma `portal` sont appelées (OTP, inscription, session, suivi, dépôt) ; elles ne renvoient aucune donnée nominative.
Parcours : téléphone → code SMS (niveau 1) → territoire (établissement actif le plus proche) → une question par écran → dépôt (`portal.predeclarations`, chiffré par la clé de réception).
Un agent lit le dépôt avec un motif, le complète et le convertit : le brouillon obtenu (auteur = l'agent) suit le workflow de l'état civil. USSD : menu sans état (texte cumulatif) ;
SMS : gabarits fermés dans `ntf.sms_templates`, file `ntf.sms_outbox`, commande `civitas:sms:dispatch`. Niveaux 2 et 3 : décision d'un agent (`portal.verify_identity`).

## Étape 6 — autres actes, citoyens, archives, municipal
`civil.events` (mariage, décès, reconnaissance) : table de transitions dans `civil.event_workflow()` ; actes en ajout seul (`civil.event_acts`) numérotés par registre et par nature ; rectification en nouvelle version ;
mentions marginales (`civil.marginal_mentions`) sans toucher à l'acte. Règles juridiques absentes = NULL (aucun contrôle). `civil.citizens` : recherche par empreinte avec motif. `arch.*` : originaux immuables, antivirus obligatoire avant téléchargement,
OCR en suggestions. `mun.complaints` / `mun.mail` : workflows et historiques. Attribution des droits : `iam.grants_guard()` et `iam.users_guard()` (aucune élévation de privilèges depuis l'application).

## Étapes 7 et 8 — finances, statistiques, signalements, communications
`fin.*` : caisse, paiements (initiation par l'agent, confirmation par retour signé du prestataire), reçus numérotés vérifiables publiquement, journal en partie double à écritures équilibrées et immuables, périodes clôturables, reversement.
`stats.*` : agrégats avec seuil minimal et supervision de la descendance. `mun.reports` : signalements citoyens (brouillon → preuves → envoi), preuves analysées avant consultation, localisation GPS, abus routés vers le parent ;
`mun.threads` (messagerie), `mun.emails` (courriel avec consentement), `mun.warnings` (avertissements et mises en demeure à validation). Le citoyen n'accède à ces données que par des fonctions identifiées par sa session ; la mairie par les droits et le périmètre.

## Contexte scellé et politiques de périmètre (migration 012)
L'application signe son contexte (`chemin|utilisateur|portée`, HMAC-SHA256) avec un secret que seule la base peut lire. Les accesseurs `app.est_path()`, `app.user_id()` et `app.nominative()` renvoient « rien » sans signature valide : toute la RLS échoue fermé. Les 48 politiques utilisent `app.in_scope_rls` (exploitable par le planificateur) et chaque table concernée a un index GiST sur `establishment_path` ; le code PL/pgSQL utilise `app.in_scope` (jamais NULL). Pour une nouvelle table : écrire la politique avec `app.in_scope(...)` puis appeler `SELECT app.fast_scope_policies(ARRAY['schema'])`. Le PHP signe avec `ContextSeal::sign` (intergiciel `SetDatabaseContext`, écriture différée de l'audit, commande d'analyse des preuves).

## Outils de vérification
`infra/audit/` : audits statiques (PHP ↔ base, classes et vues, portail), banc d'essai qui exécute les vrais contrôleurs avec une mini-simulation de Laravel (`e2e/shim.php`, qui n'est pas Laravel), et test d'intrusion interne (`pentest/attacks.php`). `infra/tests/` : suite de la base et restauration.
