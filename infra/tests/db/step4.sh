# Étape 4 : appareils, synchronisation Offline-First. Chargé après step3.sh (utilise ses variables : AG1, O2, AUD, A2, ADM1, D4, ARR1, ARR1P, ARR2P).
uid() { cat /proc/sys/kernel/random/uuid; }
SHA=$(printf 'ab%.0s' $(seq 1 32)); CB64='3q2+7w=='
pl() { echo "{\"channel\":\"MOBILE\",\"zone_level\":2,\"birth_date\":\"$(date -d "-$1 days" +%F)\",\"content_b64\":\"${2:-$CB64}\",\"content_sha256\":\"$SHA\",\"dup_hash\":\"$SHA\"}"; }
# sop <user> <chemin> <appareil> <op> <idem> <nonce> <ts SQL> <action> <entité|NULL> <base|NULL> <payload JSON>
sop() { local e=$9 i=$5 n=$6; [ "$e" != NULL ] && e="'$e'"; [ ${#i} -lt 8 ] && i="op-$i"; [ ${#n} -lt 8 ] && n="op-$n"
  appu $2 0 $1 "SELECT r_status||'|'||COALESCE(r_detail,'')||'|'||COALESCE(r_version::text,'') FROM sync.apply_operation('$4','$3','$i','$n',$7,'$8',$e,${10},'${11}'::jsonb,NULL);"; }
S() { echo "${1%%|*}"; }
NOW="now()"
mkdev() { appu $ARR1P 0 $1 "INSERT INTO iam.devices(user_id,establishment_id,label,platform) VALUES ('$1','$ARR1','$2','android');" >/dev/null
  local id; id=$(sup -c "SELECT id FROM iam.devices WHERE label='$2'"); [ "${3:-1}" = 1 ] && appu $ARR1P 0 $ADM1 "UPDATE iam.devices SET approved_at = now() WHERE id='$id';" >/dev/null; echo $id; }

echo "== T20 appareils : approbation par l'administrateur, jamais par soi-même (S-08)"
appu $ARR1P 0 $AG1 "INSERT INTO iam.devices(user_id,establishment_id,label,platform,approved_at,approved_by) VALUES ('$AG1','$ARR1','Tel AG1','android',now(),'$AG1');" >/dev/null
DEV1=$(sup -c "SELECT id FROM iam.devices WHERE label='Tel AG1'")
eq "approbation falsifiée à l'enregistrement : ignorée" "" "$(sup -c "SELECT approved_at FROM iam.devices WHERE id='$DEV1'")"
err "enregistrer l'appareil d'un autre utilisateur refusé" "propre compte" "$(appu $ARR1P 0 $AG1 "INSERT INTO iam.devices(user_id,establishment_id,label,platform) VALUES ('$O2','$ARR1','x','android');")"
err "l'agent ne peut pas approuver son appareil" "réservée à l'administrateur" "$(appu $ARR1P 0 $AG1 "UPDATE iam.devices SET approved_at = now() WHERE id='$DEV1';")"
appu $ARR1P 0 $ADM1 "INSERT INTO iam.devices(user_id,establishment_id,label,platform) VALUES ('$ADM1','$ARR1','Tel ADM1','android');" >/dev/null
err "l'administrateur ne peut pas approuver son propre appareil" "propre appareil" "$(appu $ARR1P 0 $ADM1 "UPDATE iam.devices SET approved_at = now() WHERE label='Tel ADM1';")"
appu $ARR1P 0 $ADM1 "UPDATE iam.devices SET approved_at = now() WHERE id='$DEV1';" >/dev/null
eq "approbation par l'administrateur (tracée)" $ADM1 "$(sup -c "SELECT approved_by FROM iam.devices WHERE id='$DEV1'")"
err "révocation directe refusée (procédure dédiée)" "procédure dédiée" "$(appu $ARR1P 0 $ADM1 "UPDATE iam.devices SET revoked_at = now() WHERE id='$DEV1';")"
err "propriétaire de l'appareil non modifiable" "ne peuvent pas être modifiées" "$(appu $ARR1P 0 $ADM1 "UPDATE iam.devices SET user_id='$ADM1' WHERE id='$DEV1';")"
DEVN=$(mkdev $AG1 'Tel non approuvé' 0); DEVR=$(mkdev $AG1 'Tel perdu'); DEVA=$(mkdev $AUD 'Tel AUD')

echo "== T21 opérations hors connexion (R1 à R6)"
FIRST_OP=$(uid); FIRST_E=$(uid); BATCH="SELECT r_status FROM sync.apply_operation('$FIRST_OP','$DEV1','idem-r1-1','nonce-r1-1',now()-interval '5 days','CREATE_DRAFT','$FIRST_E',NULL,'$(pl 3)'::jsonb,NULL);"
for i in $(seq 2 100); do BATCH="$BATCH SELECT r_status FROM sync.apply_operation('$(uid)','$DEV1','idem-r1-$i','nonce-r1-$i',now()-interval '5 days','CREATE_DRAFT','$(uid)',NULL,'$(pl 3)'::jsonb,NULL);"; done
eq "R1/R3 : lot de 100 déclarations vieilles de 5 jours : toutes appliquées" "100APPLIED" "$(appu $ARR1P 0 $AG1 "$BATCH" | sort | uniq -c | tr -d ' ')"
eq "100 brouillons créés (auteur = l'utilisateur de l'appareil)" 100 "$(sup -c "SELECT count(*) FROM civil.birth_declarations WHERE created_by='$AG1' AND zone_level=2 AND status='DRAFT'")"
eq "100 numéros de dossier tous distincts attribués par le serveur" 100 "$(sup -c "SELECT count(DISTINCT reference) FROM civil.birth_declarations WHERE created_by='$AG1' AND zone_level=2")"
eq "100 opérations journalisées APPLIED" 100 "$(sup -c "SELECT count(*) FROM sync.operations WHERE device_id='$DEV1' AND status='APPLIED'")"
E9=$(uid); R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-x1 nonce-x1 "$NOW" CREATE_DRAFT $E9 NULL "{\"status\":\"APPROVED\",\"late\":false,\"created_by\":\"$O2\",\"channel\":\"MOBILE\",\"zone_level\":2,\"birth_date\":\"$(date -d '-20 days' +%F)\",\"content_b64\":\"$CB64\",\"content_sha256\":\"$SHA\"}")
eq "le client ne dicte ni l'état, ni l'auteur, ni le retard" "DRAFT|$AG1|true" "$(sup -c "SELECT status||'|'||created_by||'|'||late FROM civil.birth_declarations WHERE id='$E9'")"
BEFORE=$(sup -c "SELECT count(*) FROM civil.birth_declarations")
eq "R4 : même opération renvoyée : DUPLICATE" DUPLICATE "$(S "$(sop $AG1 $ARR1P $DEV1 $FIRST_OP idem-r1-1 nonce-r1-1 "$NOW" CREATE_DRAFT $FIRST_E NULL "$(pl 3)")")"
eq "R4 : même clé d'idempotence, autre opération : DUPLICATE" DUPLICATE "$(S "$(sop $AG1 $ARR1P $DEV1 $(uid) idem-r1-1 nonce-new1 "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 3)")")"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-new2 nonce-r1-1 "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 3)"); eq "anti-rejeu : même valeur unique, nouvelle opération" REJECTED "$(S "$R")"; err "anti-rejeu : message" "rejouée" "$R"
eq "aucun dossier en double après les renvois" $BEFORE "$(sup -c "SELECT count(*) FROM civil.birth_declarations")"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-old nonce-old "now()-interval '31 days'" CREATE_DRAFT $(uid) NULL "$(pl 3)"); err "opération de 31 jours refusée" "trop ancienne" "$R"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-fut nonce-fut "now()+interval '10 minutes'" CREATE_DRAFT $(uid) NULL "$(pl 3)"); err "horodatage futur refusé" "futur" "$R"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-ap nonce-ap "$NOW" APPROVE $E9 1 "{}"); err "APPROVE hors connexion refusé (RG3)" "exige une connexion" "$R"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-rg nonce-rg "$NOW" REGISTER $E9 1 "{}"); err "REGISTER hors connexion refusé (RG3)" "exige une connexion" "$R"
R=$(sop $O2 $ARR1P $DEV1 $(uid) idem-wu nonce-wu "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 3)"); err "appareil d'un autre utilisateur refusé" "n'appartient pas" "$R"
R=$(sop $AG1 $ARR1P $DEVN $(uid) idem-na nonce-na "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 3)"); err "appareil non approuvé refusé" "non approuvé" "$R"
R=$(sop $AG1 $ARR1P $(uid) $(uid) idem-ud nonce-ud "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 3)"); err "appareil inconnu refusé" "Appareil inconnu" "$R"
R=$(sop $AUD $ARR1P $DEVA $(uid) idem-np nonce-np "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 3)"); err "le serveur revalide les droits (auditeur sans droit de créer)" "pas le droit de créer" "$R"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-bad nonce-bad "$NOW" CREATE_DRAFT $(uid) NULL '{"channel":"MOBILE","zone_level":2,"birth_date":"pas-une-date","content_b64":"AA==","content_sha256":"00"}'); err "charge utile invalide refusée proprement" "invalides" "$R"
R=$(appu $ARR1P 0 $AG1 "SELECT r_status||'|'||r_detail FROM sync.apply_operation('$(uid)','$DEV1','court','court',now(),'CREATE_DRAFT','$(uid)',NULL,'{}'::jsonb,NULL);"); err "clé d'idempotence trop courte : rejet propre (pas d'erreur serveur)" "invalide" "$R"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-ch nonce-ch "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 3 | sed 's/MOBILE/PIRATE/')"); eq "canal invalide refusé" REJECTED "$(S "$R")"
# R5 : modification simultanée sur deux appareils
E1=$(uid); eq "R5 : création" APPLIED "$(S "$(sop $AG1 $ARR1P $DEV1 $(uid) idem-e1c nonce-e1c "$NOW" CREATE_DRAFT $E1 NULL "$(pl 2)")")"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-e1u nonce-e1u "$NOW" UPDATE_DRAFT $E1 1 "$(pl 2 AQID)"); eq "R5 : 1re modification (version 1 -> 2)" "APPLIED" "$(S "$R")"; eq "R5 : version serveur 2" 2 "${R##*|}"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-e1v nonce-e1v "$NOW" UPDATE_DRAFT $E1 1 "$(pl 2 BAUG)"); eq "R5 : 2e modification sur l'ancienne version : CONFLICT" CONFLICT "$(S "$R")"
eq "R5 : aucun écrasement silencieux (contenu de la 1re modification conservé)" 010203 "$(sup -c "SELECT encode(content_encrypted,'hex') FROM civil.birth_declarations WHERE id='$E1'")"
eq "R5 : conflit placé dans la file d'arbitrage" 1 "$(sup -c "SELECT count(*) FROM sync.conflicts WHERE entity_id='$E1' AND status='OPEN'")"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-e1s nonce-e1s "$NOW" SUBMIT $E1 2 "{}"); eq "soumission (version 2 -> 3)" "APPLIED" "$(S "$R")"
eq "dossier soumis" SUBMITTED "$(sup -c "SELECT status FROM civil.birth_declarations WHERE id='$E1'")"
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-e1w nonce-e1w "$NOW" UPDATE_DRAFT $E1 3 "$(pl 2 BAUG)"); err "dossier soumis : modification refusée par la base" "modifiable qu'en brouillon" "$R"
# autre établissement
E2=$(appu $ARR2P 0 $A2 "INSERT INTO civil.birth_declarations(establishment_id,status,channel,zone_level,birth_date,content_encrypted,content_sha256) SELECT id,'DRAFT','COUNTER',1,current_date,'\\x01',digest('z','sha256') FROM est.establishments WHERE code='arr2' RETURNING id;")
R=$(sop $AG1 $ARR1P $DEV1 $(uid) idem-xe nonce-xe "$NOW" UPDATE_DRAFT $E2 1 "$(pl 2)"); err "dossier d'un autre établissement : introuvable" "introuvable" "$R"
# R6 : appareil révoqué
eq "R6 : révocation de l'appareil perdu" t "$(appu $ARR1P 0 $ADM1 "SELECT iam.revoke_device('$DEVR','$ADM1','perdu');")"
E6=$(uid); R=$(sop $AG1 $ARR1P $DEVR $(uid) idem-r6 nonce-r6 "$NOW" CREATE_DRAFT $E6 NULL "$(pl 2)"); eq "R6 : opération d'un appareil révoqué : QUARANTINED" QUARANTINED "$(S "$R")"
eq "R6 : l'opération en quarantaine n'est PAS appliquée" 0 "$(sup -c "SELECT count(*) FROM civil.birth_declarations WHERE id='$E6'")"
eq "R6 : opération visible pour revue" 1 "$(appu $ARR1P 0 $ADM1 "SELECT count(*) FROM sync.operations WHERE status='QUARANTINED';")"

