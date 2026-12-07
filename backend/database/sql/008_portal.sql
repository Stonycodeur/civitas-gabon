-- 008 : portail citoyen (OTP, niveaux d'assurance 0 à 3), pré-déclarations USSD/SMS/Web, suivi public, SMS à gabarits fermés, consentement relais.
-- Codes : CV006 = trop de demandes (limitation). Fonctions d'avant-authentification : propriétaire civitas_auth, périmètre minimal.
CREATE SCHEMA IF NOT EXISTS portal;
GRANT CREATE ON SCHEMA portal, ntf TO civitas_auth;
GRANT USAGE ON SCHEMA portal, ntf TO civitas_app, civitas_auth;

INSERT INTO iam.permissions(code, family, legal) VALUES ('citizens.verify_identity', 'Citoyens', false);
INSERT INTO iam.role_permissions(role_code, permission_code) VALUES ('OFFICIER_EC','citizens.verify_identity'), ('AGENT_ADMIN','citizens.verify_identity');

-- Consentement explicite pour toute déclaration saisie par un agent relais (cahier 10.13)
CREATE FUNCTION civil.consent_check() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.channel = 'RELAY_AGENT' AND (NEW.consent_at IS NULL OR NEW.consent_at > now() + interval '5 minutes') THEN
    RAISE EXCEPTION 'Le consentement du citoyen doit être consigné' USING ERRCODE = 'CV004'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER x_consent BEFORE INSERT ON civil.birth_declarations FOR EACH ROW EXECUTE FUNCTION civil.consent_check();

CREATE FUNCTION portal.public_status(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE p WHEN 'SUBMITTED' THEN 'RECU' WHEN 'UNDER_REVIEW' THEN 'EN_COURS' WHEN 'INCOMPLETE' THEN 'COMPLEMENT_DEMANDE' WHEN 'APPROVED' THEN 'VALIDE'
    WHEN 'REGISTERED' THEN 'ACTE_ENREGISTRE' WHEN 'REJECTED' THEN 'REFUSE' WHEN 'CANCELLED' THEN 'ANNULE' END $$;

-- ===== Comptes citoyens =====
CREATE TABLE portal.accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  phone_hash bytea NOT NULL UNIQUE CHECK (octet_length(phone_hash) = 32), phone_enc bytea NOT NULL,
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL, territory_id uuid REFERENCES geo.territories(id),
  level smallint NOT NULL DEFAULT 1 CHECK (level BETWEEN 1 AND 3),
  level2_method text CHECK (level2_method IN ('PIECE_EN_MAIRIE','VERIFICATION_ELECTRONIQUE')), level2_at timestamptz, level2_by uuid, level3_at timestamptz, level3_by uuid,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','BLOCKED')), created_at timestamptz NOT NULL DEFAULT now(), last_login_at timestamptz);
CREATE INDEX accounts_path_gist ON portal.accounts USING gist (establishment_path);
CREATE TABLE portal.otp_codes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), phone_hash bytea NOT NULL, code_hash bytea NOT NULL,
  expires_at timestamptz NOT NULL, attempts integer NOT NULL DEFAULT 0, consumed_at timestamptz, verified_at timestamptz, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX otp_phone_idx ON portal.otp_codes (phone_hash, created_at);
CREATE TABLE portal.sessions (token_hash bytea PRIMARY KEY, account_id uuid NOT NULL REFERENCES portal.accounts(id), issued_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL, absolute_expires_at timestamptz NOT NULL, revoked_at timestamptz);
CREATE TABLE portal.level_rules (action text PRIMARY KEY, min_level smallint NOT NULL CHECK (min_level BETWEEN 0 AND 3));
INSERT INTO portal.level_rules VALUES ('track_file',0),('verify_document',0),('declare_birth',1),('request_document',1),('book_appointment',1),('pay',1),
  ('view_own_act',2),('grant_proxy',2),('request_full_copy',2),('request_rectification',3),('recover_account',3),('sensitive_act',3);

-- ===== Pré-déclarations (USSD, SMS, Web) : JAMAIS un acte (RG3, RG10) =====
CREATE TABLE portal.predeclarations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), reference text NOT NULL UNIQUE,
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  channel text NOT NULL CHECK (channel IN ('USSD','SMS','WEB')), status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','CONVERTED','REJECTED','EXPIRED')),
  birth_date date NOT NULL, content_enc bytea NOT NULL, contact_enc bytea NOT NULL, phone_hash bytea NOT NULL CHECK (octet_length(phone_hash) = 32),
  created_at timestamptz NOT NULL DEFAULT now(), converted_declaration_id uuid REFERENCES civil.birth_declarations(id), handled_by uuid, handled_at timestamptz, reason_enc bytea);
