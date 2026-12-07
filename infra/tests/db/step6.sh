# Étape 6 : garde-fous des droits, mariages/décès/reconnaissances, mentions, citoyens, archives, réclamations, courriers.
mk_user arc1 $ARR1P ARCHIVISTE; mk_user o4 $ARR1P OFFICIER_EC; ARC=$(id arc1); O4=$(id o4)

echo "== T35 attribution des droits : plus d'élévation de privilèges depuis l'application"
err "un agent ne peut pas s'attribuer un rôle" "pas le droit d'attribuer un rôle" "$(appu $ARR1P 0 $AG1 "INSERT INTO iam.user_roles(user_id,role_code,establishment_id) VALUES ('$AG1','OFFICIER_EC','$ARR1');")"
err "un administrateur d'établissement n'attribue pas SUPER_ADMIN" "Seul le super-administrateur" "$(appu $ARR1P 0 $ADM1 "INSERT INTO iam.user_roles(user_id,role_code,establishment_id) VALUES ('$AG2','SUPER_ADMIN','$ARR1');")"
err "ni ETAB_ADMIN" "Seul le super-administrateur" "$(appu $ARR1P 0 $ADM1 "INSERT INTO iam.user_roles(user_id,role_code,establishment_id) VALUES ('$AG2','ETAB_ADMIN','$ARR1');")"
err "nul ne s'attribue un rôle à soi-même" "s'attribuer des droits à lui-même" "$(appu $ARR1P 0 $ADM1 "INSERT INTO iam.user_roles(user_id,role_code,establishment_id) VALUES ('$ADM1','AGENT_FINANCIER','$ARR1');")"
appu $ARR1P 0 $ADM1 "INSERT INTO iam.user_roles(user_id,role_code,establishment_id,granted_by) VALUES ('$AG2','AGENT_FINANCIER','$ARR1','$AG1');" >/dev/null
eq "attribution légitime ; l'attributeur est imposé par la base" $ADM1 "$(sup -c "SELECT granted_by FROM iam.user_roles WHERE user_id='$AG2' AND role_code='AGENT_FINANCIER'")"
err "un administrateur d'établissement n'attribue pas de permission individuelle" "pas le droit d'attribuer des permissions" "$(appu $ARR1P 0 $ADM1 "INSERT INTO iam.user_permissions(user_id,permission_code,establishment_id) VALUES ('$AG2','export.nominative','$ARR1');")"
err "un agent ne s'octroie pas d'habilitation légale" "pas le droit d'attribuer des permissions ou des habilitations" "$(appu $ARR1P 0 $AG1 "INSERT INTO iam.legal_habilitations(user_id,establishment_id,kind,decision_reference,valid_from) VALUES ('$AG1','$ARR1','OFFICIER_ETAT_CIVIL','Faux n°1',now());")"
err "même un officier habilité ne s'octroie rien" "pas le droit d'attribuer" "$(appu $ARR1P 0 $A1 "INSERT INTO iam.legal_habilitations(user_id,establishment_id,kind,decision_reference,valid_from) VALUES ('$O4','$ARR1','OFFICIER_ETAT_CIVIL','Faux n°2',now());")"
err "le super-administrateur ne s'octroie pas de permission légale" "s'attribuer des droits à lui-même" "$(appu gabon 0 $SA "INSERT INTO iam.user_permissions(user_id,permission_code,establishment_id) SELECT '$SA','civil.births.approve',id FROM est.establishments WHERE path='gabon';")"
appu gabon 1 $SA "INSERT INTO iam.legal_habilitations(user_id,establishment_id,kind,decision_reference,valid_from,created_by) VALUES ('$O4','$ARR1','OFFICIER_ETAT_CIVIL','Arrêté fictif n°4',now()-interval '1 day','$AG1');" >/dev/null
eq "habilitation attribuée par le super-administrateur (tracée)" $SA "$(sup -c "SELECT created_by FROM iam.legal_habilitations WHERE user_id='$O4'")"
err "un agent ne crée pas de compte" "pas le droit de créer un compte" "$(appu $ARR1P 0 $AG1 "INSERT INTO iam.users(establishment_id,email,full_name,password_hash) VALUES ('$ARR1','zz@example.invalid','Z','$H');")"
err "un agent ne change pas l'état de son propre compte" "pas le droit de modifier l'état" "$(appu $ARR1P 0 $AG1 "UPDATE iam.users SET status='DISABLED' WHERE id='$AG1';")"
err "un agent ne modifie pas le compte d'un autre" "pas le droit de modifier ce compte" "$(appu $ARR1P 0 $AG1 "UPDATE iam.users SET full_name='x' WHERE id='$AG2';")"
appu $ARR1P 0 $AG1 "UPDATE iam.users SET full_name='Agent AG1 renommé' WHERE id='$AG1';" >/dev/null
eq "un agent peut modifier son propre nom" "Agent AG1 renommé" "$(sup -c "SELECT full_name FROM iam.users WHERE id='$AG1'")"
appu $ARR1P 0 $ADM1 "UPDATE iam.users SET status='SUSPENDED' WHERE id='$AG2';" >/dev/null
eq "l'administrateur peut suspendre un compte de son établissement" SUSPENDED "$(sup -c "SELECT status FROM iam.users WHERE id='$AG2'")"
appu $ARR1P 0 $ADM1 "UPDATE iam.users SET status='ACTIVE' WHERE id='$AG2';" >/dev/null

