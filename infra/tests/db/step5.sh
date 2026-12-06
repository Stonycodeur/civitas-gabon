# Étape 5 : portail citoyen (OTP, niveaux 0-3), pré-déclarations, suivi public, SMS à gabarits fermés, consentement relais.
ph() { echo "digest('phone-$1','sha256')"; }; ch() { echo "digest('code-$1','sha256')"; }
otp() { app - 0 "SELECT portal.request_otp($(ph $1), $(ch $2)${3:+, interval '$3'});"; }
vfy() { app - 0 "SELECT r_status||'|'||COALESCE(r_account::text,'') FROM portal.verify_otp($(ph $1), $(ch $2));"; }
TARR1=$(sup -c "SELECT id FROM geo.territories WHERE path='gabon.estuaire.libreville.arr1'"); TCOUNTRY=$(sup -c "SELECT id FROM geo.territories WHERE path='gabon'")
TARR2=$(sup -c "SELECT id FROM geo.territories WHERE path='gabon.estuaire.libreville.arr2'"); NAT=$(sup -c "SELECT id FROM est.establishments WHERE type='NATIONAL'")
tk() { echo "digest('tok-$1','sha256')"; }

echo "== T25 code à usage unique (OTP) : limites, expiration, verrouillage"
eq "demande de code" OK "$(otp A A1)"
eq "code incorrect" "INVALIDE|" "$(vfy A faux)"
eq "code correct (pas encore de compte)" "OK|" "$(vfy A A1)"
eq "un code ne sert qu'une fois" "AUCUN|" "$(vfy A A1)"
otp B B1 >/dev/null; for i in 1 2 3 4 5; do R=$(vfy B faux$i); done
eq "5e erreur : toujours INVALIDE" "INVALIDE|" "$R"
eq "après 5 erreurs le code est verrouillé (même le bon)" "AUCUN|" "$(vfy B B1)"
otp C C1 >/dev/null; otp C C2 >/dev/null
eq "une nouvelle demande invalide l'ancien code" "INVALIDE|" "$(vfy C C1)"
eq "le dernier code est valable" "OK|" "$(vfy C C2)"
otp D D1 "-1 minutes" >/dev/null; eq "code expiré" "EXPIRE|" "$(vfy D D1)"
for i in 1 2 3 4 5; do R=$(otp E E$i); done; eq "5e demande dans l'heure acceptée" OK "$R"
eq "6e demande dans l'heure : limitation" TROP_DE_DEMANDES "$(otp E E6)"
eq "seule l'empreinte du code est conservée (32 octets)" 32 "$(sup -c "SELECT max(octet_length(code_hash)) FROM portal.otp_codes")"
err "OTP inaccessible au compte applicatif" "permission denied" "$(app gabon 0 "SELECT * FROM portal.otp_codes;")"
err "sessions inaccessibles au compte applicatif" "permission denied" "$(app gabon 0 "SELECT * FROM portal.sessions;")"

