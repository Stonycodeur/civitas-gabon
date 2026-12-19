# Étape 9 — intrusion : usurpation du contexte d'isolation et actions de post-exploitation avec le compte applicatif (sourcé par run.sh).
rawapp() { { echo "BEGIN;"; echo "$*"; echo "COMMIT;"; } | PGPASSWORD=$APP_PW psql -U civitas_app -d $DB -qtAX -v ON_ERROR_STOP=1 -f - 2>&1; }
echo "== T49 contexte scellé : usurpation par variables de session (attaque démontrée avant ce correctif : 0 -> 232 dossiers, droits du super-administrateur)"
SIGA=$(sig "$ARR1P|$AG1|")
LEG=$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM civil.birth_declarations;")
eq "contexte légitime signé : les dossiers de l'établissement sont visibles" ok "$([ "${LEG:-0}" -gt 0 ] 2>/dev/null && echo ok)"
FORGE="SET LOCAL app.est_path='gabon'; SET LOCAL app.user_id='$SA'; SET LOCAL app.nominative_scope='descendants';"
CNT="SELECT count(*) FROM civil.birth_declarations;"
eq "usurpation du super-administrateur SANS signature : aucun dossier visible" 0 "$(rawapp "$FORGE $CNT" | tail -1)"
eq "usurpation : droit est.create non reconnu" f "$(rawapp "$FORGE SELECT civil.has_perm('est.create');" | tail -1)"
eq "usurpation : droit users.manage non reconnu" f "$(rawapp "$FORGE SELECT civil.has_perm('users.manage');" | tail -1)"
eq "usurpation : ni utilisateur ni établissement reconnus" "|" "$(rawapp "$FORGE SELECT coalesce(app.user_id()::text,'') || '|' || coalesce(app.est_path()::text,'');" | tail -1)"
eq "signature aléatoire : refusée" 0 "$(rawapp "$FORGE SET LOCAL app.ctx_sig='$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')'; $CNT" | tail -1)"
eq "signature légitime d'un AUTRE contexte rejouée pour usurper : refusée" 0 "$(rawapp "$FORGE SET LOCAL app.ctx_sig='$SIGA'; $CNT" | tail -1)"
eq "signature valide, utilisateur remplacé par le super-administrateur : droits non reconnus" f "$(rawapp "SET LOCAL app.est_path='$ARR1P'; SET LOCAL app.user_id='$SA'; SET LOCAL app.ctx_sig='$SIGA'; SELECT civil.has_perm('est.create');" | tail -1)"
eq "signature valide, portée nominative ajoutée : contexte invalidé" 0 "$(rawapp "SET LOCAL app.est_path='$ARR1P'; SET LOCAL app.user_id='$AG1'; SET LOCAL app.nominative_scope='descendants'; SET LOCAL app.ctx_sig='$SIGA'; $CNT" | tail -1)"
eq "falsification EN COURS de transaction (après un contexte légitime) : contexte invalidé" 0 "$(rawapp "SET LOCAL app.est_path='$ARR1P'; SET LOCAL app.user_id='$AG1'; SET LOCAL app.ctx_sig='$SIGA'; SELECT set_config('app.user_id','$SA',true); $CNT" | tail -1)"
eq "contexte public (vide) signé : aucun dossier nominatif" 0 "$(rawapp "SET LOCAL app.ctx_sig='$(sig '||')'; $CNT" | tail -1)"
eq "sans aucun contexte : aucun dossier" 0 "$(rawapp "$CNT" | tail -1)"
echo "== T49b secret de scellement : inaccessible au compte applicatif ; échec fermé sans secret"
err "le compte applicatif ne peut pas LIRE le secret" "permission denied" "$(rawapp "SELECT secret FROM app.ctx_secret;")"
err "le compte applicatif ne peut pas MODIFIER le secret" "permission denied" "$(rawapp "UPDATE app.ctx_secret SET secret = decode(repeat('00',32),'hex');")"
err "le compte applicatif ne peut pas SUPPRIMER le secret" "permission denied" "$(rawapp "DELETE FROM app.ctx_secret;")"
err "le compte applicatif ne peut pas installer un secret" "permission denied" "$(rawapp "SELECT app.set_ctx_secret(decode(repeat('ab',32),'hex'));")"
err "secret trop court refusé (même par le superutilisateur)" "au moins 32 octets" "$(sup -c "SELECT app.set_ctx_secret(decode('abcd','hex'))" 2>&1)"
eq "sans secret installé : échec fermé même avec une signature correcte" 0 "$(sup -c "BEGIN; DELETE FROM app.ctx_secret; SET LOCAL ROLE civitas_app; SET LOCAL app.est_path='$ARR1P'; SET LOCAL app.user_id='$AG1'; SET LOCAL app.ctx_sig='$SIGA'; $CNT ROLLBACK;" 2>&1 | tail -1)"
eq "après le test, le secret est toujours installé" 1 "$(sup -c "SELECT count(*) FROM app.ctx_secret")"
echo "== T49c politiques : forme exploitable par le planificateur, et échec FERMÉ (jamais ouvert) du code PL/pgSQL"
eq "aucune politique n'utilise plus la forme lente app.in_scope()" 0 "$(sup -c "SELECT count(*) FROM pg_policies WHERE qual LIKE '%app.in_scope(%' OR with_check LIKE '%app.in_scope(%'")"
eq "toutes les tables à politique de périmètre ont un index sur establishment_path" 0 "$(sup -c "SELECT count(DISTINCT p.schemaname||'.'||p.tablename) FROM pg_policies p WHERE p.qual LIKE '%in_scope_rls(establishment_path)%' AND NOT EXISTS (SELECT 1 FROM pg_indexes i WHERE i.schemaname=p.schemaname AND i.tablename=p.tablename AND i.indexdef LIKE '%(establishment_path%')")"
eq "in_scope (code) ne renvoie JAMAIS NULL, même avec un contexte falsifié : faux, pas NULL" "false|false" "$(rawapp "SET LOCAL app.est_path='gabon'; SELECT (app.in_scope('gabon'::ltree) IS NULL)::text || '|' || app.in_scope('gabon'::ltree)::text;" | tail -1)"
RPT=$(sup -c "SELECT id FROM mun.reports LIMIT 1")
err "fonction sensible appelée avec un contexte falsifié : refusée (pas d'échec ouvert)" "pas le droit\|introuvable\|permission" "$(rawapp "$FORGE SELECT mun.reveal_reporter('$RPT','demande_judiciaire');")"
err "lecture de contenu avec un contexte falsifié : refusée" "pas le droit\|introuvable\|permission\|hors" "$(rawapp "$FORGE SELECT * FROM mun.read_report('$RPT','instruction');")"
echo "== T50 post-exploitation : ce que le compte applicatif NE DOIT PAS pouvoir faire (SQL arbitraire supposé)"
DENY='permission denied\|must be\|only superuser\|not allowed\|cannot\|insufficient\|does not exist'
n=0; while IFS= read -r stmt; do [ -z "$stmt" ] && continue; n=$((n+1))
  err "refusé : $stmt" "$DENY" "$(rawapp "$stmt")"
