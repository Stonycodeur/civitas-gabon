-- 009 : mariages, décès, reconnaissances (événements d'état civil), mentions marginales, citoyens, archives numérisées, réclamations, courriers.
-- AUCUNE valeur juridique supposée : les règles manquantes sont créées avec une valeur NULL (= pas de contrôle) et « A_VALIDER ».
CREATE SCHEMA IF NOT EXISTS arch; CREATE SCHEMA IF NOT EXISTS mun;
GRANT CREATE ON SCHEMA arch, mun TO civitas_auth;  GRANT USAGE ON SCHEMA arch, mun TO civitas_app, civitas_auth;
ALTER TABLE civil.registers DROP CONSTRAINT registers_kind_check;
ALTER TABLE civil.registers ADD CONSTRAINT registers_kind_check CHECK (kind IN ('BIRTH','MARRIAGE','DEATH','RECOGNITION'));

INSERT INTO iam.permissions(code, family, legal) VALUES ('civil.recognitions.create','Autres actes',false),('civil.events.review','Autres actes',false),
 ('civil.events.approve','Autres actes',true),('civil.events.register','Autres actes',true),('archives.read','Archives',false),('archives.manage','Archives',false),
 ('complaints.manage','Municipal',false),('mail.manage','Municipal',false);
INSERT INTO iam.role_permissions(role_code, permission_code) VALUES
 ('OFFICIER_EC','civil.events.review'),('OFFICIER_EC','civil.events.approve'),('OFFICIER_EC','civil.events.register'),('OFFICIER_EC','civil.recognitions.create'),('OFFICIER_EC','archives.read'),
 ('AGENT_ADMIN','civil.events.review'),('AGENT_ADMIN','civil.recognitions.create'),('AGENT_ADMIN','complaints.manage'),('AGENT_ADMIN','mail.manage'),
 ('ARCHIVISTE','archives.read'),('ARCHIVISTE','archives.manage'),('ETAB_ADMIN','complaints.manage'),('ETAB_ADMIN','mail.manage'),('ETAB_ADMIN','archives.read');

INSERT INTO cfg.legal_rules(code, version, valid_from, value, legal_reference) VALUES
 ('death.declaration_deadline', 1, DATE '2022-06-15', '{"days":null}', 'Code civil (loi n° 15/72) / loi n° 008/2022 — délai de déclaration d''un décès : valeur à renseigner par le service juridique (aucune valeur supposée).'),
 ('marriage.minimum_age_years', 1, DATE '2021-09-16', '{"years":null}', 'Code civil (loi n° 15/72) modifié — âge minimum au mariage : valeur à renseigner par le service juridique (aucune valeur supposée).'),
 ('marriage.banns_days', 1, DATE '2021-09-16', '{"days":null}', 'Code civil — délai de publication des bans avant la célébration : valeur à renseigner par le service juridique (aucune valeur supposée).'),
 ('civil.event_act_prefixes', 1, DATE '2022-06-15', '{"MARRIAGE":"MAR","DEATH":"DEC","RECOGNITION":"REC","seq_digits":6}', 'Loi n° 008/2022 — format de numérotation des actes : à confirmer par la Direction de l''état civil.'),
 ('archive.retention_years', 1, DATE '2026-01-29', '{"years":null}', 'Ordonnance du 29 janvier 2026 relative à l''archivage électronique — durée de conservation : valeur à renseigner (NULL = conservation illimitée, jamais d''élimination).'),
 ('complaint.response_days', 1, DATE '2026-01-01', '{"days":null}', 'Délai de réponse aux réclamations : à fixer par la collectivité (NULL = aucun délai suivi).');

-- ===== Événements d'état civil =====
CREATE TABLE civil.events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), kind text NOT NULL CHECK (kind IN ('MARRIAGE','DEATH','RECOGNITION')), reference text NOT NULL UNIQUE,
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  status text NOT NULL CHECK (status IN ('DRAFT','SUBMITTED','UNDER_REVIEW','INCOMPLETE','APPROVED','REJECTED','REGISTERED','CANCELLED')),
  event_date date NOT NULL, party_a_birth_date date, party_b_birth_date date, declared_on date NOT NULL DEFAULT current_date, deadline_due date, late boolean,
  content_encrypted bytea NOT NULL, content_sha256 bytea NOT NULL CHECK (octet_length(content_sha256) = 32), status_reason_enc bytea,
  created_by uuid NOT NULL, reviewed_by uuid, approved_by uuid, approved_at timestamptz, rejected_by uuid, registered_by uuid, registered_at timestamptz, cancelled_by uuid,
  version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX events_path_gist ON civil.events USING gist (establishment_path);
CREATE TABLE civil.event_history (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), event_id uuid NOT NULL REFERENCES civil.events(id), establishment_path ltree NOT NULL,
  from_status text, to_status text NOT NULL, actor uuid, occurred_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE civil.event_acts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), event_id uuid NOT NULL REFERENCES civil.events(id), kind text NOT NULL,
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL, register_id uuid NOT NULL REFERENCES civil.registers(id),
  act_number text NOT NULL, seq integer NOT NULL, version integer NOT NULL DEFAULT 1, supersedes_id uuid REFERENCES civil.event_acts(id),
  content_encrypted bytea NOT NULL, content_sha256 bytea NOT NULL CHECK (octet_length(content_sha256) = 32), registered_by uuid NOT NULL, registered_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (act_number, version), UNIQUE (event_id, version), UNIQUE (register_id, seq, version));
CREATE TABLE civil.event_rectifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), act_id uuid NOT NULL REFERENCES civil.event_acts(id), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  status text NOT NULL DEFAULT 'REQUESTED' CHECK (status IN ('REQUESTED','APPROVED','REJECTED')), reason_enc bytea NOT NULL, new_content_encrypted bytea NOT NULL,
  new_content_sha256 bytea NOT NULL CHECK (octet_length(new_content_sha256) = 32), requested_by uuid NOT NULL, requested_at timestamptz NOT NULL DEFAULT now(),
  decision_reference text, decided_by uuid, decided_at timestamptz, new_act_id uuid REFERENCES civil.event_acts(id) DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE civil.marginal_mentions (   -- annotation en marge d'un acte : l'acte lui-même n'est jamais modifié
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), act_kind text NOT NULL CHECK (act_kind IN ('BIRTH','MARRIAGE','DEATH','RECOGNITION')), act_id uuid NOT NULL,
  establishment_id uuid NOT NULL, establishment_path ltree NOT NULL, text_enc bytea NOT NULL, decision_reference text NOT NULL CHECK (length(btrim(decision_reference)) > 0),
  added_by uuid NOT NULL, added_at timestamptz NOT NULL DEFAULT now());
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['civil.event_history','civil.event_acts','civil.marginal_mentions'] LOOP
    EXECUTE format('CREATE TRIGGER append_only BEFORE UPDATE OR DELETE ON %s FOR EACH ROW EXECUTE FUNCTION app.append_only()', t);
    EXECUTE format('CREATE TRIGGER no_truncate BEFORE TRUNCATE ON %s FOR EACH STATEMENT EXECUTE FUNCTION app.append_only()', t); END LOOP; END $$;

