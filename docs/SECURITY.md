# Sécurité — modèle, preuves et limites

Ce document décrit **comment** la sécurité est construite et **comment elle est prouvée**. L'état de chaque exigence du cahier des charges (S-01 à S-30, chapitre 17, R1 à R15, BF-01 à BF-32) est tenu à un seul endroit, généré à partir de mesures : `docs/RAPPORT_CONFORMITE.md`. Aucun tableau de statut n'est dupliqué ici, pour qu'aucun ne puisse se périmer.

## 1. Principe : plusieurs verrous indépendants

Une requête doit franchir, dans cet ordre, des contrôles qui ne se fient pas les uns aux autres.

| Couche | Rôle | Si elle cède |
|---|---|---|
| Application (routes, contrôleurs) | Authentification, permission, validation, limitation de débit | La base refuse encore |
| Contexte **scellé** | L'application signe « établissement, utilisateur, portée » (HMAC-SHA256) ; la base vérifie à chaque lecture | Signature absente ou fausse : aucun établissement ni utilisateur reconnu (échec fermé) |
| Sécurité par ligne (RLS, forcée) | Chaque ligne n'est visible que dans son périmètre | Même un SQL arbitraire du compte applicatif ne voit que son périmètre |
| Privilèges | Le compte applicatif n'est ni propriétaire, ni superutilisateur, ne contourne pas la RLS, ne lit pas le secret de scellement | Les 36 opérations de post-exploitation testées sont refusées |
| Déclencheurs | Actes inscrits immuables, audit en ajout seul, séparation des tâches, garde contre l'auto-attribution de droits | Refus par la base |
| Audit chaîné | Chaque opération sensible est journalisée et chaînée par empreintes | Toute altération ou suppression est détectée (position exacte) |

## 2. Contexte scellé (D-071, D-072)

L'isolation repose sur des variables de session. Sans protection, un attaquant disposant d'un SQL exécuté avec le compte applicatif (injection, application compromise) pouvait les écrire lui-même et se faire passer pour n'importe qui. **Attaque démontrée avant le correctif : 0 → 232 dossiers visibles et droits du super-administrateur reconnus.**

- Le secret (≥ 32 octets) est dans `app.ctx_secret`, propriété du rôle de confiance ; le compte applicatif ne peut ni le lire, ni le modifier, ni appeler la fonction qui l'installe.
- `app.ctx_ok()` recalcule le HMAC ; `app.est_path()`, `app.user_id()` et `app.nominative()` ne renvoient rien sans signature valide.
- Deux formes de contrôle de périmètre, volontairement distinctes : `app.in_scope` (jamais `NULL`, pour le code : un `NULL` ferait *ne pas déclencher* un `IF NOT … THEN RAISE`, donc un échec ouvert) et `app.in_scope_rls` (pour les politiques uniquement, utilisable par le planificateur). Sans cette distinction les lectures étaient 75 fois plus lentes ; mesuré après correction : aussi rapides qu'avant, avec index.
- **Limite connue** : un attaquant qui exécute du SQL *à l'intérieur* d'une requête légitime dispose de la signature de cet utilisateur et garde donc ses droits, et seulement les siens. Le secret doit être protégé comme une clé (gestionnaire de secrets) et sa rotation coordonnée avec le déploiement de l'application.

## 3. Test d'intrusion interne

Suite `infra/audit/pentest/attacks.php` (plus T49-T50 côté base) : un établissement hostile et un second citoyen attaquent un établissement victime, avec des données réelles. Catégories : accès à des ressources d'un autre établissement ; élévation de privilèges et falsification de paramètres ; injections et entrées hostiles ; session et authentification du portail ; abus de logique métier ; fichiers piégés ; authentification des agents ; traçabilité. Les résultats chiffrés sont dans le rapport de conformité.

La suite elle-même a été validée : en affaiblissant volontairement une défense (validation de fichier, message d'erreur de connexion, limite d'essais du code SMS, contrôle de preuve infectée), la suite échoue. Quand un contrôle est redondant (deux vérifications indépendantes du type de fichier), il faut désactiver les deux pour la faire échouer : c'est de la défense en profondeur, pas un trou.

**Ce que ce test n'est pas** : un test d'intrusion externe certifié. Il est réalisé par les développeurs, qui connaissent le code, sans Laravel réel, sans infrastructure, sans réseau. Un test d'intrusion externe et une revue indépendante du cloisonnement et de la cryptographie restent **obligatoires avant le pilote**.

## 4. Contrôles automatiques permanents

| Outil | Vérifie |
|---|---|
| `infra/audit/integration_audit.py` | Fonctions SQL appelées (existence, arguments, droit d'exécution), colonnes lues/écrites et privilèges, routes → méthodes, paramètres de route contraints, intergiciels et limiteurs définis, vues, configuration |
| `infra/audit/php_static_audit.py` | Classes non importées, méthodes inexistantes, vues, aucune cryptographie maison (S-20), constructions dangereuses, `env()` hors configuration, SQL dynamique justifié par commentaire, cookies, sortie non échappée |
| `infra/audit/portal_audit.py` | Poids, compatibilité CSP, accessibilité, contrastes WCAG calculés (thèmes clair et sombre) |
| `infra/audit/e2e/harness.php` | Les vrais contrôleurs exécutés contre la vraie base (mini-simulation de Laravel) |
| `infra/tests/recovery_test.sh` | Sauvegarde, restauration, intégrité de la chaîne, RLS et isolation dans la base restaurée |

Chacun a été validé en y injectant des défauts connus.

## 5. Ce qui n'est PAS fait

Voir `docs/RAPPORT_CONFORMITE.md`, §4 et §9. En particulier : accès d'urgence, ASVS, WebAuthn, KMS/HSM réels, signature qualifiée, ClamAV réel, liens signés, suppression des métadonnées EXIF des photos, copie externe et ancrage du journal d'audit, supervision 24 h/24, infrastructure (WAF, VPN, segmentation), analyse des dépendances et SBOM (aucun `composer.lock`), test d'intrusion externe.
