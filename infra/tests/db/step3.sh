# Étape 3 : documents, délivrance, signature, vérification publique. Chargé après step2.sh (utilise ses variables).
mk_user ag2 $ARR1P AGENT_ADMIN; AG2=$(id ag2)
ACT2=$(sup -c "SELECT id FROM civil.birth_acts WHERE declaration_id='$D1' AND version=2")
dreq() { appu $ARR1P 0 $1 "INSERT INTO doc.requests(establishment_id,type_code,act_id,details_enc) VALUES ('$ARR1','$2',${3:-NULL},'\\x01'::bytea) RETURNING id;"; }
dst() { appu $ARR1P 0 $1 "UPDATE doc.requests SET status='$3'${4:+, reason_enc = digest('r$RANDOM$2','sha256')}${5:+, issued_sha256 = digest('$5','sha256')} WHERE id='$2';"; }
rstat() { sup -c "SELECT status FROM doc.requests WHERE id='$1'"; }

echo "== T16 catalogue et gratuité du premier extrait (J13)"
eq "catalogue lisible" 3 "$(app - 0 "SELECT count(*) FROM doc.types;")"
sup -c "UPDATE doc.types SET fee_xaf = 500 WHERE code IN ('EXTRAIT_NAISSANCE_PREMIER','COPIE_INTEGRALE_NAISSANCE');"
eq "premier extrait gratuit même si un tarif est saisi (règle juridique)" 0 "$(app - 0 "SELECT doc.fee_due('EXTRAIT_NAISSANCE_PREMIER');")"
eq "autre document : tarif applicable" 500 "$(app - 0 "SELECT doc.fee_due('COPIE_INTEGRALE_NAISSANCE');")"

echo "== T17 demande, instruction, délivrance"
R1=$(dreq $AG1 EXTRAIT_NAISSANCE_PREMIER "'$ACT2'")
echo "$(sup -c "SELECT reference FROM doc.requests WHERE id='$R1'")" | grep -Eq '^R-ARR1-[0-9]{4}-000001$' && eq "numéro de demande R-ARR1-AAAA-000001" ok ok || eq "numéro de demande" ok "$(sup -c "SELECT reference FROM doc.requests WHERE id='$R1'")"
err "acte remplacé : demande refusée" "remplacé" "$(dreq $AG1 EXTRAIT_NAISSANCE_PREMIER "'$ACT1'")"
err "document sur acte sans acte indiqué refusé" "indiquez l'acte" "$(dreq $AG1 COPIE_INTEGRALE_NAISSANCE)"
err "document hors acte avec un acte refusé" "ne porte pas sur un acte" "$(dreq $AG1 CERTIFICAT_RESIDENCE "'$ACT2'")"
err "type inconnu refusé" "Type de document inconnu" "$(dreq $AG1 INEXISTANT)"
err "création sans droit refusée" "pas le droit de créer" "$(dreq $AUD CERTIFICAT_RESIDENCE)"
err "demande dans un autre établissement refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "INSERT INTO doc.requests(establishment_id,type_code,details_enc) VALUES ('$ARR1','CERTIFICAT_RESIDENCE','\\x01');")"
err "séparation : l'auteur n'instruit pas sa demande" "Séparation des tâches" "$(dst $AG1 $R1 IN_REVIEW)"
err "sans droit d'instruction refusé" "pas le droit d'instruire" "$(dst $AUD $R1 IN_REVIEW)"
dst $AG2 $R1 IN_REVIEW >/dev/null; eq "mise en instruction" IN_REVIEW "$(rstat $R1)"
err "saut d'état interdit (IN_REVIEW -> ISSUED)" "interdit" "$(dst $A1 $R1 ISSUED '' x1)"
dst $AG2 $R1 APPROVED >/dev/null; eq "approbation de la demande" APPROVED "$(rstat $R1)"
err "délivrance sans droit refusée" "pas le droit de délivrer" "$(dst $AG2 $R1 ISSUED '' x1)"
err "délivrance sans empreinte refusée" "empreinte du document" "$(dst $A1 $R1 ISSUED)"
dst $A1 $R1 ISSUED '' doc1 >/dev/null; eq "document délivré" ISSUED "$(rstat $R1)"
I1=$(sup -c "SELECT id FROM doc.issued WHERE request_id='$R1'")
echo "$(sup -c "SELECT document_number FROM doc.issued WHERE id='$I1'")" | grep -Eq '^DOC-ARR1-[0-9]{4}-000001$' && eq "numéro de document DOC-ARR1-AAAA-000001" ok ok || eq "numéro de document" ok "?"
echo "$(sup -c "SELECT verification_code FROM doc.issued WHERE id='$I1'")" | grep -Eq '^[A-F0-9]{20}$' && eq "code de vérification de 80 bits" ok ok || eq "code de vérification" ok "?"
eq "empreinte du document conservée" t "$(sup -c "SELECT content_sha256=digest('doc1','sha256') FROM doc.issued WHERE id='$I1'")"
err "demande délivrée : close" "close" "$(dst $A1 $R1 APPROVED)"
R2=$(dreq $AG1 CERTIFICAT_RESIDENCE)
err "rejet sans motif refusé" "motif est obligatoire" "$(dst $AG2 $R2 REJECTED)"
dst $AG2 $R2 REJECTED x >/dev/null; eq "rejet motivé" REJECTED "$(rstat $R2)"
err "document délivré immuable (superutilisateur)" "ajout seul" "$(sup -c "UPDATE doc.issued SET document_number='X';" 2>&1)"
err "document délivré : suppression refusée" "ajout seul" "$(sup -c "DELETE FROM doc.issued;" 2>&1)"
err "le compte applicatif ne peut pas fabriquer un document" "permission denied" "$(appu $ARR1P 0 $A1 "INSERT INTO doc.issued(request_id,establishment_id,type_code,document_number,verification_code,content_sha256,issued_by) VALUES (gen_random_uuid(),'$ARR1','CERTIFICAT_RESIDENCE','X','AAAAAAAAAAAAAAAAAAAA',digest('x','sha256'),'$A1');")"
err "détails de la demande non lisibles par SELECT" "permission denied" "$(appu $ARR1P 0 $AG1 "SELECT details_enc FROM doc.requests;")"
eq "autre arrondissement : 0 demande" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM doc.requests;")"
eq "autre arrondissement : 0 document délivré" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM doc.issued;")"

