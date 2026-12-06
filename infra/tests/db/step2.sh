# Étape 2 : état civil — naissances. Chargé par run.sh (utilise ses fonctions : sup, app, appu, eq, err, mk_user).
ARR1P=gabon.estuaire.libreville.arr1; ARR2P=gabon.estuaire.libreville.arr2
mk_user ag1 $ARR1P AGENT_ADMIN; mk_user o2 $ARR1P OFFICIER_EC; mk_user o3 $ARR1P OFFICIER_EC; mk_user aud $ARR1P AUDITEUR
id() { sup -c "SELECT id FROM iam.users WHERE email='$1@example.invalid'"; }
AG1=$(id ag1); O2=$(id o2); O3=$(id o3); AUD=$(id aud); A1=$(id a1); A2=$(id a2)
ARR1=$(sup -c "SELECT id FROM est.establishments WHERE code='arr1'")
appu $ARR1P 0 $O2 "INSERT INTO iam.legal_habilitations(user_id,establishment_id,kind,decision_reference,valid_from) VALUES ('$O2','$ARR1','OFFICIER_ETAT_CIVIL','Arrêté fictif n°3',now()-interval '1 day');" >/dev/null
mkbirth() { appu $ARR1P 0 $1 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256,dup_hash) VALUES ('$ARR1','DRAFT','COUNTER',1,current_date - $2,'\\xdeadbeef'::bytea,digest('c$3','sha256'),digest('d$3','sha256')) RETURNING id;"; }
st() { appu $ARR1P 0 $1 "UPDATE civil.birth_declarations SET status='$3'${4:+, status_reason_enc = digest('r$RANDOM$2','sha256')} WHERE id='$2';"; }
status_of() { sup -c "SELECT status FROM civil.birth_declarations WHERE id='$1'"; }

echo "== T10 moteur de règles juridiques versionné"
eq "délai communes lu depuis la règle" 14 "$(app - 0 "SELECT cfg.rule('birth.declaration_deadline')->>'commune_days';")"
eq "avant l'entrée en vigueur : aucune règle" "" "$(app - 0 "SELECT cfg.rule('birth.declaration_deadline', DATE '2021-01-01');")"
sup -c "INSERT INTO cfg.legal_rules(code,version,valid_from,value,legal_reference) VALUES ('birth.declaration_deadline',2,DATE '2030-01-01','{\"commune_days\":10,\"other_days\":30,\"commune_types\":[\"COMMUNE\"]}','Règle de test (fictive)');"
eq "nouvelle version applicable à sa date" 10 "$(app - 0 "SELECT cfg.rule('birth.declaration_deadline', DATE '2030-06-01')->>'commune_days';")"
eq "l'ancienne version reste applicable avant" 14 "$(app - 0 "SELECT cfg.rule('birth.declaration_deadline')->>'commune_days';")"
err "le compte applicatif ne peut pas écrire une règle" "permission denied" "$(app gabon 0 "INSERT INTO cfg.legal_rules(code,version,valid_from,value,legal_reference) VALUES ('x',1,current_date,'{}','x');")"
err "une règle publiée ne se modifie pas (même superutilisateur)" "ajout seul" "$(sup -c "UPDATE cfg.legal_rules SET value='{}';" 2>&1)"
err "une règle sans texte de loi est refusée" "check constraint" "$(sup -c "INSERT INTO cfg.legal_rules(code,version,valid_from,value,legal_reference) VALUES ('y',1,current_date,'{}','  ');" 2>&1)"
eq "aucune règle initiale n'est présentée comme validée juridiquement" 0 "$(sup -c "SELECT count(*) FROM cfg.legal_rules WHERE validation_status='VALIDEE'")"

