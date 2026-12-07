-- 011 : espace de SIGNALEMENTS citoyens (preuve obligatoire, géolocalisation), messagerie, courriels et avertissements de la mairie.
-- Codes : CV001 règle · CV002 droit · CV003 séparation des tâches · CV004 information requise · CV005 clos/immuable · CV006 trop de demandes
INSERT INTO iam.permissions(code, family, legal) VALUES ('reports.manage','Signalements',false),('reports.manage_confidential','Signalements',false),('reports.reveal_reporter','Signalements',false),
 ('reports.scan','Signalements',false),('comms.send','Communications',false),('warnings.issue','Communications',false),('warnings.approve','Communications',false);
INSERT INTO iam.roles(code, name) VALUES ('SERVICE_SCAN','Service d''analyse antivirus');
INSERT INTO iam.role_permissions(role_code, permission_code) VALUES
 ('AGENT_ADMIN','reports.manage'),('AGENT_ADMIN','comms.send'),('AGENT_ADMIN','warnings.issue'),
 ('ETAB_ADMIN','reports.manage'),('ETAB_ADMIN','comms.send'),('ETAB_ADMIN','warnings.issue'),('ETAB_ADMIN','warnings.approve'),
 ('RESP_TERRITOIRE','reports.manage'),('RESP_TERRITOIRE','reports.manage_confidential'),('RESP_TERRITOIRE','reports.reveal_reporter'),('RESP_TERRITOIRE','comms.send'),('RESP_TERRITOIRE','warnings.approve'),
 ('SUPER_ADMIN','reports.manage_confidential'),('SUPER_ADMIN','reports.reveal_reporter'),('SUPER_ADMIN','warnings.approve'),('SERVICE_SCAN','reports.scan');
INSERT INTO portal.level_rules VALUES ('file_report',1),('message_mairie',1),('manage_email',1);
INSERT INTO ntf.sms_templates VALUES ('ACK_REPORT','CIVITAS: signalement {ref} recu. Vous serez prevenu a chaque etape.'),
 ('NEW_MESSAGE','CIVITAS: nouveau message de la mairie. Connectez-vous pour le lire.'),
 ('WARNING_ISSUED','CIVITAS: un avertissement officiel vous a ete adresse (ref {ref}). Connectez-vous pour le lire.');
ALTER TABLE portal.accounts ADD COLUMN email_enc bytea, ADD COLUMN email_hash bytea CHECK (email_hash IS NULL OR octet_length(email_hash) = 32), ADD COLUMN email_consent_at timestamptz;

CREATE TABLE mun.report_categories (code text PRIMARY KEY, label text NOT NULL, grp text NOT NULL CHECK (grp IN ('SALUBRITE','RESEAUX','ORDRE_PUBLIC','ABUS','AUTRE')),
  requires_location boolean NOT NULL DEFAULT true, confidential boolean NOT NULL DEFAULT false);
INSERT INTO mun.report_categories VALUES
 ('INSALUBRITE','Insalubrité (ordures, eaux stagnantes)','SALUBRITE',true,false),('DECHETS','Dépôt sauvage ou ramassage non effectué','SALUBRITE',true,false),
 ('ASSAINISSEMENT','Caniveau bouché, eaux usées','RESEAUX',true,false),('ECLAIRAGE','Éclairage public défaillant','RESEAUX',true,false),('VOIRIE','Route ou trottoir dégradé','RESEAUX',true,false),
 ('OCCUPATION_ILLEGALE','Occupation illégale du domaine public','ORDRE_PUBLIC',true,false),('NUISANCES','Nuisances (bruit, odeurs)','ORDRE_PUBLIC',true,false),
 ('CONSTRUCTION_ILLEGALE','Construction sans autorisation','ORDRE_PUBLIC',true,false),
 ('ABUS_AGENT','Abus ou comportement d''un agent municipal','ABUS',false,true),('CORRUPTION','Corruption ou demande d''argent indue','ABUS',false,true),
 ('ETAT_CIVIL','Problème lié à l''état civil','AUTRE',false,false),('AUTRE','Autre sujet relevant de la mairie','AUTRE',false,false);

CREATE TABLE mun.reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), reference text NOT NULL UNIQUE, account_id uuid NOT NULL REFERENCES portal.accounts(id),
  origin_establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  category text NOT NULL REFERENCES mun.report_categories(code), confidential boolean NOT NULL,
  status text NOT NULL CHECK (status IN ('DRAFT','RECEIVED','INCOMPLETE','ACKNOWLEDGED','ASSIGNED','IN_PROGRESS','RESOLVED','CLOSED','REJECTED')),
  description_enc bytea NOT NULL, latitude numeric(9,6) CHECK (latitude BETWEEN -90 AND 90), longitude numeric(9,6) CHECK (longitude BETWEEN -180 AND 180),
  accuracy_m integer CHECK (accuracy_m IS NULL OR accuracy_m BETWEEN 0 AND 100000), location_note_enc bytea, CHECK ((latitude IS NULL) = (longitude IS NULL)),
  public_note text CHECK (public_note IS NULL OR length(public_note) <= 300), assigned_to uuid, due_on date, resolution_enc bytea,
  version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(), submitted_at timestamptz, updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX reports_path_gist ON mun.reports USING gist (establishment_path);  CREATE INDEX reports_geo_idx ON mun.reports (latitude, longitude);
CREATE TABLE mun.report_evidence (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), report_id uuid NOT NULL REFERENCES mun.reports(id), establishment_path ltree NOT NULL, confidential boolean NOT NULL,
  storage_key text NOT NULL UNIQUE CHECK (storage_key ~ '^[a-z0-9/_-]{10,200}$'), file_sha256 bytea NOT NULL CHECK (octet_length(file_sha256) = 32),
  size_bytes bigint NOT NULL CHECK (size_bytes BETWEEN 1 AND 52428800), mime text NOT NULL CHECK (mime IN ('image/jpeg','image/png','video/mp4','application/pdf')),
  captured_at timestamptz, latitude numeric(9,6), longitude numeric(9,6), av_status text NOT NULL DEFAULT 'PENDING' CHECK (av_status IN ('PENDING','CLEAN','INFECTED')), uploaded_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE mun.report_history (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), report_id uuid NOT NULL REFERENCES mun.reports(id), establishment_path ltree NOT NULL, confidential boolean NOT NULL,
  from_status text, to_status text NOT NULL, actor uuid, occurred_at timestamptz NOT NULL DEFAULT now());
CREATE TRIGGER hist_append_only BEFORE UPDATE OR DELETE ON mun.report_history FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE FUNCTION mun.evidence_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Une preuve ne se supprime pas' USING ERRCODE = 'CV005'; END IF;
  IF current_user <> 'civitas_auth' OR NEW.storage_key <> OLD.storage_key OR NEW.file_sha256 <> OLD.file_sha256 OR NEW.report_id <> OLD.report_id THEN RAISE EXCEPTION 'Une preuve est immuable' USING ERRCODE = 'CV005'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER guard BEFORE UPDATE OR DELETE ON mun.report_evidence FOR EACH ROW EXECUTE FUNCTION mun.evidence_guard();

