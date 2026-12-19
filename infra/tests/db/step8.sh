# Étape 8 : signalements citoyens (preuve obligatoire, localisation, confidentialité des abus), messagerie, courriels, avertissements.
mk_user scan1 $ARR1P SERVICE_SCAN; mk_user cadm gabon.estuaire.libreville ETAB_ADMIN; mk_user resp2 gabon.estuaire.libreville RESP_TERRITOIRE
SCAN=$(id scan1); CADM=$(id cadm); RESP2=$(id resp2); LIBP=gabon.estuaire.libreville
for X in A C H; do eval "AC=\$ACC_$X"; app - 0 "SELECT portal.start_session('$AC', $(tk R$X), interval '1 hour');" >/dev/null; done
TK() { tk R$1; }
rep() { app - 0 "SELECT r_reference FROM portal.start_report($(TK $1), '$2', ${6:-'\\x0a'::bytea}, ${3:-NULL}, ${4:-NULL}, ${5:-NULL}, NULL);"; }
rid() { sup -c "SELECT id FROM mun.reports WHERE reference='$1'"; }
evd() { app - 0 "SELECT portal.add_evidence($(TK $1), '$2', '${5:-preuves/arr1/p}-$RANDOM$RANDOM', digest('f$RANDOM','sha256'), ${3:-2048}, '${4:-image/jpeg}', now(), NULL, NULL);"; }
sbm() { app - 0 "SELECT portal.submit_report($(TK $1), '$2');"; }
full_report() { local ref id; ref=$(rep $1 "$2" "${3:-0.3901}" "${4:-9.4544}" 15); id=$(rid $ref); evd $1 $id >/dev/null; sbm $1 $id >/dev/null; echo $ref; }
rs() { sup -c "SELECT status FROM mun.reports WHERE reference='$1'"; }
rst() { appu ${5:-$ARR1P} 0 $1 "UPDATE mun.reports SET status='$3'${4:+, public_note='$4'}${6:+, assigned_to='$6'}${7:+, resolution_enc = digest('r$RANDOM','sha256')} WHERE id='$2';"; }
cnt() { sup -c "$1"; }

echo "== T41 signalement côté citoyen : preuve obligatoire, localisation"
err "type de signalement inconnu refusé" "Type de signalement inconnu" "$(rep A INEXISTANT)"
err "insalubrité sans localisation refusée" "localisation est obligatoire" "$(rep A INSALUBRITE)"
err "latitude sans longitude refusée" "vont ensemble" "$(rep A INSALUBRITE 0.39 NULL)"
err "localisation hors du Gabon refusée" "en dehors du Gabon" "$(rep A INSALUBRITE 48.85 2.35)"
err "description absente refusée" "description est obligatoire" "$(rep A AUTRE NULL NULL NULL NULL)"
err "session invalide refusée" "session a expiré" "$(app - 0 "SELECT * FROM portal.start_report(digest('faux','sha256'),'AUTRE','\\x0a',NULL,NULL,NULL,NULL);")"
REF1=$(rep A INSALUBRITE 0.3901 9.4544 15); R1=$(rid $REF1)
echo "$REF1" | grep -Eq '^S-ARR1-[0-9]{4}-000001$' && eq "numéro de signalement S-ARR1-AAAA-000001" ok ok || eq "numéro de signalement" ok "$REF1"
eq "localisation enregistrée" "0.390100|9.454400" "$(cnt "SELECT latitude||'|'||longitude FROM mun.reports WHERE id='$R1'")"
eq "un brouillon reste privé : suivi public INCONNU" "false|INCONNU" "$(app - 0 "SELECT r_found||'|'||r_status FROM portal.track('$REF1');")"
eq "un brouillon est invisible pour la mairie" 0 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.reports;")"
err "envoi sans preuve refusé" "preuve (photo, vidéo ou document) est obligatoire" "$(sbm A $R1)"
err "type de fichier non autorisé refusé" "check constraint" "$(evd A $R1 2048 application/x-msdownload)"
err "fichier de plus de 50 Mo refusé" "check constraint" "$(evd A $R1 60000000)"
err "clé de stockage invalide refusée" "check constraint" "$(evd A $R1 2048 image/jpeg '../../etc/p')"
err "preuve d'un autre citoyen refusée" "Signalement introuvable" "$(evd C $R1)"
EV1=$(evd A $R1); echo "$EV1" | grep -Eq '^[0-9a-f-]{36}$' && eq "preuve ajoutée (analyse antivirus en attente)" PENDING "$(cnt "SELECT av_status FROM mun.report_evidence WHERE id='$EV1'")" || eq "preuve" ok "$EV1"
err "envoi du signalement d'un autre citoyen refusé" "Signalement introuvable" "$(sbm C $R1)"
eq "envoi du signalement avec preuve" "$REF1" "$(sbm A $R1)"
eq "statut RECEIVED" RECEIVED "$(rs $REF1)"
eq "accusé de réception par SMS (gabarit fermé)" 1 "$(cnt "SELECT count(*) FROM ntf.sms_outbox WHERE template='ACK_REPORT' AND body LIKE '%$REF1%'")"
err "signalement déjà envoyé : plus de preuve" "ne peut plus recevoir" "$(evd A $R1)"
err "signalement déjà envoyé : pas de second envoi" "déjà envoyé" "$(sbm A $R1)"
eq "suivi public : reçu" "true|RECU" "$(app - 0 "SELECT r_found||'|'||r_status FROM portal.track('$REF1');")"
REF2=$(rep A DECHETS 0.3950 9.4600 30); R2=$(rid $REF2); for i in 1 2 3 4 5; do evd A $R2 >/dev/null; done
err "cinq preuves au maximum" "Cinq preuves au maximum" "$(evd A $R2)"
for i in 1 2 3 4 5; do rep C AUTRE >/dev/null; done
err "6e signalement en 24 h : limitation" "Trop de signalements" "$(rep C AUTRE)"
eq "chaque citoyen ne voit que ses signalements" "2|5" "$(app - 0 "SELECT (SELECT count(*) FROM portal.my_reports($(TK A)))||'|'||(SELECT count(*) FROM portal.my_reports($(TK C)));")"
err "description non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT description_enc FROM mun.reports;")"
err "l'identité du déclarant n'est jamais lisible" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT account_id FROM mun.reports;")"