echo "== T22 tirage (pull) et points de contrôle"
eq "le tirage ne renvoie que les dossiers de l'utilisateur" "$(sup -c "SELECT count(*) FROM civil.birth_declarations WHERE created_by='$AG1'")" "$(appu $ARR1P 0 $AG1 "SELECT count(DISTINCT entity_id) FROM sync.pull(0, 500);")"
eq "dossier d'un autre auteur absent du tirage" 0 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM sync.pull(0, 500) WHERE entity_id='$D4';")"
eq "pagination bornée" 10 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM sync.pull(0, 10);")"
MAXS=$(appu $ARR1P 0 $AG1 "SELECT max(seq) FROM sync.pull(0, 500);")
eq "rien de nouveau après le dernier point" 0 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM sync.pull($MAXS, 100);")"
sop $AG1 $ARR1P $DEV1 $(uid) idem-pl nonce-pl "$NOW" CREATE_DRAFT $(uid) NULL "$(pl 2)" >/dev/null
eq "une nouvelle opération apparaît dans le tirage" 1 "$(appu $ARR1P 0 $AG1 "SELECT count(*) FROM sync.pull($MAXS, 100);")"
eq "point de contrôle enregistré" 10 "$(appu $ARR1P 0 $AG1 "SELECT sync.save_checkpoint('$DEV1', 10);")"
eq "le point de contrôle ne recule jamais" 10 "$(appu $ARR1P 0 $AG1 "SELECT sync.save_checkpoint('$DEV1', 5);")"
eq "le point de contrôle avance" 50 "$(appu $ARR1P 0 $AG1 "SELECT sync.save_checkpoint('$DEV1', 50);")"
err "point de contrôle d'un autre utilisateur refusé" "hors de votre périmètre" "$(appu $ARR1P 0 $O2 "SELECT sync.save_checkpoint('$DEV1', 99);")"

