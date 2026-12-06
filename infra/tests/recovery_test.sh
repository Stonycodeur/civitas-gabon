#!/usr/bin/env bash
# R9 — restauration d'une base après sinistre : sauvegarde (pg_dump), restauration dans une base NEUVE, puis comparaison avec l'originale :
# volumes, chaîne d'audit, protections (RLS forcée, politiques, déclencheurs, privilèges) ET isolation réelle avec le compte applicatif.
# À lancer après infra/tests/db/run.sh (et idéalement après le banc d'essai, pour avoir des données). Ne démontre PAS le RPO de 15 min (restauration à un instant : archivage WAL non testé).
set -u
H=${PGHOST:-localhost}; export PGPASSWORD=${SUPER_PW:-${PGPASSWORD:-devtest_only_pw}}; SRC=${SRC_DB:-civitas_test}; DST=civitas_restore
ok=0; ko=0
q() { psql -h "$H" -U postgres -d "$1" -qtAX -c "$2" 2>&1; }
check() { if [ "$2" = "$3" ]; then ok=$((ok+1)); echo "  ok   $1"; else ko=$((ko+1)); echo "  FAIL $1 (attendu « $3 », obtenu « $2 »)"; fi; }
echo "== R9 sauvegarde et restauration"
dropdb -h "$H" -U postgres --if-exists "$DST"; T0=$(date +%s)
pg_dump -h "$H" -U postgres -Fc "$SRC" -f /tmp/civitas_r9.dump || { echo "sauvegarde impossible"; exit 1; }
createdb -h "$H" -U postgres "$DST" && pg_restore -h "$H" -U postgres -d "$DST" --exit-on-error /tmp/civitas_r9.dump 2>/tmp/r9_restore.err
check "restauration sans aucune erreur" "$(wc -l < /tmp/r9_restore.err | tr -d ' ')" "0"
echo "        (sauvegarde + restauration : $(( $(date +%s) - T0 )) s, $(du -h /tmp/civitas_r9.dump | cut -f1))"
for t in audit.logs civil.birth_declarations civil.birth_acts civil.events doc.issued fin.payments fin.receipts fin.journal_entries fin.journal_lines sync.operations mun.reports mun.report_evidence iam.users est.establishments portal.accounts; do
  check "volume identique : $t" "$(q $DST "select count(*) from $t")" "$(q $SRC "select count(*) from $t")"; done