CREATE FUNCTION civil.event_create_perm(p_kind text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p_kind WHEN 'MARRIAGE' THEN 'civil.marriages.create' WHEN 'DEATH' THEN 'civil.deaths.create' ELSE 'civil.recognitions.create' END $$;

CREATE FUNCTION civil.event_rules(NEW civil.events) RETURNS civil.events LANGUAGE plpgsql STABLE AS $$
DECLARE v_years integer; v_days integer;
BEGIN
  IF NEW.kind = 'MARRIAGE' THEN
    IF NEW.party_a_birth_date IS NULL OR NEW.party_b_birth_date IS NULL THEN RAISE EXCEPTION 'Les dates de naissance des deux futurs époux sont obligatoires' USING ERRCODE = 'CV004'; END IF;
    v_years := (cfg.rule('marriage.minimum_age_years', NEW.declared_on)->>'years')::integer;
    IF v_years IS NOT NULL AND (age(NEW.event_date, NEW.party_a_birth_date) < make_interval(years => v_years) OR age(NEW.event_date, NEW.party_b_birth_date) < make_interval(years => v_years)) THEN
      RAISE EXCEPTION 'Âge minimum non atteint (règle juridique en vigueur)' USING ERRCODE = 'CV001'; END IF;
    v_days := (cfg.rule('marriage.banns_days', NEW.declared_on)->>'days')::integer;
    IF v_days IS NOT NULL AND NEW.event_date < NEW.declared_on + v_days THEN RAISE EXCEPTION 'Délai de publication des bans non respecté' USING ERRCODE = 'CV001'; END IF;
  ELSE
    IF NEW.event_date > NEW.declared_on THEN RAISE EXCEPTION 'La date ne peut pas être dans le futur' USING ERRCODE = '23514'; END IF;
    IF NEW.kind = 'DEATH' THEN
      v_days := (cfg.rule('death.declaration_deadline', NEW.declared_on)->>'days')::integer;
      NEW.deadline_due := CASE WHEN v_days IS NULL THEN NULL ELSE NEW.event_date + v_days END;
      NEW.late := CASE WHEN v_days IS NULL THEN NULL ELSE NEW.declared_on > NEW.event_date + v_days END;
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE FUNCTION civil.event_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); v_t text; x record; v_ok boolean;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NEW.status NOT IN ('DRAFT','SUBMITTED') THEN RAISE EXCEPTION 'Un dossier démarre en brouillon ou soumis' USING ERRCODE = 'CV001'; END IF;
    IF NOT civil.has_perm(civil.event_create_perm(NEW.kind)) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de créer ce dossier' USING ERRCODE = 'CV002'; END IF;
    IF NEW.declared_on > current_date THEN RAISE EXCEPTION 'La date de déclaration ne peut pas être dans le futur' USING ERRCODE = '23514'; END IF;
    NEW := civil.event_rules(NEW);
    NEW.created_by := v_user; NEW.reference := 'E-' || left(NEW.kind, 3) || '-' || upper((SELECT code FROM est.establishments WHERE id = NEW.establishment_id)) || '-' || extract(year FROM current_date)::int
                      || '-' || lpad(doc.next_number(NEW.establishment_id, 'EVENT-' || NEW.kind)::text, 6, '0');
    NEW.version := 1; NEW.created_at := now(); NEW.updated_at := now();
    NEW.reviewed_by := NULL; NEW.approved_by := NULL; NEW.approved_at := NULL; NEW.rejected_by := NULL; NEW.registered_by := NULL; NEW.registered_at := NULL; NEW.cancelled_by := NULL;
    RETURN NEW;
  END IF;
  IF OLD.status IN ('REGISTERED','REJECTED','CANCELLED') THEN RAISE EXCEPTION 'Ce dossier est clos : il ne peut plus être modifié' USING ERRCODE = 'CV005'; END IF;
  IF NEW.id <> OLD.id OR NEW.kind <> OLD.kind OR NEW.reference <> OLD.reference OR NEW.establishment_id <> OLD.establishment_id OR NEW.created_by <> OLD.created_by OR NEW.declared_on <> OLD.declared_on THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  IF NEW.status = OLD.status THEN
    IF OLD.status NOT IN ('DRAFT','INCOMPLETE') THEN RAISE EXCEPTION 'Le dossier n''est modifiable qu''en brouillon ou lorsqu''un complément est demandé' USING ERRCODE = 'CV005'; END IF;
    IF OLD.status = 'DRAFT' AND v_user <> OLD.created_by THEN RAISE EXCEPTION 'Seul l''auteur peut modifier son brouillon' USING ERRCODE = 'CV003'; END IF;
    IF NOT civil.has_perm(civil.event_create_perm(OLD.kind)) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de modifier ce dossier' USING ERRCODE = 'CV002'; END IF;
    NEW := civil.event_rules(NEW);
  ELSE
    IF NEW.content_encrypted IS DISTINCT FROM OLD.content_encrypted OR NEW.content_sha256 IS DISTINCT FROM OLD.content_sha256 OR NEW.event_date <> OLD.event_date
       OR NEW.party_a_birth_date IS DISTINCT FROM OLD.party_a_birth_date OR NEW.party_b_birth_date IS DISTINCT FROM OLD.party_b_birth_date THEN
      RAISE EXCEPTION 'Le contenu ne se modifie pas pendant un changement d''état' USING ERRCODE = 'CV005'; END IF;
    v_t := OLD.status || '>' || NEW.status;
    -- table des transitions : permission requise, règle sur l'auteur (ONLY = doit être l'auteur ; NOT = ne doit pas l'être), motif obligatoire
    SELECT * INTO x FROM (VALUES
      ('DRAFT>SUBMITTED','@create','ONLY',false), ('INCOMPLETE>SUBMITTED','@create','ANY',false), ('SUBMITTED>UNDER_REVIEW','civil.events.review','NOT',false),
      ('UNDER_REVIEW>INCOMPLETE','civil.events.review','ANY',true), ('UNDER_REVIEW>APPROVED','civil.events.approve','NOT',false),
      ('UNDER_REVIEW>REJECTED','civil.events.approve','ANY',true), ('APPROVED>REJECTED','civil.events.approve','ANY',true), ('APPROVED>REGISTERED','civil.events.register','NOT',false),
      ('DRAFT>CANCELLED','@create_or_review','ANY',true), ('SUBMITTED>CANCELLED','@create_or_review','ANY',true), ('INCOMPLETE>CANCELLED','@create_or_review','ANY',true),
      ('UNDER_REVIEW>CANCELLED','@create_or_review','ANY',true), ('APPROVED>CANCELLED','civil.events.approve','ANY',true)) v(t, perm, author, reason) WHERE v.t = v_t;
    IF NOT FOUND THEN RAISE EXCEPTION 'Changement d''état interdit (% vers %)', OLD.status, NEW.status USING ERRCODE = 'CV001'; END IF;
    v_ok := CASE x.perm WHEN '@create' THEN civil.has_perm(civil.event_create_perm(OLD.kind))
                        WHEN '@create_or_review' THEN civil.has_perm(civil.event_create_perm(OLD.kind)) OR civil.has_perm('civil.events.review')
                        ELSE civil.has_perm(x.perm) END;
    IF NOT v_ok THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''effectuer cette opération (habilitation légale requise pour approuver et inscrire)' USING ERRCODE = 'CV002'; END IF;
    IF x.author = 'NOT' AND v_user = OLD.created_by THEN RAISE EXCEPTION 'Séparation des tâches : l''auteur du dossier ne peut pas effectuer cette opération' USING ERRCODE = 'CV003'; END IF;
    IF x.author = 'ONLY' AND v_user <> OLD.created_by THEN RAISE EXCEPTION 'Seul l''auteur peut soumettre son brouillon' USING ERRCODE = 'CV003'; END IF;
    IF x.reason AND (NEW.status_reason_enc IS NULL OR NEW.status_reason_enc IS NOT DISTINCT FROM OLD.status_reason_enc) THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
    IF NEW.status = 'UNDER_REVIEW' THEN NEW.reviewed_by := v_user; END IF;
    IF NEW.status = 'APPROVED' THEN NEW.approved_by := v_user; NEW.approved_at := now(); END IF;
    IF NEW.status = 'REJECTED' THEN NEW.rejected_by := v_user; END IF;
    IF NEW.status = 'REGISTERED' THEN NEW.registered_by := v_user; NEW.registered_at := now(); END IF;
    IF NEW.status = 'CANCELLED' THEN NEW.cancelled_by := v_user; END IF;
  END IF;
  NEW.version := OLD.version + 1; NEW.updated_at := now();
  RETURN NEW;
