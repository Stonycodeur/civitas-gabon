#!/usr/bin/env bash
# Tests de la couche base de données (Étape 1) : RLS, isolation, audit chaîné, habilitations, sessions.
# Variables : PGHOST (localhost), PGPORT (5432), SUPERUSER (postgres), SUPER_PW (obligatoire).
set -u
export PGHOST=${PGHOST:-localhost} PGPORT=${PGPORT:-5432}
SUPERUSER=${SUPERUSER:-postgres}; SUPER_PW=${SUPER_PW:?SUPER_PW requis}; DB=civitas_test
SQLDIR=${SQLDIR:-$(cd "$(dirname "$0")/../../../backend/database/sql" && pwd)}
APP_PW=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n'); MIG_PW=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
PASS=0; FAIL=0
for f in "$(dirname "$0")"/step*.sh; do bash -n "$f" || { echo "ERREUR DE SYNTAXE dans $f : tests non exécutés"; exit 2; }; done
sup() { PGPASSWORD=$SUPER_PW psql -U $SUPERUSER -d ${DB_OVERRIDE:-$DB} -v ON_ERROR_STOP=1 -qtAX "$@"; }
mig() { PGPASSWORD=$MIG_PW psql -U civitas_migrator -d $DB -v ON_ERROR_STOP=1 -qtAX "$@"; }
# app <chemin|-> <nominatif 0|1> <sql> : une transaction avec contexte, exécutée avec le compte applicatif
app() { local p=$1 n=$2; shift 2; local pp=""; [ "$p" != "-" ] && pp=$p; local nn=""; [ "$n" = 1 ] && nn=descendants
  { echo "BEGIN;"; [ "$p" != "-" ] && echo "SET LOCAL app.est_path = '$p';"; [ "$n" = 1 ] && echo "SET LOCAL app.nominative_scope = 'descendants';"; echo "SET LOCAL app.ctx_sig = '$(sig "$pp||$nn")';"; echo "$*"; echo "COMMIT;"; } \
  | PGPASSWORD=$APP_PW psql -U civitas_app -d $DB -qtAX -v ON_ERROR_STOP=1 -f - 2>&1; }
# appu <chemin|-> <nominatif 0|1> <user_id> <sql> : comme app(), avec l'utilisateur authentifié (app.user_id)
appu() { local p=$1 n=$2 u=$3; shift 3; local pp=""; [ "$p" != "-" ] && pp=$p; local nn=""; [ "$n" = 1 ] && nn=descendants
  { echo "BEGIN;"; [ "$p" != "-" ] && echo "SET LOCAL app.est_path = '$p';"; [ "$n" = 1 ] && echo "SET LOCAL app.nominative_scope = 'descendants';"; echo "SET LOCAL app.user_id = '$u';"; echo "SET LOCAL app.ctx_sig = '$(sig "$pp|$u|$nn")';"; echo "$*"; echo "COMMIT;"; } \
  | PGPASSWORD=$APP_PW psql -U civitas_app -d $DB -qtAX -v ON_ERROR_STOP=1 -f - 2>&1; }
eq()  { if [ "$3" = "$2" ]; then PASS=$((PASS+1)); echo "  ok   $1"; else FAIL=$((FAIL+1)); echo "  FAIL $1 (attendu '$2', obtenu '$3')"; fi; }
err() { if echo "$3" | grep -qi -- "$2"; then PASS=$((PASS+1)); echo "  ok   $1"; else FAIL=$((FAIL+1)); echo "  FAIL $1 (erreur attendue '$2', obtenu '$3')"; fi; }

