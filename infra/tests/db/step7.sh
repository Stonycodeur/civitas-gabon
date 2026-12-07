# Étape 7 : caisse, paiements, reçus, comptabilité, statistiques agrégées, supervision.
mk_user fin1 $ARR1P AGENT_FINANCIER; mk_user fin2 $ARR1P AGENT_FINANCIER; mk_user resp1 gabon.estuaire.libreville RESP_TERRITOIRE
FIN=$(id fin1); FIN2=$(id fin2); RESP=$(id resp1); YEAR=$(date +%Y)
LACT=$(sup -c "SELECT id FROM civil.birth_acts WHERE declaration_id='$D1' ORDER BY version DESC LIMIT 1")
RQ1=$(dreq $AG1 COPIE_INTEGRALE_NAISSANCE "'$LACT'"); RQ2=$(dreq $AG1 COPIE_INTEGRALE_NAISSANCE "'$LACT'"); RQ3=$(dreq $AG1 COPIE_INTEGRALE_NAISSANCE "'$LACT'"); RQ4=$(dreq $AG1 COPIE_INTEGRALE_NAISSANCE "'$LACT'")
RQF=$(dreq $AG1 EXTRAIT_NAISSANCE_PREMIER "'$LACT'")

echo "== T37 caisse, encaissement, reçus"
err "ouverture de caisse sans droit refusée" "pas le droit d'encaisser" "$(appu $ARR1P 0 $AG1 "SELECT fin.open_cash_register(10000);")"
REG1=$(appu $ARR1P 0 $FIN "SELECT fin.open_cash_register(10000);")
err "deuxième caisse ouverte refusée" "déjà une caisse ouverte" "$(appu $ARR1P 0 $FIN "SELECT fin.open_cash_register(1);")"
err "encaissement sans droit refusé" "pas le droit d'encaisser" "$(appu $ARR1P 0 $AG1 "SELECT * FROM fin.collect_cash('$RQ1','$REG1');")"
RN=$(appu $ARR1P 0 $FIN "SELECT r_receipt FROM fin.collect_cash('$RQ1','$REG1');")
echo "$RN" | grep -Eq '^REC-ARR1-[0-9]{4}-000001$' && eq "reçu numéroté REC-ARR1-AAAA-000001" ok ok || eq "numéro de reçu" ok "$RN"
eq "le montant vient du tarif, jamais du client" "500|CASH|CONFIRMED" "$(sup -c "SELECT amount_xaf||'|'||channel||'|'||status FROM fin.payments WHERE request_id='$RQ1'")"
eq "écriture en partie double équilibrée (caisse / à reverser)" "A_REVERSER:0:500,CAISSE:500:0" "$(sup -c "SELECT string_agg(account_code||':'||debit||':'||credit, ',' ORDER BY account_code) FROM fin.journal_lines l JOIN fin.journal_entries e ON e.id=l.entry_id WHERE e.source_id=(SELECT id FROM fin.payments WHERE request_id='$RQ1')")"
err "double paiement de la même demande refusé" "fait déjà l'objet d'un paiement" "$(appu $ARR1P 0 $FIN "SELECT * FROM fin.collect_cash('$RQ1','$REG1');")"
err "prestation gratuite : aucun paiement (RG8, J13)" "gratuite" "$(appu $ARR1P 0 $FIN "SELECT * FROM fin.collect_cash('$RQF','$REG1');")"
err "on n'encaisse que dans sa propre caisse" "propre caisse" "$(appu $ARR1P 0 $FIN2 "SELECT * FROM fin.collect_cash('$RQ2','$REG1');")"
err "une caisse est fermée par son titulaire" "Séparation des tâches" "$(appu $ARR1P 0 $FIN2 "SELECT fin.close_cash_register('$REG1', 10500);")"
eq "fermeture : caisse juste (10000 + 500)" 0 "$(appu $ARR1P 0 $FIN "SELECT fin.close_cash_register('$REG1', 10500);")"
err "caisse déjà fermée" "déjà fermée" "$(appu $ARR1P 0 $FIN "SELECT fin.close_cash_register('$REG1', 10500);")"
err "encaissement dans une caisse fermée refusé" "caisse est fermée" "$(appu $ARR1P 0 $FIN "SELECT * FROM fin.collect_cash('$RQ2','$REG1');")"
REG2=$(appu $ARR1P 0 $FIN "SELECT fin.open_cash_register(5000);"); appu $ARR1P 0 $FIN "SELECT * FROM fin.collect_cash('$RQ2','$REG2');" >/dev/null
eq "fermeture avec écart : -100 constaté" -100 "$(appu $ARR1P 0 $FIN "SELECT fin.close_cash_register('$REG2', 5400);")"
eq "écart de caisse journalisé" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='fin.cash_difference'")"
eq "aucune colonne de PIN, carte ou mot de passe dans le schéma financier (RG16)" 0 "$(sup -c "SELECT count(*) FROM information_schema.columns WHERE table_schema='fin' AND column_name ~* '(pin|card_?number|cvv|cvc|password|secret)'")"
err "le compte applicatif ne crée pas de paiement" "permission denied" "$(appu $ARR1P 0 $FIN "INSERT INTO fin.payments(reference) VALUES ('x');")"
err "le compte applicatif ne modifie pas de paiement" "permission denied" "$(appu $ARR1P 0 $FIN "UPDATE fin.payments SET amount_xaf=1;")"
err "un paiement ne se modifie pas hors procédure (superutilisateur)" "procédures dédiées" "$(sup -c "UPDATE fin.payments SET amount_xaf=1;" 2>&1)"
err "un paiement ne se supprime pas" "ne se supprime pas" "$(sup -c "DELETE FROM fin.payments;" 2>&1)"
RID=$(sup -c "SELECT id FROM fin.receipts ORDER BY issued_at LIMIT 1"); CODE=$(sup -c "SELECT verification_code FROM fin.receipts WHERE id='$RID'")
err "reçu immuable" "immuable" "$(sup -c "UPDATE fin.receipts SET amount_xaf=1;" 2>&1)"
err "scellement sans droit refusé" "pas le droit d'émettre un reçu" "$(appu $ARR1P 0 $AG1 "SELECT fin.seal_receipt('$RID','\\x01');")"
appu $ARR1P 0 $FIN "SELECT fin.seal_receipt('$RID','\\x0102'::bytea);" >/dev/null; eq "sceau posé" t "$(sup -c "SELECT seal IS NOT NULL FROM fin.receipts WHERE id='$RID'")"
err "un sceau ne se pose qu'une fois" "déjà scellé" "$(appu $ARR1P 0 $FIN "SELECT fin.seal_receipt('$RID','\\x0304');")"
eq "vérification publique d'un reçu" "true|500" "$(app - 0 "SELECT r_authentic||'|'||r_amount_xaf FROM fin.verify_receipt('$CODE');")"
eq "reçu inconnu : même forme" "false|" "$(app - 0 "SELECT r_authentic||'|'||COALESCE(r_number,'') FROM fin.verify_receipt('00000000000000000000');")"
echo "$(app - 0 "SELECT * FROM fin.verify_receipt('$CODE');")" | grep -Eqi 'enfant|@|example' && eq "aucune donnée personnelle dans la vérification" ok FUITE || eq "aucune donnée personnelle dans la vérification" ok ok
eq "autre arrondissement : aucun paiement, reçu ni écriture" "0|0|0" "$(appu $ARR2P 0 $A2 "SELECT (SELECT count(*) FROM fin.payments)||'|'||(SELECT count(*) FROM fin.receipts)||'|'||(SELECT count(*) FROM fin.journal_entries);")"