CREATE INDEX predecl_path_gist ON portal.predeclarations USING gist (establishment_path);
CREATE INDEX predecl_phone_idx ON portal.predeclarations (phone_hash, created_at);

-- ===== SMS : gabarits fermés, aucun texte libre (S-29) =====
CREATE TABLE ntf.sms_templates (code text PRIMARY KEY, body text NOT NULL CHECK (length(body) <= 160));
INSERT INTO ntf.sms_templates VALUES ('ACK_PREDECLARATION', 'CIVITAS: declaration {ref} recue. Un agent la verifiera. Vous serez prevenu a chaque etape.'),
  ('STATUS_CHANGE', 'CIVITAS: dossier {ref} - etat: {status}.');
CREATE TABLE ntf.sms_outbox (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), template text NOT NULL REFERENCES ntf.sms_templates(code),
  body text NOT NULL CHECK (length(body) <= 160), to_enc bytea NOT NULL, to_hash bytea NOT NULL,
  status text NOT NULL DEFAULT 'QUEUED' CHECK (status IN ('QUEUED','SENT','FAILED')), attempts integer NOT NULL DEFAULT 0, created_at timestamptz NOT NULL DEFAULT now(), sent_at timestamptz);

CREATE FUNCTION ntf.queue_sms_internal(p_template text, p_params jsonb, p_to_enc bytea, p_to_hash bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_body text; k text; v text; v_id uuid;
BEGIN
  SELECT body INTO v_body FROM ntf.sms_templates WHERE code = p_template;
  IF v_body IS NULL THEN RAISE EXCEPTION 'Gabarit de SMS inconnu' USING ERRCODE = 'CV004'; END IF;
  FOR k, v IN SELECT * FROM jsonb_each_text(p_params) LOOP
    IF (k = 'ref' AND v !~ '^[A-Z0-9-]{5,40}$') OR (k = 'status' AND v !~ '^[A-Z_]{3,20}$') OR k NOT IN ('ref', 'status') THEN
      RAISE EXCEPTION 'Paramètre de SMS invalide' USING ERRCODE = 'CV004'; END IF;
    v_body := replace(v_body, '{' || k || '}', v);
  END LOOP;
  IF v_body ~ '\{[a-z_]+\}' THEN RAISE EXCEPTION 'Paramètre de SMS manquant' USING ERRCODE = 'CV004'; END IF;
  INSERT INTO ntf.sms_outbox(template, body, to_enc, to_hash) VALUES (p_template, v_body, p_to_enc, p_to_hash) RETURNING id INTO v_id;
  RETURN v_id;
END $$;

-- Notification de changement d'état au déclarant (RG12) : droit de l'agent et périmètre du dossier vérifiés ; état traduit en mots simples.
CREATE FUNCTION ntf.queue_status_sms(p_ref text, p_to_enc bytea, p_to_hash bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d civil.birth_declarations; v_status text;
BEGIN
  SELECT * INTO d FROM civil.birth_declarations WHERE reference = p_ref;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Dossier introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT (civil.has_perm('civil.births.review') OR civil.has_perm('civil.births.create')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de notifier ce dossier' USING ERRCODE = 'CV002'; END IF;
  v_status := portal.public_status(d.status);
  IF v_status IS NULL THEN RAISE EXCEPTION 'Aucune notification pour cet état' USING ERRCODE = 'CV001'; END IF;
  RETURN ntf.queue_sms_internal('STATUS_CHANGE', jsonb_build_object('ref', d.reference, 'status', v_status), p_to_enc, p_to_hash);
END $$;
CREATE FUNCTION ntf.claim_sms(p_limit integer DEFAULT 20) RETURNS TABLE(r_id uuid, r_body text, r_to_enc bytea) LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  UPDATE ntf.sms_outbox o SET attempts = attempts + 1 WHERE o.id IN (SELECT id FROM ntf.sms_outbox WHERE status = 'QUEUED' AND attempts < 5 ORDER BY created_at LIMIT LEAST(p_limit, 100) FOR UPDATE SKIP LOCKED)
  RETURNING o.id, o.body, o.to_enc $$;
CREATE FUNCTION ntf.mark_sms(p_id uuid, p_ok boolean) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  UPDATE ntf.sms_outbox SET status = CASE WHEN p_ok THEN 'SENT' WHEN attempts >= 5 THEN 'FAILED' ELSE 'QUEUED' END, sent_at = CASE WHEN p_ok THEN now() END WHERE id = p_id $$;

-- ===== OTP : limitation, expiration, verrouillage ; seules les empreintes sont stockées =====
CREATE FUNCTION portal.request_otp(p_phone_hash bytea, p_code_hash bytea, p_ttl interval DEFAULT interval '10 minutes') RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF (SELECT count(*) FROM portal.otp_codes WHERE phone_hash = p_phone_hash AND created_at > now() - interval '1 hour') >= 5 THEN RETURN 'TROP_DE_DEMANDES'; END IF;
  IF (SELECT count(*) FROM portal.otp_codes WHERE created_at > now() - interval '1 minute') >= 200 THEN RETURN 'SERVICE_OCCUPE'; END IF;   -- protège contre le détournement de l'envoi de SMS
  UPDATE portal.otp_codes SET consumed_at = now() WHERE phone_hash = p_phone_hash AND consumed_at IS NULL;                                        -- un seul code valide à la fois
  INSERT INTO portal.otp_codes(phone_hash, code_hash, expires_at) VALUES (p_phone_hash, p_code_hash, now() + p_ttl);
  RETURN 'OK';
END $$;
CREATE FUNCTION portal.verify_otp(p_phone_hash bytea, p_code_hash bytea) RETURNS TABLE(r_status text, r_account uuid) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE o portal.otp_codes; v_acc uuid; v_acc_status text;
BEGIN
  SELECT * INTO o FROM portal.otp_codes WHERE phone_hash = p_phone_hash AND consumed_at IS NULL ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RETURN QUERY SELECT 'AUCUN'::text, NULL::uuid; RETURN; END IF;
  IF o.expires_at < now() THEN UPDATE portal.otp_codes SET consumed_at = now() WHERE id = o.id; RETURN QUERY SELECT 'EXPIRE'::text, NULL::uuid; RETURN; END IF;
  IF o.code_hash <> p_code_hash THEN
    UPDATE portal.otp_codes SET attempts = attempts + 1, consumed_at = CASE WHEN attempts + 1 >= 5 THEN now() END WHERE id = o.id;
    RETURN QUERY SELECT 'INVALIDE'::text, NULL::uuid; RETURN; END IF;
  UPDATE portal.otp_codes SET verified_at = now(), consumed_at = now() WHERE id = o.id;
  SELECT id, status INTO v_acc, v_acc_status FROM portal.accounts WHERE phone_hash = p_phone_hash;
  IF v_acc_status = 'BLOCKED' THEN RETURN QUERY SELECT 'BLOQUE'::text, NULL::uuid; RETURN; END IF;
  RETURN QUERY SELECT 'OK'::text, v_acc;
END $$;

-- Inscription : exige un téléphone vérifié (OTP) et un établissement ACTIF couvrant le territoire (cahier 4.8)
CREATE FUNCTION portal.create_account(p_phone_hash bytea, p_phone_enc bytea, p_territory uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_tpath ltree; v_est uuid; v_epath ltree; v_id uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM portal.otp_codes WHERE phone_hash = p_phone_hash AND verified_at > now() - interval '10 minutes') THEN
    RAISE EXCEPTION 'Vérifiez d''abord votre numéro de téléphone' USING ERRCODE = 'CV002'; END IF;
  IF EXISTS (SELECT 1 FROM portal.accounts WHERE phone_hash = p_phone_hash) THEN RAISE EXCEPTION 'Un compte existe déjà pour ce numéro' USING ERRCODE = 'CV005'; END IF;
  SELECT path INTO v_tpath FROM geo.territories WHERE id = p_territory AND active;
  SELECT e.id, e.path INTO v_est, v_epath FROM est.establishments e JOIN geo.territories g ON g.id = e.territory_id
   WHERE v_tpath IS NOT NULL AND e.status = 'ACTIF' AND e.type IN ('COMMUNE','ARRONDISSEMENT','CENTRE_ETAT_CIVIL') AND v_tpath <@ g.path ORDER BY nlevel(g.path) DESC LIMIT 1;
  IF v_est IS NULL THEN RAISE EXCEPTION 'Aucun établissement actif ne couvre votre territoire. Présentez-vous en mairie.' USING ERRCODE = 'CV001'; END IF;
  INSERT INTO portal.accounts(phone_hash, phone_enc, establishment_id, establishment_path, territory_id) VALUES (p_phone_hash, p_phone_enc, v_est, v_epath, p_territory) RETURNING id INTO v_id;
  INSERT INTO audit.logs(establishment_path, action, resource, resource_id) VALUES (v_epath, 'portal.account_created', 'citizen_account', v_id::text);
  RETURN v_id;
END $$;

CREATE FUNCTION portal.start_session(p_account uuid, p_hash bytea, p_idle interval DEFAULT interval '30 minutes', p_max interval DEFAULT interval '12 hours') RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM portal.accounts WHERE id = p_account AND status = 'ACTIVE') THEN RAISE EXCEPTION 'Compte inactif' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO portal.sessions(token_hash, account_id, expires_at, absolute_expires_at) VALUES (p_hash, p_account, now() + p_idle, now() + p_max);
  UPDATE portal.accounts SET last_login_at = now() WHERE id = p_account;
END $$;
-- Session glissante : prolongée tant que l'usager est actif (sans limite stricte de saisie), plafonnée par une durée absolue.
CREATE FUNCTION portal.authenticate(p_hash bytea, p_idle interval DEFAULT interval '30 minutes') RETURNS TABLE(r_account uuid, r_level integer, r_est uuid, r_path ltree) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_acc uuid;
BEGIN
  UPDATE portal.sessions SET expires_at = LEAST(now() + p_idle, absolute_expires_at)
   WHERE token_hash = p_hash AND revoked_at IS NULL AND expires_at > now() AND absolute_expires_at > now() RETURNING account_id INTO v_acc;
  IF v_acc IS NULL THEN RETURN; END IF;
  RETURN QUERY SELECT a.id, a.level::integer, a.establishment_id, a.establishment_path FROM portal.accounts a WHERE a.id = v_acc AND a.status = 'ACTIVE';
END $$;
CREATE FUNCTION portal.end_session(p_hash bytea) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$ UPDATE portal.sessions SET revoked_at = now() WHERE token_hash = p_hash $$;
CREATE FUNCTION portal.can(p_account uuid, p_action text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT COALESCE((SELECT a.level >= r.min_level FROM portal.accounts a, portal.level_rules r WHERE a.id = p_account AND a.status = 'ACTIVE' AND r.action = p_action), false) $$;

-- Niveaux 2 et 3 : décision d'un AGENT (jamais le SMS seul : risque d'échange de carte SIM, cahier 10.2)
CREATE FUNCTION portal.verify_identity(p_account uuid, p_level integer, p_method text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a portal.accounts;
BEGIN
  SELECT * INTO a FROM portal.accounts WHERE id = p_account;
  IF NOT FOUND OR NOT app.in_scope(a.establishment_path) THEN RAISE EXCEPTION 'Compte introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('citizens.verify_identity') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de vérifier une identité' USING ERRCODE = 'CV002'; END IF;
  IF p_level = 2 THEN
    IF a.level >= 2 THEN RAISE EXCEPTION 'Identité déjà vérifiée' USING ERRCODE = 'CV005'; END IF;
    IF p_method NOT IN ('PIECE_EN_MAIRIE','VERIFICATION_ELECTRONIQUE') THEN RAISE EXCEPTION 'Méthode de vérification inconnue' USING ERRCODE = 'CV004'; END IF;
    UPDATE portal.accounts SET level = 2, level2_method = p_method, level2_at = now(), level2_by = app.user_id() WHERE id = p_account;
  ELSIF p_level = 3 THEN
    IF a.level < 2 THEN RAISE EXCEPTION 'Vérifiez d''abord l''identité (niveau 2)' USING ERRCODE = 'CV001'; END IF;
    IF a.level >= 3 THEN RAISE EXCEPTION 'Présence déjà constatée' USING ERRCODE = 'CV005'; END IF;
    IF NOT civil.has_perm('civil.births.register') THEN RAISE EXCEPTION 'Le niveau 3 exige un agent disposant d''une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
    UPDATE portal.accounts SET level = 3, level3_at = now(), level3_by = app.user_id() WHERE id = p_account;
  ELSE RAISE EXCEPTION 'Niveau inconnu' USING ERRCODE = 'CV001'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, details) VALUES (a.establishment_path, app.user_id(), 'portal.identity_verified', 'citizen_account', p_account::text, jsonb_build_object('level', p_level));
END $$;

-- ===== Pré-déclaration (avant authentification : USSD/SMS) =====
CREATE FUNCTION portal.submit_predeclaration(p_phone_hash bytea, p_est uuid, p_channel text, p_birth_date date, p_content_enc bytea, p_contact_enc bytea)
RETURNS TABLE(r_reference text, r_id uuid) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE e est.establishments; v_n integer; v_year integer := extract(year FROM current_date)::int; v_id uuid; v_ref text;
BEGIN
  SELECT * INTO e FROM est.establishments WHERE id = p_est AND status = 'ACTIF' AND type IN ('COMMUNE','ARRONDISSEMENT','CENTRE_ETAT_CIVIL','POINT_RELAIS');
  IF NOT FOUND THEN RAISE EXCEPTION 'Cet établissement ne reçoit pas de déclarations' USING ERRCODE = 'CV001'; END IF;
  IF p_channel NOT IN ('USSD','SMS','WEB') THEN RAISE EXCEPTION 'Canal inconnu' USING ERRCODE = 'CV001'; END IF;
  IF p_birth_date > current_date OR p_birth_date < current_date - 365 THEN RAISE EXCEPTION 'Cette naissance doit être déclarée directement en mairie' USING ERRCODE = 'CV001'; END IF;
  IF (SELECT count(*) FROM portal.predeclarations WHERE phone_hash = p_phone_hash AND created_at > now() - interval '24 hours') >= 3 THEN
    RAISE EXCEPTION 'Trop de déclarations aujourd''hui. Présentez-vous en mairie.' USING ERRCODE = 'CV006'; END IF;
  INSERT INTO doc.counters(establishment_id, year, kind) VALUES (p_est, v_year, 'PREDECL') ON CONFLICT (establishment_id, year, kind) DO UPDATE SET next_number = doc.counters.next_number + 1 RETURNING next_number INTO v_n;
  v_ref := 'P-' || upper(e.code) || '-' || v_year || '-' || lpad(v_n::text, 6, '0');
  INSERT INTO portal.predeclarations(reference, establishment_id, establishment_path, channel, birth_date, content_enc, contact_enc, phone_hash)
    VALUES (v_ref, p_est, e.path, p_channel, p_birth_date, p_content_enc, p_contact_enc, p_phone_hash) RETURNING id INTO v_id;
  PERFORM ntf.queue_sms_internal('ACK_PREDECLARATION', jsonb_build_object('ref', v_ref), p_contact_enc, p_phone_hash);   -- accusé de réception immédiat (RG11)
  RETURN QUERY SELECT v_ref, v_id;
END $$;

CREATE FUNCTION portal.read_predeclaration(p_id uuid, p_motive text) RETURNS TABLE(r_content bytea, r_contact bytea) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d portal.predeclarations;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO d FROM portal.predeclarations WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Pré-déclaration introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT (civil.has_perm('civil.births.create') OR civil.has_perm('civil.births.review')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter cette pré-déclaration' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (d.establishment_path, app.user_id(), 'portal.consult_predeclaration', 'predeclaration', p_id::text, p_motive);
  RETURN QUERY SELECT d.content_enc, d.contact_enc;
END $$;

-- Conversion par un agent : devient un BROUILLON (auteur = l'agent) qui suit tout le workflow ; jamais un acte directement.
CREATE FUNCTION portal.convert_predeclaration(p_id uuid, p_zone integer, p_content_enc bytea, p_content_sha256 bytea, p_dup_hash bytea) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d portal.predeclarations; v_id uuid;
BEGIN
  SELECT * INTO d FROM portal.predeclarations WHERE id = p_id FOR UPDATE;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Pré-déclaration introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF d.status <> 'PENDING' THEN RAISE EXCEPTION 'Cette pré-déclaration est déjà traitée' USING ERRCODE = 'CV005'; END IF;
  IF NOT civil.has_perm('civil.births.create') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de créer une déclaration' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO civil.birth_declarations(establishment_id, status, channel, zone_level, birth_date, declared_on, content_encrypted, content_sha256, dup_hash)
    VALUES (d.establishment_id, 'DRAFT', d.channel, p_zone, d.birth_date, d.created_at::date, p_content_enc, p_content_sha256, p_dup_hash) RETURNING id INTO v_id;
  UPDATE portal.predeclarations SET status = 'CONVERTED', converted_declaration_id = v_id, handled_by = app.user_id(), handled_at = now() WHERE id = p_id;
  RETURN v_id;
END $$;
CREATE FUNCTION portal.reject_predeclaration(p_id uuid, p_reason_enc bytea) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d portal.predeclarations;
BEGIN
  SELECT * INTO d FROM portal.predeclarations WHERE id = p_id FOR UPDATE;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Pré-déclaration introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF d.status <> 'PENDING' THEN RAISE EXCEPTION 'Cette pré-déclaration est déjà traitée' USING ERRCODE = 'CV005'; END IF;
  IF NOT civil.has_perm('civil.births.review') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''instruire cette pré-déclaration' USING ERRCODE = 'CV002'; END IF;
  IF p_reason_enc IS NULL THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
  UPDATE portal.predeclarations SET status = 'REJECTED', reason_enc = p_reason_enc, handled_by = app.user_id(), handled_at = now() WHERE id = p_id;
END $$;

-- ===== Suivi public (niveau 0) : mots simples, aucune donnée nominative ; même forme si inconnu =====
CREATE FUNCTION portal.track(p_reference text) RETURNS TABLE(r_found boolean, r_status text, r_updated_on date, r_establishment text) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_ref text := upper(btrim(COALESCE(p_reference, ''))); v_status text; v_date date; v_est uuid;
BEGIN
  IF v_ref LIKE 'P-%' THEN
    SELECT CASE p.status WHEN 'PENDING' THEN 'RECU' WHEN 'CONVERTED' THEN 'EN_COURS' WHEN 'REJECTED' THEN 'REFUSE' ELSE 'EXPIRE' END, COALESCE(p.handled_at, p.created_at)::date, p.establishment_id
      INTO v_status, v_date, v_est FROM portal.predeclarations p WHERE p.reference = v_ref;
  ELSE
    SELECT portal.public_status(d.status), d.updated_at::date, d.establishment_id INTO v_status, v_date, v_est FROM civil.birth_declarations d WHERE d.reference = v_ref;   -- un brouillon reste privé
  END IF;
  IF v_status IS NULL THEN RETURN QUERY SELECT false, 'INCONNU'::text, NULL::date, NULL::text; RETURN; END IF;
  RETURN QUERY SELECT true, v_status, v_date, (SELECT name FROM est.establishments WHERE id = v_est);
END $$;

-- ===== RLS, privilèges =====
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['portal.accounts','portal.otp_codes','portal.sessions','portal.predeclarations','ntf.sms_outbox'] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t); EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t); END LOOP; END $$;
CREATE POLICY read_scope ON portal.accounts FOR SELECT USING (app.in_scope(establishment_path));
CREATE POLICY read_scope ON portal.predeclarations FOR SELECT USING (app.in_scope(establishment_path));
-- otp_codes, sessions, sms_outbox : RLS forcée sans politique = inaccessibles au compte applicatif (fonctions uniquement).
GRANT SELECT (id, phone_hash, establishment_id, establishment_path, level, level2_method, level2_at, level3_at, status, created_at, last_login_at) ON portal.accounts TO civitas_app;
GRANT SELECT (id, reference, establishment_id, establishment_path, channel, status, birth_date, created_at, converted_declaration_id, handled_by, handled_at) ON portal.predeclarations TO civitas_app;
GRANT SELECT ON portal.level_rules, ntf.sms_templates TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA portal, ntf TO civitas_auth;
GRANT SELECT ON ALL TABLES IN SCHEMA doc, civil, est, geo TO civitas_auth;
GRANT SELECT, INSERT, UPDATE ON doc.counters TO civitas_auth;

ALTER FUNCTION ntf.queue_sms_internal(text, jsonb, bytea, bytea) OWNER TO civitas_auth;  ALTER FUNCTION ntf.queue_status_sms(text, bytea, bytea) OWNER TO civitas_auth;
ALTER FUNCTION ntf.claim_sms(integer) OWNER TO civitas_auth;  ALTER FUNCTION ntf.mark_sms(uuid, boolean) OWNER TO civitas_auth;
ALTER FUNCTION portal.request_otp(bytea, bytea, interval) OWNER TO civitas_auth;  ALTER FUNCTION portal.verify_otp(bytea, bytea) OWNER TO civitas_auth;
ALTER FUNCTION portal.create_account(bytea, bytea, uuid) OWNER TO civitas_auth;  ALTER FUNCTION portal.start_session(uuid, bytea, interval, interval) OWNER TO civitas_auth;
ALTER FUNCTION portal.authenticate(bytea, interval) OWNER TO civitas_auth;  ALTER FUNCTION portal.end_session(bytea) OWNER TO civitas_auth;
ALTER FUNCTION portal.can(uuid, text) OWNER TO civitas_auth;  ALTER FUNCTION portal.verify_identity(uuid, integer, text) OWNER TO civitas_auth;
ALTER FUNCTION portal.submit_predeclaration(bytea, uuid, text, date, bytea, bytea) OWNER TO civitas_auth;  ALTER FUNCTION portal.read_predeclaration(uuid, text) OWNER TO civitas_auth;
ALTER FUNCTION portal.convert_predeclaration(uuid, integer, bytea, bytea, bytea) OWNER TO civitas_auth;  ALTER FUNCTION portal.reject_predeclaration(uuid, bytea) OWNER TO civitas_auth;
ALTER FUNCTION portal.track(text) OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION ntf.queue_sms_internal(text, jsonb, bytea, bytea), ntf.queue_status_sms(text, bytea, bytea), ntf.claim_sms(integer), ntf.mark_sms(uuid, boolean),
  portal.request_otp(bytea, bytea, interval), portal.verify_otp(bytea, bytea), portal.create_account(bytea, bytea, uuid), portal.start_session(uuid, bytea, interval, interval),
  portal.authenticate(bytea, interval), portal.end_session(bytea), portal.can(uuid, text), portal.verify_identity(uuid, integer, text),
  portal.submit_predeclaration(bytea, uuid, text, date, bytea, bytea), portal.read_predeclaration(uuid, text), portal.convert_predeclaration(uuid, integer, bytea, bytea, bytea),
  portal.reject_predeclaration(uuid, bytea), portal.track(text) FROM PUBLIC;
-- ntf.queue_sms_internal N'EST PAS accordée au compte applicatif : seules les fonctions ci-dessus l'appellent.
GRANT EXECUTE ON FUNCTION ntf.queue_status_sms(text, bytea, bytea), ntf.claim_sms(integer), ntf.mark_sms(uuid, boolean),
  portal.request_otp(bytea, bytea, interval), portal.verify_otp(bytea, bytea), portal.create_account(bytea, bytea, uuid), portal.start_session(uuid, bytea, interval, interval),
  portal.authenticate(bytea, interval), portal.end_session(bytea), portal.can(uuid, text), portal.verify_identity(uuid, integer, text),
  portal.submit_predeclaration(bytea, uuid, text, date, bytea, bytea), portal.read_predeclaration(uuid, text), portal.convert_predeclaration(uuid, integer, bytea, bytea, bytea),
  portal.reject_predeclaration(uuid, bytea), portal.track(text), portal.public_status(text) TO civitas_app;

-- ===== Listes publiques (avant connexion) : établissements actifs et territoires, sans aucune donnée personnelle =====
CREATE FUNCTION portal.public_establishments() RETURNS TABLE(r_id uuid, r_code text, r_name text, r_type text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT id, code, name, type FROM est.establishments WHERE status = 'ACTIF' AND type IN ('COMMUNE','ARRONDISSEMENT','CENTRE_ETAT_CIVIL') ORDER BY name $$;
CREATE FUNCTION portal.public_territories() RETURNS TABLE(r_id uuid, r_parent uuid, r_level text, r_name text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT id, parent_id, level, name FROM geo.territories WHERE active ORDER BY path $$;
ALTER FUNCTION portal.public_establishments() OWNER TO civitas_auth;  ALTER FUNCTION portal.public_territories() OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION portal.public_establishments(), portal.public_territories() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION portal.public_establishments(), portal.public_territories() TO civitas_app;
