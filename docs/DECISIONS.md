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