echo "== T38 paiement en ligne : initiation, retour du prestataire (webhook), idempotence"
ini() { appu $ARR1P 0 $1 "SELECT r_amount FROM fin.initiate_payment('$2','${3:-MOBILE_MONEY}','SIMPAY','${4:-prov-ref-0001}');"; }
err "initiation sans droit refusée" "pas le droit d'encaisser" "$(ini $AG1 $RQ3)"
err "canal inconnu refusé" "Canal de paiement inconnu" "$(ini $FIN $RQ3 CASH)"
err "référence du prestataire trop courte refusée" "Référence du prestataire invalide" "$(ini $FIN $RQ3 MOBILE_MONEY court)"
err "prestation gratuite : paiement en ligne impossible" "gratuite" "$(ini $FIN $RQF)"
eq "initiation : le montant du tarif est imposé" 500 "$(ini $FIN $RQ3)"
eq "paiement en attente, sans reçu" "PENDING|0" "$(sup -c "SELECT status||'|'||(SELECT count(*) FROM fin.receipts r WHERE r.payment_id=p.id) FROM fin.payments p WHERE provider_ref='prov-ref-0001'")"
err "même demande : paiement déjà en cours" "fait déjà l'objet d'un paiement" "$(ini $FIN $RQ3 MOBILE_MONEY prov-ref-0009)"
err "référence du prestataire déjà utilisée" "déjà utilisée" "$(ini $FIN $RQ4)"
wh() { app - 0 "SELECT r_status||'|'||COALESCE(r_receipt,'') FROM fin.confirm_payment_webhook('$1','$2',$3,'$4',${5:-true});"; }
eq "retour d'un paiement inconnu : rejeté" "REJECTED|" "$(wh SIMPAY inconnu-0001 500 XAF)"
eq "retour d'un autre prestataire : rejeté" "REJECTED|" "$(wh AUTRE prov-ref-0001 500 XAF)"
eq "montant différent : rejeté" "REJECTED|" "$(wh SIMPAY prov-ref-0001 499 XAF)"
eq "devise différente : rejetée" "REJECTED|" "$(wh SIMPAY prov-ref-0001 500 EUR)"
eq "écart de montant journalisé" 2 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='fin.webhook_mismatch'")"
eq "le paiement reste en attente après un retour invalide" PENDING "$(sup -c "SELECT status FROM fin.payments WHERE provider_ref='prov-ref-0001'")"
OK1=$(wh SIMPAY prov-ref-0001 500 XAF); echo "$OK1" | grep -Eq '^CONFIRMED\|REC-ARR1-[0-9]{4}-00000[0-9]$' && eq "retour correct : paiement confirmé et reçu émis" ok ok || eq "confirmation" ok "$OK1"
eq "rejeu du retour : DUPLICATE, même reçu, aucun second reçu" "DUPLICATE|${OK1#*|}|1" "$(wh SIMPAY prov-ref-0001 500 XAF)|$(sup -c "SELECT count(*) FROM fin.receipts r JOIN fin.payments p ON p.id=r.payment_id WHERE p.provider_ref='prov-ref-0001'")"
eq "écriture mobile money équilibrée" "A_REVERSER:0:500,MOBILE_MONEY:500:0" "$(sup -c "SELECT string_agg(account_code||':'||debit||':'||credit, ',' ORDER BY account_code) FROM fin.journal_lines l JOIN fin.journal_entries e ON e.id=l.entry_id WHERE e.source_id=(SELECT id FROM fin.payments WHERE provider_ref='prov-ref-0001')")"
ini $FIN $RQ4 MOBILE_MONEY prov-ref-0002 >/dev/null
eq "retour « échec » : paiement FAILED, aucun reçu" "FAILED|" "$(wh SIMPAY prov-ref-0002 500 XAF false)"
eq "un paiement échoué ne se confirme plus" "REJECTED|" "$(wh SIMPAY prov-ref-0002 500 XAF)"
eq "après un échec, un nouveau paiement est possible" 500 "$(ini $FIN $RQ4 MOBILE_MONEY prov-ref-0003)"

