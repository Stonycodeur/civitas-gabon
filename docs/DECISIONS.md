# Journal des décisions
Priorité : (1) droit gabonais, (2) cahier des charges V1.0, (3) préférences techniques.

| N° | Décision | Justification | Statut |
|---|---|---|---|
| D-001 | Dépôt monorepo : backend/, mobile/, portal/, infra/, docs/ | Cahier 6.6 (dépôt unique) | Retenu |
| D-002 | Licence « tous droits réservés » par défaut | Cahier G4 : propriété à confirmer | À confirmer par la MOA |
| D-003 | Portail PWA servi par Laravel (Blade), dossier portal/ réservé aux assets | Cahier 6.1 : rendu serveur | Retenu |
| D-004 | docker-compose Étape 0 = infrastructure seule ; services applicatifs ajoutés à l'Étape 1 | Backend non encore initialisé | Retenu |
| D-005 | Secrets : variables d'environnement uniquement ; compose refuse de démarrer sans mots de passe | S-06, S-24 | Retenu |
| D-006 | Détection de secrets : hook pre-commit local + gitleaks en CI | Étape 0 | Retenu |
| D-007 | Initialisation Laravel/Flutter reportée : outils (PHP, Composer, Flutter) indisponibles dans l'environnement de génération initial | Honnêteté : pas de code non vérifiable | Ouvert |
| D-008 | Versions « dernière majeure supportée » à figer (composer.lock) à l'Étape 1, dépendances de moins de 14 jours examinées | Cahier 6.2 | Planifié |
| D-009 | Tests locaux sur PostgreSQL 16 (seule version installable dans l'environnement de génération) ; la CI utilise PostgreSQL 17 conformément au cahier | RLS, ltree et pgcrypto identiques ; à reconfirmer au premier passage CI | Ouvert |
| D-010 | Jetons opaques (256 bits aléatoires, seule l'empreinte SHA-256 est stockée) gérés par des fonctions SQL, au lieu de Sanctum/Passport | Avec la RLS qui échoue fermé, un guard Eloquent ne peut pas relire l'utilisateur avant que le contexte existe. La rotation du jeton de renouvellement (détection de réutilisation) est ainsi testable en base | Retenu |
| D-011 | Rôle technique `civitas_auth` (NOLOGIN, BYPASSRLS) propriétaire des SEULES fonctions SECURITY DEFINER d'avant-authentification ; le compte applicatif reste soumis à la RLS | Nécessaire pour login/refresh/first-run sans contexte. Exige un superutilisateur à l'initialisation (peut être impossible sur certains services gérés : à vérifier avec l'hébergeur) | Retenu, à valider par la sécurité |
| D-012 | Périmètre nominatif = son propre établissement ; les descendants ne sont visibles qu'avec `app.nominative_scope`, positionné par l'intergiciel après permission `access.nominative.cross` + motif d'une liste fermée + journalisation. La table des établissements elle-même (non nominative) est visible sur toute la descendance | Cahier 4.5 et 7.2 : agrégats par défaut, nominatif sur motif | Retenu |
| D-013 | Permissions ajoutées au catalogue : `access.nominative.cross`, `health.certificates.submit`. `civil.rectifications.approve` classée « légale » (option la plus sûre). SUPER_ADMIN n'a aucune permission `civil.*` ni `documents.issue` | Cahier 10.3 (« extrait »), RG14, matrice 9.5 | Retenu, à valider par le juridique |
| D-014 | `/setup/first-run` exige un jeton `SETUP_TOKEN` | Sinon la première personne atteignant une installation vierge s'en emparerait | Retenu |
| D-015 | Le chaînage d'audit sérialise toutes les écritures (verrou sur `audit.chain_head`) ; l'audit s'écrit sur une connexion séparée en transaction courte. Partitionnement mensuel (cahier 7.1) NON fait | Garantit une chaîne sans trou. Goulot potentiel à mesurer à l'Étape 9 (alternative : chaînes par établissement) | Ouvert |
| D-016 | Rôles = référentiel global (pas de rôles locaux personnalisés) ; révocation d'appareil portée par `iam.devices` (pas de table `device_revocations`) | Simplicité à l'Étape 1 | Retenu |
| D-017 | Secret TOTP chiffré avec `Crypt` (clé APP_KEY) en attendant le chiffrement par enveloppe KMS/HSM (S-05, S-06) | Étape 2 | Provisoire |
| D-018 | Pas de contrôle « mot de passe compromis » via service externe (souveraineté, cahier 10.2 demande une liste) ; liste locale à fournir | À traiter | Ouvert |
| D-019 | Argon2id forcé dans le provider ; la base refuse tout hash non Argon2id (CHECK) | S-01, cahier 10.2 | Retenu |
| D-020 | Immutabilité de l'audit = déclencheurs + privilèges + RLS ; un propriétaire malveillant pourrait supprimer les déclencheurs. La copie temps réel vers SIEM/WORM et l'ancrage quotidien (S-14) restent à faire | Détection par `verify_chain()` | Ouvert |
| D-021 | Tests de la base en bash + psql (exécutables ici et en CI) ; tests HTTP en Pest sur vrai PostgreSQL avec le vrai compte applicatif | Preuve exécutable de la RLS | Retenu |
| D-022 | Pas de verrouillage anti-rejeu du code TOTP (un code reste valable dans sa fenêtre) | À ajouter : mémoriser le dernier pas utilisé | Ouvert |