echo "== T26 comptes citoyens, sessions, niveaux d'assurance"
err "inscription sans téléphone vérifié refusée" "Vérifiez d'abord" "$(app - 0 "SELECT portal.create_account($(ph F), '\\x0a', '$TARR1');")"
ACC_A=$(app - 0 "SELECT portal.create_account($(ph A), '\\x0a'::bytea, '$TARR1');")
echo "$ACC_A" | grep -Eq '^[0-9a-f-]{36}$' && eq "inscription après vérification du téléphone" ok ok || eq "inscription" ok "$ACC_A"
eq "rattaché à l'établissement actif le plus proche (arr1), niveau 1" "arr1|1" "$(sup -c "SELECT e.code||'|'||a.level FROM portal.accounts a JOIN est.establishments e ON e.id=a.establishment_id WHERE a.id='$ACC_A'")"
err "compte déjà existant refusé" "existe déjà" "$(app - 0 "SELECT portal.create_account($(ph A), '\\x0a', '$TARR1');")"
otp G G1 >/dev/null; vfy G G1 >/dev/null
err "territoire sans établissement actif : inscription refusée (cahier 4.8)" "Aucun établissement actif" "$(app - 0 "SELECT portal.create_account($(ph G), '\\x0b', '$TCOUNTRY');")"
sup -c "UPDATE est.establishments SET status='SUSPENDU' WHERE code='arr2'"
otp H H1 >/dev/null; vfy H H1 >/dev/null
ACC_H=$(app - 0 "SELECT portal.create_account($(ph H), '\\x0c'::bytea, '$TARR2');")
eq "arrondissement suspendu : rattachement à la commune active" libreville "$(sup -c "SELECT e.code FROM portal.accounts a JOIN est.establishments e ON e.id=a.establishment_id WHERE a.id='$ACC_H'")"
sup -c "UPDATE est.establishments SET status='ACTIF' WHERE code='arr2'"
ACC_C=$(app - 0 "SELECT portal.create_account($(ph C), '\\x0d'::bytea, '$TARR1');")
app - 0 "SELECT portal.start_session('$ACC_A', $(tk A), interval '1 minute');" >/dev/null
eq "session valide : compte et niveau" "$ACC_A|1" "$(app - 0 "SELECT r_account||'|'||r_level FROM portal.authenticate($(tk A));")"
eq "session glissante : prolongée tant que l'usager est actif" t "$(sup -c "SELECT expires_at > now() + interval '25 minutes' FROM portal.sessions WHERE token_hash=$(tk A)")"
eq "jeton inconnu : aucune session" 0 "$(app - 0 "SELECT count(*) FROM portal.authenticate($(tk Z));")"
sup -c "UPDATE portal.sessions SET expires_at = now() - interval '1 minute' WHERE token_hash=$(tk A)"
eq "session expirée : refusée" 0 "$(app - 0 "SELECT count(*) FROM portal.authenticate($(tk A));")"
app - 0 "SELECT portal.start_session('$ACC_A', $(tk A2));" >/dev/null; app - 0 "SELECT portal.end_session($(tk A2));" >/dev/null
eq "déconnexion : session révoquée" 0 "$(app - 0 "SELECT count(*) FROM portal.authenticate($(tk A2));")"
can() { app - 0 "SELECT portal.can('$1','$2');"; }
eq "niveau 1 : peut déclarer" t "$(can $ACC_A declare_birth)"; eq "niveau 1 : ne peut pas consulter son acte" f "$(can $ACC_A view_own_act)"
eq "niveau 1 : pas de rectification" f "$(can $ACC_A request_rectification)"; eq "action inconnue : refusée" f "$(can $ACC_A inconnue)"
err "vérification d'identité sans droit refusée" "pas le droit de vérifier" "$(appu $ARR1P 0 $AUD "SELECT portal.verify_identity('$ACC_A', 2, 'PIECE_EN_MAIRIE');")"
err "vérification hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT portal.verify_identity('$ACC_A', 2, 'PIECE_EN_MAIRIE');")"
err "méthode inconnue refusée" "Méthode de vérification inconnue" "$(appu $ARR1P 0 $AG1 "SELECT portal.verify_identity('$ACC_A', 2, 'SMS');")"
appu $ARR1P 0 $AG1 "SELECT portal.verify_identity('$ACC_A', 2, 'PIECE_EN_MAIRIE');" >/dev/null
eq "niveau 2 : peut consulter son acte" t "$(can $ACC_A view_own_act)"; eq "niveau 2 : pas encore de rectification" f "$(can $ACC_A request_rectification)"
err "double vérification refusée" "déjà vérifiée" "$(appu $ARR1P 0 $AG1 "SELECT portal.verify_identity('$ACC_A', 2, 'PIECE_EN_MAIRIE');")"
err "niveau 3 sans habilitation légale refusé" "habilitation légale" "$(appu $ARR1P 0 $AG1 "SELECT portal.verify_identity('$ACC_A', 3, NULL);")"
err "niveau 3 sans niveau 2 refusé" "niveau 2" "$(appu $ARR1P 0 $A1 "SELECT portal.verify_identity('$ACC_C', 3, NULL);")"
appu $ARR1P 0 $A1 "SELECT portal.verify_identity('$ACC_A', 3, NULL);" >/dev/null
eq "niveau 3 : rectification possible" t "$(can $ACC_A request_rectification)"
eq "vérifications d'identité journalisées" 2 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='portal.identity_verified'")"
err "numéro de téléphone chiffré non lisible" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT phone_enc FROM portal.accounts;")"
eq "l'agent voit les comptes de son établissement" t "$(appu $ARR1P 0 $AG1 "SELECT count(*) >= 2 FROM portal.accounts;")"
eq "autre arrondissement : 0 compte" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM portal.accounts;")"