echo "== T39 comptabilité : partie double, contrepassation, clôture, reversement"
tb() { appu $ARR1P 0 $FIN "SELECT $1 FROM fin.trial_balance('$ARR1', $YEAR) ${2:+WHERE r_account='$2'};"; }
eq "balance : total des débits = total des crédits" t "$(tb "sum(r_debit)=sum(r_credit)")"
eq "balance : caisse 1000, mobile money 500, à reverser 1500" "1000|500|1500" "$(tb r_debit CAISSE)|$(tb r_debit MOBILE_MONEY)|$(tb r_credit A_REVERSER)"
err "balance sans droit refusée" "pas le droit de consulter la comptabilité" "$(appu $ARR1P 0 $AG1 "SELECT * FROM fin.trial_balance('$ARR1', $YEAR);")"
ENT=$(sup -c "SELECT id FROM fin.journal_entries WHERE source='RECEIPT' ORDER BY created_at LIMIT 1")
err "contrepassation sans droit refusée" "pas le droit de contrepasser" "$(appu $ARR1P 0 $AG1 "SELECT fin.reverse_entry('$ENT','x');")"
REV=$(appu $ARR1P 0 $ADM1 "SELECT fin.reverse_entry('$ENT','erreur de saisie');"); echo "$REV" | grep -Eq '^[0-9a-f-]{36}$' && eq "contrepassation par un responsable habilité" ok ok || eq "contrepassation" ok "$REV"
eq "l'écriture d'origine est intacte (2 lignes)" 2 "$(sup -c "SELECT count(*) FROM fin.journal_lines WHERE entry_id='$ENT'")"
err "double contrepassation refusée" "déjà été contrepassée" "$(appu $ARR1P 0 $ADM1 "SELECT fin.reverse_entry('$ENT','x');")"
err "on ne contrepasse pas une contrepassation" "contrepasse pas une contrepassation" "$(appu $ARR1P 0 $ADM1 "SELECT fin.reverse_entry('$REV','x');")"
eq "balance toujours équilibrée après contrepassation" t "$(tb "sum(r_debit)=sum(r_credit)")"
err "écritures immuables" "ajout seul" "$(sup -c "UPDATE fin.journal_entries SET label='x';" 2>&1)"
err "lignes d'écriture immuables" "ajout seul" "$(sup -c "DELETE FROM fin.journal_lines;" 2>&1)"
err "écriture déséquilibrée refusée à la validation" "déséquilibrée" "$(sup -c "BEGIN; WITH e AS (INSERT INTO fin.journal_entries(entry_number,establishment_id,establishment_path,period_id,entry_date,label,source) SELECT 'J-TEST-1',establishment_id,establishment_path,id,current_date,'test','MANUAL' FROM fin.periods LIMIT 1 RETURNING id, establishment_path) INSERT INTO fin.journal_lines(entry_id,establishment_path,account_code,debit) SELECT id,establishment_path,'CAISSE',100 FROM e; COMMIT;" 2>&1)"
PID=$(sup -c "SELECT id FROM fin.periods WHERE establishment_id='$ARR1' AND month=extract(month FROM current_date)::int AND year=$YEAR")
err "reversement d'une période ouverte refusé" "doit être clôturée" "$(appu $ARR1P 0 $ADM1 "SELECT fin.create_remittance('$PID');")"
err "reversement sans droit refusé" "pas le droit de reverser" "$(appu $ARR1P 0 $AG1 "SELECT fin.create_remittance('$PID');")"
sup -c "SET session_replication_role = replica; UPDATE fin.periods SET month = extract(month FROM current_date - interval '1 month')::int, year = extract(year FROM current_date - interval '1 month')::int, status='CLOSED' WHERE id='$PID';"
eq "reversement : recettes nettes de la période (1500 - 500 contrepassés)" 1000 "$(appu $ARR1P 0 $ADM1 "SELECT fin.create_remittance('$PID');")"
eq "écriture de reversement équilibrée (à reverser / banque)" "A_REVERSER:1000:0,BANQUE:0:1000" "$(sup -c "SELECT string_agg(account_code||':'||debit||':'||credit, ',' ORDER BY account_code) FROM fin.journal_lines l JOIN fin.journal_entries e ON e.id=l.entry_id WHERE e.source='REMITTANCE'")"
err "une période ne se reverse qu'une fois" "déjà été reversée" "$(appu $ARR1P 0 $ADM1 "SELECT fin.create_remittance('$PID');")"
err "reversements immuables" "ajout seul" "$(sup -c "UPDATE fin.remittances SET amount_xaf=1;" 2>&1)"
err "clôture du mois en cours refusée" "pas terminé" "$(appu $ARR1P 0 $ADM1 "SELECT fin.close_period('$ARR1', $YEAR, extract(month FROM current_date)::int);")"
OLDY="extract(year FROM current_date - interval '2 months')::int"; OLDM="extract(month FROM current_date - interval '2 months')::int"
err "clôture sans droit refusée" "pas le droit de clôturer" "$(appu $ARR1P 0 $FIN "SELECT fin.close_period('$ARR1', $OLDY, $OLDM);")"
echo "$(appu $ARR1P 0 $ADM1 "SELECT fin.close_period('$ARR1', $OLDY, $OLDM);")" | grep -Eq '^[0-9a-f-]{36}$' && eq "clôture d'un mois écoulé" ok ok || eq "clôture" ok "?"
err "double clôture refusée" "déjà clôturée" "$(appu $ARR1P 0 $ADM1 "SELECT fin.close_period('$ARR1', $OLDY, $OLDM);")"
err "aucune écriture dans une période clôturée" "clôturée" "$(sup -c "SELECT fin.post_entry('$ARR1', (current_date - interval '2 months')::date, 'x','MANUAL',NULL,'[{\"account\":\"CAISSE\",\"debit\":1},{\"account\":\"A_REVERSER\",\"credit\":1}]'::jsonb);" 2>&1)"

