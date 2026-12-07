-- 006 : documents administratifs, extraits, délivrance, signature (via adapter), vérification publique. Exécuté par civitas_migrator.
GRANT CREATE ON SCHEMA doc TO civitas_auth;
INSERT INTO cfg.legal_rules(code, version, valid_from, value, legal_reference) VALUES
 ('doc.free_types', 1, DATE '2021-09-16', '{"types":["EXTRAIT_NAISSANCE_PREMIER"]}',
  'Code civil (loi n° 15/72) art. 169 modifié par la loi n° 004/2021 : acte de naissance délivré sans condition ; gratuité du premier acte (J13). Liste exacte des documents gratuits à confirmer sur le texte consolidé.');

CREATE TABLE doc.types (code text PRIMARY KEY, name text NOT NULL, requires_act boolean NOT NULL DEFAULT false,
  fee_xaf integer CHECK (fee_xaf IS NULL OR fee_xaf >= 0), active boolean NOT NULL DEFAULT true);
INSERT INTO doc.types(code, name, requires_act) VALUES
 ('EXTRAIT_NAISSANCE_PREMIER','Extrait d''acte de naissance (premier exemplaire)', true),
 ('COPIE_INTEGRALE_NAISSANCE','Copie intégrale d''acte de naissance', true),
 ('CERTIFICAT_RESIDENCE','Certificat de résidence', false);

CREATE TABLE doc.counters (establishment_id uuid NOT NULL REFERENCES est.establishments(id), year integer NOT NULL, kind text NOT NULL,
  next_number integer NOT NULL DEFAULT 1, PRIMARY KEY (establishment_id, year, kind));

CREATE TABLE doc.requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), reference text NOT NULL UNIQUE,
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  type_code text NOT NULL REFERENCES doc.types(code), act_id uuid REFERENCES civil.birth_acts(id),
  status text NOT NULL CHECK (status IN ('REQUESTED','IN_REVIEW','APPROVED','REJECTED','ISSUED')),
  details_enc bytea NOT NULL, reason_enc bytea, issued_sha256 bytea CHECK (issued_sha256 IS NULL OR octet_length(issued_sha256) = 32),
  created_by uuid NOT NULL, reviewed_by uuid, approved_by uuid, approved_at timestamptz, issued_by uuid,
  version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX requests_path_gist ON doc.requests USING gist (establishment_path);

CREATE TABLE doc.issued (   -- documents délivrés : ajout seul
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), request_id uuid NOT NULL UNIQUE REFERENCES doc.requests(id),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  type_code text NOT NULL REFERENCES doc.types(code), act_id uuid REFERENCES civil.birth_acts(id), act_version integer,
  document_number text NOT NULL UNIQUE, verification_code text NOT NULL UNIQUE CHECK (verification_code ~ '^[A-F0-9]{20}$'),
  content_sha256 bytea NOT NULL CHECK (octet_length(content_sha256) = 32), issued_by uuid NOT NULL, issued_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE doc.signatures (   -- signatures : ajout seul ; « signataire ≠ auteur ≠ approbateur » (S-13)
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), issued_id uuid NOT NULL UNIQUE REFERENCES doc.issued(id),
  establishment_path ltree NOT NULL, signer uuid NOT NULL, provider text NOT NULL CHECK (length(btrim(provider)) > 0),
  signature_ref text NOT NULL CHECK (length(btrim(signature_ref)) > 0), signed_at timestamptz NOT NULL DEFAULT now());
CREATE TRIGGER issued_append_only BEFORE UPDATE OR DELETE ON doc.issued FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE TRIGGER issued_no_truncate BEFORE TRUNCATE ON doc.issued FOR EACH STATEMENT EXECUTE FUNCTION app.append_only();
CREATE TRIGGER signatures_append_only BEFORE UPDATE OR DELETE ON doc.signatures FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE TRIGGER signatures_no_truncate BEFORE TRUNCATE ON doc.signatures FOR EACH STATEMENT EXECUTE FUNCTION app.append_only();