echo "== T11 création d'une déclaration (numéro de dossier, délai légal)"
D1=$(mkbirth $AG1 20 1); D2=$(mkbirth $AG1 5 2)
echo "$(sup -c "SELECT reference FROM civil.birth_declarations WHERE id='$D1'")" | grep -Eq '^D-ARR1-[0-9]{4}-000001$' && eq "numéro de dossier D-ARR1-AAAA-000001" ok ok || eq "numéro de dossier" ok "$(sup -c "SELECT reference FROM civil.birth_declarations WHERE id='$D1'")"
eq "numéro de dossier suivant" 000002 "$(sup -c "SELECT right(reference,6) FROM civil.birth_declarations WHERE id='$D2'")"
eq "naissance déclarée à 20 jours : en retard (délai 14 j)" t "$(sup -c "SELECT late FROM civil.birth_declarations WHERE id='$D1'")"
eq "naissance à 5 jours : dans les délais" f "$(sup -c "SELECT late FROM civil.birth_declarations WHERE id='$D2'")"
eq "échéance = naissance + 14 jours (règle versionnée)" 14 "$(sup -c "SELECT deadline_due - birth_date FROM civil.birth_declarations WHERE id='$D2'")"
err "création sans droit refusée" "pas le droit de créer" "$(appu $ARR1P 0 $AUD "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256) VALUES ('$ARR1','DRAFT','COUNTER',1,current_date,'\\x01',digest('z','sha256'));")"
err "création directement approuvée refusée" "démarre en brouillon" "$(appu $ARR1P 0 $AG1 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256) VALUES ('$ARR1','APPROVED','COUNTER',1,current_date,'\\x01',digest('z','sha256'));")"
err "date de déclaration future refusée" "futur" "$(appu $ARR1P 0 $AG1 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,declared_on,content_encrypted,content_sha256) VALUES ('$ARR1','DRAFT','COUNTER',1,current_date,current_date+1,'\\x01',digest('z','sha256'));")"
err "sans utilisateur identifié : refusé" "non identifié" "$(app $ARR1P 0 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256) VALUES ('$ARR1','DRAFT','COUNTER',1,current_date,'\\x01',digest('z','sha256'));")"
err "création dans un autre établissement refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256) VALUES ('$ARR1','DRAFT','COUNTER',1,current_date,'\\x01',digest('z','sha256'));")"
eq "l'auteur est imposé par la base (non falsifiable)" $AG1 "$(appu $ARR1P 0 $AG1 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,created_by,content_encrypted,content_sha256) VALUES ('$ARR1','DRAFT','COUNTER',1,current_date,'$O2','\\x01',digest('z9','sha256')) RETURNING created_by;")"

