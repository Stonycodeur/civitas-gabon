# Rapport de conformité — CIVITAS-GABON

Généré le 2026-12-04 Les nombres de tests et d'écarts sont mesurés à la génération ; les statuts de chaque exigence sont mon évaluation, chacun avec sa preuve ou son écart (à contre-vérifier par la maîtrise d'ouvrage). Comparaison au cahier des charges V1.0, chapitre 17, annexes C et E, scénarios de recette R1 à R15.

## 1. Verdict

**Le projet n'est pas recevable : la mise en production est impossible en l'état.** Le noyau de sécurité et de données (isolation, immuabilité, audit, séparation des tâches, synchronisation, paiement, signalements) est solide **côté serveur et base de données**, et démontré par des tests. Mais :

- **Laravel n'a jamais tourné.** Le routage, les intergiciels, Blade, Filament et la suite Pest sont écrits mais jamais exécutés. Le banc d'essai exécute les vrais contrôleurs avec une mini-simulation de Laravel, qui n'est pas Laravel.
- **Flutter n'a jamais été compilé** : toute la partie hors connexion côté appareil est non testée.
- **Console Filament, exports, notifications temps réel, tests d'intrusion, accessibilité complète, infrastructure** : non faits.
- **Les valeurs légales sont volontairement vides** et plusieurs prestataires sont simulés.

## 2. Ce qui est mesuré

| Contrôle | Réussis |
|---|---|
| Base PostgreSQL | 789 |
| Briques autonomes (chiffrement, signatures, portail, paiement, stockage, en-têtes) | 160 |
| Banc d'essai de bout en bout (vrais contrôleurs) | 118 |
| Restauration après sinistre (R9) | 30 |

Tous ces contrôles passent (0 échec). Audits : accord PHP ↔ base (99 appels de fonctions, 339 colonnes, 140 routes : **0 écart**), audit statique PHP et vues (**0 écart**), audit du portail (**0 écart**). Chaque outil d'audit a été validé en y injectant des défauts connus. Les mutations (affaiblissement volontaire d'un contrôle de sécurité) ont toutes été détectées à chaque étape.

## 3. Critères de réception (chapitre 17)

| N° | Critère | Statut | Preuve / écart |
|---|---|---|---|
| 1 | Portail, applications des agents et poste fixe fonctionnels | Non fait | Portail écrit non rendu ; Flutter jamais compilé ; console Filament non faite |
| 2 | Création d'établissements à chaque niveau (R11, R12) | Partiel | Hiérarchie, création, suspension testées en base (T2, T8) ; contrôleurs d'établissement non exécutés |
| 3 | Fonctions essentielles sans Internet (R1, R2, R3) | Partiel | Serveur : 100 opérations signées, lot ancien de 5 jours, renvoi complet (E8). Client hors connexion (R2 : redémarrage) : non compilé |
| 4 | Aucun doublon par retransmission ; conflits traités (R4, R5) | Fait et testé | E4, E8 : 100 DUPLICATE sans second dossier ; CONFLICT sans écrasement, arbitrage et résolution |
| 5 | Habilitations et cloisonnement, y compris contournement de la RLS (R7, R8, R13, R14) | Partiel | T1-T6, T47, E1 : atteint. R14 (export nominatif sans permission) : exports non faits |
| 6 | Opérations sensibles auditables ; rupture de chaîne détectée en moins de 15 minutes | Partiel | Altération détectée à la demande (T9, R9). Détection automatique en 15 min : surveillance non faite |
| 7 | Sauvegardes restaurables dans les objectifs RPO/RTO (R9) | Partiel | Restauration complète vérifiée (30 contrôles). RPO 15 min (archivage des journaux, restauration à un instant) non démontré ; volume non représentatif (1 Mo) |
| 8 | Aucune vulnérabilité critique ou élevée après test d'intrusion | Non fait | Test d'intrusion non réalisé |
| 9 | Appareil volé simulé : révocation, données locales inexploitables, quarantaine | Partiel | Révocation et quarantaine testées (E8). Données locales (SQLCipher) : non testé |
| 10 | Performances conformes aux budgets du chapitre 9 | Partiel | Poids de la première visite : 6624 octets pour 153 600 (mesure statique). Affichage 3G, API P95, recherche P95 : non mesurés |
| 11 | Accessibilité WCAG 2.2 AA ; 90 % des usagers terminent sans aide | Partiel | Audit statique : contrastes clair et sombre, étiquettes, cibles ≥ 48 px, CSP. Audit complet, lecteurs d'écran, tests utilisateurs : non faits |
| 12 | Procédures légales approuvées ; formalités APDPVP accomplies | Décision humaine | Valeurs légales volontairement vides ; validations à obtenir (voir ci-dessous) |
| 13 | Utilisateurs pilotes formés | Non fait | Non fait |

