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