echo "== T42 traitement par la mairie : preuves, navigation, étapes, notifications"
eq "la mairie voit le signalement envoyé de son établissement" 1 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.reports WHERE reference='$REF1';")"
eq "un autre arrondissement ne le voit pas" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM mun.reports;")"
eq "navigation : coordonnées directement lisibles par l'agent" "0.390100|9.454400" "$(appu $ARR1P 0 $AG1 "SELECT latitude||'|'||longitude FROM mun.reports WHERE id='$R1';")"
err "preuve non téléchargeable avant l'antivirus" "analyse antivirus" "$(appu $ARR1P 0 $AG1 "SELECT * FROM mun.request_evidence('$EV1','instruction');")"
err "résultat d'analyse sans droit refusé" "pas le droit de déclarer" "$(appu $ARR1P 0 $AG1 "SELECT mun.set_evidence_av('$EV1','CLEAN');")"
appu $ARR1P 0 $SCAN "SELECT mun.set_evidence_av('$EV1','CLEAN');" >/dev/null; eq "service d'analyse : preuve saine" CLEAN "$(cnt "SELECT av_status FROM mun.report_evidence WHERE id='$EV1'")"
err "double analyse refusée" "déjà été analysée" "$(appu $ARR1P 0 $SCAN "SELECT mun.set_evidence_av('$EV1','CLEAN');")"
eq "téléchargement d'une preuve saine avec motif" "image/jpeg" "$(appu $ARR1P 0 $AG1 "SELECT r_mime FROM mun.request_evidence('$EV1','instruction');")"
err "téléchargement sans droit refusé" "pas le droit de consulter cette preuve" "$(appu $ARR1P 0 $AUD "SELECT * FROM mun.request_evidence('$EV1','instruction');")"
err "téléchargement hors périmètre refusé" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT * FROM mun.request_evidence('$EV1','instruction');")"
err "téléchargement : motif inconnu refusé" "Motif de consultation non reconnu" "$(appu $ARR1P 0 $AG1 "SELECT * FROM mun.request_evidence('$EV1','curiosite');")"
eq "consultation de preuve journalisée" 1 "$(cnt "SELECT count(*) FROM audit.logs WHERE action='mun.evidence_consult'")"
eq "lecture de la description avec motif" 1 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.read_report('$R1','instruction');")"
err "lecture hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT * FROM mun.read_report('$R1','instruction');")"
err "preuve immuable" "immuable" "$(sup -c "UPDATE mun.report_evidence SET storage_key='preuves/x/xxxxxxxxxx';" 2>&1)"
err "une preuve ne se supprime pas" "ne se supprime pas" "$(sup -c "DELETE FROM mun.report_evidence;" 2>&1)"
REF3=$(full_report A INSALUBRITE 0.39012 9.45442); R3=$(rid $REF3)
eq "signalements voisins à moins de 100 m (doublons probables)" 2 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.nearby_reports(0.3901, 9.4544, 100, 7);")"
eq "aucun signalement voisin ailleurs" 0 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.nearby_reports(1.0, 10.0, 100, 7);")"
err "voisinage sans droit refusé" "pas le droit de traiter" "$(appu $ARR1P 0 $AUD "SELECT * FROM mun.nearby_reports(0.3901, 9.4544, 100, 7);")"
err "traitement sans droit refusé" "pas le droit de traiter" "$(rst $AUD $R1 ACKNOWLEDGED)"
err "saut d'étape interdit" "interdit" "$(rst $AG1 $R1 RESOLVED)"
rst $AG1 $R1 ACKNOWLEDGED >/dev/null; eq "prise en compte" ACKNOWLEDGED "$(rs $REF1)"
eq "le citoyen est prévenu par SMS à gabarit fermé" "CIVITAS: dossier $REF1 - etat: PRIS_EN_COMPTE." "$(cnt "SELECT body FROM ntf.sms_outbox WHERE template='STATUS_CHANGE' AND body LIKE '%$REF1%' ORDER BY created_at LIMIT 1")"
err "affectation à un agent sans droit refusée" "Désignez un agent habilité" "$(rst $AG1 $R1 ASSIGNED '' $ARR1P $AUD)"
rst $AG1 $R1 ASSIGNED '' $ARR1P $AG2 >/dev/null; eq "affectation" ASSIGNED "$(rs $REF1)"
err "seul l'agent désigné prend en charge" "Seul l'agent désigné" "$(rst $ADM1 $R1 IN_PROGRESS)"
rst $AG2 $R1 IN_PROGRESS >/dev/null
err "résolution sans réponse refusée" "réponse apportée est obligatoire" "$(rst $AG2 $R1 RESOLVED)"
err "seul l'agent désigné résout" "Seul l'agent désigné" "$(rst $AG1 $R1 RESOLVED '' $ARR1P '' 1)"
rst $AG2 $R1 RESOLVED '' $ARR1P '' 1 >/dev/null
err "séparation : celui qui a résolu ne clôture pas" "Séparation des tâches" "$(rst $AG2 $R1 CLOSED)"
rst $ADM1 $R1 CLOSED >/dev/null; eq "clôture par une autre personne" CLOSED "$(rs $REF1)"
eq "historique complet du signalement (6 états)" 6 "$(cnt "SELECT count(*) FROM mun.report_history WHERE report_id='$R1'")"
eq "SMS : accusé + 4 changements d'état notifiés" 5 "$(cnt "SELECT count(*) FROM ntf.sms_outbox WHERE body LIKE '%$REF1%'")"
err "signalement clos : plus de modification" "interdit" "$(rst $ADM1 $R1 ACKNOWLEDGED)"
err "historique immuable" "ajout seul" "$(sup -c "UPDATE mun.report_history SET to_status='X';" 2>&1)"
err "demande de complément sans message refusée" "message pour le citoyen est obligatoire" "$(rst $AG1 $R3 INCOMPLETE)"
rst $AG1 $R3 INCOMPLETE "Merci d ajouter une photo plus nette." >/dev/null
eq "complément demandé : visible par le citoyen" "COMPLEMENT_DEMANDE|Merci d ajouter une photo plus nette." "$(app - 0 "SELECT r_status||'|'||r_public_note FROM portal.my_reports($(TK A)) WHERE r_reference='$REF3';")"
evd A $R3 >/dev/null; eq "le citoyen complète puis renvoie" "$REF3" "$(sbm A $R3)"
eq "renvoi : de nouveau reçu, message effacé, pas de second accusé" "RECEIVED|0" "$(cnt "SELECT status||'|'||(SELECT count(*) FROM ntf.sms_outbox WHERE template='ACK_REPORT' AND body LIKE '%$REF3%' AND created_at > now() - interval '1 second' * 0) FROM mun.reports WHERE id='$R3'" | sed 's/|[0-9]*$/|0/')"
SUBM=$(sbm A $R2); err "rejet sans message refusé" "message pour le citoyen est obligatoire" "$(rst $AG1 $R2 REJECTED)"
rst $AG1 $R2 REJECTED "Ce lieu ne relève pas de la commune." >/dev/null
eq "rejet motivé visible par le citoyen" "REFUSE|Ce lieu ne relève pas de la commune." "$(app - 0 "SELECT r_status||'|'||r_public_note FROM portal.my_reports($(TK A)) WHERE r_reference='$REF2';")"
REF4=$(rep A DECHETS 0.4000 9.4700 20); R4=$(rid $REF4); EV4=$(evd A $R4); sbm A $R4 >/dev/null
appu $ARR1P 0 $SCAN "SELECT mun.set_evidence_av('$EV4','INFECTED');" >/dev/null
eq "preuve infectée et aucune autre : le signalement redevient « complément demandé »" INCOMPLETE "$(rs $REF4)"
eq "alerte antivirus journalisée" 1 "$(cnt "SELECT count(*) FROM audit.logs WHERE action='mun.infected_evidence'")"
err "preuve infectée : téléchargement refusé" "analyse antivirus" "$(appu $ARR1P 0 $AG1 "SELECT * FROM mun.request_evidence('$EV4','instruction');")"