echo "== T32 mariages, décès, reconnaissances"
ADULT_A="DATE '1990-01-01'"; ADULT_B="DATE '1992-05-05'"; MINOR="DATE '2015-03-03'"
ev() { appu $ARR1P 0 $1 "INSERT INTO civil.events(kind,establishment_id,status,event_date,party_a_birth_date,party_b_birth_date,content_encrypted,content_sha256) VALUES ('$2','$ARR1','DRAFT',$3,${4:-NULL},${5:-NULL},'\\xdeadbeef'::bytea,digest('ev$RANDOM','sha256')) RETURNING id;"; }
evst() { appu $ARR1P 0 $1 "UPDATE civil.events SET status='$3'${4:+, status_reason_enc = digest('r$RANDOM','sha256')} WHERE id='$2';"; }
evs() { sup -c "SELECT status FROM civil.events WHERE id='$1'"; }
full() { local x; x=$(ev $AG1 MARRIAGE "current_date + 30" "$ADULT_A" "$ADULT_B"); evst $AG1 $x SUBMITTED >/dev/null; evst $AG2 $x UNDER_REVIEW >/dev/null; evst $A1 $x APPROVED >/dev/null; echo $x; }
M1=$(ev $AG1 MARRIAGE "current_date + 30" "$ADULT_A" "$ADULT_B")
echo "$(sup -c "SELECT reference FROM civil.events WHERE id='$M1'")" | grep -Eq '^E-MAR-ARR1-[0-9]{4}-000001$' && eq "numéro de dossier de mariage" ok ok || eq "numéro de dossier de mariage" ok "?"
err "mariage sans dates de naissance refusé" "obligatoires" "$(ev $AG1 MARRIAGE "current_date + 30")"
err "décès daté dans le futur refusé" "futur" "$(ev $AG1 DEATH "current_date + 1")"
err "création sans droit refusée" "pas le droit de créer ce dossier" "$(ev $AUD DEATH "current_date - 1")"
DEC1=$(ev $AG1 DEATH "current_date - 2"); REC1=$(ev $AG1 RECOGNITION "current_date - 1")
eq "règle de délai de décès non renseignée : aucun contrôle inventé" "true|true" "$(sup -c "SELECT (late IS NULL)||'|'||(deadline_due IS NULL) FROM civil.events WHERE id='$DEC1'")"
MIN1=$(ev $AG1 MARRIAGE "current_date + 30" "$MINOR" "$ADULT_B"); echo "$MIN1" | grep -Eq '^[0-9a-f-]{36}$' && eq "âge minimum non renseigné : aucun contrôle inventé" ok ok || eq "âge minimum non renseigné" ok "$MIN1"
evst $AG1 $M1 SUBMITTED >/dev/null; eq "soumission" SUBMITTED "$(evs $M1)"
err "séparation : l'auteur n'instruit pas son dossier" "Séparation des tâches" "$(evst $AG1 $M1 UNDER_REVIEW)"
err "saut d'état interdit" "interdit" "$(evst $A1 $M1 APPROVED)"
evst $AG2 $M1 UNDER_REVIEW >/dev/null; eq "instruction par un autre agent" UNDER_REVIEW "$(evs $M1)"
err "officier sans habilitation ne peut pas approuver" "habilitation légale" "$(evst $O3 $M1 APPROVED)"
err "l'auteur ne peut pas approuver" "pas le droit d'effectuer cette opération" "$(evst $AG1 $M1 APPROVED)"
evst $A1 $M1 APPROVED >/dev/null; eq "approbation par l'officier habilité" APPROVED "$(evs $M1)"
err "inscription sans droit refusée" "habilitation légale" "$(evst $AG2 $M1 REGISTERED)"
evst $A1 $M1 REGISTERED >/dev/null; eq "inscription au registre" REGISTERED "$(evs $M1)"
ACTM=$(sup -c "SELECT id FROM civil.event_acts WHERE event_id='$M1'")
echo "$(sup -c "SELECT act_number FROM civil.event_acts WHERE id='$ACTM'")" | grep -Eq '^MAR-ARR1-[0-9]{4}-000001$' && eq "acte de mariage MAR-ARR1-AAAA-000001" ok ok || eq "numéro d'acte de mariage" ok "?"
err "dossier inscrit : clos" "clos" "$(evst $A1 $M1 CANCELLED x)"
M2=$(ev $AG1 MARRIAGE "current_date + 30" "$ADULT_A" "$ADULT_B"); evst $AG1 $M2 SUBMITTED >/dev/null; evst $AG2 $M2 UNDER_REVIEW >/dev/null
err "rejet sans motif refusé" "motif est obligatoire" "$(evst $A1 $M2 REJECTED)"
evst $A1 $M2 REJECTED x >/dev/null; eq "rejet motivé" REJECTED "$(evs $M2)"
evst $AG1 $DEC1 SUBMITTED >/dev/null; evst $AG2 $DEC1 UNDER_REVIEW >/dev/null; evst $A1 $DEC1 APPROVED >/dev/null; evst $A1 $DEC1 REGISTERED >/dev/null
echo "$(sup -c "SELECT act_number FROM civil.event_acts WHERE event_id='$DEC1'")" | grep -Eq '^DEC-ARR1-[0-9]{4}-000001$' && eq "acte de décès DEC-ARR1-AAAA-000001 (registre distinct)" ok ok || eq "acte de décès" ok "?"
eq "un registre par nature d'acte" 3 "$(sup -c "SELECT count(DISTINCT kind) FROM civil.registers WHERE establishment_id='$ARR1'")"
eq "chronologie du mariage : 5 événements" 5 "$(sup -c "SELECT count(*) FROM civil.event_history WHERE event_id='$M1'")"
err "actes d'événements immuables (compte applicatif)" "permission denied" "$(appu $ARR1P 0 $A1 "UPDATE civil.event_acts SET act_number='X';")"
err "actes d'événements immuables (superutilisateur)" "ajout seul" "$(sup -c "UPDATE civil.event_acts SET act_number='X';" 2>&1)"
err "suppression d'un acte refusée" "ajout seul" "$(sup -c "DELETE FROM civil.event_acts;" 2>&1)"
err "le compte applicatif ne fabrique pas d'acte" "permission denied" "$(appu $ARR1P 0 $A1 "INSERT INTO civil.event_acts(event_id,kind,establishment_id,register_id,act_number,seq,content_encrypted,content_sha256,registered_by) VALUES (gen_random_uuid(),'MARRIAGE','$ARR1',gen_random_uuid(),'X',1,'\\x01',digest('x','sha256'),'$A1');")"
err "contenu chiffré non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $A1 "SELECT content_encrypted FROM civil.events;")"
eq "lecture du contenu avec motif valide" '\xdeadbeef' "$(appu $ARR1P 0 $A1 "SELECT civil.read_event_content('$M1','instruction');")"
err "lecture : motif inconnu refusé" "Motif de consultation non reconnu" "$(appu $ARR1P 0 $A1 "SELECT civil.read_event_content('$M1','curiosite');")"
err "lecture hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT civil.read_event_content('$M1','instruction');")"
eq "lecture journalisée avec son motif" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='civil.consult' AND resource='event' AND resource_id='$M1'")"
eq "autre arrondissement : 0 dossier, 0 acte" "0|0" "$(appu $ARR2P 0 $A2 "SELECT (SELECT count(*) FROM civil.events)||'|'||(SELECT count(*) FROM civil.event_acts);")"
NB=$(sup -c "SELECT count(*) FROM civil.event_acts WHERE kind='MARRIAGE'"); IDS=""
for i in 1 2 3 4 5 6; do IDS="$IDS $(full)"; done
for X in $IDS; do evst $A1 $X REGISTERED >/dev/null & done; wait
eq "6 inscriptions de mariage simultanées : 6 actes de plus" $((NB+6)) "$(sup -c "SELECT count(*) FROM civil.event_acts WHERE kind='MARRIAGE'")"
eq "numéros de mariage continus, sans doublon" t "$(sup -c "SELECT count(*)=count(DISTINCT act_number) AND max(seq)=count(*) FROM civil.event_acts WHERE kind='MARRIAGE' AND version=1 AND establishment_id='$ARR1'")"
echo "-- rectification d'un acte de mariage"
rq2() { appu $ARR1P 0 $1 "INSERT INTO civil.event_rectifications(act_id,establishment_id,reason_enc,new_content_encrypted,new_content_sha256) VALUES ('$ACTM','$ARR1','\\x01'::bytea,'\\xbeef'::bytea,digest('n$RANDOM','sha256')) RETURNING id;"; }
rd2() { appu $ARR1P 0 $1 "UPDATE civil.event_rectifications SET status='APPROVED'${3:+, decision_reference='$3'} WHERE id='$2';"; }
err "demande de rectification sans droit refusée" "pas le droit de demander" "$(rq2 $AUD)"
RE1=$(rq2 $AG1)
err "décision sans habilitation refusée" "habilitation légale" "$(rd2 $AG1 $RE1 'Jugement n°1')"
err "décision sans référence refusée" "référence de la décision" "$(rd2 $A1 $RE1)"
rd2 $A1 $RE1 'Jugement fictif n°7' >/dev/null
eq "2 versions, même numéro" "2|1" "$(sup -c "SELECT count(*)||'|'||count(DISTINCT act_number) FROM civil.event_acts WHERE event_id='$M1'")"
eq "version 1 intacte" t "$(sup -c "SELECT content_sha256 IS NOT NULL AND supersedes_id IS NULL FROM civil.event_acts WHERE id='$ACTM'")"
err "version déjà rectifiée : nouvelle demande refusée" "déjà été rectifiée" "$(rq2 $AG1)"
echo "-- mentions marginales"
ACTB=$(sup -c "SELECT id FROM civil.birth_acts WHERE declaration_id='$D1' AND version=1")
mention() { appu $ARR1P 0 $1 "SELECT civil.add_mention('$2','$3','\\x01'::bytea,'$4');"; }
SHA_B=$(sup -c "SELECT md5(string_agg(content_sha256::text, ',' ORDER BY id)) FROM civil.birth_acts")
echo "$(mention $A1 MARRIAGE $ACTM 'Jugement de divorce fictif')" | grep -Eq '^[0-9a-f-]{36}$' && eq "mention marginale sur un acte de mariage" ok ok || eq "mention" ok "?"
echo "$(mention $A1 BIRTH $ACTB 'Décision fictive n°8')" | grep -Eq '^[0-9a-f-]{36}$' && eq "mention marginale sur un acte de naissance" ok ok || eq "mention naissance" ok "?"
err "mention sans habilitation refusée" "habilitation légale" "$(mention $AG1 MARRIAGE $ACTM 'x')"
err "mention sans décision refusée" "référence de la décision" "$(mention $A1 MARRIAGE $ACTM '  ')"
err "mention sur un acte inconnu refusée" "introuvable" "$(mention $A1 MARRIAGE $(uid) 'x')"
err "type d'acte incohérent refusé" "introuvable" "$(mention $A1 DEATH $ACTM 'x')"
err "mention hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT civil.add_mention('MARRIAGE','$ACTM','\\x01','x');")"
err "mention immuable" "ajout seul" "$(sup -c "UPDATE civil.marginal_mentions SET decision_reference='x';" 2>&1)"
eq "les actes de naissance sont inchangés par les mentions" "$SHA_B" "$(sup -c "SELECT md5(string_agg(content_sha256::text, ',' ORDER BY id)) FROM civil.birth_acts")"
echo "-- règles juridiques : le moteur applique dès qu'une valeur est renseignée"
sup -c "INSERT INTO cfg.legal_rules(code,version,valid_from,value,legal_reference) VALUES ('marriage.minimum_age_years',2,current_date,'{\"years\":18}','Règle de test (fictive)'),('marriage.banns_days',2,current_date,'{\"days\":10}','Règle de test (fictive)'),('death.declaration_deadline',2,current_date,'{\"days\":7}','Règle de test (fictive)');"
err "âge minimum renseigné : mariage de mineur refusé" "Âge minimum" "$(ev $AG1 MARRIAGE "current_date + 30" "$MINOR" "$ADULT_B")"
err "délai de publication des bans renseigné : trop proche refusé" "bans" "$(ev $AG1 MARRIAGE "current_date + 5" "$ADULT_A" "$ADULT_B")"
echo "$(ev $AG1 MARRIAGE "current_date + 30" "$ADULT_A" "$ADULT_B")" | grep -Eq '^[0-9a-f-]{36}$' && eq "mariage conforme accepté" ok ok || eq "mariage conforme" ok "?"
DEC2=$(ev $AG1 DEATH "current_date - 20"); eq "décès : échéance et retard calculés par la règle" "t|7" "$(sup -c "SELECT late||'|'||(deadline_due - event_date) FROM civil.events WHERE id='$DEC2'" | sed 's/^true/t/')"