echo "== T28 pré-déclarations USSD/SMS/Web : jamais un acte (RG3, RG10)"
NB_ACTS=$(sup -c "SELECT count(*) FROM civil.birth_acts")
sub() { app - 0 "SELECT r_reference FROM portal.submit_predeclaration($(ph $1),'${4:-$ARR1}','${2:-USSD}',${3:-current_date - 3},'\\x0102'::bytea,'\\x0304'::bytea);"; }
R1=$(sub A); echo "$R1" | grep -Eq '^P-ARR1-[0-9]{4}-000001$' && eq "numéro de pré-déclaration P-ARR1-AAAA-000001 (accusé immédiat)" ok ok || eq "référence" ok "$R1"
sub A SMS >/dev/null; sub A WEB >/dev/null
err "4e pré-déclaration en 24 h : limitation" "Trop de déclarations" "$(sub A)"
err "canal inconnu refusé" "Canal inconnu" "$(sub Y FAX)"
err "naissance de plus d'un an : à déclarer en mairie" "directement en mairie" "$(sub Y USSD 'current_date - 400')"
err "naissance dans le futur refusée" "directement en mairie" "$(sub Y USSD 'current_date + 2')"
err "établissement national : refusé" "ne reçoit pas de déclarations" "$(sub Y USSD 'current_date - 1' $NAT)"
eq "aucun acte n'a été créé par les pré-déclarations" $NB_ACTS "$(sup -c "SELECT count(*) FROM civil.birth_acts")"
eq "l'agent voit 3 pré-déclarations en attente" 3 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM portal.predeclarations WHERE status='PENDING';")"
err "contenu de la pré-déclaration non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT content_enc FROM portal.predeclarations;")"
eq "autre arrondissement : 0 pré-déclaration" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM portal.predeclarations;")"
eq "sans connexion : 0 pré-déclaration visible" 0 "$(app - 0 "SELECT count(*) FROM portal.predeclarations;")"
PD1=$(appu $ARR1P 0 $AG1 "SELECT id FROM portal.predeclarations ORDER BY created_at LIMIT 1;")
PD2=$(appu $ARR1P 0 $AG1 "SELECT id FROM portal.predeclarations ORDER BY created_at OFFSET 1 LIMIT 1;")
PD3=$(appu $ARR1P 0 $AG1 "SELECT id FROM portal.predeclarations ORDER BY created_at OFFSET 2 LIMIT 1;")
eq "lecture avec motif valide" 1 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM portal.read_predeclaration('$PD1','instruction');")"
err "lecture : motif inconnu refusé" "Motif de consultation non reconnu" "$(appu $ARR1P 0 $AG1 "SELECT * FROM portal.read_predeclaration('$PD1','curiosite');")"
err "lecture sans droit refusée" "pas le droit de consulter" "$(appu $ARR1P 0 $AUD "SELECT * FROM portal.read_predeclaration('$PD1','instruction');")"
err "lecture hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT * FROM portal.read_predeclaration('$PD1','instruction');")"
eq "lecture journalisée" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='portal.consult_predeclaration'")"
err "conversion sans droit refusée" "pas le droit de créer" "$(appu $ARR1P 0 $AUD "SELECT portal.convert_predeclaration('$PD1', 3, '\\x01', digest('pd1','sha256'), NULL);")"
DID=$(appu $ARR1P 0 $AG1 "SELECT portal.convert_predeclaration('$PD1', 3, '\\x01'::bytea, digest('pd1','sha256'), NULL);")
eq "conversion : brouillon créé par l'agent, canal conservé" "DRAFT|USSD|$AG1" "$(sup -c "SELECT status||'|'||channel||'|'||created_by FROM civil.birth_declarations WHERE id='$DID'")"
eq "pré-déclaration marquée convertie et reliée" "CONVERTED|$DID|$AG1" "$(sup -c "SELECT status||'|'||converted_declaration_id||'|'||handled_by FROM portal.predeclarations WHERE id='$PD1'")"
err "double conversion refusée" "déjà traitée" "$(appu $ARR1P 0 $AG1 "SELECT portal.convert_predeclaration('$PD1', 3, '\\x01', digest('pd1','sha256'), NULL);")"
eq "toujours aucun acte (la conversion donne un brouillon)" $NB_ACTS "$(sup -c "SELECT count(*) FROM civil.birth_acts")"
err "rejet sans droit refusé" "pas le droit d'instruire" "$(appu $ARR1P 0 $AUD "SELECT portal.reject_predeclaration('$PD2', '\\x01');")"
err "rejet sans motif refusé" "motif est obligatoire" "$(appu $ARR1P 0 $AG1 "SELECT portal.reject_predeclaration('$PD2', NULL);")"
appu $ARR1P 0 $AG1 "SELECT portal.reject_predeclaration('$PD2', '\\x01'::bytea);" >/dev/null
eq "rejet motivé" REJECTED "$(sup -c "SELECT status FROM portal.predeclarations WHERE id='$PD2'")"
err "pré-déclaration rejetée : plus de traitement" "déjà traitée" "$(appu $ARR1P 0 $AG1 "SELECT portal.reject_predeclaration('$PD2', '\\x01');")"