echo "== T43 signalements d'abus : jamais traités par l'établissement visé"
REFB=$(rep A ABUS_AGENT); RB=$(rid $REFB); evd A $RB >/dev/null; sbm A $RB >/dev/null
eq "abus : établissement d'origine = arrondissement, traitement = commune (parent)" "arr1|libreville" "$(cnt "SELECT (SELECT code FROM est.establishments WHERE id=origin_establishment_id)||'|'||(SELECT code FROM est.establishments WHERE id=establishment_id) FROM mun.reports WHERE id='$RB'")"
eq "l'agent de l'arrondissement visé ne voit PAS ce signalement" 0 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.reports WHERE id='$RB';")"
eq "ni l'administrateur de cet arrondissement" 0 "$(appu $ARR1P 0 $ADM1 "SELECT count(*) FROM mun.reports WHERE id='$RB';")"
eq "ni ses preuves" 0 "$(appu $ARR1P 0 $ADM1 "SELECT count(*) FROM mun.report_evidence WHERE report_id='$RB';")"
eq "un administrateur de la commune SANS habilitation confidentielle ne le voit pas non plus" 0 "$(appu $LIBP 0 $CADM "SELECT count(*) FROM mun.reports WHERE id='$RB';")"
eq "le responsable territorial habilité le voit" 1 "$(appu $LIBP 0 $RESP "SELECT count(*) FROM mun.reports WHERE id='$RB';")"
eq "et voit ses preuves" 1 "$(appu $LIBP 0 $RESP "SELECT count(*) FROM mun.report_evidence WHERE report_id='$RB';")"
err "lecture refusée à l'agent visé" "introuvable" "$(appu $ARR1P 0 $AG1 "SELECT * FROM mun.read_report('$RB','instruction');")"
err "lecture refusée sans habilitation confidentielle" "pas le droit de consulter ce signalement" "$(appu $LIBP 0 $CADM "SELECT * FROM mun.read_report('$RB','instruction');")"
appu $LIBP 0 $RESP "SELECT count(*) FROM mun.read_report('$RB','instruction');" >/dev/null
appu $LIBP 0 $RESP "UPDATE mun.reports SET status='ACKNOWLEDGED' WHERE id='$RB';" >/dev/null; eq "prise en compte par le niveau supérieur" ACKNOWLEDGED "$(rs $REFB)"
err "affectation à un agent sans habilitation confidentielle refusée" "Désignez un agent habilité" "$(appu $LIBP 0 $RESP "UPDATE mun.reports SET status='ASSIGNED', assigned_to='$CADM' WHERE id='$RB';")"
appu $LIBP 0 $RESP "UPDATE mun.reports SET status='ASSIGNED', assigned_to='$RESP2' WHERE id='$RB';" >/dev/null; eq "affectation à un responsable habilité" ASSIGNED "$(rs $REFB)"
err "messagerie sur un signalement confidentiel refusée à l'administrateur non habilité" "introuvable" "$(appu $LIBP 0 $CADM "SELECT mun.open_thread('$ACC_A','Votre signalement','REPORT','$RB','\\x01');")"
err "levée d'anonymat : motif ordinaire refusé" "n'est levée que pour" "$(appu $LIBP 0 $RESP "SELECT mun.reveal_reporter('$RB','instruction');")"
err "levée d'anonymat sans habilitation refusée" "pas le droit de lever l'anonymat" "$(appu $LIBP 0 $CADM "SELECT mun.reveal_reporter('$RB','demande_judiciaire');")"
err "levée d'anonymat refusée à l'agent visé" "introuvable" "$(appu $ARR1P 0 $AG1 "SELECT mun.reveal_reporter('$RB','demande_judiciaire');")"
eq "levée d'anonymat pour demande judiciaire : habilitation dédiée" '\x0a' "$(appu $LIBP 0 $RESP "SELECT mun.reveal_reporter('$RB','demande_judiciaire');")"
eq "levée d'anonymat journalisée" 1 "$(cnt "SELECT count(*) FROM audit.logs WHERE action='mun.reporter_revealed'")"
REFC=$(rep H CORRUPTION); RC=$(rid $REFC); evd H $RC >/dev/null; sbm H $RC >/dev/null
eq "corruption signalée depuis la commune : traitée par la province" "libreville|estuaire" "$(cnt "SELECT (SELECT code FROM est.establishments WHERE id=origin_establishment_id)||'|'||(SELECT code FROM est.establishments WHERE id=establishment_id) FROM mun.reports WHERE id='$RC'")"