Bilan : Fait et testé : **1** · Partiel : **8** · Non fait : **3** · Décision humaine : **1**.

## 4. Exigences de sécurité (annexe C, S-01 à S-30)

| Réf. | Exigence | Statut | Preuve / écart |
|---|---|---|---|
| S-01 | Double authentification ; clé matérielle (sensibles) | Partiel | TOTP écrit (AuthController, Pest) mais jamais exécuté ; WebAuthn non fait |
| S-02 | Permission vérifiée côté serveur | Fait et testé | Permissions et périmètre imposés par la base (T6, T47) ; 403 observés par les vrais contrôleurs (banc d'essai E1-E3). L'intergiciel de route n'a pas tourné sous Laravel |
| S-03 | RLS activée, forcée, échec fermé | Fait et testé | T1-T4, mutations ; conservée après restauration (R9) |
| S-04 | Compte applicatif non propriétaire, sans contournement | Fait et testé | T4 ; R9 (bypassrls=false, ne peut modifier un acte ni effacer l'audit) |
| S-05 | Chiffrement des champs, fichiers, sauvegardes, bases locales | Partiel | Champs : AES-256-GCM par enveloppe testé (18 tests autonomes, contenu chiffré en base vérifié). Disques, fichiers, sauvegardes, SQLCipher : non fait / non testé |
| S-06 | Clés dans un KMS/HSM | Simulé | Adapter simulé, refusé en production ; KMS/HSM réel à raccorder |
| S-07 | Clés de signature non exportables | Simulé | Signature simulée via adapter ; HSM et prestataire qualifié à raccorder |
| S-08 | Identité cryptographique des appareils, approbation, révocation | Partiel | Côté serveur testé (T20, E4, E8) : signature Ed25519, approbation par un tiers. Attestation matérielle (Play Integrity) non faite |
| S-09 | Quarantaine d'un appareil révoqué | Fait et testé | T21 ; E8 : opérations d'un appareil révoqué mises en quarantaine, aucun dossier créé |
| S-10 | Protection contre le rejeu | Fait et testé | Synchronisation (nonce, fenêtre de temps : T21, E8) ; retours de paiement (HMAC + 5 min : 10 tests autonomes, E3) |
| S-11 | Dernière modification gagnante interdite | Fait et testé | T21, T23 ; E4/E8 : conflit détecté, aucun écrasement silencieux, résolution humaine |
| S-12 | Acte inscrit immuable | Fait et testé | T12b, mutations ; R9 : la modification d'un acte est refusée dans la base restaurée |
| S-13 | Séparation des tâches ; habilitation nominative (super-admin inclus) | Fait et testé | T6, T12, T18, T35 ; E1-E2 : l'auteur n'instruit pas, l'agent n'inscrit pas, le délivreur ne signe pas |
| S-14 | Audit en ajout seul, chaîné, copie externe, ≥ 10 ans | Partiel | Ajout seul et chaîne testés (T9), vérifiés après restauration (R9) ; blocage d'écriture corrigé (D-065). Copie SIEM/WORM, ancrage externe, conservation 10 ans : non fait |
| S-15 | Motif sur toute consultation nominative | Fait et testé | T14, T33, T42 ; E1, E5 : motif inconnu refusé (422), consultations journalisées |
| S-16 | Accès d'urgence (break-glass) | Non fait | Non implémenté |
| S-17 | ClamAV obligatoire, liens signés à courte durée | Partiel | Preuves : analyse exigée avant consultation (base), type réel et contenu actif contrôlés (48 tests autonomes). ClamAV réel et liens signés : non faits |
| S-18 | Limitation de débit, anti-énumération | Partiel | Limiteurs par IP, compte et route écrits et branchés ; clés testées (23 tests autonomes), références vérifiées par audit. Jamais exécutés sous Laravel |
| S-19 | Conformité OWASP ASVS 2/3 | Non fait | Aucune vérification ASVS formelle ; contrôles partiels seulement |
| S-20 | Aucune cryptographie ou authentification maison | Fait et testé | Contrôle automatique (audit statique) : fonctions faibles interdites, primitives limitées aux modules prévus ; validé par injection |
| S-21 | Dépendances épinglées, SBOM, analyse continue | Non fait | Aucun composer.lock (squelette Laravel généré en CI) : analyse et SBOM ajoutés à la CI, jamais exécutés |
| S-22 | Revue de code, tests d'isolation en CI | Partiel | Tests d'isolation, audits et banc d'essai dans la CI ; la CI n'a jamais tourné sur GitHub ; revue par un second développeur : à organiser |
| S-23 | Test d'intrusion externe, revue indépendante | Non fait | À commander avant le pilote |
| S-24 | Aucune donnée réelle hors production ; pas de démo en production | Partiel | Données fictives uniquement ; adapters simulés refusent de démarrer en production (testé). Mode démo à vérifier en recette |
| S-25 | WAF, anti-DDoS, VPN, segmentation réseau | Non fait | Infrastructure : non faite |
| S-26 | Supervision 24 h/24, scénarios d'incident joués | Non fait | Non fait |
| S-27 | Sauvegardes immuables hors site, restauration testée, bascule | Partiel | Restauration complète testée (R9, 30 contrôles). Sauvegardes immuables hors site, bascule vers un site de secours : non faits |
| S-28 | AIPD et formalités APDPVP avant le pilote | Décision humaine | Démarches juridiques de la maîtrise d'ouvrage |
| S-29 | Aucun contenu sensible dans les SMS | Fait et testé | T27 (gabarits fermés), T29 ; E6 : canal USSD signé, rejeu, limitation par numéro |
| S-30 | Aucune donnée personnelle superflue dans les journaux | Partiel | Simulateurs masqués et testés ; journaux d'audit sans contenu ; pas de contrôle automatique des journaux applicatifs |

Bilan : Fait et testé : **11** · Partiel : **10** · Simulé : **2** · Non fait : **6** · Décision humaine : **1**.

## 5. Scénarios de recette (R1 à R15)

| Réf. | Scénario | Statut | Preuve / écart |
|---|---|---|---|
| R1 | 100 déclarations sans connexion | Partiel | Serveur : E8 (100 opérations signées, 2 lots, toutes APPLIED). Saisie sur l'appareil : non compilé |
| R2 | Redémarrer un appareil avant synchronisation | Non fait | Client Flutter jamais compilé |
| R3 | Synchroniser après plusieurs jours hors connexion | Fait et testé | E8 : lot de 5 jours accepté, 31 jours et futur rejetés |
| R4 | Envoyer deux fois la même opération | Fait et testé | T21, E4, E8 : DUPLICATE |
| R5 | Modifier simultanément sur deux appareils | Fait et testé | T23, E8 : CONFLICT, contenu du premier conservé, résolution humaine |
| R6 | Révoquer un appareil perdu | Fait et testé | T8, T21, E8 : quarantaine, aucun dossier créé |
| R7 | Consulter les données d'un autre établissement | Fait et testé | T2, E1 (404) |
| R8 | Signer un acte sans habilitation | Fait et testé | T6, T18, E1, E2 (403) |
| R9 | Restaurer une base après panne | Partiel | recovery_test.sh : 30 contrôles ; RPO non démontré |
| R10 | Cohérence registre local et central | Partiel | E8 : tirage paginé complet, contenu identique (brouillons). Registre inscrit : à compléter |
| R11 | Créer un établissement et vérifier le cloisonnement | Fait et testé | T2, T3, T8 |
| R12 | Suspendre un établissement | Fait et testé | T8 |
| R13 | Super-administrateur : signer sans habilitation | Fait et testé | T6, T35 |
| R14 | Export nominatif sans permission | Non fait | Exports non implémentés |
| R15 | Notifications, liens profonds, rafraîchissement silencieux | Non fait | Non implémenté (temps réel, cloche, SSE) |

Bilan : Fait et testé : **9** · Partiel : **3** · Non fait : **3**.

## 6. Exigences fonctionnelles e-Naissance (BF-01 à BF-32)

| Code | Statut | Preuve / écart |
|---|---|---|
| BF-01 | Partiel | API testée (E1) ; écrans du portail non rendus |
| BF-02 | Non fait | Aucune pièce jointe de naissance (permission créée, pas de service) |
| BF-03 | Partiel | Empreinte de doublon et fonction de recherche en base ; alerte à l'instruction non branchée |
| BF-04 | Partiel | Serveur testé (E8) ; client non compilé |
| BF-05 | Fait et testé | USSD signé, rejeu, limitation (E6, T28) — avec simulateur d'opérateur |
| BF-06 | Fait et testé | Consentement exigé (T30, E8) |
| BF-07 | Fait et testé | Numéro de dossier et accusé SMS (E1, E6) |
| BF-08 | Fait et testé | Workflow, rejet motivé, complément (T12, E1) |
| BF-09 | Simulé | Signature via adapter simulé |
| BF-10 | Fait et testé | Numérotation sous concurrence (T13) |
| BF-11 | Partiel | Vérification publique ; image du QR code non générée |
| BF-12 | Partiel | SMS pour pré-déclarations et signalements ; pas pour les dossiers de naissance |
| BF-13 | Partiel | Catalogue de documents ; autres démarches non faites |
| BF-14 | Non fait | Formulaire dynamique non fait |
| BF-15 | Simulé | Paiement simulé (T38, E3) |
| BF-16 | Partiel | Signalements, messages, avertissements ; pas de tableau de bord unifié |
| BF-17 | Partiel | Filtres par statut et retard seulement |
| BF-18 | Partiel | Recherche citoyen par empreinte du nom ; recherche de dossier limitée |
| BF-19 | Partiel | Naissances et supervision seulement ; pas d'interface |
| BF-20 | Non fait | Exports non faits |
| BF-21 | Fait et testé | Audit de chaque action (T9, banc d'essai) |
| BF-22 | Partiel | Écrit (SQLCipher), jamais compilé ni testé |
| BF-23 | Partiel | Serveur testé ; client non compilé |
| BF-24 | Non fait | Tournées : non faites |
| BF-25 | Partiel | Mode kiosque (session courte) ; pas de mode local dégradé |
| BF-26 | Simulé | SMS simulés, gabarits fermés (T27) |
| BF-27 | Non fait | Push et notifications dans l'application : non faits |
| BF-28 | Partiel | Courriel de la mairie simulé ; pas de récapitulatif par étape |
| BF-29 | Fait et testé | Comptes, rôles, permissions (T6, T35) |
| BF-30 | Fait et testé | Rattachement et cloisonnement (T2) |
| BF-31 | Non fait | Workflows paramétrables : non faits |
| BF-32 | Partiel | Agrégats et supervision en API ; pas d'interface |

Bilan : Fait et testé : **8** · Partiel : **15** · Simulé : **3** · Non fait : **6**.

## 7. Défauts réels trouvés par la vérification (corrigés)

- **Blocage de l'audit** (D-065) : fermer une caisse avec écart, vérifier une identité ou éliminer une archive suspendait la requête indéfiniment. Trouvé en exécutant les contrôleurs contre la vraie base.
- **Cohérence contexte / utilisateur** (D-064) : un utilisateur identifié sous le contexte d'un autre établissement conservait ses droits dans les fonctions sensibles.
- **Portail** (D-068) : contraste insuffisant en thème sombre (texte vert 2,84:1), bordures de champs trop pâles (1,67:1), bouton « utiliser ma position » visible sans GPS, liens non stylés.
- **Aucune limitation de débit** sur les routes authentifiées et **aucun en-tête de sécurité sur l'API** (D-067).

## 8. Ce qui bloque la mise en production

1. **Validation juridique** : valeurs légales (âge minimal de mariage, délais de décès, conservation des archives, délai de réclamation) à renseigner par le service juridique ; textes en évolution (signature qualifiée, archivage électronique).
2. **Décisions de la maîtrise d'ouvrage** : hébergement national, HSM et signature qualifiée, opérateurs SMS/USSD, prestataire de paiement, objectifs RPO/RTO, plan comptable, catégories de signalement, seuil des statistiques.
3. **Formalités APDPVP** et analyse d'impact avant le pilote.
4. **Exécution réelle** : première CI sur GitHub (Laravel, Pest, PHPStan, Flutter), puis recette sur terminaux réels en 2G/3G.
5. **Sécurité externe** : test d'intrusion, revue indépendante du cloisonnement et de la cryptographie, ASVS.

## 9. Reproduire cette vérification

```
SUPER_PW=... bash infra/tests/db/run.sh                 # base : isolation, immuabilité, audit, workflows
for t in envelope signature portal intake finance hardening; do php backend/tests/Standalone/${t}_test.php; done
PGPASSWORD=... python3 infra/audit/integration_audit.py   # PHP <-> base
python3 infra/audit/php_static_audit.py                   # classes, méthodes, vues, S-20
python3 infra/audit/portal_audit.py                       # poids, CSP, accessibilité, contrastes
PGPASSWORD=... php infra/audit/e2e/harness.php            # vrais contrôleurs contre la vraie base
SUPER_PW=... bash infra/tests/recovery_test.sh            # R9
```