echo "== T12 workflow, habilitation légale, séparation des tâches"
st $AG1 $D1 SUBMITTED >/dev/null; eq "brouillon -> soumis par l'auteur" SUBMITTED "$(status_of $D1)"
err "utilisateur sans droit d'instruction refusé" "pas le droit d'instruire" "$(st $AUD $D1 UNDER_REVIEW)"
err "séparation : l'auteur ne peut pas instruire son propre dossier" "Séparation des tâches" "$(st $AG1 $D1 UNDER_REVIEW)"
err "saut d'état interdit (SUBMITTED -> APPROVED)" "interdit" "$(st $A1 $D1 APPROVED)"
st $A1 $D1 UNDER_REVIEW >/dev/null; eq "mise en instruction" UNDER_REVIEW "$(status_of $D1)"
err "contenu non modifiable en instruction" "modifiable qu'en brouillon" "$(appu $ARR1P 0 $AG1 "UPDATE civil.birth_declarations SET content_encrypted='\\x02'::bytea WHERE id='$D1';")"
err "officier SANS habilitation ne peut pas approuver" "habilitation légale" "$(st $O3 $D1 APPROVED)"
st $A1 $D1 APPROVED >/dev/null; eq "approbation par l'officier habilité" APPROVED "$(status_of $D1)"
eq "approbateur enregistré" $A1 "$(sup -c "SELECT approved_by FROM civil.birth_declarations WHERE id='$D1'")"
D4=$(mkbirth $O2 3 4); st $O2 $D4 SUBMITTED >/dev/null; st $A1 $D4 UNDER_REVIEW >/dev/null
err "séparation : l'auteur (officier habilité) ne peut pas approuver son dossier" "Séparation des tâches" "$(st $O2 $D4 APPROVED)"
st $A1 $D4 APPROVED >/dev/null
err "séparation : l'auteur ne peut pas inscrire son dossier" "Séparation des tâches" "$(st $O2 $D4 REGISTERED)"
st $A1 $D1 REGISTERED >/dev/null; eq "inscription au registre" REGISTERED "$(status_of $D1)"
A_NUM=$(sup -c "SELECT act_number FROM civil.birth_acts WHERE declaration_id='$D1'")
echo "$A_NUM" | grep -Eq '^NAI-ARR1-[0-9]{4}-000001$' && eq "acte créé avec numéro NAI-ARR1-AAAA-000001" ok ok || eq "numéro d'acte" ok "$A_NUM"
err "dossier inscrit : modification refusée" "clos" "$(st $A1 $D1 CANCELLED x)"
err "dossier inscrit : plus de modification de contenu" "clos" "$(appu $ARR1P 0 $AG1 "UPDATE civil.birth_declarations SET content_encrypted='\\x02'::bytea WHERE id='$D1';")"
# rejet motivé
st $AG1 $D2 SUBMITTED >/dev/null; st $A1 $D2 UNDER_REVIEW >/dev/null
err "rejet sans motif refusé" "motif est obligatoire" "$(st $A1 $D2 REJECTED)"
st $A1 $D2 REJECTED x >/dev/null; eq "rejet avec motif" REJECTED "$(status_of $D2)"
err "dossier rejeté : clos" "clos" "$(st $A1 $D2 SUBMITTED)"
# complément demandé
D5=$(mkbirth $AG1 4 5); st $AG1 $D5 SUBMITTED >/dev/null; st $A1 $D5 UNDER_REVIEW >/dev/null
err "demande de complément sans motif refusée" "motif est obligatoire" "$(st $A1 $D5 INCOMPLETE)"
st $A1 $D5 INCOMPLETE x >/dev/null
eq "complément : l'auteur peut corriger" 1 "$(appu $ARR1P 0 $AG1 "WITH u AS (UPDATE civil.birth_declarations SET content_encrypted='\\x03'::bytea, content_sha256=digest('c5b','sha256') WHERE id='$D5' RETURNING 1) SELECT count(*) FROM u;")"
st $AG1 $D5 SUBMITTED >/dev/null; eq "complément : nouvelle soumission" SUBMITTED "$(status_of $D5)"
# annulation d'un brouillon
D6=$(mkbirth $AG1 2 6); err "annulation sans motif refusée" "motif est obligatoire" "$(st $AG1 $D6 CANCELLED)"
st $AG1 $D6 CANCELLED x >/dev/null; eq "annulation motivée (historique conservé)" CANCELLED "$(status_of $D6)"
err "brouillon d'un autre auteur non modifiable" "Seul l'auteur" "$(D7=$(mkbirth $AG1 1 7); appu $ARR1P 0 $O2 "UPDATE civil.birth_declarations SET birth_date=current_date-1 WHERE id='$D7';")"
eq "chronologie du dossier D1 : 5 événements" 5 "$(sup -c "SELECT count(*) FROM civil.birth_events WHERE declaration_id='$D1'")"
err "événements immuables" "ajout seul" "$(sup -c "UPDATE civil.birth_events SET to_status='X';" 2>&1)"
echo "== T12b actes inscrits immuables"
err "UPDATE d'un acte refusé au compte applicatif" "permission denied" "$(appu $ARR1P 0 $A1 "UPDATE civil.birth_acts SET act_number='X';")"
err "DELETE d'un acte refusé au compte applicatif" "permission denied" "$(appu $ARR1P 0 $A1 "DELETE FROM civil.birth_acts;")"
err "UPDATE d'un acte refusé même au superutilisateur" "ajout seul" "$(sup -c "UPDATE civil.birth_acts SET act_number='X';" 2>&1)"
err "DELETE d'un acte refusé même au superutilisateur" "ajout seul" "$(sup -c "DELETE FROM civil.birth_acts;" 2>&1)"
err "TRUNCATE des actes refusé" "ajout seul" "$(sup -c "TRUNCATE civil.birth_acts CASCADE;" 2>&1)"
err "le compte applicatif ne peut pas fabriquer un acte" "permission denied" "$(appu $ARR1P 0 $A1 "INSERT INTO civil.birth_acts(declaration_id,establishment_id,register_id,act_number,seq,content_encrypted,content_sha256,registered_by) VALUES (gen_random_uuid(),'$ARR1',gen_random_uuid(),'X',1,'\\x01',digest('x','sha256'),'$A1');")"
err "le compte applicatif ne touche pas aux registres" "permission denied" "$(appu $ARR1P 0 $A1 "UPDATE civil.registers SET next_number=1;")"