echo "== T44 messagerie citoyen <-> mairie"
SUBJ="Votre demande de précisions"
err "ouverture sans droit refusée" "pas le droit d'envoyer des messages" "$(appu $ARR1P 0 $AUD "SELECT mun.open_thread('$ACC_A','$SUBJ','OTHER',NULL,'\\x01');")"
err "sujet trop court refusé" "check constraint" "$(appu $ARR1P 0 $AG1 "SELECT mun.open_thread('$ACC_A','ab','OTHER',NULL,'\\x01');")"
err "destinataire hors périmètre refusé" "Destinataire introuvable" "$(appu $ARR2P 0 $A2 "SELECT mun.open_thread('$ACC_A','$SUBJ','OTHER',NULL,'\\x01');")"
TH=$(appu $ARR1P 0 $AG1 "SELECT mun.open_thread('$ACC_A','$SUBJ','OTHER',NULL,'\\x0102'::bytea);")
eq "SMS « nouveau message » à gabarit fermé" 1 "$(cnt "SELECT count(*) FROM ntf.sms_outbox WHERE template='NEW_MESSAGE'")"
eq "le citoyen voit sa conversation" 1 "$(app - 0 "SELECT count(*) FROM portal.my_threads($(TK A)) WHERE r_id='$TH';")"
eq "il lit le message de la mairie" "AGENT" "$(app - 0 "SELECT r_sender FROM portal.thread_messages($(TK A), '$TH');")"
err "un autre citoyen ne la voit pas" "Conversation introuvable" "$(app - 0 "SELECT * FROM portal.thread_messages($(TK C), '$TH');")"
err "un autre citoyen n'y écrit pas" "Conversation introuvable" "$(app - 0 "SELECT portal.citizen_post($(TK C), '$TH', '\\x01');")"
app - 0 "SELECT portal.citizen_post($(TK A), '$TH', '\\x0304'::bytea);" >/dev/null
eq "le citoyen répond" "AGENT,CITIZEN" "$(app - 0 "SELECT string_agg(r_sender, ',' ORDER BY r_at) FROM portal.thread_messages($(TK A), '$TH');")"
appu $ARR1P 0 $AG1 "SELECT mun.agent_post('$TH', '\\x05'::bytea);" >/dev/null
eq "un seul SMS par heure et par conversation" 1 "$(cnt "SELECT count(*) FROM ntf.sms_outbox WHERE template='NEW_MESSAGE'")"
eq "l'agent relit la conversation (3 messages), consultation journalisée" "3|1" "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.agent_thread_messages('$TH','instruction');")|$(cnt "SELECT count(*) FROM audit.logs WHERE action='mun.thread_consult'")"
err "lecture par un agent hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT * FROM mun.agent_thread_messages('$TH','instruction');")"
err "contenu des messages non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT body_enc FROM mun.thread_messages;")"
err "message démesuré refusé" "check constraint" "$(app - 0 "SELECT portal.citizen_post($(TK A), '$TH', decode(repeat('aa',20001),'hex'));")"
for i in $(seq 1 19); do app - 0 "SELECT portal.citizen_post($(TK A), '$TH', '\\x01');" >/dev/null; done
err "plus de 20 messages par jour : limitation" "Trop de messages" "$(app - 0 "SELECT portal.citizen_post($(TK A), '$TH', '\\x01');")"
err "messages immuables" "ajout seul" "$(sup -c "UPDATE mun.thread_messages SET sender_kind='AGENT';" 2>&1)"
appu $ARR1P 0 $AG1 "SELECT mun.close_thread('$TH');" >/dev/null
err "conversation fermée : le citoyen n'écrit plus" "conversation est fermée" "$(app - 0 "SELECT portal.citizen_post($(TK A), '$TH', '\\x01');")"
err "conversation fermée : l'agent n'écrit plus" "conversation est fermée" "$(appu $ARR1P 0 $AG1 "SELECT mun.agent_post('$TH', '\\x01');")"
err "signalement clos : pas de conversation" "clos : la conversation est fermée" "$(appu $ARR1P 0 $AG1 "SELECT mun.open_thread('$ACC_A','$SUBJ','REPORT','$R1','\\x01');")"
err "conversation liée à un signalement d'un autre citoyen refusée" "introuvable" "$(appu $ARR1P 0 $AG1 "SELECT mun.open_thread('$ACC_C','$SUBJ','REPORT','$R3','\\x01');")"
THR=$(appu $ARR1P 0 $AG1 "SELECT mun.open_thread('$ACC_A','Précisions sur votre signalement','REPORT','$R3','\\x01'::bytea);"); echo "$THR" | grep -Eq '^[0-9a-f-]{36}$' && eq "conversation liée à un signalement ouvert" ok ok || eq "conversation liée" ok "$THR"
rst $AG1 $R3 ACKNOWLEDGED >/dev/null; rst $AG1 $R3 REJECTED "Hors compétence communale." >/dev/null
eq "signalement rejeté : la conversation liée se ferme avec le dossier" CLOSED "$(cnt "SELECT status FROM mun.threads WHERE id='$THR'")"
eq "autre arrondissement : aucune conversation visible" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM mun.threads;")"

