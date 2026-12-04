# Sécurité (cahier chap. 10, annexe C S-01 à S-30)
Principes : aucune confiance implicite, deux verrous indépendants, moindre privilège.
Légende : **T** fait et testé (exécuté) · **É** écrit, non exécuté · **S** simulé · **—** non fait.

## État à l'Étape 1
| Réf. | Exigence (résumé) | Statut | Preuve / remarque |
|---|---|---|---|
| S-01 | 2FA obligatoire ; clé matérielle pour rôles sensibles | É (TOTP) / — (WebAuthn) | AuthController, tests Pest écrits ; WebAuthn non fait |
| S-02 | Permission vérifiée côté serveur | É | RequirePermission ; calcul des permissions effectives testé en base (T6) |
| S-03 | RLS activée, forcée, échec fermé | **T** | `infra/tests/db/run.sh` T1–T4 : 10 tables, test de mutation (RLS affaiblie => 9 échecs) |
| S-04 | Compte applicatif non propriétaire, sans contournement | **T** | T4 : ni superuser ni BYPASSRLS, 0 table possédée, DISABLE/NO FORCE/row_security=off refusés |
| S-05 | Chiffrement champs/fichiers/sauvegardes | — | TOTP via Crypt (provisoire, D-017) |
| S-06 | Clés KMS/HSM | — | |
| S-07 | Clés de signature non exportables | — | Étape 3 |
| S-08 | Identité cryptographique des appareils, approbation, révocation | partiel | Approbation et révocation **T** ; paire de clés/attestation non faits |
| S-09 | Quarantaine d'appareil révoqué | partiel | Jetons révoqués **T** ; quarantaine des opérations : Étape 4 |
| S-10 | Anti-rejeu | partiel | Réutilisation de jeton de renouvellement **T** ; opérations de synchro : Étape 4 |
| S-11 | Pas de « dernière modification gagnante » | — | Étape 4 |
| S-12 | Acte inscrit immuable | — | Étape 2 |
| S-13 | Séparation des tâches ; habilitation nominative pour tous, super-admin compris | **T** (permissions) | T6 ; la séparation créer ≠ valider ≠ signer s'applique aux dossiers (Étape 2) |
| S-14 | Audit ajout seul, chaîné, copie externe, ≥ 10 ans | partiel | Chaîne, concurrence, altération/suppression détectées **T** ; copie SIEM/WORM, ancrage : — (D-020) |
| S-15 | Motif de consultation nominative | É | Intergiciel ; liste fermée de motifs |
| S-16 | Accès d'urgence (break-glass) | — | |
| S-17 | ClamAV, liens signés | — | Étape 3 |
| S-18 | Limitation de débit, anti-énumération | É | `throttle` sur routes d'authentification ; réponse identique inconnu/mauvais mot de passe (test Pest écrit) |
| S-19 | OWASP ASVS 2/3 | — | Évaluation à l'Étape 9 |
| S-20 | Pas de crypto/authentification maison | respecté, à revoir | Jetons = `random_bytes` + SHA-256 ; fonctions SQL de session : relecture sécurité demandée (D-010) |
| S-21 | Dépendances épinglées, SBOM | — | `composer.lock` à générer (bootstrap) |
| S-22 | Revue de code ; tests d'isolation en CI | partiel | Job CI `database` écrit ; passage local **T** |
| S-23 | Test d'intrusion externe | — | Avant pilote |
| S-24 | Aucune donnée réelle hors prod / démo en prod | **T**/É | Aucune donnée de démonstration livrée ; garde DEMO_MODE écrite |
| S-25–S-27 | WAF, VPN, supervision, sauvegardes immuables | — | Infrastructure |
| S-28 | AIPD / APDPVP | — | Décision humaine |
| S-29 | Pas de contenu sensible en SMS | — | Étape 5 |
| S-30 | Pas de donnée personnelle superflue dans les journaux | partiel | Audit sans mot de passe/jeton/code ; à vérifier sur journaux applicatifs |