echo "== T13 numérotation sous concurrence (RG6)"
IDS=""
for i in 1 2 3 4 5 6 7 8; do
  X=$(mkbirth $AG1 1 "9$i" | head -1); st $AG1 $X SUBMITTED >/dev/null
  appu $ARR1P 0 $A1 "UPDATE civil.birth_declarations SET status='UNDER_REVIEW' WHERE id='$X'; UPDATE civil.birth_declarations SET status='APPROVED' WHERE id='$X';" >/dev/null
  IDS="$IDS $X"
done
for X in $IDS; do st $A1 $X REGISTERED >/dev/null & done; wait
HL=$(for i in 1 2 3 4 5 6 7 8; do printf "digest('c9$i','sha256'),"; done | sed 's/,$//')
eq "8 inscriptions simultanées : 8 actes" 8 "$(sup -c "SELECT count(*) FROM civil.birth_acts a JOIN civil.birth_declarations d ON d.id=a.declaration_id WHERE d.content_sha256 IN ($HL)")"
eq "les 8 déclarations sont bien parvenues à l'inscription" 8 "$(sup -c "SELECT count(*) FROM civil.birth_declarations WHERE status='REGISTERED' AND content_sha256 IN ($HL)")"
eq "numéros d'acte tous distincts et continus (aucun trou, aucun doublon)" t "$(sup -c "SELECT count(*)=count(DISTINCT act_number) AND max(seq)=count(*) FROM civil.birth_acts WHERE version=1 AND establishment_id='$ARR1'")"
eq "numéros de dossier tous distincts" t "$(sup -c "SELECT count(*)=count(DISTINCT reference) FROM civil.birth_declarations")"

