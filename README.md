# CIVITAS-GABON
Plateforme nationale multisite de gestion municipale, d'état civil et de services administratifs
(cahier des charges V1.0 du 16 novembre 2026). Dépôt **privé**, données **fictives uniquement**.

## État d'avancement
| Étape | Contenu | Statut |
|---|---|---|
| 0 | Fondations (structure, Docker, CI, docs, hooks) | Fait (non exécuté : voir ci-dessous) |
| 1 | Socle : identité, établissements, RLS, audit chaîné | **Base de données testée (87 tests, PG16)** ; couche Laravel écrite, non exécutée (voir docs/SECURITY.md) |
| 2 | État civil : naissance de bout en bout (règles versionnées, workflow, séparation des tâches, actes immuables, rectification, chiffrement) | **Base : 171 tests exécutés ; chiffrement : 18 tests exécutés** ; contrôleurs/HTTP écrits, non exécutés |
| 3 | Documents : demandes, délivrance, signature (adapter simulé), vérification publique | **Base : 221 tests exécutés** ; contrôleurs écrits, non exécutés. PDF/A, QR image, stockage chiffré, ClamAV : non faits |
| 4 | Offline-First : synchronisation signée, idempotente, conflits, quarantaine ; client Flutter | **Base : 283 tests exécutés ; signature : 22 ; chiffrement : 18**. API et client Flutter écrits, **non exécutés / non compilés** |
| 5 | Portail citoyen : OTP, niveaux 0-3, pré-déclarations USSD/SMS/Web, suivi public, SMS, consentement relais | **Base : 384 tests ; USSD/numéros : 39 ; chiffrement de réception : 10**. Pages Blade, PWA, contrôleurs : écrits, **non rendus ni exécutés** |
| 6 | Mariages, décès, reconnaissances, mentions, citoyens, archives (métadonnées, OCR), réclamations, courriers ; **garde-fous d'attribution des droits** | **Base : 535 tests**, 12 mutations détectées. Contrôleurs écrits, non exécutés. Stockage objet, ClamAV, PDF/A : non faits |
| 7 | Finances : caisse, paiements (adapter simulé), reçus, comptabilité en partie double, statistiques agrégées, supervision | **Base : 789 tests** (dont 12 mutations détectées sur les Étapes 7-8) ; briques autonomes : 48 tests |
| 8* | **Espace Signalements** (preuve obligatoire, géolocalisation), messagerie, courriels, avertissements de la mairie | Base testée ; contrôleurs, 7 vues, JS : écrits, **non exécutés** |
| V | **Vérification d'ensemble** : audit PHP↔base (0 écart sur 99 appels, 339 colonnes, 140 routes), audit statique (655 références, 123 appels, 17 vues), banc d'essai de bout en bout (102 vérifications, contrôleurs exécutés contre la vraie base) | Fait ; **1 défaut réel corrigé** (blocage de l'audit, D-065) |
| 9 | Durcissement : en-têtes de sécurité de l'API, limitation de débit par compte/IP/route, CORS, audit du portail (WCAG, CSP, poids), contrôle « pas de cryptographie maison » | Écrit ; **non exécuté sous Laravel** ; briques testées seules (23) ; 5 défauts du portail corrigés |
| 10 | Recette : R1-R15, restauration après sinistre (R9), `docs/RAPPORT_CONFORMITE.md` | Rapport généré ; verdict : **non recevable en l'état** |
| 8 | Console Filament | **Non fait** (Laravel absent de l'environnement) |

## Structure
`backend/` Laravel (monolithe modulaire) · `mobile/` Flutter + SQLCipher · `portal/` PWA (Blade, servie par le backend) ·
`infra/` Docker & scripts · `docs/` décisions, architecture, sécurité.

## Démarrage (Étape 0)
```sh
cp .env.example .env        # renseigner des mots de passe de DEV (jamais de valeurs réelles)
sh infra/scripts/setup-hooks.sh
docker compose up -d        # PostgreSQL 17, Redis, MinIO, ClamAV
```
Backend (nécessite PHP 8.4+, Composer, rsync) :
```sh
sh infra/scripts/bootstrap-backend.sh          # génère le squelette Laravel sans écraser le dépôt, installe les dépendances
# renseigner .env (mots de passe de DEV), puis :
sh infra/scripts/db-init.sh                    # rôles et extensions (superutilisateur)
cd backend && php artisan key:generate && php artisan migrate --database=migrator
vendor/bin/pest
```
Tests de la base seule (PostgreSQL requis) : `SUPER_PW=… bash infra/tests/db/run.sh`.

## Publier sur GitHub
`gh auth login` puis `sh infra/scripts/publish.sh` (aucun jeton n'est lu par le script), ou appliquer les `.patch` avec `git am`.

## Documentation
`docs/DECISIONS.md` · `docs/ARCHITECTURE.md` · `docs/SECURITY.md`