CREATE FUNCTION mun.report_public_status(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p WHEN 'RECEIVED' THEN 'RECU' WHEN 'INCOMPLETE' THEN 'COMPLEMENT_DEMANDE' WHEN 'ACKNOWLEDGED' THEN 'PRIS_EN_COMPTE' WHEN 'ASSIGNED' THEN 'EN_COURS' WHEN 'IN_PROGRESS' THEN 'EN_COURS'
    WHEN 'RESOLVED' THEN 'RESOLU' WHEN 'CLOSED' THEN 'CLOTURE' WHEN 'REJECTED' THEN 'REFUSE' END $$;
CREATE FUNCTION mun.distance_m(lat1 numeric, lon1 numeric, lat2 numeric, lon2 numeric) RETURNS double precision LANGUAGE sql IMMUTABLE AS $$
  SELECT 2 * 6371000 * asin(sqrt(power(sin(radians((lat2 - lat1)::double precision) / 2), 2) + cos(radians(lat1::double precision)) * cos(radians(lat2::double precision)) * power(sin(radians((lon2 - lon1)::double precision) / 2), 2))) $$;
CREATE FUNCTION portal.account_of(p_hash bytea) RETURNS TABLE(r_id uuid, r_level integer, r_est uuid, r_path ltree, r_phone_enc bytea, r_phone_hash bytea) LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT a.id, a.level::integer, a.establishment_id, a.establishment_path, a.phone_enc, a.phone_hash FROM portal.sessions s JOIN portal.accounts a ON a.id = s.account_id
   WHERE s.token_hash = p_hash AND s.revoked_at IS NULL AND s.expires_at > now() AND s.absolute_expires_at > now() AND a.status = 'ACTIVE' $$;

-- Cohérence contexte / utilisateur : les droits d'un utilisateur ne sont reconnus que si le contexte (établissement) est EXACTEMENT le sien.
-- Les fonctions sensibles contournent la RLS : sans cette vérification, un utilisateur identifié sous le contexte d'un autre établissement conserverait ses droits.
CREATE OR REPLACE FUNCTION civil.has_perm(p text) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT EXISTS (SELECT 1 FROM iam.users u WHERE u.id = app.user_id() AND u.establishment_path = app.est_path())
      AND EXISTS (SELECT 1 FROM iam.effective_permissions(app.user_id()) x WHERE x = p) $$;

-- ===== Côté citoyen : brouillon, preuves, envoi =====
CREATE FUNCTION portal.start_report(p_token bytea, p_category text, p_description_enc bytea, p_lat numeric, p_lon numeric, p_accuracy integer, p_note_enc bytea)
RETURNS TABLE(r_id uuid, r_reference text) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record; c mun.report_categories; v_hand uuid; v_hpath ltree; v_id uuid; v_ref text; v_y integer := extract(year FROM current_date)::int;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  IF NOT portal.can(a.r_id, 'file_report') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de faire un signalement' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO c FROM mun.report_categories WHERE code = p_category;
  IF NOT FOUND THEN RAISE EXCEPTION 'Type de signalement inconnu' USING ERRCODE = 'CV001'; END IF;
  IF p_description_enc IS NULL THEN RAISE EXCEPTION 'La description est obligatoire' USING ERRCODE = 'CV004'; END IF;
  IF (p_lat IS NULL) <> (p_lon IS NULL) THEN RAISE EXCEPTION 'La latitude et la longitude vont ensemble' USING ERRCODE = 'CV004'; END IF;
  IF c.requires_location AND p_lat IS NULL THEN RAISE EXCEPTION 'La localisation est obligatoire pour ce type de signalement' USING ERRCODE = 'CV004'; END IF;
  IF p_lat IS NOT NULL AND NOT (p_lat BETWEEN -5 AND 3 AND p_lon BETWEEN 8 AND 15) THEN RAISE EXCEPTION 'Cette localisation est en dehors du Gabon' USING ERRCODE = 'CV001'; END IF;   -- emprise approximative, à ajuster
  IF (SELECT count(*) FROM mun.reports WHERE account_id = a.r_id AND created_at > now() - interval '24 hours') >= 5 THEN RAISE EXCEPTION 'Trop de signalements aujourd''hui. Réessayez demain ou présentez-vous à la mairie.' USING ERRCODE = 'CV006'; END IF;
  -- Un signalement d'abus visant un agent n'est JAMAIS traité par l'établissement concerné : il remonte au niveau parent.
  SELECT CASE WHEN c.confidential THEN COALESCE(e.parent_id, e.id) ELSE e.id END INTO v_hand FROM est.establishments e WHERE e.id = a.r_est;
  SELECT path INTO v_hpath FROM est.establishments WHERE id = v_hand;
  v_ref := 'S-' || upper((SELECT code FROM est.establishments WHERE id = a.r_est)) || '-' || v_y || '-' || lpad(fin.next_seq(a.r_est, 'REPORT', v_y)::text, 6, '0');
  INSERT INTO mun.reports(reference, account_id, origin_establishment_id, establishment_id, establishment_path, category, confidential, status, description_enc, latitude, longitude, accuracy_m, location_note_enc)
    VALUES (v_ref, a.r_id, a.r_est, v_hand, v_hpath, p_category, c.confidential, 'DRAFT', p_description_enc, p_lat, p_lon, p_accuracy, p_note_enc) RETURNING id INTO v_id;
  RETURN QUERY SELECT v_id, v_ref;
END $$;
CREATE FUNCTION portal.add_evidence(p_token bytea, p_report uuid, p_key text, p_sha bytea, p_size bigint, p_mime text, p_captured timestamptz, p_lat numeric, p_lon numeric) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record; r mun.reports; v_id uuid;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO r FROM mun.reports WHERE id = p_report AND account_id = a.r_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Signalement introuvable' USING ERRCODE = '42501'; END IF;
  IF r.status NOT IN ('DRAFT','INCOMPLETE') THEN RAISE EXCEPTION 'Ce signalement ne peut plus recevoir de preuve' USING ERRCODE = 'CV005'; END IF;
  IF (SELECT count(*) FROM mun.report_evidence WHERE report_id = p_report AND av_status <> 'INFECTED') >= 5 THEN RAISE EXCEPTION 'Cinq preuves au maximum par signalement' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO mun.report_evidence(report_id, establishment_path, confidential, storage_key, file_sha256, size_bytes, mime, captured_at, latitude, longitude)
    VALUES (p_report, r.establishment_path, r.confidential, p_key, p_sha, p_size, p_mime, p_captured, p_lat, p_lon) RETURNING id INTO v_id;
  RETURN v_id;
END $$;
CREATE FUNCTION portal.submit_report(p_token bytea, p_report uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record; r mun.reports;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO r FROM mun.reports WHERE id = p_report AND account_id = a.r_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Signalement introuvable' USING ERRCODE = '42501'; END IF;
  IF r.status NOT IN ('DRAFT','INCOMPLETE') THEN RAISE EXCEPTION 'Ce signalement est déjà envoyé' USING ERRCODE = 'CV005'; END IF;
  IF NOT EXISTS (SELECT 1 FROM mun.report_evidence WHERE report_id = p_report AND av_status <> 'INFECTED') THEN RAISE EXCEPTION 'Une preuve (photo, vidéo ou document) est obligatoire pour envoyer un signalement' USING ERRCODE = 'CV004'; END IF;
  UPDATE mun.reports SET status = 'RECEIVED', submitted_at = now(), public_note = NULL WHERE id = p_report;
  IF r.status = 'DRAFT' THEN PERFORM ntf.queue_sms_internal('ACK_REPORT', jsonb_build_object('ref', r.reference), a.r_phone_enc, a.r_phone_hash); END IF;
  RETURN r.reference;
END $$;
CREATE FUNCTION portal.my_reports(p_token bytea) RETURNS TABLE(r_reference text, r_category text, r_status text, r_public_note text, r_created_at timestamptz, r_located boolean, r_evidence bigint) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  RETURN QUERY SELECT r.reference, (SELECT label FROM mun.report_categories WHERE code = r.category), COALESCE(mun.report_public_status(r.status), 'BROUILLON'), r.public_note, r.created_at, r.latitude IS NOT NULL,
    (SELECT count(*) FROM mun.report_evidence e WHERE e.report_id = r.id AND e.av_status <> 'INFECTED') FROM mun.reports r WHERE r.account_id = a.r_id ORDER BY r.created_at DESC LIMIT 50;
END $$;

-- ===== Côté mairie : traitement, lecture motivée, preuves, voisinage =====
CREATE FUNCTION mun.report_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); v_t text; v_days integer;
BEGIN
  IF current_user = 'civitas_auth' THEN NEW.version := OLD.version + 1; NEW.updated_at := now(); RETURN NEW; END IF;
  IF v_user IS NULL OR NOT civil.has_perm('reports.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de traiter les signalements' USING ERRCODE = 'CV002'; END IF;
  IF OLD.confidential AND NOT civil.has_perm('reports.manage_confidential') THEN RAISE EXCEPTION 'Ce signalement confidentiel exige une habilitation spécifique' USING ERRCODE = 'CV002'; END IF;
  IF NEW.id <> OLD.id OR NEW.reference <> OLD.reference OR NEW.account_id <> OLD.account_id OR NEW.category <> OLD.category OR NEW.description_enc <> OLD.description_enc OR NEW.establishment_id <> OLD.establishment_id
     OR NEW.latitude IS DISTINCT FROM OLD.latitude OR NEW.longitude IS DISTINCT FROM OLD.longitude OR NEW.due_on IS DISTINCT FROM OLD.due_on THEN RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  v_t := OLD.status || '>' || NEW.status;
  IF v_t = 'RECEIVED>ACKNOWLEDGED' THEN v_days := (cfg.rule('complaint.response_days')->>'days')::integer; NEW.due_on := CASE WHEN v_days IS NULL THEN NULL ELSE current_date + v_days END;
  ELSIF v_t IN ('RECEIVED>INCOMPLETE','RECEIVED>REJECTED','ACKNOWLEDGED>REJECTED','ASSIGNED>REJECTED') THEN
    IF NEW.public_note IS NULL OR NEW.public_note IS NOT DISTINCT FROM OLD.public_note THEN RAISE EXCEPTION 'Un message pour le citoyen est obligatoire' USING ERRCODE = 'CV004'; END IF;
  ELSIF v_t = 'ACKNOWLEDGED>ASSIGNED' THEN
    IF NEW.assigned_to IS NULL OR NOT EXISTS (SELECT 1 FROM iam.effective_permissions(NEW.assigned_to) p WHERE p = 'reports.manage')
       OR (OLD.confidential AND NOT EXISTS (SELECT 1 FROM iam.effective_permissions(NEW.assigned_to) p WHERE p = 'reports.manage_confidential')) THEN RAISE EXCEPTION 'Désignez un agent habilité à traiter ce signalement' USING ERRCODE = 'CV004'; END IF;
  ELSIF v_t = 'ASSIGNED>IN_PROGRESS' THEN IF v_user <> OLD.assigned_to THEN RAISE EXCEPTION 'Seul l''agent désigné peut prendre en charge le signalement' USING ERRCODE = 'CV003'; END IF;
  ELSIF v_t = 'IN_PROGRESS>RESOLVED' THEN
    IF v_user <> OLD.assigned_to THEN RAISE EXCEPTION 'Seul l''agent désigné peut résoudre le signalement' USING ERRCODE = 'CV003'; END IF;
    IF NEW.resolution_enc IS NULL THEN RAISE EXCEPTION 'La réponse apportée est obligatoire' USING ERRCODE = 'CV004'; END IF;
  ELSIF v_t = 'RESOLVED>CLOSED' THEN IF v_user = OLD.assigned_to THEN RAISE EXCEPTION 'Séparation des tâches : la clôture est faite par une autre personne que celle qui a résolu' USING ERRCODE = 'CV003'; END IF;
  ELSE RAISE EXCEPTION 'Changement d''état interdit (% vers %)', OLD.status, NEW.status USING ERRCODE = 'CV001'; END IF;
  IF NEW.status <> 'ASSIGNED' AND NEW.assigned_to IS DISTINCT FROM OLD.assigned_to THEN RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  NEW.version := OLD.version + 1; NEW.updated_at := now(); RETURN NEW;
END $$;
CREATE FUNCTION mun.report_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_word text; a record;
BEGIN
  IF NEW.status <> OLD.status THEN
    INSERT INTO mun.report_history(report_id, establishment_path, confidential, from_status, to_status, actor) VALUES (NEW.id, NEW.establishment_path, NEW.confidential, OLD.status, NEW.status, app.user_id());
    v_word := mun.report_public_status(NEW.status);
    IF OLD.status <> 'DRAFT' AND NEW.status IN ('ACKNOWLEDGED','INCOMPLETE','IN_PROGRESS','RESOLVED','REJECTED','CLOSED') THEN   -- RG12 : le citoyen est prévenu à chaque étape (SMS à gabarit fermé)
      SELECT phone_enc, phone_hash INTO a FROM portal.accounts WHERE id = NEW.account_id;
      PERFORM ntf.queue_sms_internal('STATUS_CHANGE', jsonb_build_object('ref', NEW.reference, 'status', v_word), a.phone_enc, a.phone_hash); END IF;
    IF NEW.status IN ('CLOSED','REJECTED') THEN UPDATE mun.threads SET status = 'CLOSED', closed_at = now() WHERE related_type = 'REPORT' AND related_id = NEW.id AND status = 'OPEN'; END IF;   -- conversation fermée avec le dossier
  END IF;
  RETURN NULL;
END $$;
CREATE FUNCTION mun.set_evidence_av(p_id uuid, p_result text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE e mun.report_evidence;
BEGIN
  IF NOT civil.has_perm('reports.scan') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de déclarer un résultat d''analyse' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO e FROM mun.report_evidence WHERE id = p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Preuve introuvable' USING ERRCODE = '42501'; END IF;
  IF p_result NOT IN ('CLEAN','INFECTED') THEN RAISE EXCEPTION 'Résultat d''analyse inconnu' USING ERRCODE = 'CV001'; END IF;
  IF e.av_status <> 'PENDING' THEN RAISE EXCEPTION 'Cette preuve a déjà été analysée' USING ERRCODE = 'CV005'; END IF;
  UPDATE mun.report_evidence SET av_status = p_result WHERE id = p_id;
  IF p_result = 'INFECTED' THEN
    INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id) VALUES (e.establishment_path, app.user_id(), 'mun.infected_evidence', 'report_evidence', p_id::text);
    IF NOT EXISTS (SELECT 1 FROM mun.report_evidence WHERE report_id = e.report_id AND av_status <> 'INFECTED') THEN   -- plus aucune preuve valable : le citoyen doit en renvoyer une
      UPDATE mun.reports SET status = 'INCOMPLETE', public_note = 'Une preuve a ete refusee. Merci d''en envoyer une autre.' WHERE id = e.report_id AND status = 'RECEIVED'; END IF; END IF;
END $$;
CREATE FUNCTION mun.read_report(p_id uuid, p_motive text) RETURNS TABLE(r_description bytea, r_location_note bytea) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r mun.reports;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO r FROM mun.reports WHERE id = p_id AND status <> 'DRAFT';
  IF NOT FOUND OR NOT app.in_scope(r.establishment_path) THEN RAISE EXCEPTION 'Signalement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('reports.manage') OR (r.confidential AND NOT civil.has_perm('reports.manage_confidential')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter ce signalement' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (r.establishment_path, app.user_id(), 'mun.report_consult', 'report', p_id::text, p_motive);
  RETURN QUERY SELECT r.description_enc, r.location_note_enc;
END $$;
CREATE FUNCTION mun.request_evidence(p_id uuid, p_motive text) RETURNS TABLE(r_storage_key text, r_mime text) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE e mun.report_evidence;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO e FROM mun.report_evidence WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(e.establishment_path) THEN RAISE EXCEPTION 'Preuve introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('reports.manage') OR (e.confidential AND NOT civil.has_perm('reports.manage_confidential')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter cette preuve' USING ERRCODE = 'CV002'; END IF;
  IF e.av_status <> 'CLEAN' THEN RAISE EXCEPTION 'Cette preuve n''a pas été validée par l''analyse antivirus' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (e.establishment_path, app.user_id(), 'mun.evidence_consult', 'report_evidence', p_id::text, p_motive);
  RETURN QUERY SELECT e.storage_key, e.mime;
END $$;
-- Signalements voisins (même zone, même période) : aide à regrouper les doublons ; visibilité = celle de l'agent
CREATE FUNCTION mun.nearby_reports(p_lat numeric, p_lon numeric, p_radius_m integer, p_days integer) RETURNS TABLE(r_reference text, r_category text, r_status text, r_distance_m integer) LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF NOT civil.has_perm('reports.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de traiter les signalements' USING ERRCODE = 'CV002'; END IF;
  RETURN QUERY SELECT r.reference, r.category, r.status, mun.distance_m(p_lat, p_lon, r.latitude, r.longitude)::integer FROM mun.reports r
   WHERE r.latitude IS NOT NULL AND r.created_at > now() - make_interval(days => p_days) AND mun.distance_m(p_lat, p_lon, r.latitude, r.longitude) <= p_radius_m ORDER BY 4 LIMIT 50;
END $$;
-- Identité du déclarant : JAMAIS affichée ; levée uniquement pour une enquête ou une demande judiciaire, par une habilitation dédiée, avec trace
CREATE FUNCTION mun.reveal_reporter(p_id uuid, p_motive text) RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r mun.reports; v_phone bytea;
BEGIN
  IF p_motive NOT IN ('demande_judiciaire','enquete_fraude') THEN RAISE EXCEPTION 'L''identité du déclarant n''est levée que pour une demande judiciaire ou une enquête' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO r FROM mun.reports WHERE id = p_id AND status <> 'DRAFT';
  IF NOT FOUND OR NOT app.in_scope(r.establishment_path) THEN RAISE EXCEPTION 'Signalement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('reports.reveal_reporter') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de lever l''anonymat du déclarant' USING ERRCODE = 'CV002'; END IF;
  SELECT phone_enc INTO v_phone FROM portal.accounts WHERE id = r.account_id;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (r.establishment_path, app.user_id(), 'mun.reporter_revealed', 'report', p_id::text, p_motive);
  RETURN v_phone;
END $$;

-- ===== Messagerie citoyen <-> mairie =====
CREATE TABLE mun.threads (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL, account_id uuid NOT NULL REFERENCES portal.accounts(id),
  related_type text NOT NULL CHECK (related_type IN ('REPORT','WARNING','OTHER')), related_id uuid, subject text NOT NULL CHECK (length(btrim(subject)) BETWEEN 3 AND 120),
  status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','CLOSED')), created_by uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), closed_at timestamptz);
CREATE TABLE mun.thread_messages (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), thread_id uuid NOT NULL REFERENCES mun.threads(id), establishment_path ltree NOT NULL, sender_kind text NOT NULL CHECK (sender_kind IN ('CITIZEN','AGENT')),
  sender_user uuid, body_enc bytea NOT NULL CHECK (octet_length(body_enc) BETWEEN 1 AND 20000), created_at timestamptz NOT NULL DEFAULT now());
CREATE TRIGGER msg_append_only BEFORE UPDATE OR DELETE ON mun.thread_messages FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE FUNCTION mun.open_thread(p_account uuid, p_subject text, p_related_type text, p_related_id uuid, p_body_enc bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE acc portal.accounts; r mun.reports; v_est uuid; v_path ltree; v_id uuid;
BEGIN
  IF NOT civil.has_perm('comms.send') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''envoyer des messages' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO acc FROM portal.accounts WHERE id = p_account AND status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'Destinataire introuvable' USING ERRCODE = '42501'; END IF;
  IF p_related_type = 'REPORT' THEN
    SELECT * INTO r FROM mun.reports WHERE id = p_related_id AND account_id = p_account AND status <> 'DRAFT';
    IF NOT FOUND OR NOT app.in_scope(r.establishment_path) OR (r.confidential AND NOT civil.has_perm('reports.manage_confidential')) THEN RAISE EXCEPTION 'Signalement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
    IF r.status IN ('CLOSED','REJECTED') THEN RAISE EXCEPTION 'Ce signalement est clos : la conversation est fermée' USING ERRCODE = 'CV005'; END IF;
    v_est := r.establishment_id; v_path := r.establishment_path;
  ELSE
    IF NOT app.in_scope(acc.establishment_path) THEN RAISE EXCEPTION 'Destinataire introuvable' USING ERRCODE = '42501'; END IF;
    v_est := acc.establishment_id; v_path := acc.establishment_path;
  END IF;
  INSERT INTO mun.threads(establishment_id, establishment_path, account_id, related_type, related_id, subject, created_by) VALUES (v_est, v_path, p_account, p_related_type, p_related_id, p_subject, app.user_id()) RETURNING id INTO v_id;
  INSERT INTO mun.thread_messages(thread_id, establishment_path, sender_kind, sender_user, body_enc) VALUES (v_id, v_path, 'AGENT', app.user_id(), p_body_enc);
  PERFORM ntf.queue_sms_internal('NEW_MESSAGE', '{}'::jsonb, acc.phone_enc, acc.phone_hash);
  RETURN v_id;
END $$;
CREATE FUNCTION mun.agent_post(p_thread uuid, p_body_enc bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE t mun.threads; acc portal.accounts; v_id uuid; v_notify boolean;
BEGIN
  SELECT * INTO t FROM mun.threads WHERE id = p_thread;
  IF NOT FOUND OR NOT app.in_scope(t.establishment_path) THEN RAISE EXCEPTION 'Conversation introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('comms.send') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''envoyer des messages' USING ERRCODE = 'CV002'; END IF;
  IF t.status <> 'OPEN' THEN RAISE EXCEPTION 'Cette conversation est fermée' USING ERRCODE = 'CV005'; END IF;
  v_notify := NOT EXISTS (SELECT 1 FROM mun.thread_messages WHERE thread_id = p_thread AND sender_kind = 'AGENT' AND created_at > now() - interval '1 hour');   -- un seul SMS par heure et par conversation
  INSERT INTO mun.thread_messages(thread_id, establishment_path, sender_kind, sender_user, body_enc) VALUES (p_thread, t.establishment_path, 'AGENT', app.user_id(), p_body_enc) RETURNING id INTO v_id;
  IF v_notify THEN SELECT * INTO acc FROM portal.accounts WHERE id = t.account_id; PERFORM ntf.queue_sms_internal('NEW_MESSAGE', '{}'::jsonb, acc.phone_enc, acc.phone_hash); END IF;
  RETURN v_id;
END $$;
CREATE FUNCTION mun.close_thread(p_thread uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE t mun.threads;
BEGIN
  SELECT * INTO t FROM mun.threads WHERE id = p_thread;
  IF NOT FOUND OR NOT app.in_scope(t.establishment_path) THEN RAISE EXCEPTION 'Conversation introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('comms.send') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de fermer une conversation' USING ERRCODE = 'CV002'; END IF;
  UPDATE mun.threads SET status = 'CLOSED', closed_at = now() WHERE id = p_thread AND status = 'OPEN';
END $$;
CREATE FUNCTION mun.agent_thread_messages(p_thread uuid, p_motive text) RETURNS TABLE(r_sender text, r_body bytea, r_at timestamptz) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE t mun.threads;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO t FROM mun.threads WHERE id = p_thread;
  IF NOT FOUND OR NOT app.in_scope(t.establishment_path) THEN RAISE EXCEPTION 'Conversation introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('comms.send') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de lire cette conversation' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (t.establishment_path, app.user_id(), 'mun.thread_consult', 'thread', p_thread::text, p_motive);
  RETURN QUERY SELECT m.sender_kind, m.body_enc, m.created_at FROM mun.thread_messages m WHERE m.thread_id = p_thread ORDER BY m.created_at, m.id;
END $$;
CREATE FUNCTION portal.my_threads(p_token bytea) RETURNS TABLE(r_id uuid, r_subject text, r_status text, r_related_type text, r_last_at timestamptz) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  RETURN QUERY SELECT t.id, t.subject, t.status, t.related_type, (SELECT max(created_at) FROM mun.thread_messages m WHERE m.thread_id = t.id) FROM mun.threads t WHERE t.account_id = a.r_id ORDER BY 5 DESC LIMIT 50;
END $$;
CREATE FUNCTION portal.thread_messages(p_token bytea, p_thread uuid) RETURNS TABLE(r_sender text, r_body bytea, r_at timestamptz) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  IF NOT EXISTS (SELECT 1 FROM mun.threads WHERE id = p_thread AND account_id = a.r_id) THEN RAISE EXCEPTION 'Conversation introuvable' USING ERRCODE = '42501'; END IF;
  RETURN QUERY SELECT m.sender_kind, m.body_enc, m.created_at FROM mun.thread_messages m WHERE m.thread_id = p_thread ORDER BY m.created_at, m.id;
END $$;
CREATE FUNCTION portal.citizen_post(p_token bytea, p_thread uuid, p_body_enc bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record; t mun.threads; v_id uuid;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO t FROM mun.threads WHERE id = p_thread AND account_id = a.r_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Conversation introuvable' USING ERRCODE = '42501'; END IF;
  IF t.status <> 'OPEN' THEN RAISE EXCEPTION 'Cette conversation est fermée' USING ERRCODE = 'CV005'; END IF;
  IF NOT portal.can(a.r_id, 'message_mairie') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''écrire à la mairie' USING ERRCODE = 'CV002'; END IF;
  IF (SELECT count(*) FROM mun.thread_messages WHERE thread_id = p_thread AND sender_kind = 'CITIZEN' AND created_at > now() - interval '24 hours') >= 20 THEN RAISE EXCEPTION 'Trop de messages aujourd''hui' USING ERRCODE = 'CV006'; END IF;
  INSERT INTO mun.thread_messages(thread_id, establishment_path, sender_kind, body_enc) VALUES (p_thread, t.establishment_path, 'CITIZEN', p_body_enc) RETURNING id INTO v_id;
  RETURN v_id;
END $$;

-- ===== Courriels (consentement, limite quotidienne) =====
CREATE TABLE mun.emails (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL, account_id uuid NOT NULL REFERENCES portal.accounts(id),
  to_enc bytea NOT NULL, subject_enc bytea NOT NULL, body_enc bytea NOT NULL CHECK (octet_length(body_enc) <= 100000), related_type text, related_id uuid,
  status text NOT NULL DEFAULT 'QUEUED' CHECK (status IN ('QUEUED','SENT','FAILED')), attempts integer NOT NULL DEFAULT 0, created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), sent_at timestamptz);
CREATE FUNCTION portal.set_email(p_token bytea, p_email_enc bytea, p_email_hash bytea, p_consent boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  IF p_email_enc IS NULL THEN UPDATE portal.accounts SET email_enc = NULL, email_hash = NULL, email_consent_at = NULL WHERE id = a.r_id; RETURN; END IF;   -- retrait : droit d'opposition
  IF NOT COALESCE(p_consent, false) THEN RAISE EXCEPTION 'Le consentement à recevoir des courriels est obligatoire' USING ERRCODE = 'CV004'; END IF;
  UPDATE portal.accounts SET email_enc = p_email_enc, email_hash = p_email_hash, email_consent_at = now() WHERE id = a.r_id;
END $$;
CREATE FUNCTION mun.send_email(p_account uuid, p_subject_enc bytea, p_body_enc bytea, p_related_type text, p_related_id uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE acc portal.accounts; v_id uuid; r mun.reports; v_path ltree; v_est uuid;
BEGIN
  IF NOT civil.has_perm('comms.send') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''envoyer des courriels' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO acc FROM portal.accounts WHERE id = p_account AND status = 'ACTIVE';
  IF NOT FOUND THEN RAISE EXCEPTION 'Destinataire introuvable' USING ERRCODE = '42501'; END IF;
  IF p_related_type = 'REPORT' THEN
    SELECT * INTO r FROM mun.reports WHERE id = p_related_id AND account_id = p_account AND status <> 'DRAFT';
    IF NOT FOUND OR NOT app.in_scope(r.establishment_path) OR (r.confidential AND NOT civil.has_perm('reports.manage_confidential')) THEN RAISE EXCEPTION 'Signalement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
    v_est := r.establishment_id; v_path := r.establishment_path;
  ELSE
    IF NOT app.in_scope(acc.establishment_path) THEN RAISE EXCEPTION 'Destinataire introuvable' USING ERRCODE = '42501'; END IF; v_est := acc.establishment_id; v_path := acc.establishment_path;
  END IF;
  IF acc.email_enc IS NULL OR acc.email_consent_at IS NULL THEN RAISE EXCEPTION 'Ce citoyen n''a pas donné son adresse électronique ni son consentement' USING ERRCODE = 'CV004'; END IF;
  IF (SELECT count(*) FROM mun.emails WHERE account_id = p_account AND created_at > now() - interval '24 hours') >= 3 THEN RAISE EXCEPTION 'Trop de courriels envoyés à ce citoyen aujourd''hui' USING ERRCODE = 'CV006'; END IF;
  INSERT INTO mun.emails(establishment_id, establishment_path, account_id, to_enc, subject_enc, body_enc, related_type, related_id, created_by) VALUES (v_est, v_path, p_account, acc.email_enc, p_subject_enc, p_body_enc, p_related_type, p_related_id, app.user_id()) RETURNING id INTO v_id;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id) VALUES (v_path, app.user_id(), 'mun.email_queued', 'email', v_id::text);
  RETURN v_id;
END $$;
CREATE FUNCTION mun.claim_emails(p_limit integer DEFAULT 20) RETURNS TABLE(r_id uuid, r_to bytea, r_subject bytea, r_body bytea) LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  UPDATE mun.emails m SET attempts = attempts + 1 WHERE m.id IN (SELECT id FROM mun.emails WHERE status = 'QUEUED' AND attempts < 5 ORDER BY created_at LIMIT LEAST(p_limit, 100) FOR UPDATE SKIP LOCKED) RETURNING m.id, m.to_enc, m.subject_enc, m.body_enc $$;
CREATE FUNCTION mun.mark_email(p_id uuid, p_ok boolean) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  UPDATE mun.emails SET status = CASE WHEN p_ok THEN 'SENT' WHEN attempts >= 5 THEN 'FAILED' ELSE 'QUEUED' END, sent_at = CASE WHEN p_ok THEN now() END WHERE id = p_id $$;

-- ===== Avertissements et mises en demeure : validation par une seconde personne pour la mise en demeure =====
CREATE TABLE mun.warnings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), reference text NOT NULL UNIQUE, establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  account_id uuid NOT NULL REFERENCES portal.accounts(id), report_id uuid REFERENCES mun.reports(id), level text NOT NULL CHECK (level IN ('INFORMATION','AVERTISSEMENT','MISE_EN_DEMEURE')),
  subject_enc bytea NOT NULL, body_enc bytea NOT NULL, legal_reference text, deadline_on date, status text NOT NULL CHECK (status IN ('DRAFT','PENDING_APPROVAL','ISSUED','ACKNOWLEDGED','WITHDRAWN')),
  drafted_by uuid NOT NULL, approved_by uuid, issued_at timestamptz, acknowledged_at timestamptz, withdrawn_by uuid, withdrawn_reason_enc bytea, created_at timestamptz NOT NULL DEFAULT now());
CREATE FUNCTION mun.draft_warning(p_account uuid, p_report uuid, p_level text, p_subject_enc bytea, p_body_enc bytea, p_legal_ref text, p_deadline date) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE acc portal.accounts; u iam.users; v_id uuid; v_y integer := extract(year FROM current_date)::int;
BEGIN
  IF NOT civil.has_perm('warnings.issue') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de rédiger un avertissement' USING ERRCODE = 'CV002'; END IF;
  IF p_level NOT IN ('INFORMATION','AVERTISSEMENT','MISE_EN_DEMEURE') THEN RAISE EXCEPTION 'Niveau d''avertissement inconnu' USING ERRCODE = 'CV001'; END IF;
  SELECT * INTO acc FROM portal.accounts WHERE id = p_account AND status = 'ACTIVE';
  IF NOT FOUND OR NOT app.in_scope(acc.establishment_path) THEN RAISE EXCEPTION 'Destinataire introuvable' USING ERRCODE = '42501'; END IF;
  IF p_level = 'MISE_EN_DEMEURE' AND (p_legal_ref IS NULL OR length(btrim(p_legal_ref)) = 0) THEN RAISE EXCEPTION 'Une mise en demeure cite son fondement juridique' USING ERRCODE = 'CV004'; END IF;
  IF p_level = 'MISE_EN_DEMEURE' AND (p_deadline IS NULL OR p_deadline <= current_date) THEN RAISE EXCEPTION 'Une mise en demeure fixe un délai futur' USING ERRCODE = 'CV004'; END IF;
  IF p_deadline IS NOT NULL AND p_deadline <= current_date THEN RAISE EXCEPTION 'Le délai doit être dans le futur' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO u FROM iam.users WHERE id = app.user_id();
  INSERT INTO mun.warnings(reference, establishment_id, establishment_path, account_id, report_id, level, subject_enc, body_enc, legal_reference, deadline_on, status, drafted_by)
    VALUES ('AV-' || upper((SELECT code FROM est.establishments WHERE id = u.establishment_id)) || '-' || v_y || '-' || lpad(fin.next_seq(u.establishment_id, 'WARNING', v_y)::text, 6, '0'),
            u.establishment_id, u.establishment_path, p_account, p_report, p_level, p_subject_enc, p_body_enc, p_legal_ref, p_deadline, 'DRAFT', app.user_id()) RETURNING id INTO v_id;
  RETURN v_id;
END $$;
CREATE FUNCTION mun.submit_warning_for_approval(p_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE w mun.warnings;
BEGIN
  SELECT * INTO w FROM mun.warnings WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(w.establishment_path) THEN RAISE EXCEPTION 'Avertissement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF w.drafted_by <> app.user_id() THEN RAISE EXCEPTION 'Seul l''auteur soumet son avertissement' USING ERRCODE = 'CV003'; END IF;
  IF w.status <> 'DRAFT' OR w.level <> 'MISE_EN_DEMEURE' THEN RAISE EXCEPTION 'Seule une mise en demeure en brouillon se soumet à validation' USING ERRCODE = 'CV001'; END IF;
  UPDATE mun.warnings SET status = 'PENDING_APPROVAL' WHERE id = p_id;
END $$;
CREATE FUNCTION mun.issue_warning(p_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE w mun.warnings; acc portal.accounts; v_thread uuid;
BEGIN
  SELECT * INTO w FROM mun.warnings WHERE id = p_id FOR UPDATE;
  IF NOT FOUND OR NOT app.in_scope(w.establishment_path) THEN RAISE EXCEPTION 'Avertissement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF w.level = 'MISE_EN_DEMEURE' THEN
    IF w.status <> 'PENDING_APPROVAL' THEN RAISE EXCEPTION 'Une mise en demeure doit d''abord être soumise à validation' USING ERRCODE = 'CV001'; END IF;
    IF NOT civil.has_perm('warnings.approve') THEN RAISE EXCEPTION 'La validation d''une mise en demeure exige une habilitation spécifique' USING ERRCODE = 'CV002'; END IF;
    IF app.user_id() = w.drafted_by THEN RAISE EXCEPTION 'Séparation des tâches : l''auteur d''une mise en demeure ne peut pas la valider' USING ERRCODE = 'CV003'; END IF;
    UPDATE mun.warnings SET status = 'ISSUED', approved_by = app.user_id(), issued_at = now() WHERE id = p_id;
  ELSE
    IF w.status <> 'DRAFT' THEN RAISE EXCEPTION 'Cet avertissement est déjà envoyé' USING ERRCODE = 'CV005'; END IF;
    IF NOT civil.has_perm('warnings.issue') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''envoyer un avertissement' USING ERRCODE = 'CV002'; END IF;
    UPDATE mun.warnings SET status = 'ISSUED', issued_at = now() WHERE id = p_id;
  END IF;
  SELECT * INTO acc FROM portal.accounts WHERE id = w.account_id;
  INSERT INTO mun.threads(establishment_id, establishment_path, account_id, related_type, related_id, subject, created_by) VALUES (w.establishment_id, w.establishment_path, w.account_id, 'WARNING', p_id, 'Avertissement ' || w.reference, app.user_id()) RETURNING id INTO v_thread;
  INSERT INTO mun.thread_messages(thread_id, establishment_path, sender_kind, sender_user, body_enc) VALUES (v_thread, w.establishment_path, 'AGENT', app.user_id(), w.body_enc);   -- le citoyen le lit dans sa messagerie
  PERFORM ntf.queue_sms_internal('WARNING_ISSUED', jsonb_build_object('ref', w.reference), acc.phone_enc, acc.phone_hash);
  IF acc.email_enc IS NOT NULL AND acc.email_consent_at IS NOT NULL THEN
    INSERT INTO mun.emails(establishment_id, establishment_path, account_id, to_enc, subject_enc, body_enc, related_type, related_id, created_by) VALUES (w.establishment_id, w.establishment_path, w.account_id, acc.email_enc, w.subject_enc, w.body_enc, 'WARNING', p_id, app.user_id()); END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, details) VALUES (w.establishment_path, app.user_id(), 'mun.warning_issued', 'warning', p_id::text, jsonb_build_object('level', w.level));
END $$;
CREATE FUNCTION mun.withdraw_warning(p_id uuid, p_reason_enc bytea) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE w mun.warnings;
BEGIN
  SELECT * INTO w FROM mun.warnings WHERE id = p_id FOR UPDATE;
  IF NOT FOUND OR NOT app.in_scope(w.establishment_path) THEN RAISE EXCEPTION 'Avertissement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('warnings.approve') THEN RAISE EXCEPTION 'Le retrait d''un avertissement exige une habilitation spécifique' USING ERRCODE = 'CV002'; END IF;
  IF w.status = 'WITHDRAWN' THEN RAISE EXCEPTION 'Cet avertissement est déjà retiré' USING ERRCODE = 'CV005'; END IF;
  IF p_reason_enc IS NULL THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
  UPDATE mun.warnings SET status = 'WITHDRAWN', withdrawn_by = app.user_id(), withdrawn_reason_enc = p_reason_enc WHERE id = p_id;   -- l'avertissement est conservé, jamais effacé
END $$;
CREATE FUNCTION portal.my_warnings(p_token bytea) RETURNS TABLE(r_reference text, r_level text, r_subject bytea, r_body bytea, r_deadline date, r_status text, r_issued_at timestamptz) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  RETURN QUERY SELECT w.reference, w.level, w.subject_enc, w.body_enc, w.deadline_on, w.status, w.issued_at FROM mun.warnings w WHERE w.account_id = a.r_id AND w.status IN ('ISSUED','ACKNOWLEDGED') ORDER BY w.issued_at DESC LIMIT 50;
END $$;
CREATE FUNCTION portal.acknowledge_warning(p_token bytea, p_ref text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM portal.account_of(p_token);
  IF a.r_id IS NULL THEN RAISE EXCEPTION 'Votre session a expiré. Reconnectez-vous.' USING ERRCODE = 'CV002'; END IF;
  UPDATE mun.warnings SET status = 'ACKNOWLEDGED', acknowledged_at = now() WHERE reference = upper(btrim(p_ref)) AND account_id = a.r_id AND status = 'ISSUED';   -- accuser réception n'est pas reconnaître les faits
  IF NOT FOUND THEN RAISE EXCEPTION 'Avertissement introuvable' USING ERRCODE = '42501'; END IF;
END $$;

-- Suivi public étendu aux signalements (préfixe S-)
CREATE OR REPLACE FUNCTION portal.track(p_reference text) RETURNS TABLE(r_found boolean, r_status text, r_updated_on date, r_establishment text) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_ref text := upper(btrim(COALESCE(p_reference, ''))); v_status text; v_date date; v_est uuid;
BEGIN
  IF v_ref LIKE 'P-%' THEN
    SELECT CASE p.status WHEN 'PENDING' THEN 'RECU' WHEN 'CONVERTED' THEN 'EN_COURS' WHEN 'REJECTED' THEN 'REFUSE' ELSE 'EXPIRE' END, COALESCE(p.handled_at, p.created_at)::date, p.establishment_id
      INTO v_status, v_date, v_est FROM portal.predeclarations p WHERE p.reference = v_ref;
  ELSIF v_ref LIKE 'S-%' THEN
    SELECT mun.report_public_status(r.status), r.updated_at::date, r.origin_establishment_id INTO v_status, v_date, v_est FROM mun.reports r WHERE r.reference = v_ref;   -- un brouillon reste privé
  ELSE
    SELECT portal.public_status(d.status), d.updated_at::date, d.establishment_id INTO v_status, v_date, v_est FROM civil.birth_declarations d WHERE d.reference = v_ref;
  END IF;
  IF v_status IS NULL THEN RETURN QUERY SELECT false, 'INCONNU'::text, NULL::date, NULL::text; RETURN; END IF;
  RETURN QUERY SELECT true, v_status, v_date, (SELECT name FROM est.establishments WHERE id = v_est);
END $$;

-- ===== Déclencheurs, RLS, privilèges =====
CREATE TRIGGER workflow BEFORE UPDATE ON mun.reports FOR EACH ROW EXECUTE FUNCTION mun.report_workflow();
CREATE TRIGGER zz_after AFTER UPDATE ON mun.reports FOR EACH ROW EXECUTE FUNCTION mun.report_after();
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['mun.reports','mun.report_evidence','mun.report_history','mun.threads','mun.thread_messages','mun.emails','mun.warnings'] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t); EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t); END LOOP; END $$;
CREATE POLICY scope ON mun.reports FOR SELECT USING (status <> 'DRAFT' AND app.in_scope(establishment_path) AND (NOT confidential OR civil.has_perm('reports.manage_confidential')));
CREATE POLICY scope_update ON mun.reports FOR UPDATE USING (status <> 'DRAFT' AND app.in_scope(establishment_path) AND (NOT confidential OR civil.has_perm('reports.manage_confidential')))
  WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY read_scope ON mun.report_evidence FOR SELECT USING (app.in_scope(establishment_path) AND (NOT confidential OR civil.has_perm('reports.manage_confidential')));
CREATE POLICY read_scope ON mun.report_history FOR SELECT USING (app.in_scope(establishment_path) AND (NOT confidential OR civil.has_perm('reports.manage_confidential')));
CREATE POLICY read_scope ON mun.threads FOR SELECT USING (app.in_scope(establishment_path));
CREATE POLICY read_scope ON mun.thread_messages FOR SELECT USING (app.in_scope(establishment_path));
CREATE POLICY read_scope ON mun.warnings FOR SELECT USING (app.in_scope(establishment_path));
-- mun.emails : aucune politique = inaccessible au compte applicatif (fonctions seulement)
GRANT SELECT ON mun.report_categories TO civitas_app;
GRANT SELECT (id, reference, origin_establishment_id, establishment_id, establishment_path, category, confidential, status, latitude, longitude, accuracy_m, public_note, assigned_to, due_on, version, created_at, submitted_at, updated_at) ON mun.reports TO civitas_app;
GRANT UPDATE (status, public_note, assigned_to, resolution_enc) ON mun.reports TO civitas_app;
GRANT SELECT (id, report_id, establishment_path, confidential, file_sha256, size_bytes, mime, captured_at, latitude, longitude, av_status, uploaded_at) ON mun.report_evidence TO civitas_app;
GRANT SELECT ON mun.report_history TO civitas_app;
GRANT SELECT (id, establishment_id, establishment_path, related_type, related_id, subject, status, created_by, created_at, closed_at) ON mun.threads TO civitas_app;
GRANT SELECT (id, thread_id, establishment_path, sender_kind, sender_user, created_at) ON mun.thread_messages TO civitas_app;
GRANT SELECT (id, reference, establishment_id, establishment_path, report_id, level, legal_reference, deadline_on, status, drafted_by, approved_by, issued_at, acknowledged_at, created_at) ON mun.warnings TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA mun TO civitas_auth;  GRANT SELECT ON ALL TABLES IN SCHEMA portal TO civitas_auth;  GRANT UPDATE ON portal.accounts TO civitas_auth;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['mun.report_after()','mun.set_evidence_av(uuid, text)','mun.read_report(uuid, text)','mun.request_evidence(uuid, text)','mun.reveal_reporter(uuid, text)','mun.open_thread(uuid, text, text, uuid, bytea)',
    'mun.agent_post(uuid, bytea)','mun.close_thread(uuid)','mun.agent_thread_messages(uuid, text)','mun.send_email(uuid, bytea, bytea, text, uuid)','mun.claim_emails(integer)','mun.mark_email(uuid, boolean)',
    'mun.draft_warning(uuid, uuid, text, bytea, bytea, text, date)','mun.submit_warning_for_approval(uuid)','mun.issue_warning(uuid)','mun.withdraw_warning(uuid, bytea)',
    'portal.account_of(bytea)','portal.start_report(bytea, text, bytea, numeric, numeric, integer, bytea)','portal.add_evidence(bytea, uuid, text, bytea, bigint, text, timestamptz, numeric, numeric)',
    'portal.submit_report(bytea, uuid)','portal.my_reports(bytea)','portal.my_threads(bytea)','portal.thread_messages(bytea, uuid)','portal.citizen_post(bytea, uuid, bytea)','portal.set_email(bytea, bytea, bytea, boolean)',
    'portal.my_warnings(bytea)','portal.acknowledge_warning(bytea, text)'] LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO civitas_auth', f); EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC', f);
    IF f NOT IN ('mun.report_after()','portal.account_of(bytea)') THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO civitas_app', f); END IF; END LOOP; END $$;
GRANT EXECUTE ON FUNCTION mun.nearby_reports(numeric, numeric, integer, integer), mun.report_public_status(text), mun.distance_m(numeric, numeric, numeric, numeric) TO civitas_app;
-- portal.account_of reste INTERNE (jamais accordée à l'application).

-- ===== Compléments : répondre à l'auteur d'un signalement SANS connaître son identité ; file d'analyse des preuves =====
CREATE FUNCTION mun.open_report_thread(p_report uuid, p_subject text, p_body_enc bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r mun.reports;
BEGIN
  SELECT * INTO r FROM mun.reports WHERE id = p_report AND status <> 'DRAFT';
  IF NOT FOUND OR NOT app.in_scope(r.establishment_path) OR (r.confidential AND NOT civil.has_perm('reports.manage_confidential')) THEN RAISE EXCEPTION 'Signalement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  RETURN mun.open_thread(r.account_id, p_subject, 'REPORT', p_report, p_body_enc);
END $$;
CREATE FUNCTION mun.send_report_email(p_report uuid, p_subject_enc bytea, p_body_enc bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r mun.reports;
BEGIN
  SELECT * INTO r FROM mun.reports WHERE id = p_report AND status <> 'DRAFT';
  IF NOT FOUND OR NOT app.in_scope(r.establishment_path) OR (r.confidential AND NOT civil.has_perm('reports.manage_confidential')) THEN RAISE EXCEPTION 'Signalement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  RETURN mun.send_email(r.account_id, p_subject_enc, p_body_enc, 'REPORT', p_report);
END $$;
CREATE FUNCTION mun.pending_evidence(p_limit integer DEFAULT 50) RETURNS TABLE(r_id uuid, r_storage_key text, r_mime text) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF NOT civil.has_perm('reports.scan') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter la file d''analyse' USING ERRCODE = 'CV002'; END IF;
  RETURN QUERY SELECT e.id, e.storage_key, e.mime FROM mun.report_evidence e WHERE e.av_status = 'PENDING' ORDER BY e.uploaded_at LIMIT LEAST(GREATEST(p_limit, 1), 200);
END $$;
ALTER FUNCTION mun.open_report_thread(uuid, text, bytea) OWNER TO civitas_auth;  ALTER FUNCTION mun.send_report_email(uuid, bytea, bytea) OWNER TO civitas_auth;  ALTER FUNCTION mun.pending_evidence(integer) OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION mun.open_report_thread(uuid, text, bytea), mun.send_report_email(uuid, bytea, bytea), mun.pending_evidence(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION mun.open_report_thread(uuid, text, bytea), mun.send_report_email(uuid, bytea, bytea), mun.pending_evidence(integer) TO civitas_app;