## Mises à jour — Étape 2
| Réf. | Statut | Preuve / remarque |
|---|---|---|
| S-05 | partiel | Chiffrement AES-256-GCM par enveloppe + index aveugle : **T** (18 tests autonomes). Branchement en base via contrôleur : É. KMS **simulé** (D-030). Disques/sauvegardes/SQLCipher : — |
| S-11/S-12 | S-12 **T** | Actes en ajout seul (déclencheurs + privilèges, même superutilisateur) ; rectification = nouvelle version, numéro conservé, version 1 intacte (T12b, T15, mutation détectée) |
| S-13 | **T** | Créer ≠ instruire ≠ approuver ≠ inscrire ; habilitation légale valide exigée ; super-admin sans permission d'état civil (T6, T12) |
| S-15 | **T** (base) | `read_birth_content` : motif d'une liste fermée, droit vérifié, journalisation ; SELECT direct du contenu refusé (T14, mutation détectée) |
| S-02 | **T** (base) | Droits appliqués par les déclencheurs, indépendamment du code appelant |
| S-24 | T | Aucune donnée de démonstration livrée |

## Mises à jour — Étape 3
| Réf. | Statut | Preuve / remarque |
|---|---|---|
| S-07 | partiel | Signature réservée à un officier avec habilitation légale valide et séparation des tâches : **T**. Signature elle-même **simulée** (D-032) ; clés non exportables en HSM : — |
| S-13 | **T** | Signataire ≠ auteur ≠ approbateur ≠ délivreur ; demande : auteur ≠ instructeur ≠ délivreur (T17–T18, mutations M5–M6 détectées) |
| S-18 | partiel | Code de vérification de 80 bits, réponse identique si inconnu (**T**) ; `throttle` sur la route publique (É) |
| S-17 | — | ClamAV, liens signés : non faits (nécessitent les services) |
| S-12 | **T** | Documents délivrés et signatures en ajout seul (mutation M9 détectée) |

## Mises à jour — Étape 4
| Réf. | Statut | Preuve / remarque |
|---|---|---|
| S-08 | partiel | Approbation par un administrateur distinct, auto-approbation impossible, propriétaire/clé immuables, révocation par procédure dédiée : **T**. Signature Ed25519 des opérations : **T** (22 tests autonomes + vecteurs partagés). Attestation (Play Integrity/App Attest) : — |
| S-09 | partiel | Opérations d'un appareil révoqué isolées (QUARANTINED, non appliquées) : **T** ; voie HTTP non implémentée (D-038) |
| S-10 | **T** | Idempotence, anti-rejeu par valeur unique, horodatage borné (mutations M10, M15 détectées) |
| S-11 | **T** | Aucune « dernière modification gagnante » : conflit détecté, file d'arbitrage (mutation M11 détectée) |
| RG3 | **T** | Hors connexion : seulement CREATE_DRAFT / UPDATE_DRAFT / SUBMIT ; le serveur revalide droits, périmètre, état (mutation M12 détectée) |
| S-05 | partiel | SQLCipher + clé Keystore : écrit, **non compilé** |
| S-14 | T | Journal des opérations en ajout seul |

## Mises à jour — Étape 5
| Réf. | Statut | Preuve / remarque |
|---|---|---|
| S-29 | **T** (base) | SMS construits par gabarits fermés (numéro de dossier et statut seulement), texte libre impossible ; exception : SMS du code OTP (D-047) (mutation M21 détectée) |
| S-18 | partiel | OTP : limites par numéro et globale, expiration, verrouillage après 5 erreurs : **T** (mutations M16, M18). Signature des requêtes USSD, `throttle` HTTP : É |
| Niveaux 0 à 3 | **T** (base) | Règles par action, vérification d'identité par un agent habilité, jamais par SMS seul (mutations M17, M22) ; interface citoyenne de niveau 2/3 : non faite |
| RG10 | **T** | Un dépôt USSD/SMS/Web ne crée aucun acte ; conversion en brouillon par un agent |
| Consentement relais | **T** | Obligatoire en saisie directe et en synchronisation (mutation M20) |
| S-30 | partiel | Le simulateur SMS journalise un numéro masqué (dev uniquement, refusé en production) |
| WCAG 2.2 AA, 2G/3G | — | Aucun audit : coquille statique de 4,6 Ko (mesure de taille seulement) ; contrastes, lecteurs d'écran, parcours : à tester |