echo "== T33 dossiers citoyens (finalité limitée)"
cz() { appu $ARR1P 0 $1 "INSERT INTO civil.citizens(establishment_id,name_hash,national_id_hash,birth_date,content_encrypted,content_sha256) VALUES ('$ARR1',digest('n$2','sha256'),digest('id$2','sha256'),DATE '1990-01-01','\\x01',digest('c$2','sha256')) RETURNING id;"; }
fc() { appu $ARR1P 0 $1 "SELECT count(*) FROM civil.find_citizen(${2:-NULL},${3:-NULL},'${4:-verification_authenticite}');"; }
err "création sans droit refusée" "pas le droit de créer un dossier citoyen" "$(cz $AUD 1)"
CZ1=$(cz $AG1 1); cz $AG1 2 >/dev/null
err "contenu du dossier non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT content_encrypted FROM civil.citizens;")"
eq "recherche exacte par empreinte du nom" 1 "$(fc $AG1 "digest('n1','sha256')")"
eq "recherche par empreinte du numéro national" 1 "$(fc $AG1 NULL "digest('id2','sha256')")"
eq "aucun résultat pour une empreinte inconnue" 0 "$(fc $AG1 "digest('inconnu','sha256')")"
err "recherche sans critère refusée" "Critère de recherche obligatoire" "$(fc $AG1)"
err "recherche : motif inconnu refusé" "Motif de consultation non reconnu" "$(fc $AG1 "digest('n1','sha256')" NULL curiosite)"
err "recherche sans droit refusée" "pas le droit de rechercher" "$(fc $AUD "digest('n1','sha256')")"
eq "autre arrondissement : recherche vide" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM civil.find_citizen(digest('n1','sha256'),NULL,'verification_authenticite');")"
eq "chaque recherche aboutie est journalisée avec son motif (4 ; les refus ne sont pas des consultations)" 4 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='civil.citizen_search' AND motive IS NOT NULL")"
eq "la lecture du contenu est journalisée" 1 "$(appu $ARR1P 0 $AG1 "SELECT length(civil.read_citizen_content('$CZ1','instruction'));" >/dev/null; sup -c "SELECT count(*) FROM audit.logs WHERE action='civil.consult' AND resource='citizen'")"
appu $ARR1P 0 $AG1 "UPDATE civil.citizens SET status='ARCHIVED' WHERE id='$CZ1';" >/dev/null; eq "mise à jour tracée (version)" 2 "$(sup -c "SELECT version FROM civil.citizens WHERE id='$CZ1'")"
err "un dossier citoyen ne se supprime pas" "permission denied" "$(appu $ARR1P 0 $AG1 "DELETE FROM civil.citizens;")"