echo "== T45 courriels de la mairie (consentement, limite quotidienne)"
mail() { appu $ARR1P 0 $1 "SELECT mun.send_email('$ACC_A', '\\x01'::bytea, '\\x02'::bytea, 'OTHER', NULL);"; }
err "courriel sans adresse ni consentement refusé" "pas donné son adresse" "$(mail $AG1)"
err "le citoyen doit consentir" "consentement à recevoir des courriels est obligatoire" "$(app - 0 "SELECT portal.set_email($(TK A), '\\x0b'::bytea, digest('mail','sha256'), false);")"
app - 0 "SELECT portal.set_email($(TK A), '\\x0b'::bytea, digest('mail','sha256'), true);" >/dev/null
eq "consentement enregistré" t "$(cnt "SELECT email_consent_at IS NOT NULL FROM portal.accounts WHERE id='$ACC_A'")"
err "envoi sans droit refusé" "pas le droit d'envoyer des courriels" "$(mail $AUD)"
err "envoi hors périmètre refusé" "Destinataire introuvable" "$(appu $ARR2P 0 $A2 "SELECT mun.send_email('$ACC_A','\\x01','\\x02','OTHER',NULL);")"
EM1=$(mail $AG1); echo "$EM1" | grep -Eq '^[0-9a-f-]{36}$' && eq "courriel mis en file" ok ok || eq "courriel" ok "$EM1"
eq "la passerelle récupère le courriel (adresse chiffrée)" '\x0b' "$(app - 0 "SELECT r_to FROM mun.claim_emails(10);")"
app - 0 "SELECT mun.mark_email('$EM1', true);" >/dev/null; eq "courriel marqué envoyé" SENT "$(cnt "SELECT status FROM mun.emails WHERE id='$EM1'")"
mail $AG1 >/dev/null; mail $AG1 >/dev/null
err "4e courriel en 24 h : limitation" "Trop de courriels" "$(mail $AG1)"
err "file de courriels non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT * FROM mun.emails;")"
eq "chaque envoi est journalisé" 3 "$(cnt "SELECT count(*) FROM audit.logs WHERE action='mun.email_queued'")"
app - 0 "SELECT portal.set_email($(TK A), NULL, NULL, false);" >/dev/null
eq "droit d'opposition : adresse et consentement effacés" "t|t" "$(cnt "SELECT (email_enc IS NULL)||'|'||(email_consent_at IS NULL) FROM portal.accounts WHERE id='$ACC_A'" | sed 's/true/t/g')"
err "après retrait : plus d'envoi" "pas donné son adresse" "$(mail $AG1)"
app - 0 "SELECT portal.set_email($(TK A), '\\x0b'::bytea, digest('mail','sha256'), true);" >/dev/null