echo "== T27 SMS : gabarits fermés, aucun texte libre (S-29)"
eq "3 accusés de réception en file" 3 "$(sup -c "SELECT count(*) FROM ntf.sms_outbox WHERE template='ACK_PREDECLARATION'")"
echo "$(sup -c "SELECT body FROM ntf.sms_outbox ORDER BY created_at LIMIT 1")" | grep -Eq '^CIVITAS: declaration P-ARR1-[0-9]{4}-000001 recue\.' && eq "corps du SMS construit par le gabarit" ok ok || eq "corps du SMS" ok "?"
eq "aucun SMS ne dépasse 160 caractères" t "$(sup -c "SELECT max(length(body)) <= 160 FROM ntf.sms_outbox")"
err "le compte applicatif ne peut pas écrire un SMS libre" "permission denied" "$(app - 0 "SELECT ntf.queue_sms_internal('STATUS_CHANGE', '{\"ref\":\"ABCDE\",\"status\":\"RECU\"}', '\\x01', '\\x02');")"
err "paramètre hors format refusé" "Paramètre de SMS invalide" "$(sup -c "SELECT ntf.queue_sms_internal('STATUS_CHANGE', '{\"ref\":\"a b; DROP\",\"status\":\"RECU\"}', '\\x01', '\\x02');" 2>&1)"
err "paramètre inconnu refusé (aucun texte libre)" "Paramètre de SMS invalide" "$(sup -c "SELECT ntf.queue_sms_internal('STATUS_CHANGE', '{\"ref\":\"ABCDE\",\"status\":\"RECU\",\"texte\":\"bonjour\"}', '\\x01', '\\x02');" 2>&1)"
err "paramètre manquant refusé" "manquant" "$(sup -c "SELECT ntf.queue_sms_internal('STATUS_CHANGE', '{\"ref\":\"ABCDE\"}', '\\x01', '\\x02');" 2>&1)"
err "gabarit inconnu refusé" "Gabarit de SMS inconnu" "$(sup -c "SELECT ntf.queue_sms_internal('LIBRE', '{}', '\\x01', '\\x02');" 2>&1)"
REF1=$(sup -c "SELECT reference FROM civil.birth_declarations WHERE id='$D1'")
appu $ARR1P 0 $AG1 "SELECT ntf.queue_status_sms('$REF1', '\\x01'::bytea, digest('p','sha256'));" >/dev/null
eq "notification d'état : mots simples, numéro et statut uniquement" "CIVITAS: dossier $REF1 - etat: ACTE_ENREGISTRE." "$(sup -c "SELECT body FROM ntf.sms_outbox WHERE template='STATUS_CHANGE' ORDER BY created_at DESC LIMIT 1")"
REFD=$(sup -c "SELECT reference FROM civil.birth_declarations WHERE status='DRAFT' LIMIT 1")
err "pas de notification pour un brouillon" "Aucune notification pour cet état" "$(appu $ARR1P 0 $AG1 "SELECT ntf.queue_status_sms('$REFD', '\\x01', digest('p','sha256'));")"
err "notification hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT ntf.queue_status_sms('$REF1', '\\x01', digest('p','sha256'));")"
err "notification sans droit refusée" "pas le droit de notifier" "$(appu $ARR1P 0 $AUD "SELECT ntf.queue_status_sms('$REF1', '\\x01', digest('p','sha256'));")"
eq "la passerelle récupère les SMS en file" t "$(app - 0 "SELECT count(*) >= 4 FROM ntf.claim_sms(100);")"
SMSID=$(sup -c "SELECT id FROM ntf.sms_outbox ORDER BY created_at LIMIT 1")
app - 0 "SELECT ntf.mark_sms('$SMSID', true);" >/dev/null; eq "SMS marqué envoyé" SENT "$(sup -c "SELECT status FROM ntf.sms_outbox WHERE id='$SMSID'")"
err "file de SMS inaccessible par SELECT" "permission denied" "$(app - 0 "SELECT * FROM ntf.sms_outbox;")"