CREATE FUNCTION doc.fee_due(p_type text) RETURNS integer LANGUAGE sql STABLE AS $$   -- J13 : la gratuité vient de la règle juridique, pas du tarif
  SELECT CASE WHEN jsonb_exists(cfg.rule('doc.free_types')->'types', p_type) THEN 0 ELSE COALESCE(fee_xaf, 0) END FROM doc.types WHERE code = p_type $$;

CREATE FUNCTION doc.next_number(p_est uuid, p_kind text) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_path ltree; v_n integer;
BEGIN
  SELECT path INTO v_path FROM est.establishments WHERE id = p_est;
  IF v_path IS NULL OR NOT app.in_scope(v_path) THEN RAISE EXCEPTION 'Établissement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  INSERT INTO doc.counters(establishment_id, year, kind) VALUES (p_est, extract(year FROM current_date)::int, p_kind)
    ON CONFLICT (establishment_id, year, kind) DO UPDATE SET next_number = doc.counters.next_number + 1 RETURNING next_number INTO v_n;
  RETURN v_n;
END $$;

CREATE FUNCTION doc.request_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); v_t text; v_type doc.types; a_est uuid;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT civil.has_perm('documents.requests.create') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de créer une demande' USING ERRCODE = 'CV002'; END IF;
    SELECT * INTO v_type FROM doc.types WHERE code = NEW.type_code AND active;
    IF NOT FOUND THEN RAISE EXCEPTION 'Type de document inconnu' USING ERRCODE = 'CV001'; END IF;
    IF v_type.requires_act THEN
      IF NEW.act_id IS NULL THEN RAISE EXCEPTION 'Ce document porte sur un acte : indiquez l''acte' USING ERRCODE = 'CV004'; END IF;
      SELECT establishment_id INTO a_est FROM civil.birth_acts WHERE id = NEW.act_id;
      IF NOT FOUND THEN RAISE EXCEPTION 'Acte introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
      IF a_est <> NEW.establishment_id THEN RAISE EXCEPTION 'Acte introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
      IF EXISTS (SELECT 1 FROM civil.birth_acts s WHERE s.supersedes_id = NEW.act_id) THEN
        RAISE EXCEPTION 'Cet acte a été remplacé par une version plus récente' USING ERRCODE = 'CV005'; END IF;
    ELSIF NEW.act_id IS NOT NULL THEN RAISE EXCEPTION 'Ce document ne porte pas sur un acte' USING ERRCODE = 'CV001'; END IF;
    NEW.status := 'REQUESTED'; NEW.created_by := v_user;
    NEW.reference := 'R-' || upper((SELECT code FROM est.establishments WHERE id = NEW.establishment_id)) || '-' || extract(year FROM current_date)::int || '-' || lpad(doc.next_number(NEW.establishment_id, 'REQUEST')::text, 6, '0');
    NEW.reviewed_by := NULL; NEW.approved_by := NULL; NEW.approved_at := NULL; NEW.issued_by := NULL; NEW.issued_sha256 := NULL; NEW.reason_enc := NULL;
    NEW.version := 1; NEW.created_at := now(); NEW.updated_at := now();
    RETURN NEW;
  END IF;
  IF OLD.status IN ('REJECTED','ISSUED') THEN RAISE EXCEPTION 'Cette demande est close' USING ERRCODE = 'CV005'; END IF;
  IF NEW.id <> OLD.id OR NEW.reference <> OLD.reference OR NEW.establishment_id <> OLD.establishment_id OR NEW.type_code <> OLD.type_code
     OR NEW.act_id IS DISTINCT FROM OLD.act_id OR NEW.created_by <> OLD.created_by OR NEW.details_enc <> OLD.details_enc THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  IF NEW.status = OLD.status THEN RAISE EXCEPTION 'Aucun changement d''état demandé' USING ERRCODE = 'CV001'; END IF;
  v_t := OLD.status || '>' || NEW.status;
  IF v_t IN ('REQUESTED>IN_REVIEW','IN_REVIEW>APPROVED') THEN
    IF NOT civil.has_perm('documents.requests.review') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''instruire cette demande' USING ERRCODE = 'CV002'; END IF;
    IF v_user = OLD.created_by THEN RAISE EXCEPTION 'Séparation des tâches : l''auteur de la demande ne peut pas l''instruire' USING ERRCODE = 'CV003'; END IF;
    IF NEW.status = 'IN_REVIEW' THEN NEW.reviewed_by := v_user; ELSE NEW.approved_by := v_user; NEW.approved_at := now(); END IF;
  ELSIF v_t IN ('REQUESTED>REJECTED','IN_REVIEW>REJECTED') THEN
    IF NOT civil.has_perm('documents.requests.review') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''instruire cette demande' USING ERRCODE = 'CV002'; END IF;
    IF NEW.reason_enc IS NULL OR NEW.reason_enc IS NOT DISTINCT FROM OLD.reason_enc THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
  ELSIF v_t = 'APPROVED>ISSUED' THEN
    IF NOT civil.has_perm('documents.issue') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de délivrer ce document' USING ERRCODE = 'CV002'; END IF;
    IF v_user = OLD.created_by THEN RAISE EXCEPTION 'Séparation des tâches : l''auteur de la demande ne peut pas la délivrer' USING ERRCODE = 'CV003'; END IF;
    IF NEW.issued_sha256 IS NULL THEN RAISE EXCEPTION 'L''empreinte du document est obligatoire' USING ERRCODE = 'CV004'; END IF;
    IF OLD.act_id IS NOT NULL AND EXISTS (SELECT 1 FROM civil.birth_acts s WHERE s.supersedes_id = OLD.act_id) THEN
      RAISE EXCEPTION 'Cet acte a été remplacé par une version plus récente' USING ERRCODE = 'CV005'; END IF;
    NEW.issued_by := v_user;
  ELSE RAISE EXCEPTION 'Changement d''état interdit (% vers %)', OLD.status, NEW.status USING ERRCODE = 'CV001'; END IF;
  NEW.version := OLD.version + 1; NEW.updated_at := now();
  RETURN NEW;