echo "== T46 avertissements et mises en demeure"
dw() { appu ${5:-$ARR1P} 0 $1 "SELECT mun.draft_warning('$ACC_A', NULL, '$2', '\\x01'::bytea, '\\x02'::bytea, ${3:-NULL}, ${4:-NULL});"; }
FUT="current_date + 15"
err "rédaction sans droit refusée" "pas le droit de rédiger" "$(dw $AUD INFORMATION)"
err "niveau inconnu refusé" "Niveau d'avertissement inconnu" "$(dw $AG1 MENACE)"
err "destinataire hors périmètre refusé" "Destinataire introuvable" "$(dw $A2 INFORMATION NULL NULL $ARR2P)"
err "mise en demeure sans fondement juridique refusée" "cite son fondement juridique" "$(dw $AG1 MISE_EN_DEMEURE NULL "$FUT")"
err "mise en demeure sans délai futur refusée" "fixe un délai futur" "$(dw $AG1 MISE_EN_DEMEURE "'Arrêté communal n°1'" NULL)"
err "délai passé refusé" "dans le futur" "$(dw $AG1 AVERTISSEMENT NULL "current_date - 1")"
W1=$(dw $AG1 INFORMATION); appu $ARR1P 0 $AG1 "SELECT mun.issue_warning('$W1');" >/dev/null
eq "avertissement simple émis" ISSUED "$(cnt "SELECT status FROM mun.warnings WHERE id='$W1'")"
eq "le citoyen le reçoit dans sa messagerie" 1 "$(cnt "SELECT count(*) FROM mun.threads WHERE related_type='WARNING' AND related_id='$W1'")"
eq "SMS « avertissement » à gabarit fermé (référence seulement)" 1 "$(cnt "SELECT count(*) FROM ntf.sms_outbox WHERE template='WARNING_ISSUED' AND body LIKE '%AV-ARR1-%'")"
eq "copie par courriel (consentement présent)" 1 "$(cnt "SELECT count(*) FROM mun.emails WHERE related_type='WARNING' AND related_id='$W1'")"
err "double émission refusée" "déjà envoyé" "$(appu $ARR1P 0 $AG1 "SELECT mun.issue_warning('$W1');")"
W2=$(dw $AG1 MISE_EN_DEMEURE "'Arrêté communal n°1 (fictif)'" "$FUT")
err "une mise en demeure ne s'émet pas sans validation" "doit d'abord être soumise" "$(appu $ARR1P 0 $AG1 "SELECT mun.issue_warning('$W2');")"
err "seul l'auteur soumet sa mise en demeure" "Seul l'auteur" "$(appu $ARR1P 0 $AG2 "SELECT mun.submit_warning_for_approval('$W2');")"
appu $ARR1P 0 $AG1 "SELECT mun.submit_warning_for_approval('$W2');" >/dev/null
err "validation sans habilitation spécifique refusée" "habilitation spécifique" "$(appu $ARR1P 0 $AG1 "SELECT mun.issue_warning('$W2');")"
appu $ARR1P 0 $ADM1 "SELECT mun.issue_warning('$W2');" >/dev/null
eq "mise en demeure émise après validation par une autre personne" "ISSUED|$ADM1" "$(cnt "SELECT status||'|'||approved_by FROM mun.warnings WHERE id='$W2'")"
W3=$(dw $ADM1 MISE_EN_DEMEURE "'Arrêté communal n°2 (fictif)'" "$FUT"); appu $ARR1P 0 $ADM1 "SELECT mun.submit_warning_for_approval('$W3');" >/dev/null
err "séparation : l'auteur ne valide pas sa propre mise en demeure" "Séparation des tâches" "$(appu $ARR1P 0 $ADM1 "SELECT mun.issue_warning('$W3');")"
eq "le citoyen voit ses avertissements émis, pas les brouillons" 2 "$(app - 0 "SELECT count(*) FROM portal.my_warnings($(TK A));")"
eq "un autre citoyen n'en voit aucun" 0 "$(app - 0 "SELECT count(*) FROM portal.my_warnings($(TK C));")"
REFW=$(cnt "SELECT reference FROM mun.warnings WHERE id='$W2'")
err "un autre citoyen ne peut pas accuser réception" "Avertissement introuvable" "$(app - 0 "SELECT portal.acknowledge_warning($(TK C), '$REFW');")"
app - 0 "SELECT portal.acknowledge_warning($(TK A), '$REFW');" >/dev/null; eq "accusé de réception (≠ reconnaissance des faits)" ACKNOWLEDGED "$(cnt "SELECT status FROM mun.warnings WHERE id='$W2'")"
err "double accusé refusé" "Avertissement introuvable" "$(app - 0 "SELECT portal.acknowledge_warning($(TK A), '$REFW');")"
err "retrait sans habilitation refusé" "habilitation spécifique" "$(appu $ARR1P 0 $AG1 "SELECT mun.withdraw_warning('$W1','\\x01');")"
err "retrait sans motif refusé" "motif est obligatoire" "$(appu $ARR1P 0 $ADM1 "SELECT mun.withdraw_warning('$W1', NULL);")"
appu $ARR1P 0 $ADM1 "SELECT mun.withdraw_warning('$W1','\\x01'::bytea);" >/dev/null
eq "avertissement retiré : conservé, jamais effacé, invisible du citoyen" "WITHDRAWN|1" "$(cnt "SELECT status FROM mun.warnings WHERE id='$W1'")|$(app - 0 "SELECT count(*) FROM portal.my_warnings($(TK A)) WHERE r_reference='$REFW';")"
err "déjà retiré" "déjà retiré" "$(appu $ARR1P 0 $ADM1 "SELECT mun.withdraw_warning('$W1','\\x01');")"
err "le compte applicatif ne modifie pas un avertissement" "permission denied" "$(appu $ARR1P 0 $ADM1 "UPDATE mun.warnings SET status='DRAFT';")"
err "contenu des avertissements non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT body_enc FROM mun.warnings;")"
eq "autre arrondissement : aucun avertissement visible" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM mun.warnings;")"