echo "== Préparation de la base"
DB_OVERRIDE=postgres sup -c "DROP DATABASE IF EXISTS $DB" -c "DROP ROLE IF EXISTS civitas_app" -c "DROP ROLE IF EXISTS civitas_migrator" -c "DROP ROLE IF EXISTS civitas_auth" -c "CREATE DATABASE $DB" || exit 2
sup -v migrator_pw="$MIG_PW" -v app_pw="$APP_PW" -f "$SQLDIR/000_roles.sql" -c "ALTER DATABASE $DB OWNER TO civitas_migrator" -c "GRANT ALL ON SCHEMA public TO civitas_migrator" || exit 2
for f in 001_base 002_security 003_seed_reference 004_grants 005_civil 006_documents 007_sync 008_portal 009_civil_events 010_finance 011_reports 012_context_seal; do mig -f "$SQLDIR/$f.sql" || { echo "Migration $f en échec"; exit 2; }; done
# Secret de scellement du contexte : installé par le superutilisateur ; le compte applicatif ne peut ni le lire ni l'écrire.
CTX_SECRET=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'); sup -c "SELECT app.set_ctx_secret(decode('$CTX_SECRET','hex'))" >/dev/null || { echo "Installation du secret de contexte en échec"; exit 2; }
sig() { printf '%s' "$1" | openssl dgst -sha256 -mac HMAC -macopt hexkey:$CTX_SECRET -r | cut -d' ' -f1; }
H='$argon2id$v=19$m=65536,t=4,p=1$ZmFrZXNhbHQ$ZmFrZWhhc2g'   # empreinte FICTIVE

echo "== Première configuration"
R=$(app - 0 "SELECT est.first_run('gabon','Autorité nationale (fictif)','admin@example.invalid','Admin Fictif','$H');")
echo "$R" | grep -Eq '^[0-9a-f-]{36}$' && eq "first_run crée le super-admin" ok ok || eq "first_run crée le super-admin" ok "$R"
err "first_run refusé la 2e fois" "déjà initialisée" "$(app - 0 "SELECT est.first_run('autre','X','b@example.invalid','B','$H');")"
SA=$(sup -c "SELECT id FROM iam.users WHERE email='admin@example.invalid'")   # super-administrateur : acteur légitime des attributions de droits