END $$;

CREATE FUNCTION civil.event_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_rule jsonb; v_reg uuid; v_seq integer; v_year integer; v_code text;
BEGIN
  IF NOT app.in_scope(NEW.establishment_path) THEN RAISE EXCEPTION 'Hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF TG_OP = 'INSERT' OR NEW.status <> OLD.status THEN
    INSERT INTO civil.event_history(event_id, establishment_path, from_status, to_status, actor) VALUES (NEW.id, NEW.establishment_path, CASE WHEN TG_OP = 'UPDATE' THEN OLD.status END, NEW.status, app.user_id());
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.status = 'REGISTERED' AND OLD.status = 'APPROVED' THEN
    v_rule := cfg.rule('civil.event_act_prefixes', current_date);
    IF v_rule IS NULL OR v_rule->>NEW.kind IS NULL THEN RAISE EXCEPTION 'Aucune règle de numérotation applicable' USING ERRCODE = 'CV001'; END IF;
    v_year := extract(year FROM NEW.registered_at)::int; SELECT code INTO v_code FROM est.establishments WHERE id = NEW.establishment_id;
    INSERT INTO civil.registers(establishment_id, establishment_path, kind, year) VALUES (NEW.establishment_id, NEW.establishment_path, NEW.kind, v_year) ON CONFLICT (establishment_id, kind, year) DO NOTHING;
    SELECT id, next_number INTO v_reg, v_seq FROM civil.registers WHERE establishment_id = NEW.establishment_id AND kind = NEW.kind AND year = v_year AND status = 'OPEN' FOR UPDATE;
    IF v_reg IS NULL THEN RAISE EXCEPTION 'Le registre de l''année est clos' USING ERRCODE = 'CV005'; END IF;
    UPDATE civil.registers SET next_number = next_number + 1 WHERE id = v_reg;
    INSERT INTO civil.event_acts(event_id, kind, establishment_id, establishment_path, register_id, act_number, seq, content_encrypted, content_sha256, registered_by)
      VALUES (NEW.id, NEW.kind, NEW.establishment_id, NEW.establishment_path, v_reg, (v_rule->>NEW.kind) || '-' || upper(v_code) || '-' || v_year || '-' || lpad(v_seq::text, (v_rule->>'seq_digits')::int, '0'),
              v_seq, NEW.content_encrypted, NEW.content_sha256, NEW.registered_by);
  END IF;
  RETURN NULL;
END $$;

CREATE FUNCTION civil.event_rect_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); a_est uuid; a_path ltree;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT civil.has_perm('civil.rectifications.request') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de demander une rectification' USING ERRCODE = 'CV002'; END IF;
    SELECT establishment_id, establishment_path INTO a_est, a_path FROM civil.event_acts WHERE id = NEW.act_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Acte introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
    IF EXISTS (SELECT 1 FROM civil.event_acts s WHERE s.supersedes_id = NEW.act_id) THEN RAISE EXCEPTION 'Cette version de l''acte a déjà été rectifiée' USING ERRCODE = 'CV005'; END IF;
    NEW.status := 'REQUESTED'; NEW.requested_by := v_user; NEW.requested_at := now(); NEW.establishment_id := a_est; NEW.establishment_path := a_path;
    NEW.decision_reference := NULL; NEW.decided_by := NULL; NEW.decided_at := NULL; NEW.new_act_id := NULL; RETURN NEW;
  END IF;
  IF OLD.status <> 'REQUESTED' THEN RAISE EXCEPTION 'Cette demande est déjà traitée' USING ERRCODE = 'CV005'; END IF;
  IF NEW.act_id <> OLD.act_id OR NEW.requested_by <> OLD.requested_by OR NEW.new_content_encrypted <> OLD.new_content_encrypted OR NEW.reason_enc <> OLD.reason_enc THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  IF NEW.status NOT IN ('APPROVED','REJECTED') THEN RAISE EXCEPTION 'Changement d''état interdit' USING ERRCODE = 'CV001'; END IF;
  IF NOT civil.has_perm('civil.rectifications.approve') THEN RAISE EXCEPTION 'La décision exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
  IF v_user = OLD.requested_by THEN RAISE EXCEPTION 'Séparation des tâches : le demandeur ne peut pas décider' USING ERRCODE = 'CV003'; END IF;
  IF NEW.decision_reference IS NULL OR length(btrim(NEW.decision_reference)) = 0 THEN RAISE EXCEPTION 'La référence de la décision est obligatoire' USING ERRCODE = 'CV004'; END IF;
  NEW.decided_by := v_user; NEW.decided_at := now(); NEW.new_act_id := CASE WHEN NEW.status = 'APPROVED' THEN gen_random_uuid() END; RETURN NEW;