END $$;

CREATE FUNCTION doc.request_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_ver integer; v_code text;
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.status = 'ISSUED' THEN
    IF NOT app.in_scope(NEW.establishment_path) THEN RAISE EXCEPTION 'Hors de votre périmètre' USING ERRCODE = '42501'; END IF;
    IF NEW.act_id IS NOT NULL THEN SELECT version INTO v_ver FROM civil.birth_acts WHERE id = NEW.act_id; END IF;
    SELECT code INTO v_code FROM est.establishments WHERE id = NEW.establishment_id;
    INSERT INTO doc.issued(request_id, establishment_id, establishment_path, type_code, act_id, act_version, document_number, verification_code, content_sha256, issued_by)
    VALUES (NEW.id, NEW.establishment_id, NEW.establishment_path, NEW.type_code, NEW.act_id, v_ver,
      'DOC-' || upper(v_code) || '-' || extract(year FROM current_date)::int || '-' || lpad(doc.next_number(NEW.establishment_id, 'DOCUMENT')::text, 6, '0'),
      upper(encode(gen_random_bytes(10), 'hex')), NEW.issued_sha256, NEW.issued_by);
  END IF;
  RETURN NULL;
END $$;

-- Signature via adapter (le prestataire réel — certificat qualifié — reste à raccorder, J12) : droit LÉGAL + séparation des tâches.
CREATE FUNCTION doc.sign(p_issued uuid, p_provider text, p_ref text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE i doc.issued; r doc.requests; v_id uuid;
BEGIN
  SELECT * INTO i FROM doc.issued WHERE id = p_issued;
  IF NOT FOUND OR NOT app.in_scope(i.establishment_path) THEN RAISE EXCEPTION 'Document introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('civil.births.sign') THEN RAISE EXCEPTION 'La signature exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO r FROM doc.requests WHERE id = i.request_id;
  IF app.user_id() IN (r.created_by, r.approved_by, i.issued_by) THEN
    RAISE EXCEPTION 'Séparation des tâches : le signataire ne peut être ni l''auteur, ni l''approbateur, ni celui qui a délivré' USING ERRCODE = 'CV003'; END IF;
  IF EXISTS (SELECT 1 FROM doc.signatures WHERE issued_id = p_issued) THEN RAISE EXCEPTION 'Ce document est déjà signé' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO doc.signatures(issued_id, establishment_path, signer, provider, signature_ref) VALUES (p_issued, i.establishment_path, app.user_id(), p_provider, p_ref) RETURNING id INTO v_id;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id) VALUES (i.establishment_path, app.user_id(), 'doc.signed', 'issued_document', p_issued::text);
  RETURN v_id;