echo "== T34 archives numérisées"
dk() { appu $ARR1P 0 $1 "INSERT INTO arch.documents(establishment_id,register_kind,register_year,title,storage_key,file_sha256,size_bytes,mime,page_count) VALUES ('$ARR1','BIRTH',1987,'Registre des naissances 1987 (fictif)','archives/arr1/${2:-1987}/reg-$RANDOM$RANDOM','\\x$(printf 'cd%.0s' $(seq 1 32))',123456,'${3:-application/pdf}',120) RETURNING id;"; }
err "ajout sans droit refusé" "pas le droit d'ajouter une archive" "$(dk $AG1)"
DK1=$(dk $ARC); eq "nouvelle archive : analyse antivirus en attente, rétention non définie" "PENDING|t" "$(sup -c "SELECT av_status||'|'||(retention_until IS NULL) FROM arch.documents WHERE id='$DK1'" | sed 's/true/t/')"
err "type de fichier non autorisé refusé" "check constraint" "$(dk $ARC 1987 application/x-msdownload)"
err "clé de stockage invalide refusée" "check constraint" "$(appu $ARR1P 0 $ARC "INSERT INTO arch.documents(establishment_id,register_kind,register_year,title,storage_key,file_sha256,size_bytes,mime) VALUES ('$ARR1','BIRTH',1987,'x','../../etc/passwd','\\x$(printf 'cd%.0s' $(seq 1 32))',1,'application/pdf');")"
err "téléchargement avant analyse refusé" "analyse antivirus" "$(appu $ARR1P 0 $ARC "SELECT arch.request_download('$DK1','instruction');")"
err "résultat d'analyse sans droit refusé" "pas le droit de déclarer" "$(appu $ARR1P 0 $AG1 "SELECT arch.set_av_result('$DK1','CLEAN');")"
err "résultat inconnu refusé" "Résultat d'analyse inconnu" "$(appu $ARR1P 0 $ARC "SELECT arch.set_av_result('$DK1','OK');")"
appu $ARR1P 0 $ARC "SELECT arch.set_av_result('$DK1','CLEAN');" >/dev/null; eq "fichier sain" CLEAN "$(sup -c "SELECT av_status FROM arch.documents WHERE id='$DK1'")"
err "double analyse refusée" "déjà été analysé" "$(appu $ARR1P 0 $ARC "SELECT arch.set_av_result('$DK1','CLEAN');")"
DK2=$(dk $ARC 1988); appu $ARR1P 0 $ARC "SELECT arch.set_av_result('$DK2','INFECTED');" >/dev/null
eq "fichier infecté : alerte journalisée" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='arch.infected_file'")"
err "fichier infecté : téléchargement refusé" "analyse antivirus" "$(appu $ARR1P 0 $ARC "SELECT arch.request_download('$DK2','instruction');")"
echo "$(appu $ARR1P 0 $ARC "SELECT arch.request_download('$DK1','instruction');")" | grep -Eq '^archives/arr1/1987/reg-' && eq "téléchargement d'un fichier sain avec motif" ok ok || eq "téléchargement" ok "?"
err "téléchargement sans droit refusé" "pas le droit de consulter les archives" "$(appu $ARR1P 0 $AG1 "SELECT arch.request_download('$DK1','instruction');")"
err "téléchargement hors périmètre refusé" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT arch.request_download('$DK1','instruction');")"
err "téléchargement : motif inconnu refusé" "Motif de consultation non reconnu" "$(appu $ARR1P 0 $ARC "SELECT arch.request_download('$DK1','curiosite');")"
eq "consultation d'archive journalisée" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='arch.consult'")"
err "original immuable (compte applicatif)" "permission denied" "$(appu $ARR1P 0 $ARC "UPDATE arch.documents SET title='x';")"
err "original immuable (superutilisateur)" "immuable" "$(sup -c "UPDATE arch.documents SET title='x';" 2>&1)"
err "un original ne se supprime pas" "ne se suppriment pas" "$(sup -c "DELETE FROM arch.documents;" 2>&1)"
appu gabon 1 $SA "INSERT INTO iam.user_permissions(user_id,permission_code,establishment_id) VALUES ('$A1','archives.manage','$ARR1');" >/dev/null
err "élimination : durée de conservation non définie => jamais" "pas écoulée" "$(appu $ARR1P 0 $A1 "SELECT arch.eliminate('$DK1');")"
sup -c "INSERT INTO cfg.legal_rules(code,version,valid_from,value,legal_reference) VALUES ('archive.retention_years',2,current_date,'{\"years\":1}','Règle de test (fictive)');"
DK3=$(dk $ARC 1990); eq "durée de conservation appliquée à l'ajout (1 an)" t "$(sup -c "SELECT retention_until = current_date + interval '1 year' FROM arch.documents WHERE id='$DK3'")"
err "élimination avant l'échéance refusée" "pas écoulée" "$(appu $ARR1P 0 $A1 "SELECT arch.eliminate('$DK3');")"
sup -c "SET session_replication_role = replica; UPDATE arch.documents SET retention_until = current_date - 1 WHERE id='$DK3';"
err "élimination sans habilitation légale refusée" "habilitation légale" "$(appu $ARR1P 0 $ARC "SELECT arch.eliminate('$DK3');")"
echo "$(appu $ARR1P 0 $A1 "SELECT arch.eliminate('$DK3');")" | grep -Eq '^archives/arr1/1990/' && eq "élimination après échéance, par un agent habilité" ok ok || eq "élimination" ok "?"
err "archive éliminée : plus de téléchargement" "analyse antivirus\|éliminée" "$(appu $ARR1P 0 $ARC "SELECT arch.request_download('$DK3','instruction');")"
echo "-- OCR : suggestions, jamais appliquées automatiquement (RG9)"
HASH_ACTS=$(sup -c "SELECT md5(string_agg(content_sha256::text, ',' ORDER BY id)) FROM civil.birth_acts")
SG1=$(appu $ARR1P 0 $ARC "SELECT arch.add_suggestion('$DK1', 3, '\\x01'::bytea, 'NAI-ARR1-1987-000042', 0.87);"); SG2=$(appu $ARR1P 0 $ARC "SELECT arch.add_suggestion('$DK1', 4, '\\x01'::bytea, NULL, 0.40);")
eq "suggestion enregistrée, en attente de validation humaine" SUGGESTED "$(sup -c "SELECT status FROM arch.ocr_suggestions WHERE id='$SG1'")"
eq "aucune entrée d'index sans décision humaine" 0 "$(sup -c "SELECT count(*) FROM arch.index_entries")"
err "le compte applicatif ne valide pas une suggestion directement" "permission denied" "$(appu $ARR1P 0 $ARC "UPDATE arch.ocr_suggestions SET status='ACCEPTED';")"
err "texte reconnu non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $ARC "SELECT text_enc FROM arch.ocr_suggestions;")"
err "validation sans droit refusée" "pas le droit de valider" "$(appu $ARR1P 0 $AG1 "SELECT arch.review_suggestion('$SG1', true);")"
err "suggestion sans numéro d'acte : acceptation refusée" "Aucun numéro d'acte" "$(appu $ARR1P 0 $ARC "SELECT arch.review_suggestion('$SG2', true);")"
appu $ARR1P 0 $ARC "SELECT arch.review_suggestion('$SG1', true);" >/dev/null
eq "validation humaine : entrée d'index créée" "1|NAI-ARR1-1987-000042" "$(sup -c "SELECT count(*)||'|'||max(act_number) FROM arch.index_entries")"
err "suggestion déjà traitée" "déjà traitée" "$(appu $ARR1P 0 $ARC "SELECT arch.review_suggestion('$SG1', false);")"
appu $ARR1P 0 $ARC "SELECT arch.review_suggestion('$SG2', false);" >/dev/null; eq "rejet humain" REJECTED "$(sup -c "SELECT status FROM arch.ocr_suggestions WHERE id='$SG2'")"
eq "l'OCR n'a modifié AUCUN acte" "$HASH_ACTS" "$(sup -c "SELECT md5(string_agg(content_sha256::text, ',' ORDER BY id)) FROM civil.birth_acts")"
err "entrées d'index immuables" "ajout seul" "$(sup -c "UPDATE arch.index_entries SET page=9;" 2>&1)"
eq "autre arrondissement : 0 archive" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM arch.documents;")"