## Mises à jour — Étape 6
| Réf. | Statut | Preuve / remarque |
|---|---|---|
| S-13 | **T** (renforcé) | **Attribution des droits sous contrôle de la base** : plus d'auto-attribution, permission dédiée, attributeur imposé, rôles d'administration réservés au super-administrateur (T35 ; mutations M23-M25 détectées). Faille de l'Étape 1 corrigée (D-052) |
| S-12 | **T** | Actes de mariage/décès/reconnaissance en ajout seul, rectification = nouvelle version, mentions marginales sans toucher à l'acte (M28) |
| S-15 | **T** (base) | Recherche de citoyen, lecture de dossier, d'événement et d'archive : motif d'une liste fermée, journalisé |
| S-17 | partiel | Statut antivirus imposé avant tout téléchargement (M29) ; service ClamAV, liens signés : — |
| RG9 | **T** | L'OCR suggère seulement ; l'index n'est créé que par décision humaine ; aucun acte modifié (M30) |
| G2 | **T** | Règles juridiques absentes = aucun contrôle inventé ; appliquées dès qu'elles sont renseignées (M33) — **à renseigner par le juridique (D-054)** |

## Mises à jour — Étapes 7 et 8
| Réf. | Statut | Preuve / remarque |
|---|---|---|
| RG8, RG16, J13 | **T** | Aucun paiement d'une prestation gratuite ; aucune colonne PIN/carte ; montant imposé par le tarif (mutation M35 détectée) |
| S-10 | **T** | Retour du prestataire : signature + fenêtre de 5 min (10 tests autonomes), montant/devise revérifiés, rejeu sans effet (M36, M37) |
| Comptabilité | **T** | Écritures équilibrées exigées à la validation, immuables, contrepassation sans modification, aucune écriture dans une période clôturée (M38) |
| S-15 | **T** | Statistiques avec seuil minimal (M39) ; consultation de signalement, de preuve et de conversation : motif + journal |
| S-13 | **T** | Mise en demeure validée par une autre personne (M44) ; **cohérence contexte/utilisateur imposée par la base** (M46, D-064) |
| Signalements | **T** (base) | Preuve obligatoire (M41) ; abus routés au niveau parent et invisibles de l'établissement visé (M42, M43) ; levée d'anonymat encadrée (M47) |
| S-29 | **T** | SMS des signalements, messages et avertissements : gabarits fermés |
| S-17 | partiel | Fichiers de preuve : type réel et contenu actif vérifiés (autonome) ; ClamAV, chiffrement du stockage, suppression des métadonnées EXIF : — |
| S-30 | partiel | Le simulateur de courriel journalise une adresse masquée et jamais le contenu (testé) |

## Vérification d'ensemble
| Réf. | Statut | Preuve / remarque |
|---|---|---|
| S-14 | **T** | Écriture d'audit différée (D-065) : plus de blocage sur la chaîne ; une requête refusée est quand même journalisée ; banc d'essai E3 |
| S-02, S-13 | **T** | Banc d'essai : agent sans habilitation refusé à l'inscription, auteur refusé à l'instruction/validation, signature par un tiers, appareil non approuvé par son propriétaire |
| S-10 | **T** | Retour de paiement : signature absente/fausse = 401, montant différent rejeté, rejeu = DUPLICATE, vérifié par l'exécution du contrôleur |
| S-11 | **T** | Synchronisation : version périmée = CONFLICT, jamais d'écrasement ; actions de validation hors connexion rejetées |
| S-29 | **T** | USSD : signature opérateur, rejeu de session, limitation par numéro, suivi sans donnée nominative |

## Limites connues
Le goulot de sérialisation de l'audit (D-015), l'absence d'anti-rejeu TOTP (D-022), et la dépendance à un rôle BYPASSRLS limité (D-011) sont à examiner par la revue de sécurité indépendante.