echo "== T40 statistiques agrégées (seuil minimal) et supervision multisite"
FROMD="current_date - 30"; TOD="current_date"
bs() { appu ${2:-gabon.estuaire.libreville} 0 ${3:-$RESP} "SELECT COALESCE(r_total::text,'NULL')||'|'||COALESCE(r_registered::text,'NULL') FROM stats.births_summary($FROMD,$TOD) WHERE r_code='$1';"; }
EXP1=$(sup -c "SELECT count(*)||'|'||count(*) FILTER (WHERE status='REGISTERED') FROM civil.birth_declarations WHERE establishment_id='$ARR1' AND status<>'DRAFT'")
eq "le responsable territorial voit l'agrégat de l'arrondissement 1" "$EXP1" "$(bs arr1)"
eq "petit groupe (0 dossier) : valeurs supprimées" "NULL|NULL" "$(bs arr2)"
for i in 1 2 3; do appu $ARR2P 0 $A2 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256) SELECT id,'SUBMITTED','COUNTER',1,current_date-1,'\\x01',digest('st$i','sha256') FROM est.establishments WHERE code='arr2';" >/dev/null; done
eq "3 dossiers (< seuil de 5) : toujours supprimés (réidentification)" "NULL|NULL" "$(bs arr2)"
for i in 4 5 6; do appu $ARR2P 0 $A2 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256) SELECT id,'SUBMITTED','COUNTER',1,current_date-1,'\\x01',digest('st$i','sha256') FROM est.establishments WHERE code='arr2';" >/dev/null; done
eq "6 dossiers (≥ seuil) : agrégat visible, aucun enregistré" "6|0" "$(bs arr2)"
eq "les brouillons ne comptent pas" 0 "$(appu gabon.estuaire.libreville 0 $RESP "SELECT count(*) FROM stats.births_summary($FROMD,$TOD) WHERE r_code='arr2' AND r_total=7;")"
eq "un établissement d'une autre province n'est pas visible" 0 "$(appu gabon.estuaire.libreville 0 $RESP "SELECT count(*) FROM stats.births_summary($FROMD,$TOD) WHERE r_code='port_gentil';")"
eq "un administrateur d'établissement ne voit que le sien" 1 "$(appu $ARR1P 0 $ADM1 "SELECT count(*) FROM stats.births_summary($FROMD,$TOD);")"
err "agent sans droit statistique refusé" "pas le droit de consulter les statistiques" "$(appu $ARR1P 0 $AG1 "SELECT * FROM stats.births_summary($FROMD,$TOD);")"
err "sans contexte : refusé" "pas le droit de consulter les statistiques" "$(app - 0 "SELECT * FROM stats.births_summary($FROMD,$TOD);")"
eq "les consultations statistiques sont journalisées" t "$(sup -c "SELECT count(*) >= 5 FROM audit.logs WHERE action='stats.read'")"
eq "seuil minimal lu dans la règle (5)" 5 "$(app - 0 "SELECT stats.min_k();")"
sv() { appu gabon.estuaire.libreville 0 $RESP "SELECT r_stale||'|'||r_quarantined||'|'||(r_devices > 0) FROM stats.supervision() WHERE r_code='$1';"; }
eq "supervision : arrondissement 1 en retard de synchronisation, 1 opération en quarantaine" "true|1|true" "$(sv arr1)"
eq "supervision : arrondissement 2 sans appareil, jamais « en retard »" "false|0|false" "$(sv arr2)"
appu $ARR1P 0 $AG1 "UPDATE iam.devices SET last_seen_at = now() WHERE id='$DEV1';" >/dev/null
eq "supervision : après une synchronisation récente, plus en retard" "f" "$(appu gabon.estuaire.libreville 0 $RESP "SELECT r_stale FROM stats.supervision() WHERE r_code='arr1';")"
err "supervision sans droit refusée" "pas le droit de superviser" "$(appu $ARR1P 0 $AG1 "SELECT * FROM stats.supervision();")"
eq "supervision limitée à la descendance" 0 "$(appu gabon.estuaire.libreville 0 $RESP "SELECT count(*) FROM stats.supervision() WHERE r_code IN ('port_gentil','ogooue');")"