echo "== T36 réclamations et courriers"
cmp() { appu $ARR1P 0 $1 "INSERT INTO mun.complaints(establishment_id,category,status,body_enc) VALUES ('$ARR1','${2:-VOIRIE}','CLOSED','\\x01') RETURNING id;"; }
cst() { appu $ARR1P 0 $1 "UPDATE mun.complaints SET status='$3'${4:+, assigned_to='$4'}${5:+, resolution_enc = digest('r$RANDOM','sha256')} WHERE id='$2';"; }
cs() { sup -c "SELECT status FROM mun.complaints WHERE id='$1'"; }
err "création sans droit refusée" "pas le droit de gérer les réclamations" "$(cmp $AUD)"
C1=$(cmp $AG1); eq "l'état initial est imposé par la base (RECEIVED)" RECEIVED "$(cs $C1)"
echo "$(sup -c "SELECT reference FROM mun.complaints WHERE id='$C1'")" | grep -Eq '^C-ARR1-[0-9]{4}-000001$' && eq "numéro de réclamation C-ARR1-AAAA-000001" ok ok || eq "numéro de réclamation" ok "?"
eq "échéance non définie (règle non renseignée)" t "$(sup -c "SELECT due_on IS NULL FROM mun.complaints WHERE id='$C1'")"
err "affectation sans agent refusée" "Désignez un agent" "$(cst $AG1 $C1 ASSIGNED)"
err "affectation à un agent sans droit refusée" "Désignez un agent" "$(cst $AG1 $C1 ASSIGNED $AUD)"
cst $AG1 $C1 ASSIGNED $AG2 >/dev/null; eq "affectation" ASSIGNED "$(cs $C1)"
err "seul l'agent désigné prend en charge" "Seul l'agent désigné" "$(cst $ADM1 $C1 IN_PROGRESS)"
cst $AG2 $C1 IN_PROGRESS >/dev/null; eq "prise en charge" IN_PROGRESS "$(cs $C1)"
err "résolution sans réponse refusée" "réponse apportée est obligatoire" "$(cst $AG2 $C1 RESOLVED)"
err "seul l'agent désigné résout" "Seul l'agent désigné" "$(cst $AG1 $C1 RESOLVED '' 1)"
cst $AG2 $C1 RESOLVED '' 1 >/dev/null; eq "résolution" RESOLVED "$(cs $C1)"
err "séparation : celui qui a résolu ne clôture pas" "Séparation des tâches" "$(cst $AG2 $C1 CLOSED)"
cst $ADM1 $C1 CLOSED >/dev/null; eq "clôture par une autre personne" CLOSED "$(cs $C1)"
err "réclamation close : plus de modification" "close" "$(cst $ADM1 $C1 RECEIVED)"
err "saut d'état interdit" "interdit" "$(C=$(cmp $AG1); cst $AG1 $C IN_PROGRESS)"
C3=$(cmp $AG1 DECHETS); err "rejet sans motif refusé" "motif est obligatoire" "$(cst $AG1 $C3 REJECTED)"
cst $AG1 $C3 REJECTED '' 1 >/dev/null; eq "rejet motivé" REJECTED "$(cs $C3)"
eq "historique complet de la première réclamation (5 états)" 5 "$(sup -c "SELECT count(*) FROM mun.complaint_history WHERE complaint_id='$C1'")"
err "historique immuable" "ajout seul" "$(sup -c "UPDATE mun.complaint_history SET to_status='X';" 2>&1)"
err "corps de la réclamation non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT body_enc FROM mun.complaints;")"
eq "autre arrondissement : 0 réclamation" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM mun.complaints;")"
sup -c "INSERT INTO cfg.legal_rules(code,version,valid_from,value,legal_reference) VALUES ('complaint.response_days',2,current_date,'{\"days\":10}','Règle de test (fictive)');"
C4=$(cmp $AG1); eq "délai de réponse appliqué (10 jours)" 10 "$(sup -c "SELECT due_on - current_date FROM mun.complaints WHERE id='$C4'")"
sup -c "SET session_replication_role = replica; UPDATE mun.complaints SET due_on = current_date - 3 WHERE id='$C4';"
eq "réclamation en retard détectée" "1" "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.overdue_complaints() WHERE r_id='$C4';")"
eq "les réclamations closes ne sont pas en retard" 0 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM mun.overdue_complaints() WHERE r_id='$C1';")"
mail() { appu $ARR1P 0 $1 "INSERT INTO mun.mail(direction,establishment_id,status,subject_enc,correspondent_enc) VALUES ('$2','$ARR1','ARCHIVED','\\x01','\\x02') RETURNING id;"; }
mst() { appu $ARR1P 0 $1 "UPDATE mun.mail SET status='$3'${4:+, routed_to='$4'} WHERE id='$2';"; }
err "courrier sans droit refusé" "pas le droit de gérer le courrier" "$(mail $AUD IN)"
ML1=$(mail $AG1 IN); ML2=$(mail $AG1 OUT)
eq "numérotation des courriers entrants et sortants" "CI-ARR1|CO-ARR1" "$(sup -c "SELECT left(reference,7) FROM mun.mail WHERE id='$ML1'")|$(sup -c "SELECT left(reference,7) FROM mun.mail WHERE id='$ML2'")"
eq "l'état initial est imposé (REGISTERED)" REGISTERED "$(sup -c "SELECT status FROM mun.mail WHERE id='$ML1'")"
err "transmission sans service destinataire refusée" "service destinataire" "$(mst $AG1 $ML1 ROUTED)"
mst $AG1 $ML1 ROUTED "Service technique" >/dev/null; mst $AG1 $ML1 ANSWERED >/dev/null; mst $AG1 $ML1 ARCHIVED >/dev/null
eq "courrier entrant : transmis, répondu, archivé" ARCHIVED "$(sup -c "SELECT status FROM mun.mail WHERE id='$ML1'")"
mst $AG1 $ML2 ROUTED "Secrétariat" >/dev/null; err "un courrier sortant n'est pas « répondu »" "interdit" "$(mst $AG1 $ML2 ANSWERED)"
err "objet du courrier non lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT subject_enc FROM mun.mail;")"
eq "autre arrondissement : 0 courrier" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM mun.mail;")"