echo "== T14 isolation et lecture du contenu"
eq "autre arrondissement : 0 dossier" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM civil.birth_declarations;")"
eq "commune sans mode nominatif : 0 dossier" 0 "$(app gabon.estuaire.libreville 0 "SELECT count(*) FROM civil.birth_declarations;")"
eq "commune avec mode nominatif : voit les dossiers d'arr1" "$(sup -c "SELECT count(*) FROM civil.birth_declarations")" "$(app gabon.estuaire.libreville 1 "SELECT count(*) FROM civil.birth_declarations;")"
eq "autre province, même en mode nominatif : 0" 0 "$(app gabon.ogooue.port_gentil 1 "SELECT count(*) FROM civil.birth_declarations;")"
eq "autre arrondissement : 0 acte" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM civil.birth_acts;")"
err "le contenu chiffré n'est pas lisible par SELECT" "permission denied" "$(appu $ARR1P 0 $A1 "SELECT content_encrypted FROM civil.birth_declarations;")"
err "SELECT * refusé (colonnes sensibles)" "permission denied" "$(appu $ARR1P 0 $A1 "SELECT * FROM civil.birth_declarations;")"
eq "lecture du contenu avec motif valide" '\xdeadbeef' "$(appu $ARR1P 0 $A1 "SELECT civil.read_birth_content('$D1','instruction');")"
err "motif inconnu refusé" "Motif de consultation non reconnu" "$(appu $ARR1P 0 $A1 "SELECT civil.read_birth_content('$D1','curiosite');")"
err "lecture sans droit refusée (auditeur)" "pas le droit de consulter" "$(appu $ARR1P 0 $AUD "SELECT civil.read_birth_content('$D1','instruction');")"
err "lecture hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT civil.read_birth_content('$D1','instruction');")"
eq "chaque consultation réussie est journalisée avec son motif (RG7)" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='civil.consult' AND motive='instruction' AND resource_id='$D1'")"
eq "doublon potentiel détecté dans le périmètre (BF-03)" 1 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM civil.find_duplicates(digest('d1','sha256'));")"
eq "doublon invisible depuis un autre établissement" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM civil.find_duplicates(digest('d1','sha256'));")"
app $ARR1P 0 "INSERT INTO est.data_keys(establishment_id,version,wrapped_dek) VALUES ('$ARR1',1,'\\x01');" >/dev/null
eq "clé de données : visible dans son établissement" 1 "$(app $ARR1P 0 "SELECT count(*) FROM est.data_keys;")"
eq "clé de données : invisible ailleurs" 0 "$(app $ARR2P 0 "SELECT count(*) FROM est.data_keys;")"

echo "== T15 rectification = nouvelle version, ancienne conservée (RG2, J4)"
ACT1=$(sup -c "SELECT id FROM civil.birth_acts WHERE declaration_id='$D1' AND version=1")
rq() { appu $ARR1P 0 $1 "INSERT INTO civil.rectifications(act_id,establishment_id,reason_enc,new_content_encrypted,new_content_sha256) VALUES ('$ACT1','$ARR1','\\x01'::bytea,'\\xbeef'::bytea,digest('n$RANDOM','sha256')) RETURNING id;"; }
err "demande sans droit refusée" "pas le droit de demander" "$(rq $AUD)"
R1=$(rq $AG1); R2=$(rq $O2)
rd() { appu $ARR1P 0 $1 "UPDATE civil.rectifications SET status='APPROVED'${3:+, decision_reference='$3'} WHERE id='$2';"; }
err "décision sans habilitation refusée" "habilitation légale" "$(rd $AG1 $R1 'Jugement n°1')"
err "décision sans référence refusée" "référence de la décision" "$(rd $A1 $R1)"
err "séparation : le demandeur ne décide pas" "Séparation des tâches" "$(rd $O2 $R2 'Jugement n°2')"
rd $A1 $R1 'Jugement fictif n°1' >/dev/null
eq "2 versions de l'acte" 2 "$(sup -c "SELECT count(*) FROM civil.birth_acts WHERE declaration_id='$D1'")"
eq "numéro d'acte conservé" 1 "$(sup -c "SELECT count(DISTINCT act_number) FROM civil.birth_acts WHERE declaration_id='$D1'")"
eq "la version 2 remplace la version 1 (chaînage)" t "$(sup -c "SELECT supersedes_id='$ACT1' FROM civil.birth_acts WHERE declaration_id='$D1' AND version=2")"
eq "la version 1 est INTACTE (empreinte d'origine)" t "$(sup -c "SELECT content_sha256=digest('c1','sha256') FROM civil.birth_acts WHERE id='$ACT1'")"
eq "la vue « acte courant » donne la version 2" 2 "$(appu $ARR1P 0 $A1 "SELECT version FROM civil.current_birth_acts WHERE act_number='$A_NUM';")"
err "une version déjà rectifiée ne l'est pas deux fois" "déjà été rectifiée" "$(rq $AG1)"
err "demande devenue obsolète (version déjà rectifiée) : refusée" "déjà été rectifiée" "$(rd $A1 $R2 'Jugement n°3')"
err "demande déjà traitée : plus de nouvelle décision" "déjà traitée" "$(rd $A1 $R1 'Jugement n°4')"