echo "== T23 file des conflits (arbitrage humain)"
CF=$(appu $ARR1P 0 $ADM1 "SELECT id FROM sync.conflicts WHERE status='OPEN' LIMIT 1;")
err "agent sans droit d'arbitrage refusé" "pas le droit d'arbitrer" "$(appu $ARR1P 0 $AG1 "SELECT sync.resolve_conflict('$CF','KEEP_SERVER','x');")"
err "résolution inconnue refusée" "Résolution inconnue" "$(appu $ARR1P 0 $ADM1 "SELECT sync.resolve_conflict('$CF','ECRASER','x');")"
err "arbitrage hors périmètre refusé" "hors de votre périmètre" "$(appu $ARR2P 0 $A2 "SELECT sync.resolve_conflict('$CF','KEEP_SERVER','x');")"
appu $ARR1P 0 $ADM1 "SELECT sync.resolve_conflict('$CF','KEEP_SERVER','Version du serveur conservée');" >/dev/null
eq "conflit résolu et tracé" "RESOLVED|KEEP_SERVER|$ADM1" "$(sup -c "SELECT status||'|'||resolution||'|'||resolved_by FROM sync.conflicts WHERE id='$CF'")"
err "conflit déjà résolu" "déjà résolu" "$(appu $ARR1P 0 $ADM1 "SELECT sync.resolve_conflict('$CF','KEEP_SERVER','x');")"
eq "arbitrage journalisé" 1 "$(sup -c "SELECT count(*) FROM audit.logs WHERE action='sync.conflict_resolved'")"

echo "== T24 journal des opérations immuable et cloisonné"
err "journal des opérations : UPDATE refusé même au superutilisateur" "ajout seul" "$(sup -c "UPDATE sync.operations SET status='APPLIED';" 2>&1)"
err "journal des opérations : DELETE refusé au compte applicatif" "permission denied" "$(appu $ARR1P 0 $AG1 "DELETE FROM sync.operations;")"
eq "autre arrondissement : 0 opération visible" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM sync.operations;")"
eq "autre arrondissement : 0 conflit visible" 0 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM sync.conflicts;")"
eq "autre arrondissement : ne voit que ses propres changements (1)" 1 "$(appu $ARR2P 0 $A2 "SELECT count(*) FROM sync.changes;")"