echo "== Données fictives de test (via le compte applicatif)"
app gabon 0 "
INSERT INTO geo.territories(level,code,name) VALUES ('COUNTRY','gabon','Pays fictif');
INSERT INTO geo.territories(parent_id,level,code,name) SELECT id,'PROVINCE','estuaire','Province A fictive' FROM geo.territories WHERE path='gabon';
INSERT INTO geo.territories(parent_id,level,code,name) SELECT id,'PROVINCE','ogooue','Province B fictive' FROM geo.territories WHERE path='gabon';
INSERT INTO geo.territories(parent_id,level,code,name) SELECT id,'COMMUNE','libreville','Commune A' FROM geo.territories WHERE path='gabon.estuaire';
INSERT INTO geo.territories(parent_id,level,code,name) SELECT id,'ARRONDISSEMENT','arr1','Arrondissement 1' FROM geo.territories WHERE path='gabon.estuaire.libreville';
INSERT INTO geo.territories(parent_id,level,code,name) SELECT id,'ARRONDISSEMENT','arr2','Arrondissement 2' FROM geo.territories WHERE path='gabon.estuaire.libreville';
INSERT INTO geo.territories(parent_id,level,code,name) SELECT id,'COMMUNE','port_gentil','Commune B' FROM geo.territories WHERE path='gabon.ogooue';" >/dev/null
mk_est() { app gabon 0 "INSERT INTO est.establishments(parent_id,territory_id,type,code,name,status) SELECT (SELECT id FROM est.establishments WHERE path='$1'), t.id, '$2','$3','Établissement $3 (fictif)','ACTIF' FROM geo.territories t WHERE t.path='$4';"; }
mk_est gabon PROVINCE estuaire gabon.estuaire;  mk_est gabon PROVINCE ogooue gabon.ogooue
mk_est gabon.estuaire COMMUNE libreville gabon.estuaire.libreville
mk_est gabon.estuaire.libreville ARRONDISSEMENT arr1 gabon.estuaire.libreville.arr1
mk_est gabon.estuaire.libreville ARRONDISSEMENT arr2 gabon.estuaire.libreville.arr2
mk_est gabon.ogooue COMMUNE port_gentil gabon.ogooue.port_gentil
mk_user() { appu gabon 1 $SA "INSERT INTO iam.users(establishment_id,email,full_name,password_hash) SELECT id,'$1@example.invalid','Agent $1 (fictif)','$H' FROM est.establishments WHERE path='$2';
  INSERT INTO iam.user_roles(user_id,role_code,establishment_id) SELECT u.id,'$3',u.establishment_id FROM iam.users u WHERE u.email='$1@example.invalid';"; }
mk_user a1 gabon.estuaire.libreville.arr1 OFFICIER_EC
mk_user a2 gabon.estuaire.libreville.arr2 AGENT_ADMIN
mk_user pg gabon.ogooue.port_gentil AGENT_ADMIN
eq "6 établissements + national" 7 "$(sup -c "SELECT count(*) FROM est.establishments")"
eq "chemin calculé par la base" gabon.estuaire.libreville.arr1 "$(app gabon 0 "SELECT path FROM est.establishments WHERE code='arr1';")"

echo "== T1 échec fermé (aucun contexte)"
eq "users sans contexte" 0 "$(app - 0 "SELECT count(*) FROM iam.users;")"
eq "établissements sans contexte" 0 "$(app - 0 "SELECT count(*) FROM est.establishments;")"
eq "audit sans contexte" 0 "$(app - 0 "SELECT count(*) FROM audit.logs;")"

echo "== T2 isolation entre établissements frères"
eq "arr1 voit uniquement ses utilisateurs" 1 "$(app gabon.estuaire.libreville.arr1 0 "SELECT count(*) FROM iam.users;")"
eq "arr1 ne voit pas l'utilisateur d'arr2" 0 "$(app gabon.estuaire.libreville.arr1 0 "SELECT count(*) FROM iam.users WHERE email='a2@example.invalid';")"
eq "arr1 ne voit pas les établissements frères" 1 "$(app gabon.estuaire.libreville.arr1 0 "SELECT count(*) FROM est.establishments;")"
eq "UPDATE hors périmètre : 0 ligne" 0 "$(app gabon.estuaire.libreville.arr1 0 "WITH u AS (UPDATE iam.users SET full_name='pirate' WHERE email='a2@example.invalid' RETURNING 1) SELECT count(*) FROM u;")"
ARR2=$(sup -c "SELECT id FROM est.establishments WHERE code='arr2'")
err "INSERT d'un utilisateur dans arr2 (UUID connu) refusé" "hors de votre périmètre" "$(app gabon.estuaire.libreville.arr1 0 "INSERT INTO iam.users(establishment_id,email,full_name,password_hash) VALUES ('$ARR2','x@example.invalid','X','$H');")"
err "INSERT d'un appareil dans arr2 (UUID connu) refusé" "hors de votre périmètre" "$(app gabon.estuaire.libreville.arr1 0 "INSERT INTO iam.devices(user_id,establishment_id,label,platform) VALUES (gen_random_uuid(),'$ARR2','x','android');")"
eq "chemin non falsifiable (forcé par la base)" gabon.estuaire.libreville.arr1 "$(appu gabon 1 $SA "INSERT INTO iam.users(establishment_id,establishment_path,email,full_name,password_hash) SELECT id,'gabon.ogooue'::ltree,'y@example.invalid','Y','$H' FROM est.establishments WHERE code='arr1'; SELECT establishment_path FROM iam.users WHERE email='y@example.invalid';")"

echo "== T3 parents : agrégats par défaut, nominatif seulement avec le mode motivé"
eq "commune sans mode nominatif : 0 utilisateur" 0 "$(app gabon.estuaire.libreville 0 "SELECT count(*) FROM iam.users;")"
eq "commune voit sa descendance (organisation)" 3 "$(app gabon.estuaire.libreville 0 "SELECT count(*) FROM est.establishments;")"
eq "commune + mode nominatif : arr1 et arr2 (a1, a2, y)" 3 "$(app gabon.estuaire.libreville 1 "SELECT count(*) FROM iam.users;")"
eq "commune + nominatif ne voit pas l'autre province" 0 "$(app gabon.estuaire.libreville 1 "SELECT count(*) FROM iam.users WHERE email='pg@example.invalid';")"
eq "frère port_gentil ne voit pas Libreville" 1 "$(app gabon.ogooue.port_gentil 1 "SELECT count(*) FROM iam.users;")"
eq "national + nominatif voit tout (5 utilisateurs)" 5 "$(app gabon 1 "SELECT count(*) FROM iam.users;")"
eq "national sans nominatif : seulement son propre admin" 1 "$(app gabon 0 "SELECT count(*) FROM iam.users;")"

echo "== T4 le compte applicatif ne peut pas contourner la RLS"
eq "civitas_app ni superuser ni BYPASSRLS" f "$(sup -c "SELECT rolsuper OR rolbypassrls FROM pg_roles WHERE rolname='civitas_app'")"
eq "civitas_app ne possède aucune table" 0 "$(sup -c "SELECT count(*) FROM pg_tables WHERE tableowner='civitas_app'")"
err "DISABLE ROW LEVEL SECURITY refusé" "must be owner" "$(app gabon 0 "ALTER TABLE iam.users DISABLE ROW LEVEL SECURITY;")"
err "row_security=off refusé" "row-level security" "$(app gabon 0 "SET row_security = off; SELECT count(*) FROM iam.users;")"
err "NO FORCE refusé" "must be owner" "$(app gabon 0 "ALTER TABLE iam.users NO FORCE ROW LEVEL SECURITY;")"
eq "RLS activée ET forcée sur les 11 tables sensibles (iam, est, audit)" 11 "$(sup -c "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('iam','est','audit') AND c.relkind='r' AND c.relrowsecurity AND c.relforcerowsecurity")"
eq "toute table avec establishment_path a la RLS forcée" 0 "$(sup -c "SELECT count(*) FROM information_schema.columns col JOIN pg_class c ON c.relname=col.table_name JOIN pg_namespace n ON n.oid=c.relnamespace AND n.nspname=col.table_schema WHERE col.column_name='establishment_path' AND NOT c.relforcerowsecurity")"
err "jetons inaccessibles au compte applicatif" "permission denied" "$(app gabon 0 "SELECT count(*) FROM iam.refresh_tokens;")"
err "aucun DELETE pour le compte applicatif" "permission denied" "$(app gabon 1 "DELETE FROM iam.users WHERE email='a1@example.invalid';")"

echo "== T5 contraintes du modèle"
err "second établissement NATIONAL refusé" "one_national\|duplicate\|violates" "$(app gabon 0 "INSERT INTO est.establishments(type,code,name) VALUES ('NATIONAL','autre','X');")"
err "code d'établissement invalide refusé" "Code invalide" "$(app gabon 0 "INSERT INTO est.establishments(parent_id,territory_id,type,code,name) SELECT e.id,t.id,'POINT_RELAIS','Bad Code','X' FROM est.establishments e, geo.territories t WHERE e.path='gabon' AND t.path='gabon.estuaire';")"
err "mot de passe non Argon2id refusé" "check constraint" "$(appu gabon 1 $SA "INSERT INTO iam.users(establishment_id,email,full_name,password_hash) SELECT id,'z@example.invalid','Z','bcrypt\$2y\$10\$abc' FROM est.establishments WHERE path='gabon';")"
err "e-mail non normalisé refusé" "check constraint" "$(appu gabon 1 $SA "INSERT INTO iam.users(establishment_id,email,full_name,password_hash) SELECT id,'Z@Example.invalid','Z','$H' FROM est.establishments WHERE path='gabon';")"
err "rattachement non modifiable" "ne se modifie pas" "$(app gabon 0 "UPDATE est.establishments SET code='autre' WHERE code='arr1';")"

echo "== T6 habilitation légale nominative (RG14, S-13)"
SA=$(sup -c "SELECT id FROM iam.users WHERE email='admin@example.invalid'")
perm() { app "$1" 0 "SELECT count(*) FROM iam.effective_permissions('$2') AS p WHERE p='$3';"; }
eq "super-admin a est.create" 1 "$(perm gabon $SA est.create)"
eq "super-admin n'a pas civil.births.sign par rôle" 0 "$(perm gabon $SA civil.births.sign)"
sup -c "SET session_replication_role = replica; INSERT INTO iam.user_permissions(user_id,permission_code,establishment_id,establishment_path) SELECT '$SA','civil.births.sign',id,path FROM est.establishments WHERE path='gabon';" >/dev/null   # fixture d'auto-attribution : interdite par la base, posée hors déclencheurs
eq "permission individuelle légale SANS habilitation : refusée" 0 "$(perm gabon $SA civil.births.sign)"
sup -c "SET session_replication_role = replica; INSERT INTO iam.legal_habilitations(user_id,establishment_id,establishment_path,kind,decision_reference,valid_from) SELECT '$SA',id,path,'OFFICIER_ETAT_CIVIL','Décision fictive n°1',now()-interval '2 days' FROM est.establishments WHERE path='gabon';" >/dev/null
eq "avec habilitation valide : accordée" 1 "$(perm gabon $SA civil.births.sign)"
sup -c "SET session_replication_role = replica; UPDATE iam.legal_habilitations SET valid_to = now()-interval '1 hour' WHERE user_id='$SA';" >/dev/null
eq "habilitation expirée : refusée" 0 "$(perm gabon $SA civil.births.sign)"
sup -c "SET session_replication_role = replica; UPDATE iam.legal_habilitations SET valid_to = NULL, revoked_at = now() WHERE user_id='$SA';" >/dev/null
eq "habilitation révoquée : refusée" 0 "$(perm gabon $SA civil.births.sign)"
err "référence de décision vide refusée" "check constraint" "$(sup -c "SET session_replication_role = replica; INSERT INTO iam.legal_habilitations(user_id,establishment_id,establishment_path,kind,decision_reference,valid_from) SELECT '$SA',id,path,'OFFICIER_ETAT_CIVIL','  ',now() FROM est.establishments WHERE path='gabon';" 2>&1)"
A1=$(sup -c "SELECT id FROM iam.users WHERE email='a1@example.invalid'")
eq "officier sans habilitation : ne peut pas approuver" 0 "$(perm gabon.estuaire.libreville.arr1 $A1 civil.births.approve)"
eq "officier sans habilitation : peut créer/vérifier" 1 "$(perm gabon.estuaire.libreville.arr1 $A1 civil.births.review)"
appu gabon 1 $SA "INSERT INTO iam.legal_habilitations(user_id,establishment_id,kind,decision_reference,valid_from) SELECT '$A1',id,'OFFICIER_ETAT_CIVIL','Arrêté fictif n°2',now()-interval '1 day' FROM est.establishments WHERE code='arr1';" >/dev/null
eq "officier avec habilitation : peut approuver" 1 "$(perm gabon.estuaire.libreville.arr1 $A1 civil.births.approve)"
appu gabon 1 $SA "UPDATE iam.users SET status='SUSPENDED' WHERE id='$A1';" >/dev/null
eq "utilisateur suspendu : aucune permission" 0 "$(perm gabon.estuaire.libreville.arr1 $A1 civil.births.review)"
appu gabon 1 $SA "UPDATE iam.users SET status='ACTIVE' WHERE id='$A1';" >/dev/null

echo "== T7 verrouillage progressif des comptes"
A2=$(sup -c "SELECT id FROM iam.users WHERE email='a2@example.invalid'")
for i in 1 2 3 4; do R=$(app - 0 "SELECT iam.record_login_attempt('$A2', false);"); done
eq "4 échecs : pas de verrou" "" "$R"
R=$(app - 0 "SELECT iam.record_login_attempt('$A2', false);"); [ -n "$R" ] && eq "5e échec : verrou posé" ok ok || eq "5e échec : verrou posé" ok "vide"
eq "find_login voit le verrou" t "$(app - 0 "SELECT r_locked_until > now() FROM iam.find_login('A2@EXAMPLE.invalid');")"
eq "utilisateur verrouillé : aucune permission" 0 "$(perm gabon.estuaire.libreville.arr2 $A2 documents.requests.create)"
app - 0 "SELECT iam.record_login_attempt('$A2', true);" >/dev/null
eq "succès : verrou levé" "" "$(app - 0 "SELECT r_locked_until FROM iam.find_login('a2@example.invalid');")"
eq "e-mail inconnu : aucune ligne (pas d'énumération côté SQL)" 0 "$(app - 0 "SELECT count(*) FROM iam.find_login('inconnu@example.invalid');")"

echo "== T8 sessions, rotation, réutilisation, appareils, établissement suspendu"
tok() { echo "digest('$1','sha256')"; }
S() { app - 0 "SELECT iam.start_session('$1', ${2:-NULL}, $(tok $3), $(tok $4), interval '15 minutes', interval '30 days');"; }
auth() { app - 0 "SELECT count(*) FROM iam.authenticate_token($(tok $1));"; }
S $A1 "" acc1 ref1 >/dev/null
eq "jeton d'accès valide" 1 "$(auth acc1)"
eq "jeton inconnu" 0 "$(auth nope)"
eq "rotation OK" OK "$(app - 0 "SELECT r_status FROM iam.rotate_refresh_token($(tok ref1),$(tok ref2),$(tok acc2),interval '15 minutes',interval '30 days');")"
eq "nouveau jeton d'accès valide" 1 "$(auth acc2)"
eq "réutilisation de ref1 détectée" REUSED "$(app - 0 "SELECT r_status FROM iam.rotate_refresh_token($(tok ref1),$(tok ref3),$(tok acc3),interval '15 minutes',interval '30 days');")"
eq "famille révoquée : acc2 invalide" 0 "$(auth acc2)"
eq "famille révoquée : ref2 refusé" REVOKED "$(app - 0 "SELECT r_status FROM iam.rotate_refresh_token($(tok ref2),$(tok ref4),$(tok acc4),interval '15 minutes',interval '30 days');")"
eq "réutilisation journalisée" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='auth.refresh_reuse_detected'")"
app - 0 "SELECT iam.start_session('$A1', NULL, $(tok accx), $(tok refx), interval '-1 minutes', interval '30 days');" >/dev/null
eq "jeton d'accès expiré refusé" 0 "$(auth accx)"
# appareils
mk_user adm1 gabon.estuaire.libreville.arr1 ETAB_ADMIN; ADM1=$(sup -c "SELECT id FROM iam.users WHERE email='adm1@example.invalid'")
appu gabon.estuaire.libreville.arr1 0 $A1 "INSERT INTO iam.devices(user_id,establishment_id,label,platform) SELECT '$A1',id,'Tablette fictive','android' FROM est.establishments WHERE code='arr1';
 INSERT INTO iam.devices(user_id,establishment_id,label,platform) SELECT '$A1',id,'Appareil non approuvé','android' FROM est.establishments WHERE code='arr1';" >/dev/null
appu gabon.estuaire.libreville.arr1 0 $ADM1 "UPDATE iam.devices SET approved_at = now() WHERE label='Tablette fictive';" >/dev/null
DEV=$(sup -c "SELECT id FROM iam.devices WHERE label='Tablette fictive'"); DEVN=$(sup -c "SELECT id FROM iam.devices WHERE label='Appareil non approuvé'")
S $A1 "'$DEV'" accd refd >/dev/null; S $A1 "'$DEVN'" accn refn >/dev/null
eq "appareil approuvé : accès" 1 "$(auth accd)"
eq "appareil NON approuvé : refusé" 0 "$(auth accn)"
eq "révocation hors périmètre refusée" f "$(app gabon.estuaire.libreville.arr2 0 "SELECT iam.revoke_device('$DEV', NULL, 'test');")"
eq "appareil toujours actif après tentative hors périmètre" 1 "$(auth accd)"
eq "révocation dans le périmètre" t "$(app gabon.estuaire.libreville.arr1 0 "SELECT iam.revoke_device('$DEV', '$A1', 'perdu');")"
eq "appareil révoqué : jetons d'accès invalides" 0 "$(auth accd)"
eq "appareil révoqué : renouvellement refusé" REVOKED "$(app - 0 "SELECT r_status FROM iam.rotate_refresh_token($(tok refd),$(tok refd2),$(tok accd2),interval '15 minutes',interval '30 days');")"
# R12 établissement suspendu
A2S=$(S $A2 "" acc_s ref_s >/dev/null; echo ok)
eq "avant suspension : accès" 1 "$(auth acc_s)"
app gabon 0 "UPDATE est.establishments SET status='SUSPENDU' WHERE code='arr2';" >/dev/null
eq "établissement suspendu : accès bloqué" 0 "$(auth acc_s)"
eq "établissement suspendu : données conservées" 1 "$(sup -c "SELECT count(*) FROM iam.users WHERE email='a2@example.invalid'")"
app gabon 0 "UPDATE est.establishments SET status='ACTIF' WHERE code='arr2';" >/dev/null
eq "établissement réactivé : accès rétabli" 1 "$(auth acc_s)"

source "$(dirname "$0")/step2.sh"
source "$(dirname "$0")/step3.sh"
source "$(dirname "$0")/step4.sh"
source "$(dirname "$0")/step5.sh"
source "$(dirname "$0")/step6.sh"
source "$(dirname "$0")/step7.sh"
source "$(dirname "$0")/step8.sh"
source "$(dirname "$0")/step9.sh"

echo "== T9 audit : ajout seul, chaîné, concurrent, altération détectée"
app gabon.estuaire.libreville.arr1 0 "INSERT INTO audit.logs(user_id,action,resource,motive) VALUES ('$A1','test.consult','birth','verification');" >/dev/null
app gabon.estuaire.libreville.arr2 0 "INSERT INTO audit.logs(user_id,action) VALUES ('$A2','auth.login');" >/dev/null
err "UPDATE interdit" "permission denied\|ajout seul" "$(app gabon 0 "UPDATE audit.logs SET action='x';")"
err "DELETE interdit" "permission denied\|ajout seul" "$(app gabon 0 "DELETE FROM audit.logs;")"
err "TRUNCATE interdit" "permission denied\|ajout seul" "$(app gabon 0 "TRUNCATE audit.logs;")"
eq "propriétaire (RLS forcée, aucune politique UPDATE) : 0 ligne modifiable" 0 "$(mig -c "WITH u AS (UPDATE audit.logs SET action='x' RETURNING 1) SELECT count(*) FROM u;" 2>&1)"
err "déclencheur UPDATE (superutilisateur, RLS contournée)" "ajout seul" "$(sup -c "UPDATE audit.logs SET action='x';" 2>&1)"
err "déclencheur DELETE (superutilisateur)" "ajout seul" "$(sup -c "DELETE FROM audit.logs;" 2>&1)"
err "déclencheur TRUNCATE (superutilisateur)" "ajout seul" "$(sup -c "TRUNCATE audit.logs;" 2>&1)"
for i in $(seq 1 20); do app - 0 "INSERT INTO audit.logs(action,details) VALUES ('test.concurrent','{\"i\":$i}');" >/dev/null & done; wait
eq "20 insertions concurrentes : positions continues" t "$(sup -c "SELECT count(*)=max(chain_pos) FROM audit.logs")"
eq "chaîne intacte" "" "$(app - 0 "SELECT audit.verify_chain();")"
eq "audit : arr1 ne voit que ses événements" 1 "$(app gabon.estuaire.libreville.arr1 0 "SELECT count(*) FROM audit.logs WHERE action='test.consult';")"
eq "audit : arr1 ne voit pas ceux d'arr2" 0 "$(app gabon.estuaire.libreville.arr1 0 "SELECT count(*) FROM audit.logs WHERE action='auth.login';")"
eq "chemin d'audit rempli depuis le contexte" gabon.estuaire.libreville.arr2 "$(sup -c "SELECT establishment_path FROM audit.logs WHERE action='auth.login'")"
POS=$(sup -c "SELECT chain_pos FROM audit.logs WHERE action='test.consult'")
sup -c "SET session_replication_role = replica; UPDATE audit.logs SET motive='falsifie' WHERE chain_pos=$POS;" 
eq "altération d'une ligne détectée (position exacte)" "$POS" "$(app - 0 "SELECT audit.verify_chain();")"
sup -c "SET session_replication_role = replica; UPDATE audit.logs SET motive='verification' WHERE chain_pos=$POS;"
eq "chaîne rétablie" "" "$(app - 0 "SELECT audit.verify_chain();")"
LAST=$(sup -c "SELECT max(chain_pos) FROM audit.logs")
sup -c "SET session_replication_role = replica; DELETE FROM audit.logs WHERE chain_pos=$LAST;"
eq "suppression de la dernière ligne détectée" "$LAST" "$(app - 0 "SELECT audit.verify_chain();")"
sup -c "SET session_replication_role = replica; UPDATE audit.chain_head SET last_pos=(SELECT max(chain_pos) FROM audit.logs), last_hash=(SELECT hash FROM audit.logs ORDER BY chain_pos DESC LIMIT 1);" >/dev/null   # répare la chaîne : la suite (banc d'essai, attaques, restauration) exige une chaîne intacte
eq "chaîne réparée après le test destructif (état sain pour la suite)" "" "$(app - 0 "SELECT audit.verify_chain();")"

echo; echo "Résultat : $PASS réussis, $FAIL échoués"; [ $FAIL -eq 0 ]