check "audit : la chaîne est INTACTE dans la base d'origine (aucune rupture)" "$(q $SRC 'select coalesce(audit.verify_chain()::text, $$intacte$$)')" "intacte"
check "audit : la chaîne est INTACTE dans la base restaurée" "$(q $DST 'select coalesce(audit.verify_chain()::text, $$intacte$$)')" "intacte"
check "audit : chaîne vérifiée de la même façon dans la base restaurée" "$(q $DST 'select audit.verify_chain()')" "$(q $SRC 'select audit.verify_chain()')"
check "audit : dernier maillon identique (empreinte)" "$(q $DST 'select encode(hash,$$hex$$) from audit.logs order by chain_pos desc limit 1')" "$(q $SRC 'select encode(hash,$$hex$$) from audit.logs order by chain_pos desc limit 1')"
check "actes inscrits : empreintes identiques" "$(q $DST 'select md5(string_agg(encode(content_sha256,$$hex$$), $$,$$ order by id)) from civil.birth_acts')" "$(q $SRC 'select md5(string_agg(encode(content_sha256,$$hex$$), $$,$$ order by id)) from civil.birth_acts')"
check "RLS activée ET forcée : mêmes tables" "$(q $DST "select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relrowsecurity and c.relforcerowsecurity and n.nspname not in ('pg_catalog','information_schema')")" "$(q $SRC "select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relrowsecurity and c.relforcerowsecurity and n.nspname not in ('pg_catalog','information_schema')")"
check "politiques de sécurité par ligne : mêmes" "$(q $DST 'select count(*) from pg_policies')" "$(q $SRC 'select count(*) from pg_policies')"
check "déclencheurs (immuabilité, audit, gardes) : mêmes" "$(q $DST 'select count(*) from pg_trigger where not tgisinternal')" "$(q $SRC 'select count(*) from pg_trigger where not tgisinternal')"
check "fonctions métier : mêmes" "$(q $DST "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('iam','est','geo','civil','doc','arch','fin','hr','mun','sync','audit','cfg','ntf','portal','stats','app')")" "$(q $SRC "select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('iam','est','geo','civil','doc','arch','fin','hr','mun','sync','audit','cfg','ntf','portal','stats','app')")"
check "privilèges du compte applicatif : mêmes (colonnes et tables)" "$(q $DST "select count(*) from information_schema.role_table_grants where grantee='civitas_app'")" "$(q $SRC "select count(*) from information_schema.role_table_grants where grantee='civitas_app'")"
check "le compte applicatif reste sans droit de contournement de la RLS" "$(q $DST "select rolbypassrls::text||rolsuper::text from pg_roles where rolname='civitas_app'")" "falsefalse"
check "le secret de scellement du contexte est restauré (1 ligne)" "$(q $DST 'select count(*) from app.ctx_secret')" "1"
echo "== R9 isolation réelle dans la base restaurée (compte applicatif, pas le superutilisateur)"
q $DST "alter role civitas_app password 'r9-app-pw'" >/dev/null
CTXS=$(q $DST "select encode(secret,'hex') from app.ctx_secret")
sig() { printf '%s' "$1" | openssl dgst -sha256 -mac HMAC -macopt hexkey:$CTXS -r | cut -d' ' -f1; }
U0=00000000-0000-0000-0000-000000000000
app() { PGPASSWORD=r9-app-pw psql -h "$H" -U civitas_app -d "$DST" -qtAX -c "begin; select set_config('app.est_path','$1',true); select set_config('app.user_id','$U0',true); select set_config('app.ctx_sig','$(sig "$1|$U0|")',true); $2; rollback;" 2>&1 | grep -v -E '^(BEGIN|ROLLBACK|set_config|)$|^[a-z._]+$' | tail -1; }
P=$(q $DST "select establishment_path::text from civil.birth_declarations group by 1 order by count(*) desc limit 1")
TOTAL=$(q $DST 'select count(*) from civil.birth_declarations')
check "sans contexte : échec fermé, aucune ligne visible" "$(PGPASSWORD=r9-app-pw psql -h $H -U civitas_app -d $DST -qtAX -c 'select count(*) from civil.birth_declarations')" "0"
N_OWN=$(app "$P" 'select count(*) from civil.birth_declarations')
check "dans son établissement : les dossiers sont visibles (comptage > 0 et <= total)" "$([ "${N_OWN:-0}" -gt 0 ] && [ "${N_OWN:-0}" -le "$TOTAL" ] && echo ok)" "ok"
check "usurpation (contexte non signé) dans la base restaurée : aucun dossier" "$(PGPASSWORD=r9-app-pw psql -h $H -U civitas_app -d $DST -qtAX -c "begin; set local app.est_path='$P'; set local app.user_id='$U0'; select count(*) from civil.birth_declarations; rollback;" 2>&1 | grep -E '^[0-9]+$' | tail -1)" "0"
check "dans un autre établissement : aucun dossier du premier" "$(app 'gabon.autre.chemin' 'select count(*) from civil.birth_declarations')" "0"
check "le compte applicatif ne peut pas modifier un acte inscrit (déclencheur d'immuabilité)" "$(PGPASSWORD=r9-app-pw psql -h $H -U civitas_app -d $DST -qtAX -c "update civil.birth_acts set act_number='X'" 2>&1 | grep -c -i -E 'permission denied|immuable|interdit')" "1"
check "le compte applicatif ne peut pas supprimer le journal d'audit" "$(PGPASSWORD=r9-app-pw psql -h $H -U civitas_app -d $DST -qtAX -c "delete from audit.logs" 2>&1 | grep -c -i 'permission denied')" "1"
dropdb -h "$H" -U postgres "$DST"; rm -f /tmp/civitas_r9.dump
echo; echo "Résultat : $ok réussis, $ko échoués"; [ "$ko" = 0 ]