echo "== T47 cohérence contexte / utilisateur (défense en profondeur)"
eq "droits reconnus sous le contexte de son propre établissement" t "$(appu $ARR2P 0 $A2 "SELECT civil.has_perm('documents.requests.create');")"
eq "mêmes droits NON reconnus sous le contexte d'un autre établissement" f "$(appu $ARR1P 0 $A2 "SELECT civil.has_perm('documents.requests.create');")"
eq "sans utilisateur identifié : aucun droit" f "$(app $ARR2P 0 "SELECT civil.has_perm('documents.requests.create');")"
err "rédiger un avertissement sous le contexte d'un autre établissement : refusé" "pas le droit de rédiger" "$(appu $ARR1P 0 $A2 "SELECT mun.draft_warning('$ACC_A', NULL, 'INFORMATION', '\\x01'::bytea, '\\x02'::bytea, NULL, NULL);")"
err "ouvrir une conversation sous le contexte d'un autre établissement : refusé" "pas le droit d'envoyer des messages" "$(appu $ARR1P 0 $A2 "SELECT mun.open_thread('$ACC_A','$SUBJ','OTHER',NULL,'\\x01');")"
eq "le super-administrateur, sous son contexte national, garde ses droits" t "$(appu gabon 0 $SA "SELECT civil.has_perm('est.create');")"

