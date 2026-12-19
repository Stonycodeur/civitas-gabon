# CIVITAS-GABON

Plateforme nationale multisite de gestion municipale, d'état civil et de services administratifs de la République gabonaise, conçue selon le cahier des charges V1.0.

> **État : prototype de recette, non recevable pour la production.** Le noyau serveur et base de données est testé ; Laravel, Flutter et la console Filament n'ont jamais été exécutés ou ne sont pas faits. Voir [`docs/RAPPORT_CONFORMITE.md`](docs/RAPPORT_CONFORMITE.md) pour l'état exact, mesuré, de chaque exigence.

Toutes les données sont **fictives**. Aucun secret n'est versionné. Paiement, SMS/USSD, courriel, antivirus, stockage de fichiers, KMS et signature sont des **simulateurs** qui refusent de démarrer en production.

## Ce qui est testé

| Couche | Contrôle |
|---|---|
| Base PostgreSQL 17 | Isolation entre établissements (politiques RLS forcées, contexte scellé), immuabilité des actes, audit chaîné, séparation des tâches, workflows, synchronisation, finances, signalements, post-exploitation |
| Briques autonomes PHP | Chiffrement par enveloppe, signatures d'appareils, portail, paiement, stockage, en-têtes, sceau du contexte |
| Contrôleurs PHP | Exécutés contre la vraie base (mini-simulation de Laravel) : 118 vérifications de bout en bout et un test d'intrusion interne |
| Audits statiques | Accord PHP ↔ base, classes et vues, portail (accessibilité, CSP, contrastes), cryptographie maison, SQL dynamique |
| Restauration | Sauvegarde, restauration, intégrité de la chaîne d'audit, isolation |

## Ce qui n'est PAS prouvé

- **Laravel** (routage, intergiciels, Blade, Pest, PHPStan) : écrit, jamais exécuté. Le squelette est généré par `infra/scripts/bootstrap-backend.sh`.
- **Flutter** (application hors connexion, SQLCipher) : écrit, jamais compilé.
- **Console d'administration Filament, exports, notifications temps réel** : non faits.
- **Docker Compose** : écrit, jamais lancé.
- **Test d'intrusion externe**, accessibilité complète, performances sur téléphones réels en 2G/3G : non faits.
- **Valeurs légales** (âge minimal de mariage, délais de décès, conservation des archives…) : volontairement vides, à fournir par le service juridique.

## Organisation du dépôt

| Dossier | Contenu |
|---|---|
| `backend/database/sql/` | Schéma PostgreSQL numéroté 000 à 012 (rôles, base, territoires, privilèges, état civil, documents, synchronisation, portail, événements, finances, signalements, contexte scellé) |
| `backend/app/Modules/` | Code PHP par domaine : `Core`, `Iam`, `Access`, `Audit`, `Establishments`, `Civil`, `Citizens`, `Documents`, `Archives`, `Municipal`, `Finance`, `Reports`, `Sync`, `Portal`, `Sms`, `Payment`, `Mail`, `Storage`, `Crypto`, `Signature`, `Geo` |
| `backend/resources/views/portail/` | Portail citoyen : pages rendues côté serveur (Blade), amélioration progressive |
| `backend/public/portail/` | Feuille de style et script du portail (aucun script ni style en ligne) |
| `backend/tests/Standalone/` | Tests autonomes des briques (sans Laravel) |
| `mobile/` | Application Flutter des agents (jamais compilée) |
| `infra/tests/db/` | Suite de tests de la base (`run.sh`, une étape par fichier) |
| `infra/audit/` | Audits statiques, banc d'essai de bout en bout, test d'intrusion interne |
| `infra/scripts/` | Initialisation, secrets de développement, installation du secret de contexte, génération du rapport, publication |
| `docs/` | `ARCHITECTURE.md`, `SECURITY.md`, `DECISIONS.md` (journal des décisions D-001 à D-0xx), `RAPPORT_CONFORMITE.md` |

## Lancer les vérifications

Prérequis : PostgreSQL 16 ou 17, PHP 8.3+ avec `pdo_pgsql`, `mbstring`, `sodium`, Python 3, `openssl`.

```
SUPER_PW=... bash infra/tests/db/run.sh                     # crée la base de test et rejoue toute la suite
for t in envelope signature portal intake finance hardening context_seal; do php backend/tests/Standalone/${t}_test.php; done
PGPASSWORD=... python3 infra/audit/integration_audit.py
python3 infra/audit/php_static_audit.py
python3 infra/audit/portal_audit.py
PGPASSWORD=... php infra/audit/e2e/harness.php
PGPASSWORD=... php infra/audit/pentest/attacks.php
SUPER_PW=... bash infra/tests/recovery_test.sh
```

Les mots de passe `devtest_only_pw` et `ci_only_password` des scripts et de la CI sont des valeurs de test sans valeur hors de ces bases jetables.

## Installation d'une base

Après les migrations, installer le secret de scellement du contexte (sans lui, la base n'accorde aucun accès) :
`DB_DATABASE=... CTX_SECRET=<64 caractères hexadécimaux> sh infra/scripts/install-ctx-secret.sh`. Le même `CTX_SECRET` est fourni à l'application. Les secrets de développement se génèrent avec `php infra/scripts/gen-dev-secrets.php`.

## Intégration continue

`.github/workflows/ci.yml` : analyse de secrets, structure et audits statiques, base (PostgreSQL 17) avec audits, banc d'essai, intrusion interne et restauration, briques autonomes, puis Laravel et Flutter (jamais exécutés : première exécution à valider).

## Contribuer

Branches `feature/...`, commits conventionnels, aucune fusion sans la CI verte. Activer le hook anti-secrets : `sh infra/scripts/setup-hooks.sh`. Signalement de vulnérabilité : voir [`SECURITY.md`](SECURITY.md).

## Licence

Aucun droit n'est accordé par défaut (voir `LICENSE`) : à confirmer par la maîtrise d'ouvrage.