echo "== T29 suivi public (niveau 0) : mots simples, aucune donnée nominative"
trk() { app - 0 "SELECT r_found||'|'||r_status FROM portal.track('$1');"; }
eq "acte enregistré" "true|ACTE_ENREGISTRE" "$(trk $REF1)"
eq "numéro en minuscules accepté" "true|ACTE_ENREGISTRE" "$(trk "$(echo $REF1 | tr A-Z a-z)")"
eq "dossier soumis : REÇU" "true|RECU" "$(trk "$(sup -c "SELECT reference FROM civil.birth_declarations WHERE status='SUBMITTED' LIMIT 1")")"
eq "brouillon : INCONNU (reste privé)" "false|INCONNU" "$(trk $REFD)"
eq "numéro inconnu : même forme" "false|INCONNU" "$(trk ZZZ-0000)"
eq "numéro absent : INCONNU" "false|INCONNU" "$(app - 0 "SELECT r_found||'|'||r_status FROM portal.track(NULL);")"
eq "pré-déclaration en attente : REÇU" "true|RECU" "$(trk "$(sup -c "SELECT reference FROM portal.predeclarations WHERE id='$PD3'")")"
eq "pré-déclaration convertie : EN_COURS" "true|EN_COURS" "$(trk "$(sup -c "SELECT reference FROM portal.predeclarations WHERE id='$PD1'")")"
eq "pré-déclaration rejetée : REFUSÉ" "true|REFUSE" "$(trk "$(sup -c "SELECT reference FROM portal.predeclarations WHERE id='$PD2'")")"
OUT=$(app - 0 "SELECT * FROM portal.track('$REF1');")
echo "$OUT" | grep -Eqi 'enfant|fictive|example|@|deadbeef' && eq "aucune donnée nominative dans le suivi" ok "FUITE: $OUT" || eq "aucune donnée nominative dans le suivi" ok ok

echo "== T30 consentement explicite des agents relais"
rel() { appu $ARR1P 0 $AG1 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256${1:+,consent_at}) VALUES ('$ARR1','DRAFT','RELAY_AGENT',3,current_date,'\\x01',digest('rl$RANDOM','sha256')${1:+,$1}) RETURNING id;"; }
err "saisie par un agent relais sans consentement refusée" "consentement" "$(rel)"
err "consentement daté dans le futur refusé" "consentement" "$(rel "now()+interval '1 day'")"
echo "$(rel "now()")" | grep -Eq '^[0-9a-f-]{36}$' && eq "saisie avec consentement consigné" ok ok || eq "saisie avec consentement" ok "?"
PLR() { echo "{\"channel\":\"RELAY_AGENT\",\"zone_level\":3,\"birth_date\":\"$(date -d '-2 days' +%F)\",\"content_b64\":\"$CB64\",\"content_sha256\":\"$SHA\"${1:+,\"consent_at\":\"$(date -u +%FT%TZ)\"}}"; }
err "synchronisation : relais sans consentement rejeté" "consentement" "$(sop $AG1 $ARR1P $DEV1 $(uid) idem-rl1 nonce-rl1 "$NOW" CREATE_DRAFT $(uid) NULL "$(PLR)")"
eq "synchronisation : relais avec consentement appliqué" APPLIED "$(S "$(sop $AG1 $ARR1P $DEV1 $(uid) idem-rl2 nonce-rl2 "$NOW" CREATE_DRAFT $(uid) NULL "$(PLR 1)")")"

echo "== T31 listes publiques (avant connexion)"
eq "établissements publics = actifs de type commune/arrondissement/centre" "$(sup -c "SELECT count(*) FROM est.establishments WHERE status='ACTIF' AND type IN ('COMMUNE','ARRONDISSEMENT','CENTRE_ETAT_CIVIL')")" "$(app - 0 "SELECT count(*) FROM portal.public_establishments();")"
eq "ni national ni province dans la liste publique" 0 "$(app - 0 "SELECT count(*) FROM portal.public_establishments() WHERE r_type IN ('NATIONAL','PROVINCE');")"
sup -c "UPDATE est.establishments SET status='SUSPENDU' WHERE code='arr2'"
eq "un établissement suspendu disparaît de la liste" 0 "$(app - 0 "SELECT count(*) FROM portal.public_establishments() WHERE r_code='arr2';")"
sup -c "UPDATE est.establishments SET status='ACTIF' WHERE code='arr2'"
eq "territoires publics actifs" "$(sup -c "SELECT count(*) FROM geo.territories WHERE active")" "$(app - 0 "SELECT count(*) FROM portal.public_territories();")"