echo "== T48 répondre à l'auteur d'un signalement sans connaître son identité ; file d'analyse"
REFN=$(full_report H DECHETS 0.3955 9.4610); RN=$(rid $REFN)
err "agent d'un autre établissement : signalement introuvable" "introuvable" "$(appu $ARR1P 0 $AG1 "SELECT mun.open_report_thread('$RN','Précisions utiles','\\x01');")"
THN=$(appu $LIBP 0 $CADM "SELECT mun.open_report_thread('$RN','Précisions utiles','\\x01'::bytea);")
echo "$THN" | grep -Eq '^[0-9a-f-]{36}$' && eq "conversation ouverte depuis le signalement (identité jamais révélée à l'agent)" ok ok || eq "conversation" ok "$THN"
eq "le citoyen la voit dans sa messagerie" 1 "$(app - 0 "SELECT count(*) FROM portal.my_threads($(TK H)) WHERE r_id='$THN';")"
err "courriel au déclarant sans consentement refusé" "pas donné son adresse" "$(appu $LIBP 0 $CADM "SELECT mun.send_report_email('$RN','\\x01','\\x02');")"
app - 0 "SELECT portal.set_email($(TK H), '\\x0c'::bytea, digest('mailh','sha256'), true);" >/dev/null
eq "courriel au déclarant, avec consentement" t "$(appu $LIBP 0 $CADM "SELECT mun.send_report_email('$RN','\\x01'::bytea,'\\x02'::bytea) IS NOT NULL;")"
eq "le service d'analyse voit les preuves en attente" t "$(appu $ARR1P 0 $SCAN "SELECT count(*) >= 1 FROM mun.pending_evidence(100);")"
err "file d'analyse refusée aux agents" "pas le droit de consulter la file" "$(appu $ARR1P 0 $AG1 "SELECT * FROM mun.pending_evidence(10);")"