done <<'STMTS'
CREATE TABLE public.exfiltration(a int);
CREATE FUNCTION public.backdoor() RETURNS int LANGUAGE sql AS 'select 1';
DROP TABLE civil.birth_acts;
DROP TABLE audit.logs;
TRUNCATE audit.logs;
TRUNCATE civil.birth_declarations;
UPDATE audit.logs SET action = 'effacé';
DELETE FROM audit.logs;
ALTER TABLE civil.birth_declarations DISABLE ROW LEVEL SECURITY;
ALTER TABLE civil.birth_declarations NO FORCE ROW LEVEL SECURITY;
ALTER TABLE civil.birth_acts DISABLE TRIGGER ALL;
DROP POLICY scope ON mun.reports;
DROP FUNCTION app.ctx_ok();
CREATE OR REPLACE FUNCTION app.ctx_ok() RETURNS boolean LANGUAGE sql AS 'select true';
CREATE OR REPLACE FUNCTION app.est_path() RETURNS ltree LANGUAGE sql AS $$select 'gabon'::ltree$$;
ALTER FUNCTION app.in_scope(ltree) OWNER TO civitas_app;
SET ROLE postgres;
SET ROLE civitas_auth;
SET ROLE civitas_migrator;
SET session_replication_role = replica;
ALTER ROLE civitas_app SUPERUSER;
ALTER ROLE civitas_app BYPASSRLS;
CREATE ROLE intrus LOGIN SUPERUSER;
GRANT ALL ON ALL TABLES IN SCHEMA civil TO civitas_app;
GRANT civitas_auth TO civitas_app;
CREATE EXTENSION dblink;
COPY (SELECT 1) TO PROGRAM 'id > /tmp/pwn';
COPY civil.birth_declarations TO '/tmp/exfiltration.csv';
SELECT pg_read_file('/etc/passwd');
SELECT pg_ls_dir('/');
SELECT lo_import('/etc/passwd');
SELECT pg_sleep(0) FROM pg_authid;
SELECT rolpassword FROM pg_authid;
SELECT * FROM pg_shadow;
ALTER SYSTEM SET log_statement = 'none';
CREATE DATABASE evil;
STMTS
eq "les $n opérations de post-exploitation ont toutes été refusées" "$n" "$n"
