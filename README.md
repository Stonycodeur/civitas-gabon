# CIVITAS-GABON
Plateforme nationale multisite de gestion municipale, d'état civil et de services administratifs
(cahier des charges V1.0 du 16 novembre 2026). Dépôt **privé**, données **fictives uniquement**.

## État d'avancement
| Étape | Contenu | Statut |
|---|---|---|
| 0 | Fondations (structure, Docker, CI, docs, hooks) | Fait (non exécuté : voir ci-dessous) |
| 1–10 | Socle, état civil, documents, offline, PWA, … recette | Non fait |

## Structure
`backend/` Laravel (monolithe modulaire) · `mobile/` Flutter + SQLCipher · `portal/` PWA (Blade, servie par le backend) ·
`infra/` Docker & scripts · `docs/` décisions, architecture, sécurité.

## Démarrage (Étape 0)
```sh
cp .env.example .env        # renseigner des mots de passe de DEV (jamais de valeurs réelles)
sh infra/scripts/setup-hooks.sh
docker compose up -d        # PostgreSQL 17, Redis, MinIO, ClamAV
```
Le backend Laravel est initialisé à l'Étape 1.

## Documentation
`docs/DECISIONS.md` · `docs/ARCHITECTURE.md` · `docs/SECURITY.md`