END $$;
CREATE FUNCTION civil.event_rect_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a civil.event_acts;
BEGIN
  IF NOT app.in_scope(NEW.establishment_path) THEN RAISE EXCEPTION 'Hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF TG_OP = 'UPDATE' AND NEW.status = 'APPROVED' THEN
    SELECT * INTO a FROM civil.event_acts WHERE id = NEW.act_id FOR UPDATE;
    IF EXISTS (SELECT 1 FROM civil.event_acts s WHERE s.supersedes_id = a.id) THEN RAISE EXCEPTION 'Cette version de l''acte a déjà été rectifiée' USING ERRCODE = 'CV005'; END IF;
    INSERT INTO civil.event_acts(id, event_id, kind, establishment_id, establishment_path, register_id, act_number, seq, version, supersedes_id, content_encrypted, content_sha256, registered_by)
      VALUES (NEW.new_act_id, a.event_id, a.kind, a.establishment_id, a.establishment_path, a.register_id, a.act_number, a.seq, a.version + 1, a.id, NEW.new_content_encrypted, NEW.new_content_sha256, NEW.decided_by);
  END IF;
  RETURN NULL;
END $$;

-- Mention marginale : décision légale obligatoire ; l'acte reste intact (J4)
CREATE FUNCTION civil.add_mention(p_kind text, p_act uuid, p_text_enc bytea, p_ref text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_est uuid; v_path ltree; v_id uuid;
BEGIN
  IF p_kind = 'BIRTH' THEN SELECT establishment_id, establishment_path INTO v_est, v_path FROM civil.birth_acts WHERE id = p_act;
  ELSE SELECT establishment_id, establishment_path INTO v_est, v_path FROM civil.event_acts WHERE id = p_act AND kind = p_kind; END IF;
  IF v_path IS NULL OR NOT app.in_scope(v_path) THEN RAISE EXCEPTION 'Acte introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('civil.rectifications.approve') THEN RAISE EXCEPTION 'Une mention marginale exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
  IF p_ref IS NULL OR length(btrim(p_ref)) = 0 THEN RAISE EXCEPTION 'La référence de la décision est obligatoire' USING ERRCODE = 'CV004'; END IF;
  INSERT INTO civil.marginal_mentions(act_kind, act_id, establishment_id, establishment_path, text_enc, decision_reference, added_by) VALUES (p_kind, p_act, v_est, v_path, p_text_enc, p_ref, app.user_id()) RETURNING id INTO v_id;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, details) VALUES (v_path, app.user_id(), 'civil.mention_added', p_kind || '_act', p_act::text, jsonb_build_object('mention', v_id));
  RETURN v_id;
END $$;

CREATE FUNCTION civil.read_event_content(p_id uuid, p_motive text) RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE e civil.events;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO e FROM civil.events WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(e.establishment_path) THEN RAISE EXCEPTION 'Dossier introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT (civil.has_perm(civil.event_create_perm(e.kind)) OR civil.has_perm('civil.events.review') OR civil.has_perm('civil.events.approve') OR civil.has_perm('civil.events.register')) THEN
    RAISE EXCEPTION 'Vous n''avez pas le droit de consulter ce dossier' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (e.establishment_path, app.user_id(), 'civil.consult', 'event', p_id::text, p_motive);
  RETURN e.content_encrypted;
END $$;

-- ===== Citoyens : dossier administratif à finalité limitée (jamais une base de surveillance) =====
CREATE TABLE civil.citizens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  national_id_hash bytea CHECK (national_id_hash IS NULL OR octet_length(national_id_hash) = 32), name_hash bytea NOT NULL CHECK (octet_length(name_hash) = 32), birth_date date,
  content_encrypted bytea NOT NULL, content_sha256 bytea NOT NULL CHECK (octet_length(content_sha256) = 32), status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','ARCHIVED')),
  created_by uuid NOT NULL, version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX citizens_hash_idx ON civil.citizens (name_hash); CREATE INDEX citizens_nid_idx ON civil.citizens (national_id_hash);
CREATE FUNCTION civil.citizen_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF app.user_id() IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT civil.has_perm('citizens.create') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de créer un dossier citoyen' USING ERRCODE = 'CV002'; END IF;
    NEW.created_by := app.user_id(); NEW.version := 1; NEW.created_at := now(); NEW.updated_at := now(); RETURN NEW; END IF;
  IF NOT civil.has_perm('citizens.update') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de modifier un dossier citoyen' USING ERRCODE = 'CV002'; END IF;
  IF NEW.id <> OLD.id OR NEW.establishment_id <> OLD.establishment_id OR NEW.created_by <> OLD.created_by THEN RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  NEW.version := OLD.version + 1; NEW.updated_at := now(); RETURN NEW;
END $$;
-- Recherche par empreintes : MOTIF obligatoire et journalisé, résultats limités au périmètre ; aucun contenu renvoyé.
CREATE FUNCTION civil.find_citizen(p_name_hash bytea, p_national_hash bytea, p_motive text) RETURNS TABLE(r_id uuid, r_birth_date date, r_version integer) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_n integer;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  IF NOT civil.has_perm('citizens.read') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de rechercher un citoyen' USING ERRCODE = 'CV002'; END IF;
  IF p_name_hash IS NULL AND p_national_hash IS NULL THEN RAISE EXCEPTION 'Critère de recherche obligatoire' USING ERRCODE = 'CV004'; END IF;
  SELECT count(*) INTO v_n FROM civil.citizens c WHERE app.in_scope(c.establishment_path) AND (p_name_hash IS NULL OR c.name_hash = p_name_hash) AND (p_national_hash IS NULL OR c.national_id_hash = p_national_hash);
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, motive, details) VALUES (app.est_path(), app.user_id(), 'civil.citizen_search', 'citizen', p_motive, jsonb_build_object('results', v_n));
  RETURN QUERY SELECT c.id, c.birth_date, c.version FROM civil.citizens c WHERE app.in_scope(c.establishment_path) AND (p_name_hash IS NULL OR c.name_hash = p_name_hash) AND (p_national_hash IS NULL OR c.national_id_hash = p_national_hash) LIMIT 20;
END $$;
CREATE FUNCTION civil.read_citizen_content(p_id uuid, p_motive text) RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE c civil.citizens;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO c FROM civil.citizens WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(c.establishment_path) THEN RAISE EXCEPTION 'Dossier introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('citizens.read') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter ce dossier' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (c.establishment_path, app.user_id(), 'civil.consult', 'citizen', p_id::text, p_motive);
  RETURN c.content_encrypted;