END $$;

-- Vérification PUBLIQUE (sans connexion) : aucune donnée personnelle ; réponse de même forme si le code est inconnu.
CREATE FUNCTION doc.verify(p_code text) RETURNS TABLE(authentic boolean, status text, type_name text, issued_on date, establishment_name text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE i doc.issued; v_signed boolean; v_superseded boolean;
BEGIN
  SELECT * INTO i FROM doc.issued WHERE verification_code = upper(btrim(COALESCE(p_code, '')));
  IF NOT FOUND THEN RETURN QUERY SELECT false, 'INCONNU'::text, NULL::text, NULL::date, NULL::text; RETURN; END IF;
  v_signed := EXISTS (SELECT 1 FROM doc.signatures WHERE issued_id = i.id);
  v_superseded := i.act_id IS NOT NULL AND EXISTS (SELECT 1 FROM civil.birth_acts a WHERE a.act_number = (SELECT act_number FROM civil.birth_acts WHERE id = i.act_id) AND a.version > i.act_version);
  RETURN QUERY SELECT (v_signed AND NOT v_superseded),
    CASE WHEN v_superseded THEN 'REMPLACE' WHEN NOT v_signed THEN 'NON_SIGNE' ELSE 'VALIDE' END,
    (SELECT name FROM doc.types WHERE code = i.type_code), i.issued_at::date, (SELECT name FROM est.establishments WHERE id = i.establishment_id);
END $$;

CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON doc.requests FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER workflow BEFORE INSERT OR UPDATE ON doc.requests FOR EACH ROW EXECUTE FUNCTION doc.request_workflow();
CREATE TRIGGER zz_after AFTER INSERT OR UPDATE ON doc.requests FOR EACH ROW EXECUTE FUNCTION doc.request_after();
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['doc.requests','doc.issued','doc.signatures','doc.counters'] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t); EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t); END LOOP; END $$;
CREATE POLICY scope ON doc.requests FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY read_scope ON doc.issued FOR SELECT USING (app.in_scope(establishment_path));
CREATE POLICY read_scope ON doc.signatures FOR SELECT USING (app.in_scope(establishment_path));

GRANT USAGE ON SCHEMA doc TO civitas_app, civitas_auth;
GRANT SELECT ON doc.types TO civitas_app, civitas_auth;
GRANT INSERT ON doc.requests TO civitas_app;
GRANT SELECT (id, reference, establishment_id, establishment_path, type_code, act_id, status, created_by, reviewed_by, approved_by, approved_at, issued_by, version, created_at, updated_at) ON doc.requests TO civitas_app;
GRANT UPDATE (status, reason_enc, issued_sha256) ON doc.requests TO civitas_app;
GRANT SELECT ON doc.issued, doc.signatures TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA doc TO civitas_auth;
GRANT SELECT ON ALL TABLES IN SCHEMA civil TO civitas_auth;
ALTER FUNCTION doc.next_number(uuid, text) OWNER TO civitas_auth;  ALTER FUNCTION doc.request_after() OWNER TO civitas_auth;
ALTER FUNCTION doc.sign(uuid, text, text) OWNER TO civitas_auth;   ALTER FUNCTION doc.verify(text) OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION doc.next_number(uuid, text), doc.sign(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION doc.next_number(uuid, text), doc.sign(uuid, text, text), doc.verify(text), doc.fee_due(text) TO civitas_app;