echo "== T18 signature : droit légal et séparation des tâches"
CODE=$(sup -c "SELECT verification_code FROM doc.issued WHERE id='$I1'")
eq "avant signature : non signé, non authentique" "false|NON_SIGNE" "$(app - 0 "SELECT authentic||'|'||status FROM doc.verify('$CODE');")"
err "signature sans droit refusée" "habilitation légale" "$(appu $ARR1P 0 $AG2 "SELECT doc.sign('$I1','SIMULATED','ref');")"
err "officier sans habilitation refusé" "habilitation légale" "$(appu $ARR1P 0 $O3 "SELECT doc.sign('$I1','SIMULATED','ref');")"
err "séparation : celui qui a délivré ne signe pas" "Séparation des tâches" "$(appu $ARR1P 0 $A1 "SELECT doc.sign('$I1','SIMULATED','ref');")"
err "signature hors périmètre refusée" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT doc.sign('$I1','SIMULATED','ref');")"
err "fournisseur de signature vide refusé" "check constraint" "$(appu $ARR1P 0 $O2 "SELECT doc.sign('$I1','  ','ref');")"
S1=$(appu $ARR1P 0 $O2 "SELECT doc.sign('$I1','SIMULATED','sig-ref-1');"); echo "$S1" | grep -Eq '^[0-9a-f-]{36}$' && eq "signature par l'officier habilité distinct" ok ok || eq "signature" ok "$S1"
err "double signature refusée" "déjà signé" "$(appu $ARR1P 0 $O2 "SELECT doc.sign('$I1','SIMULATED','sig-ref-2');")"
err "signature immuable" "ajout seul" "$(sup -c "UPDATE doc.signatures SET provider='X';" 2>&1)"
eq "signature journalisée" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='doc.signed'")"
# approbateur = signataire
appu $ARR1P 0 $A1 "INSERT INTO iam.user_permissions(user_id,permission_code,establishment_id) VALUES ('$O2','documents.requests.review','$ARR1');" >/dev/null
R3=$(dreq $AG1 CERTIFICAT_RESIDENCE); dst $O2 $R3 IN_REVIEW >/dev/null; dst $O2 $R3 APPROVED >/dev/null; dst $A1 $R3 ISSUED '' doc3 >/dev/null
I3=$(sup -c "SELECT id FROM doc.issued WHERE request_id='$R3'")
err "séparation : l'approbateur ne signe pas" "Séparation des tâches" "$(appu $ARR1P 0 $O2 "SELECT doc.sign('$I3','SIMULATED','ref');")"

echo "== T19 vérification publique (sans connexion, sans donnée personnelle)"
eq "document signé : authentique et valide" "true|VALIDE" "$(app - 0 "SELECT authentic||'|'||status FROM doc.verify('$CODE');")"
eq "code en minuscules accepté" "true|VALIDE" "$(app - 0 "SELECT authentic||'|'||status FROM doc.verify(lower('$CODE'));")"
eq "code inconnu : INCONNU, non authentique" "false|INCONNU" "$(app - 0 "SELECT authentic||'|'||status FROM doc.verify('00000000000000000000');")"
eq "code absent : INCONNU (pas d'erreur)" "false|INCONNU" "$(app - 0 "SELECT authentic||'|'||status FROM doc.verify(NULL);")"
OUT=$(app - 0 "SELECT * FROM doc.verify('$CODE');")
echo "$OUT" | grep -Eqi 'enfant|fictive|example|@' && eq "aucune donnée personnelle dans la vérification" ok "FUITE: $OUT" || eq "aucune donnée personnelle dans la vérification" ok ok
eq "la vérification ne donne pas accès aux tables" 0 "$(app - 0 "SELECT count(*) FROM doc.issued;")"
eq "document non signé : non authentique" "false|NON_SIGNE" "$(app - 0 "SELECT authentic||'|'||status FROM doc.verify('$(sup -c "SELECT verification_code FROM doc.issued WHERE id='$I3'")');")"
R4=$(appu $ARR1P 0 $AG1 "INSERT INTO civil.rectifications(act_id,establishment_id,reason_enc,new_content_encrypted,new_content_sha256) VALUES ('$ACT2','$ARR1','\\x01'::bytea,'\\xbeef01'::bytea,digest('n3','sha256')) RETURNING id;")
rd $A1 $R4 'Jugement fictif n°9' >/dev/null
eq "acte rectifié depuis : le document devient REMPLACE" "false|REMPLACE" "$(app - 0 "SELECT authentic||'|'||status FROM doc.verify('$CODE');")"
err "nouvelle demande sur un acte remplacé refusée" "remplacé" "$(dreq $AG1 EXTRAIT_NAISSANCE_PREMIER "'$ACT2'")"