END $$;

-- ===== Archives numérisées : originaux conservés, antivirus, OCR jamais appliqué automatiquement (RG9) =====
CREATE TABLE arch.documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  register_kind text NOT NULL CHECK (register_kind IN ('BIRTH','MARRIAGE','DEATH','RECOGNITION','OTHER')), register_year integer NOT NULL CHECK (register_year BETWEEN 1800 AND 2200),
  title text NOT NULL CHECK (length(btrim(title)) > 0), storage_key text NOT NULL UNIQUE CHECK (storage_key ~ '^[a-z0-9/_-]{10,200}$'),
  file_sha256 bytea NOT NULL CHECK (octet_length(file_sha256) = 32), size_bytes bigint NOT NULL CHECK (size_bytes > 0),
  mime text NOT NULL CHECK (mime IN ('application/pdf','image/png','image/jpeg','image/tiff')), page_count integer CHECK (page_count IS NULL OR page_count > 0),
  av_status text NOT NULL DEFAULT 'PENDING' CHECK (av_status IN ('PENDING','CLEAN','INFECTED')), version integer NOT NULL DEFAULT 1, supersedes_id uuid REFERENCES arch.documents(id),
  retention_until date, uploaded_by uuid NOT NULL, uploaded_at timestamptz NOT NULL DEFAULT now(), eliminated_at timestamptz);
CREATE FUNCTION arch.docs_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_years integer;
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Les originaux numérisés ne se suppriment pas' USING ERRCODE = 'CV005'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF app.user_id() IS NULL OR NOT civil.has_perm('archives.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''ajouter une archive' USING ERRCODE = 'CV002'; END IF;
    NEW.av_status := 'PENDING'; NEW.uploaded_by := app.user_id(); NEW.uploaded_at := now(); NEW.eliminated_at := NULL;
    v_years := (cfg.rule('archive.retention_years')->>'years')::integer;
    NEW.retention_until := CASE WHEN v_years IS NULL THEN NULL ELSE current_date + make_interval(years => v_years)::interval END; RETURN NEW;
  END IF;
  IF current_user <> 'civitas_auth' THEN RAISE EXCEPTION 'Un original numérisé est immuable (seules les procédures dédiées le font évoluer)' USING ERRCODE = 'CV005'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER guard BEFORE INSERT OR UPDATE OR DELETE ON arch.documents FOR EACH ROW EXECUTE FUNCTION arch.docs_guard();
CREATE TRIGGER fill_path BEFORE INSERT ON arch.documents FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TABLE arch.ocr_suggestions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), document_id uuid NOT NULL REFERENCES arch.documents(id), establishment_path ltree NOT NULL, page integer NOT NULL CHECK (page > 0),
  text_enc bytea NOT NULL, proposed_act_number text, confidence numeric(4,3) CHECK (confidence BETWEEN 0 AND 1),
  status text NOT NULL DEFAULT 'SUGGESTED' CHECK (status IN ('SUGGESTED','ACCEPTED','REJECTED')), reviewed_by uuid, reviewed_at timestamptz, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE arch.index_entries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), document_id uuid NOT NULL REFERENCES arch.documents(id), establishment_path ltree NOT NULL,
  page integer NOT NULL, act_number text NOT NULL, suggestion_id uuid REFERENCES arch.ocr_suggestions(id), created_by uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
CREATE TRIGGER entries_append_only BEFORE UPDATE OR DELETE ON arch.index_entries FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE FUNCTION arch.set_av_result(p_id uuid, p_result text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d arch.documents;
BEGIN
  SELECT * INTO d FROM arch.documents WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Archive introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('archives.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de déclarer un résultat d''analyse' USING ERRCODE = 'CV002'; END IF;
  IF p_result NOT IN ('CLEAN','INFECTED') THEN RAISE EXCEPTION 'Résultat d''analyse inconnu' USING ERRCODE = 'CV001'; END IF;
  IF d.av_status <> 'PENDING' THEN RAISE EXCEPTION 'Ce fichier a déjà été analysé' USING ERRCODE = 'CV005'; END IF;
  UPDATE arch.documents SET av_status = p_result WHERE id = p_id;
  IF p_result = 'INFECTED' THEN INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id) VALUES (d.establishment_path, app.user_id(), 'arch.infected_file', 'archive', p_id::text); END IF;
END $$;
CREATE FUNCTION arch.request_download(p_id uuid, p_motive text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d arch.documents;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO d FROM arch.documents WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Archive introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('archives.read') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter les archives' USING ERRCODE = 'CV002'; END IF;
  IF d.av_status <> 'CLEAN' THEN RAISE EXCEPTION 'Ce fichier n''a pas été validé par l''analyse antivirus' USING ERRCODE = 'CV005'; END IF;
  IF d.eliminated_at IS NOT NULL THEN RAISE EXCEPTION 'Cette archive a été éliminée' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (d.establishment_path, app.user_id(), 'arch.consult', 'archive', p_id::text, p_motive);
  RETURN d.storage_key;
END $$;
CREATE FUNCTION arch.eliminate(p_id uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d arch.documents;
BEGIN
  SELECT * INTO d FROM arch.documents WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Archive introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT (civil.has_perm('archives.manage') AND civil.has_perm('civil.rectifications.approve')) THEN RAISE EXCEPTION 'L''élimination exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
  IF d.retention_until IS NULL OR d.retention_until > current_date THEN RAISE EXCEPTION 'La durée de conservation légale n''est pas écoulée (ou n''est pas définie)' USING ERRCODE = 'CV005'; END IF;
  IF d.eliminated_at IS NOT NULL THEN RAISE EXCEPTION 'Cette archive est déjà éliminée' USING ERRCODE = 'CV005'; END IF;
  UPDATE arch.documents SET eliminated_at = now() WHERE id = p_id;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id) VALUES (d.establishment_path, app.user_id(), 'arch.eliminated', 'archive', p_id::text);
  RETURN d.storage_key;   -- l'application supprime ensuite l'objet ; la trace reste
END $$;
CREATE FUNCTION arch.add_suggestion(p_doc uuid, p_page integer, p_text_enc bytea, p_act_number text, p_conf numeric) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d arch.documents; v_id uuid;
BEGIN
  SELECT * INTO d FROM arch.documents WHERE id = p_doc;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Archive introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('archives.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''ajouter une suggestion' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO arch.ocr_suggestions(document_id, establishment_path, page, text_enc, proposed_act_number, confidence) VALUES (p_doc, d.establishment_path, p_page, p_text_enc, p_act_number, p_conf) RETURNING id INTO v_id;
  RETURN v_id;
END $$;
-- L'OCR ne SUGGÈRE que : seule la décision d'un humain crée une entrée d'index ; aucune fonction ne touche aux actes (RG9, cahier 3.8)
CREATE FUNCTION arch.review_suggestion(p_id uuid, p_accept boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE s arch.ocr_suggestions;
BEGIN
  SELECT * INTO s FROM arch.ocr_suggestions WHERE id = p_id FOR UPDATE;
  IF NOT FOUND OR NOT app.in_scope(s.establishment_path) THEN RAISE EXCEPTION 'Suggestion introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('archives.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de valider une suggestion' USING ERRCODE = 'CV002'; END IF;
  IF s.status <> 'SUGGESTED' THEN RAISE EXCEPTION 'Cette suggestion est déjà traitée' USING ERRCODE = 'CV005'; END IF;
  IF p_accept AND (s.proposed_act_number IS NULL OR length(btrim(s.proposed_act_number)) = 0) THEN RAISE EXCEPTION 'Aucun numéro d''acte à indexer' USING ERRCODE = 'CV004'; END IF;
  UPDATE arch.ocr_suggestions SET status = CASE WHEN p_accept THEN 'ACCEPTED' ELSE 'REJECTED' END, reviewed_by = app.user_id(), reviewed_at = now() WHERE id = p_id;
  IF p_accept THEN INSERT INTO arch.index_entries(document_id, establishment_path, page, act_number, suggestion_id, created_by) VALUES (s.document_id, s.establishment_path, s.page, s.proposed_act_number, p_id, app.user_id()); END IF;
END $$;

-- ===== Réclamations et courriers =====
CREATE TABLE mun.complaints (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), reference text NOT NULL UNIQUE, establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  category text NOT NULL CHECK (category IN ('VOIRIE','ASSAINISSEMENT','ECLAIRAGE','DECHETS','ETAT_CIVIL','AUTRE')),
  status text NOT NULL CHECK (status IN ('RECEIVED','ASSIGNED','IN_PROGRESS','RESOLVED','CLOSED','REJECTED')), body_enc bytea NOT NULL, resolution_enc bytea, due_on date,
  assigned_to uuid, created_by uuid NOT NULL, assigned_by uuid, resolved_by uuid, closed_by uuid, version integer NOT NULL DEFAULT 1,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE mun.complaint_history (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), complaint_id uuid NOT NULL REFERENCES mun.complaints(id), establishment_path ltree NOT NULL,
  from_status text, to_status text NOT NULL, actor uuid, occurred_at timestamptz NOT NULL DEFAULT now());
CREATE TRIGGER hist_append_only BEFORE UPDATE OR DELETE ON mun.complaint_history FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE FUNCTION mun.complaint_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); v_days integer; v_t text;
BEGIN
  IF v_user IS NULL OR NOT civil.has_perm('complaints.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de gérer les réclamations' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    v_days := (cfg.rule('complaint.response_days')->>'days')::integer;
    NEW.status := 'RECEIVED'; NEW.created_by := v_user; NEW.due_on := CASE WHEN v_days IS NULL THEN NULL ELSE current_date + v_days END;
    NEW.assigned_to := NULL; NEW.assigned_by := NULL; NEW.resolved_by := NULL; NEW.closed_by := NULL; NEW.resolution_enc := NULL; NEW.version := 1; NEW.created_at := now(); NEW.updated_at := now();
    NEW.reference := 'C-' || upper((SELECT code FROM est.establishments WHERE id = NEW.establishment_id)) || '-' || extract(year FROM current_date)::int || '-' || lpad(doc.next_number(NEW.establishment_id, 'COMPLAINT')::text, 6, '0');
    RETURN NEW; END IF;
  IF OLD.status IN ('CLOSED','REJECTED') THEN RAISE EXCEPTION 'Cette réclamation est close' USING ERRCODE = 'CV005'; END IF;
  IF NEW.id <> OLD.id OR NEW.reference <> OLD.reference OR NEW.establishment_id <> OLD.establishment_id OR NEW.created_by <> OLD.created_by OR NEW.body_enc <> OLD.body_enc OR NEW.category <> OLD.category OR NEW.due_on IS DISTINCT FROM OLD.due_on THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  v_t := OLD.status || '>' || NEW.status;
  IF v_t = 'RECEIVED>ASSIGNED' THEN
    IF NEW.assigned_to IS NULL OR NOT EXISTS (SELECT 1 FROM iam.effective_permissions(NEW.assigned_to) p WHERE p = 'complaints.manage') THEN RAISE EXCEPTION 'Désignez un agent de l''établissement habilité à traiter les réclamations' USING ERRCODE = 'CV004'; END IF;
    NEW.assigned_by := v_user;
  ELSIF v_t = 'ASSIGNED>IN_PROGRESS' THEN
    IF v_user <> OLD.assigned_to THEN RAISE EXCEPTION 'Seul l''agent désigné peut prendre en charge la réclamation' USING ERRCODE = 'CV003'; END IF;
  ELSIF v_t = 'IN_PROGRESS>RESOLVED' THEN
    IF v_user <> OLD.assigned_to THEN RAISE EXCEPTION 'Seul l''agent désigné peut résoudre la réclamation' USING ERRCODE = 'CV003'; END IF;
    IF NEW.resolution_enc IS NULL THEN RAISE EXCEPTION 'La réponse apportée est obligatoire' USING ERRCODE = 'CV004'; END IF; NEW.resolved_by := v_user;
  ELSIF v_t = 'RESOLVED>CLOSED' THEN
    IF v_user = OLD.assigned_to THEN RAISE EXCEPTION 'Séparation des tâches : la clôture est faite par une autre personne que celle qui a résolu' USING ERRCODE = 'CV003'; END IF; NEW.closed_by := v_user;
  ELSIF v_t IN ('RECEIVED>REJECTED','ASSIGNED>REJECTED') THEN
    IF NEW.resolution_enc IS NULL THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF; NEW.closed_by := v_user;
  ELSE RAISE EXCEPTION 'Changement d''état interdit (% vers %)', OLD.status, NEW.status USING ERRCODE = 'CV001'; END IF;
  IF NEW.status <> 'ASSIGNED' AND NEW.assigned_to IS DISTINCT FROM OLD.assigned_to THEN RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  NEW.version := OLD.version + 1; NEW.updated_at := now(); RETURN NEW;
END $$;
CREATE FUNCTION mun.complaint_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF TG_OP = 'INSERT' OR NEW.status <> OLD.status THEN
    INSERT INTO mun.complaint_history(complaint_id, establishment_path, from_status, to_status, actor) VALUES (NEW.id, NEW.establishment_path, CASE WHEN TG_OP = 'UPDATE' THEN OLD.status END, NEW.status, app.user_id()); END IF;
  RETURN NULL;
END $$;
CREATE FUNCTION mun.overdue_complaints() RETURNS TABLE(r_id uuid, r_reference text, r_due_on date, r_status text) LANGUAGE sql STABLE AS $$
  SELECT id, reference, due_on, status FROM mun.complaints WHERE due_on IS NOT NULL AND due_on < current_date AND status NOT IN ('RESOLVED','CLOSED','REJECTED') ORDER BY due_on $$;
CREATE TABLE mun.mail (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), direction text NOT NULL CHECK (direction IN ('IN','OUT')), reference text NOT NULL UNIQUE, establishment_id uuid NOT NULL REFERENCES est.establishments(id),
  establishment_path ltree NOT NULL, status text NOT NULL CHECK (status IN ('REGISTERED','ROUTED','ANSWERED','ARCHIVED')), subject_enc bytea NOT NULL, correspondent_enc bytea NOT NULL,
  routed_to text CHECK (routed_to IS NULL OR length(btrim(routed_to)) > 0), created_by uuid NOT NULL, version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE FUNCTION mun.mail_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_t text;
BEGIN
  IF app.user_id() IS NULL OR NOT civil.has_perm('mail.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de gérer le courrier' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.status := 'REGISTERED'; NEW.created_by := app.user_id(); NEW.routed_to := NULL; NEW.version := 1; NEW.created_at := now(); NEW.updated_at := now();
    NEW.reference := CASE NEW.direction WHEN 'IN' THEN 'CI-' ELSE 'CO-' END || upper((SELECT code FROM est.establishments WHERE id = NEW.establishment_id)) || '-' || extract(year FROM current_date)::int || '-' || lpad(doc.next_number(NEW.establishment_id, 'MAIL-' || NEW.direction)::text, 6, '0');
    RETURN NEW; END IF;
  IF NEW.id <> OLD.id OR NEW.reference <> OLD.reference OR NEW.direction <> OLD.direction OR NEW.establishment_id <> OLD.establishment_id OR NEW.subject_enc <> OLD.subject_enc OR NEW.correspondent_enc <> OLD.correspondent_enc OR NEW.created_by <> OLD.created_by THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  v_t := OLD.status || '>' || NEW.status;
  IF v_t = 'REGISTERED>ROUTED' THEN IF NEW.routed_to IS NULL THEN RAISE EXCEPTION 'Indiquez le service destinataire' USING ERRCODE = 'CV004'; END IF;
  ELSIF v_t = 'ROUTED>ANSWERED' AND OLD.direction = 'IN' THEN NULL;
  ELSIF v_t IN ('ROUTED>ARCHIVED','ANSWERED>ARCHIVED') OR (v_t = 'REGISTERED>ARCHIVED' AND OLD.direction = 'OUT') THEN NULL;
  ELSE RAISE EXCEPTION 'Changement d''état interdit (% vers %)', OLD.status, NEW.status USING ERRCODE = 'CV001'; END IF;
  NEW.version := OLD.version + 1; NEW.updated_at := now(); RETURN NEW;
END $$;

-- ===== Déclencheurs, RLS, privilèges =====
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON civil.events FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER workflow BEFORE INSERT OR UPDATE ON civil.events FOR EACH ROW EXECUTE FUNCTION civil.event_workflow();
CREATE TRIGGER zz_after AFTER INSERT OR UPDATE ON civil.events FOR EACH ROW EXECUTE FUNCTION civil.event_after();
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON civil.event_rectifications FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER workflow BEFORE INSERT OR UPDATE ON civil.event_rectifications FOR EACH ROW EXECUTE FUNCTION civil.event_rect_workflow();
CREATE TRIGGER zz_after AFTER INSERT OR UPDATE ON civil.event_rectifications FOR EACH ROW EXECUTE FUNCTION civil.event_rect_after();
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON civil.citizens FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER guard BEFORE INSERT OR UPDATE ON civil.citizens FOR EACH ROW EXECUTE FUNCTION civil.citizen_guard();
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON mun.complaints FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER workflow BEFORE INSERT OR UPDATE ON mun.complaints FOR EACH ROW EXECUTE FUNCTION mun.complaint_workflow();
CREATE TRIGGER zz_after AFTER INSERT OR UPDATE ON mun.complaints FOR EACH ROW EXECUTE FUNCTION mun.complaint_after();
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON mun.mail FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER workflow BEFORE INSERT OR UPDATE ON mun.mail FOR EACH ROW EXECUTE FUNCTION mun.mail_workflow();
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['civil.events','civil.event_history','civil.event_acts','civil.event_rectifications','civil.marginal_mentions','civil.citizens','arch.documents','arch.ocr_suggestions','arch.index_entries','mun.complaints','mun.complaint_history','mun.mail'] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t); EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %s ON %s FOR %s USING (app.in_scope(establishment_path))%s', CASE WHEN t IN ('civil.events','civil.event_rectifications','civil.citizens','arch.documents','mun.complaints','mun.mail') THEN 'scope' ELSE 'read_scope' END, t,
      CASE WHEN t IN ('civil.events','civil.event_rectifications','civil.citizens','arch.documents','mun.complaints','mun.mail') THEN 'ALL' ELSE 'SELECT' END,
      CASE WHEN t IN ('civil.events','civil.event_rectifications','civil.citizens','arch.documents','mun.complaints','mun.mail') THEN ' WITH CHECK (app.in_scope(establishment_path))' ELSE '' END); END LOOP; END $$;

GRANT INSERT ON civil.events, civil.event_rectifications, civil.citizens, arch.documents, mun.complaints, mun.mail TO civitas_app;
GRANT SELECT (id, kind, reference, establishment_id, establishment_path, status, event_date, party_a_birth_date, party_b_birth_date, declared_on, deadline_due, late, created_by, reviewed_by, approved_by, approved_at, rejected_by, registered_by, registered_at, cancelled_by, version, created_at, updated_at) ON civil.events TO civitas_app;
GRANT UPDATE (status, status_reason_enc, content_encrypted, content_sha256, event_date, party_a_birth_date, party_b_birth_date) ON civil.events TO civitas_app;
GRANT SELECT ON civil.event_history, civil.marginal_mentions TO civitas_app;
GRANT SELECT (id, event_id, kind, establishment_id, establishment_path, register_id, act_number, seq, version, supersedes_id, content_sha256, registered_by, registered_at) ON civil.event_acts TO civitas_app;
GRANT SELECT (id, act_id, establishment_id, establishment_path, status, requested_by, requested_at, decision_reference, decided_by, decided_at, new_act_id, new_content_sha256) ON civil.event_rectifications TO civitas_app;
GRANT UPDATE (status, decision_reference) ON civil.event_rectifications TO civitas_app;
GRANT SELECT (id, establishment_id, establishment_path, birth_date, status, created_by, version, created_at, updated_at) ON civil.citizens TO civitas_app;
GRANT UPDATE (name_hash, national_id_hash, birth_date, content_encrypted, content_sha256, status) ON civil.citizens TO civitas_app;
GRANT SELECT (id, establishment_id, establishment_path, register_kind, register_year, title, storage_key, file_sha256, size_bytes, mime, page_count, av_status, version, supersedes_id, retention_until, uploaded_by, uploaded_at, eliminated_at) ON arch.documents TO civitas_app;
GRANT SELECT (id, document_id, establishment_path, page, proposed_act_number, confidence, status, reviewed_by, reviewed_at, created_at) ON arch.ocr_suggestions TO civitas_app;
GRANT SELECT ON arch.index_entries, mun.complaint_history TO civitas_app;
GRANT SELECT (id, reference, establishment_id, establishment_path, category, status, due_on, assigned_to, created_by, assigned_by, resolved_by, closed_by, version, created_at, updated_at) ON mun.complaints TO civitas_app;
GRANT UPDATE (status, assigned_to, resolution_enc) ON mun.complaints TO civitas_app;
GRANT SELECT (id, direction, reference, establishment_id, establishment_path, status, routed_to, created_by, version, created_at, updated_at) ON mun.mail TO civitas_app;
GRANT UPDATE (status, routed_to) ON mun.mail TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA civil, arch, mun TO civitas_auth;  GRANT SELECT ON ALL TABLES IN SCHEMA cfg TO civitas_auth;

ALTER FUNCTION civil.event_after() OWNER TO civitas_auth;  ALTER FUNCTION civil.event_rect_after() OWNER TO civitas_auth;  ALTER FUNCTION mun.complaint_after() OWNER TO civitas_auth;
ALTER FUNCTION civil.add_mention(text, uuid, bytea, text) OWNER TO civitas_auth;  ALTER FUNCTION civil.read_event_content(uuid, text) OWNER TO civitas_auth;
ALTER FUNCTION civil.find_citizen(bytea, bytea, text) OWNER TO civitas_auth;  ALTER FUNCTION civil.read_citizen_content(uuid, text) OWNER TO civitas_auth;
ALTER FUNCTION arch.set_av_result(uuid, text) OWNER TO civitas_auth;  ALTER FUNCTION arch.request_download(uuid, text) OWNER TO civitas_auth;  ALTER FUNCTION arch.eliminate(uuid) OWNER TO civitas_auth;
ALTER FUNCTION arch.add_suggestion(uuid, integer, bytea, text, numeric) OWNER TO civitas_auth;  ALTER FUNCTION arch.review_suggestion(uuid, boolean) OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION civil.add_mention(text, uuid, bytea, text), civil.read_event_content(uuid, text), civil.find_citizen(bytea, bytea, text), civil.read_citizen_content(uuid, text),
  arch.set_av_result(uuid, text), arch.request_download(uuid, text), arch.eliminate(uuid), arch.add_suggestion(uuid, integer, bytea, text, numeric), arch.review_suggestion(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION civil.add_mention(text, uuid, bytea, text), civil.read_event_content(uuid, text), civil.find_citizen(bytea, bytea, text), civil.read_citizen_content(uuid, text),
  arch.set_av_result(uuid, text), arch.request_download(uuid, text), arch.eliminate(uuid), arch.add_suggestion(uuid, integer, bytea, text, numeric), arch.review_suggestion(uuid, boolean),
  mun.overdue_complaints() TO civitas_app;

-- ===== Garde-fous d'attribution des droits : plus aucune élévation de privilèges possible depuis l'application =====
-- Attribuer un rôle, une permission ou une habilitation légale exige une permission dédiée ; nul ne s'attribue des droits à lui-même ;
-- l'attributeur est imposé par la base. Seules les procédures dédiées (propriétaire civitas_auth, ex. première configuration) y échappent.
CREATE FUNCTION iam.grants_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id();
BEGIN
  IF current_user = 'civitas_auth' THEN RETURN NEW; END IF;
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_TABLE_NAME = 'user_roles' THEN
    IF NOT civil.has_perm('roles.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''attribuer un rôle' USING ERRCODE = 'CV002'; END IF;
    IF NEW.role_code IN ('SUPER_ADMIN','ETAB_ADMIN') AND NOT civil.has_perm('est.admins.manage') THEN RAISE EXCEPTION 'Seul le super-administrateur attribue ce rôle' USING ERRCODE = 'CV002'; END IF;
  ELSE
    IF NOT civil.has_perm('permissions.grant') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''attribuer des permissions ou des habilitations' USING ERRCODE = 'CV002'; END IF;
  END IF;
  IF NEW.user_id = v_user THEN RAISE EXCEPTION 'Séparation des tâches : nul ne peut s''attribuer des droits à lui-même' USING ERRCODE = 'CV003'; END IF;
  IF TG_OP = 'UPDATE' AND NEW.user_id <> OLD.user_id THEN RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF TG_TABLE_NAME = 'legal_habilitations' THEN NEW.created_by := v_user; ELSE NEW.granted_by := v_user; END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER guard BEFORE INSERT OR UPDATE ON iam.user_roles FOR EACH ROW EXECUTE FUNCTION iam.grants_guard();
CREATE TRIGGER guard BEFORE INSERT OR UPDATE ON iam.user_permissions FOR EACH ROW EXECUTE FUNCTION iam.grants_guard();
CREATE TRIGGER guard BEFORE INSERT OR UPDATE ON iam.legal_habilitations FOR EACH ROW EXECUTE FUNCTION iam.grants_guard();

CREATE FUNCTION iam.users_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id();
BEGIN
  IF current_user = 'civitas_auth' THEN RETURN NEW; END IF;
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT civil.has_perm('users.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de créer un compte' USING ERRCODE = 'CV002'; END IF;
    NEW.created_by := v_user; RETURN NEW; END IF;
  IF NEW.id <> OLD.id OR NEW.establishment_id <> OLD.establishment_id OR NEW.email <> OLD.email THEN RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  -- Statut, verrouillage et compteurs : jamais par l'intéressé lui-même ; modifier un autre compte exige users.manage.
  IF NEW.status IS DISTINCT FROM OLD.status OR NEW.locked_until IS DISTINCT FROM OLD.locked_until OR NEW.failed_attempts IS DISTINCT FROM OLD.failed_attempts THEN
    IF v_user = OLD.id OR NOT civil.has_perm('users.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de modifier l''état de ce compte' USING ERRCODE = 'CV002'; END IF; END IF;
  IF v_user <> OLD.id AND NOT civil.has_perm('users.manage') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de modifier ce compte' USING ERRCODE = 'CV002'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER guard BEFORE INSERT OR UPDATE ON iam.users FOR EACH ROW EXECUTE FUNCTION iam.users_guard();
