-- 005 : état civil — naissances de bout en bout. Exécuté par civitas_migrator.
-- Codes d'erreur applicatifs : CV001 transition/règle interdite · CV002 droit insuffisant · CV003 séparation des tâches
--                              CV004 motif/référence requis · CV005 dossier clos ou enregistrement immuable
GRANT CREATE ON SCHEMA civil, cfg TO civitas_auth;
CREATE FUNCTION app.user_id() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT NULLIF(current_setting('app.user_id', true), '')::uuid $$;
CREATE FUNCTION app.append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Enregistrement immuable : ajout seul' USING ERRCODE = 'CV005'; END $$;

-- ===== Moteur de règles juridiques versionné et daté (G2) : aucune valeur légale en dur dans le code =====
CREATE TABLE cfg.legal_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL, version integer NOT NULL CHECK (version > 0),
  valid_from date NOT NULL, valid_to date CHECK (valid_to IS NULL OR valid_to > valid_from),
  value jsonb NOT NULL,
  legal_reference text NOT NULL CHECK (length(btrim(legal_reference)) > 0),          -- chaque règle cite son texte
  validation_status text NOT NULL DEFAULT 'A_VALIDER' CHECK (validation_status IN ('A_VALIDER','VALIDEE')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (code, version));
CREATE TRIGGER legal_rules_append_only BEFORE UPDATE OR DELETE ON cfg.legal_rules FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE TRIGGER legal_rules_no_truncate BEFORE TRUNCATE ON cfg.legal_rules FOR EACH STATEMENT EXECUTE FUNCTION app.append_only();
CREATE FUNCTION cfg.rule(p_code text, p_at date DEFAULT current_date) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT value FROM cfg.legal_rules WHERE code = p_code AND valid_from <= p_at AND (valid_to IS NULL OR valid_to > p_at)
  ORDER BY version DESC LIMIT 1 $$;
-- Valeurs INITIALES, toutes « A_VALIDER » : à confirmer par le comité de conformité juridique avant toute mise en production.
INSERT INTO cfg.legal_rules(code, version, valid_from, value, legal_reference) VALUES
 ('birth.declaration_deadline', 1, DATE '2021-09-16',
  '{"commune_days":14,"other_days":30,"commune_types":["COMMUNE","ARRONDISSEMENT"]}',
  'Code civil (loi n° 15/72), art. 169, modifié par la loi n° 004/2021 du 15 septembre 2021 : deux semaines dans les communes, un mois ailleurs. Libellé exact et rattachement des types d''établissement à vérifier sur le texte consolidé.'),
 ('civil.act_number_format', 1, DATE '2022-06-15',
  '{"prefix":"NAI","seq_digits":6}',
  'Loi n° 008/2022 du 15 juin 2022 portant organisation de l''état civil : format de numérotation des actes à confirmer par la Direction de l''état civil.'),
 ('civil.consultation_motives', 1, DATE '2022-06-15',
  '{"motives":["saisie_dossier","instruction","verification_authenticite","demande_usager","enquete_fraude","demande_judiciaire","audit_mandate"]}',
  'Lois n° 001/2011 et n° 025/2023 (finalités explicites) ; cahier des charges V1.0 § 10.3 : liste de motifs à valider avec le délégué à la protection des données.');

-- ===== Tables =====
CREATE TABLE est.data_keys (   -- clés de données par établissement, CHIFFRÉES par la clé maîtresse (KMS/HSM) : jamais en clair
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id),
  establishment_path ltree NOT NULL, version integer NOT NULL, wrapped_dek bytea NOT NULL, active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (establishment_id, version));
CREATE TABLE civil.registers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id),
  establishment_path ltree NOT NULL, kind text NOT NULL CHECK (kind IN ('BIRTH')), year integer NOT NULL CHECK (year BETWEEN 1900 AND 2200),
  status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','CLOSED')), next_number integer NOT NULL DEFAULT 1,
  opened_at timestamptz NOT NULL DEFAULT now(), closed_at timestamptz, UNIQUE (establishment_id, kind, year));
CREATE TABLE civil.dossier_counters (establishment_id uuid NOT NULL REFERENCES est.establishments(id), year integer NOT NULL,
  next_number integer NOT NULL DEFAULT 1, PRIMARY KEY (establishment_id, year));

CREATE TABLE civil.birth_declarations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reference text NOT NULL UNIQUE,                                           -- numéro de dossier (RG11)
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  status text NOT NULL CHECK (status IN ('DRAFT','SUBMITTED','UNDER_REVIEW','INCOMPLETE','APPROVED','REJECTED','REGISTERED','CANCELLED')),
  channel text NOT NULL CHECK (channel IN ('WEB','MOBILE','USSD','SMS','KIOSK','RELAY_AGENT','COUNTER')),
  zone_level smallint NOT NULL CHECK (zone_level BETWEEN 1 AND 4),
  birth_date date NOT NULL, declared_on date NOT NULL DEFAULT current_date,
  deadline_due date NOT NULL, late boolean NOT NULL,
  content_encrypted bytea NOT NULL,                                          -- identités, filiation, contacts : chiffrés par l'application
  content_sha256 bytea NOT NULL CHECK (octet_length(content_sha256) = 32),
  dup_hash bytea,                                                            -- index aveugle (HMAC) pour la détection de doublons
  status_reason_enc bytea,
  created_by uuid NOT NULL, reviewed_by uuid, approved_by uuid, approved_at timestamptz, rejected_by uuid,
  registered_by uuid, registered_at timestamptz, cancelled_by uuid,
  consent_at timestamptz,                                                    -- consentement du citoyen (obligatoire pour un agent relais)
  version integer NOT NULL DEFAULT 1, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX births_path_gist ON civil.birth_declarations USING gist (establishment_path);
CREATE INDEX births_dup_idx ON civil.birth_declarations (dup_hash);
CREATE INDEX births_status_idx ON civil.birth_declarations (status);

CREATE TABLE civil.birth_events (   -- historique complet d'un dossier (chronologie)
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), declaration_id uuid NOT NULL REFERENCES civil.birth_declarations(id),
  establishment_id uuid NOT NULL, establishment_path ltree NOT NULL, from_status text, to_status text NOT NULL,
  actor uuid, occurred_at timestamptz NOT NULL DEFAULT now());
CREATE TRIGGER events_append_only BEFORE UPDATE OR DELETE ON civil.birth_events FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE TRIGGER events_no_truncate BEFORE TRUNCATE ON civil.birth_events FOR EACH STATEMENT EXECUTE FUNCTION app.append_only();

CREATE TABLE civil.birth_acts (     -- ACTES INSCRITS : ajout seul. Rectification = nouvelle version (J4, J5, RG2).
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), declaration_id uuid NOT NULL REFERENCES civil.birth_declarations(id),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  register_id uuid NOT NULL REFERENCES civil.registers(id), act_number text NOT NULL, seq integer NOT NULL,
  version integer NOT NULL DEFAULT 1, supersedes_id uuid REFERENCES civil.birth_acts(id),
  content_encrypted bytea NOT NULL, content_sha256 bytea NOT NULL CHECK (octet_length(content_sha256) = 32),
  registered_by uuid NOT NULL, registered_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (act_number, version), UNIQUE (declaration_id, version), UNIQUE (register_id, seq, version));
CREATE TRIGGER acts_append_only BEFORE UPDATE OR DELETE ON civil.birth_acts FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE TRIGGER acts_no_truncate BEFORE TRUNCATE ON civil.birth_acts FOR EACH STATEMENT EXECUTE FUNCTION app.append_only();
CREATE VIEW civil.current_birth_acts WITH (security_invoker = true) AS
  SELECT DISTINCT ON (act_number) id, declaration_id, establishment_id, act_number, version, content_sha256, registered_by, registered_at
    FROM civil.birth_acts ORDER BY act_number, version DESC;

CREATE TABLE civil.rectifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), act_id uuid NOT NULL REFERENCES civil.birth_acts(id),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  status text NOT NULL DEFAULT 'REQUESTED' CHECK (status IN ('REQUESTED','APPROVED','REJECTED')),
  reason_enc bytea NOT NULL, new_content_encrypted bytea NOT NULL,
  new_content_sha256 bytea NOT NULL CHECK (octet_length(new_content_sha256) = 32),
  requested_by uuid NOT NULL, requested_at timestamptz NOT NULL DEFAULT now(),
  decision_reference text, decided_by uuid, decided_at timestamptz,
  new_act_id uuid REFERENCES civil.birth_acts(id) DEFERRABLE INITIALLY DEFERRED);

-- ===== Fonctions =====
CREATE FUNCTION civil.has_perm(p text) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT EXISTS (SELECT 1 FROM iam.effective_permissions(app.user_id()) x WHERE x = p) $$;

CREATE FUNCTION civil.compute_deadline(p_est uuid, p_birth date, p_declared date) RETURNS date LANGUAGE plpgsql STABLE AS $$
DECLARE v_type text; v_rule jsonb; v_days integer;
BEGIN
  SELECT type INTO v_type FROM est.establishments WHERE id = p_est;
  v_rule := cfg.rule('birth.declaration_deadline', p_declared);
  IF v_rule IS NULL OR v_type IS NULL THEN RAISE EXCEPTION 'Aucune règle juridique de délai applicable' USING ERRCODE = 'CV001'; END IF;
  v_days := CASE WHEN jsonb_exists(v_rule->'commune_types', v_type) THEN (v_rule->>'commune_days')::int ELSE (v_rule->>'other_days')::int END;
  RETURN p_birth + v_days;
END $$;

CREATE FUNCTION civil.next_reference(p_est uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_path ltree; v_code text; v_n integer; v_year integer := extract(year FROM current_date)::int;
BEGIN
  SELECT path, code INTO v_path, v_code FROM est.establishments WHERE id = p_est;
  IF v_path IS NULL OR NOT app.in_scope(v_path) THEN RAISE EXCEPTION 'Établissement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  INSERT INTO civil.dossier_counters(establishment_id, year) VALUES (p_est, v_year)
    ON CONFLICT (establishment_id, year) DO UPDATE SET next_number = civil.dossier_counters.next_number + 1
    RETURNING next_number INTO v_n;                                           -- verrou de ligne : numéros uniques sous concurrence
  RETURN 'D-' || upper(v_code) || '-' || v_year || '-' || lpad(v_n::text, 6, '0');
END $$;

-- Machine à états + droits + séparation des tâches : appliquée PAR LA BASE, quel que soit le code appelant.
CREATE FUNCTION civil.birth_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); v_t text;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NEW.status NOT IN ('DRAFT','SUBMITTED') THEN RAISE EXCEPTION 'Une déclaration démarre en brouillon ou soumise' USING ERRCODE = 'CV001'; END IF;
    IF NOT civil.has_perm('civil.births.create') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de créer une déclaration' USING ERRCODE = 'CV002'; END IF;
    IF NEW.declared_on > current_date THEN RAISE EXCEPTION 'La date de déclaration ne peut pas être dans le futur' USING ERRCODE = '23514'; END IF;
    IF NEW.birth_date > NEW.declared_on THEN RAISE EXCEPTION 'La date de naissance ne peut pas être après la déclaration' USING ERRCODE = '23514'; END IF;
    NEW.created_by := v_user; NEW.reference := civil.next_reference(NEW.establishment_id);
    NEW.deadline_due := civil.compute_deadline(NEW.establishment_id, NEW.birth_date, NEW.declared_on);
    NEW.late := NEW.declared_on > NEW.deadline_due;
    NEW.version := 1; NEW.created_at := now(); NEW.updated_at := now();
    NEW.reviewed_by := NULL; NEW.approved_by := NULL; NEW.approved_at := NULL; NEW.rejected_by := NULL;
    NEW.registered_by := NULL; NEW.registered_at := NULL; NEW.cancelled_by := NULL;
    RETURN NEW;
  END IF;
  IF OLD.status IN ('REGISTERED','REJECTED','CANCELLED') THEN RAISE EXCEPTION 'Ce dossier est clos : il ne peut plus être modifié' USING ERRCODE = 'CV005'; END IF;
  IF NEW.id <> OLD.id OR NEW.establishment_id <> OLD.establishment_id OR NEW.reference <> OLD.reference OR NEW.created_by <> OLD.created_by
     OR NEW.channel <> OLD.channel OR NEW.declared_on <> OLD.declared_on OR NEW.zone_level <> OLD.zone_level THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;

  IF NEW.status = OLD.status THEN           -- modification de contenu
    IF OLD.status NOT IN ('DRAFT','INCOMPLETE') THEN RAISE EXCEPTION 'Le dossier n''est modifiable qu''en brouillon ou lorsqu''un complément est demandé' USING ERRCODE = 'CV005'; END IF;
    IF OLD.status = 'DRAFT' AND v_user <> OLD.created_by THEN RAISE EXCEPTION 'Seul l''auteur peut modifier son brouillon' USING ERRCODE = 'CV003'; END IF;
    IF NOT civil.has_perm('civil.births.create') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de modifier ce dossier' USING ERRCODE = 'CV002'; END IF;
    IF NEW.birth_date > NEW.declared_on THEN RAISE EXCEPTION 'La date de naissance ne peut pas être après la déclaration' USING ERRCODE = '23514'; END IF;
    NEW.deadline_due := civil.compute_deadline(NEW.establishment_id, NEW.birth_date, NEW.declared_on);
    NEW.late := NEW.declared_on > NEW.deadline_due;
  ELSE                                      -- changement d'état : contenu figé
    IF NEW.content_encrypted IS DISTINCT FROM OLD.content_encrypted OR NEW.content_sha256 IS DISTINCT FROM OLD.content_sha256
       OR NEW.birth_date <> OLD.birth_date OR NEW.dup_hash IS DISTINCT FROM OLD.dup_hash THEN
      RAISE EXCEPTION 'Le contenu ne se modifie pas pendant un changement d''état' USING ERRCODE = 'CV005'; END IF;
    v_t := OLD.status || '>' || NEW.status;
    IF v_t = 'DRAFT>SUBMITTED' THEN
      IF NOT civil.has_perm('civil.births.create') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de soumettre ce dossier' USING ERRCODE = 'CV002'; END IF;
      IF v_user <> OLD.created_by THEN RAISE EXCEPTION 'Seul l''auteur peut soumettre son brouillon' USING ERRCODE = 'CV003'; END IF;
    ELSIF v_t = 'INCOMPLETE>SUBMITTED' THEN
      IF NOT civil.has_perm('civil.births.create') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de soumettre ce dossier' USING ERRCODE = 'CV002'; END IF;
    ELSIF v_t = 'SUBMITTED>UNDER_REVIEW' THEN
      IF NOT civil.has_perm('civil.births.review') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''instruire ce dossier' USING ERRCODE = 'CV002'; END IF;
      IF v_user = OLD.created_by THEN RAISE EXCEPTION 'Séparation des tâches : l''auteur du dossier ne peut pas l''instruire' USING ERRCODE = 'CV003'; END IF;
      NEW.reviewed_by := v_user;
    ELSIF v_t = 'UNDER_REVIEW>INCOMPLETE' THEN
      IF NOT civil.has_perm('civil.births.review') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''instruire ce dossier' USING ERRCODE = 'CV002'; END IF;
      IF NEW.status_reason_enc IS NULL OR NEW.status_reason_enc IS NOT DISTINCT FROM OLD.status_reason_enc THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
    ELSIF v_t = 'UNDER_REVIEW>APPROVED' THEN
      IF NOT civil.has_perm('civil.births.approve') THEN RAISE EXCEPTION 'L''approbation exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
      IF v_user = OLD.created_by THEN RAISE EXCEPTION 'Séparation des tâches : l''auteur du dossier ne peut pas l''approuver' USING ERRCODE = 'CV003'; END IF;
      NEW.approved_by := v_user; NEW.approved_at := now();
    ELSIF v_t IN ('UNDER_REVIEW>REJECTED','APPROVED>REJECTED') THEN
      IF NOT civil.has_perm('civil.births.approve') THEN RAISE EXCEPTION 'Le rejet exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
      IF NEW.status_reason_enc IS NULL OR NEW.status_reason_enc IS NOT DISTINCT FROM OLD.status_reason_enc THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
      NEW.rejected_by := v_user;
    ELSIF v_t = 'APPROVED>REGISTERED' THEN
      IF NOT civil.has_perm('civil.births.register') THEN RAISE EXCEPTION 'L''inscription exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
      IF v_user = OLD.created_by THEN RAISE EXCEPTION 'Séparation des tâches : l''auteur du dossier ne peut pas l''inscrire' USING ERRCODE = 'CV003'; END IF;
      NEW.registered_by := v_user; NEW.registered_at := now();
    ELSIF v_t IN ('DRAFT>CANCELLED','SUBMITTED>CANCELLED','INCOMPLETE>CANCELLED','UNDER_REVIEW>CANCELLED') THEN
      IF NOT (civil.has_perm('civil.births.create') OR civil.has_perm('civil.births.review')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''annuler ce dossier' USING ERRCODE = 'CV002'; END IF;
      IF NEW.status_reason_enc IS NULL OR NEW.status_reason_enc IS NOT DISTINCT FROM OLD.status_reason_enc THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
      NEW.cancelled_by := v_user;
    ELSIF v_t = 'APPROVED>CANCELLED' THEN
      IF NOT civil.has_perm('civil.births.approve') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''annuler ce dossier' USING ERRCODE = 'CV002'; END IF;
      IF NEW.status_reason_enc IS NULL OR NEW.status_reason_enc IS NOT DISTINCT FROM OLD.status_reason_enc THEN RAISE EXCEPTION 'Un motif est obligatoire' USING ERRCODE = 'CV004'; END IF;
      NEW.cancelled_by := v_user;
    ELSE
      RAISE EXCEPTION 'Changement d''état interdit (% vers %)', OLD.status, NEW.status USING ERRCODE = 'CV001';
    END IF;
  END IF;
  NEW.version := OLD.version + 1; NEW.updated_at := now();
  RETURN NEW;
END $$;

-- Après écriture : chronologie + création de l'acte lors de l'inscription (numérotation sous verrou, RG6).
CREATE FUNCTION civil.birth_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_rule jsonb; v_reg uuid; v_seq integer; v_year integer; v_code text;
BEGIN
  IF NOT app.in_scope(NEW.establishment_path) THEN RAISE EXCEPTION 'Hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF TG_OP = 'INSERT' OR NEW.status <> OLD.status THEN
    INSERT INTO civil.birth_events(declaration_id, establishment_id, establishment_path, from_status, to_status, actor)
      VALUES (NEW.id, NEW.establishment_id, NEW.establishment_path, CASE WHEN TG_OP = 'UPDATE' THEN OLD.status END, NEW.status, app.user_id());
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.status = 'REGISTERED' AND OLD.status = 'APPROVED' THEN
    v_rule := cfg.rule('civil.act_number_format', current_date);
    IF v_rule IS NULL THEN RAISE EXCEPTION 'Aucune règle de numérotation applicable' USING ERRCODE = 'CV001'; END IF;
    v_year := extract(year FROM NEW.registered_at)::int;
    SELECT code INTO v_code FROM est.establishments WHERE id = NEW.establishment_id;
    INSERT INTO civil.registers(establishment_id, establishment_path, kind, year) VALUES (NEW.establishment_id, NEW.establishment_path, 'BIRTH', v_year)
      ON CONFLICT (establishment_id, kind, year) DO NOTHING;
    SELECT id, next_number INTO v_reg, v_seq FROM civil.registers
      WHERE establishment_id = NEW.establishment_id AND kind = 'BIRTH' AND year = v_year AND status = 'OPEN' FOR UPDATE;
    IF v_reg IS NULL THEN RAISE EXCEPTION 'Le registre de l''année est clos' USING ERRCODE = 'CV005'; END IF;
    UPDATE civil.registers SET next_number = next_number + 1 WHERE id = v_reg;
    INSERT INTO civil.birth_acts(declaration_id, establishment_id, establishment_path, register_id, act_number, seq, version, content_encrypted, content_sha256, registered_by)
      VALUES (NEW.id, NEW.establishment_id, NEW.establishment_path, v_reg,
        (v_rule->>'prefix') || '-' || upper(v_code) || '-' || v_year || '-' || lpad(v_seq::text, (v_rule->>'seq_digits')::int, '0'),
        v_seq, 1, NEW.content_encrypted, NEW.content_sha256, NEW.registered_by);
  END IF;
  RETURN NULL;
END $$;

CREATE FUNCTION civil.rect_workflow() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); a_est uuid; a_path ltree;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF TG_OP = 'INSERT' THEN
    IF NOT civil.has_perm('civil.rectifications.request') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de demander une rectification' USING ERRCODE = 'CV002'; END IF;
    SELECT establishment_id, establishment_path INTO a_est, a_path FROM civil.birth_acts WHERE id = NEW.act_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Acte introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
    IF EXISTS (SELECT 1 FROM civil.birth_acts s WHERE s.supersedes_id = NEW.act_id) THEN
      RAISE EXCEPTION 'Cette version de l''acte a déjà été rectifiée' USING ERRCODE = 'CV005'; END IF;
    NEW.status := 'REQUESTED'; NEW.requested_by := v_user; NEW.requested_at := now();
    NEW.establishment_id := a_est; NEW.establishment_path := a_path;
    NEW.decision_reference := NULL; NEW.decided_by := NULL; NEW.decided_at := NULL; NEW.new_act_id := NULL;
    RETURN NEW;
  END IF;
  IF OLD.status <> 'REQUESTED' THEN RAISE EXCEPTION 'Cette demande est déjà traitée' USING ERRCODE = 'CV005'; END IF;
  IF NEW.act_id <> OLD.act_id OR NEW.requested_by <> OLD.requested_by OR NEW.new_content_encrypted <> OLD.new_content_encrypted
     OR NEW.reason_enc <> OLD.reason_enc OR NEW.new_content_sha256 <> OLD.new_content_sha256 THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  IF NEW.status NOT IN ('APPROVED','REJECTED') THEN RAISE EXCEPTION 'Changement d''état interdit' USING ERRCODE = 'CV001'; END IF;
  IF NOT civil.has_perm('civil.rectifications.approve') THEN RAISE EXCEPTION 'La décision exige une habilitation légale valide' USING ERRCODE = 'CV002'; END IF;
  IF v_user = OLD.requested_by THEN RAISE EXCEPTION 'Séparation des tâches : le demandeur ne peut pas décider' USING ERRCODE = 'CV003'; END IF;
  IF NEW.decision_reference IS NULL OR length(btrim(NEW.decision_reference)) = 0 THEN RAISE EXCEPTION 'La référence de la décision est obligatoire' USING ERRCODE = 'CV004'; END IF;
  NEW.decided_by := v_user; NEW.decided_at := now();
  NEW.new_act_id := CASE WHEN NEW.status = 'APPROVED' THEN gen_random_uuid() END;
  RETURN NEW;
END $$;

CREATE FUNCTION civil.rect_after() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a civil.birth_acts;
BEGIN
  IF NOT app.in_scope(NEW.establishment_path) THEN RAISE EXCEPTION 'Hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF TG_OP = 'UPDATE' AND NEW.status = 'APPROVED' THEN
    SELECT * INTO a FROM civil.birth_acts WHERE id = NEW.act_id FOR UPDATE;
    IF EXISTS (SELECT 1 FROM civil.birth_acts s WHERE s.supersedes_id = a.id) THEN RAISE EXCEPTION 'Cette version de l''acte a déjà été rectifiée' USING ERRCODE = 'CV005'; END IF;
    INSERT INTO civil.birth_acts(id, declaration_id, establishment_id, establishment_path, register_id, act_number, seq, version, supersedes_id, content_encrypted, content_sha256, registered_by)
      VALUES (NEW.new_act_id, a.declaration_id, a.establishment_id, a.establishment_path, a.register_id, a.act_number, a.seq, a.version + 1, a.id,
              NEW.new_content_encrypted, NEW.new_content_sha256, NEW.decided_by);   -- le numéro d'acte est conservé
  END IF;
  RETURN NULL;
END $$;

-- Consultation du contenu : motif obligatoire (liste fermée) + journalisation (RG7, J10). Le contenu n'est PAS lisible par SELECT.
CREATE FUNCTION civil.read_birth_content(p_id uuid, p_motive text) RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE d civil.birth_declarations;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO d FROM civil.birth_declarations WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(d.establishment_path) THEN RAISE EXCEPTION 'Dossier introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT (civil.has_perm('civil.births.create') OR civil.has_perm('civil.births.review') OR civil.has_perm('civil.births.approve') OR civil.has_perm('civil.births.register')) THEN
    RAISE EXCEPTION 'Vous n''avez pas le droit de consulter ce dossier' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (d.establishment_path, app.user_id(), 'civil.consult', 'birth_declaration', p_id::text, p_motive);
  RETURN d.content_encrypted;
END $$;
CREATE FUNCTION civil.read_act_content(p_id uuid, p_motive text) RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE a civil.birth_acts;
BEGIN
  IF NOT jsonb_exists(cfg.rule('civil.consultation_motives')->'motives', COALESCE(p_motive, '')) THEN RAISE EXCEPTION 'Motif de consultation non reconnu' USING ERRCODE = 'CV004'; END IF;
  SELECT * INTO a FROM civil.birth_acts WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(a.establishment_path) THEN RAISE EXCEPTION 'Acte introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT (civil.has_perm('civil.births.review') OR civil.has_perm('civil.births.approve') OR civil.has_perm('civil.births.register') OR civil.has_perm('civil.births.issue')) THEN
    RAISE EXCEPTION 'Vous n''avez pas le droit de consulter cet acte' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, motive) VALUES (a.establishment_path, app.user_id(), 'civil.consult', 'birth_act', p_id::text, p_motive);
  RETURN a.content_encrypted;
END $$;

CREATE FUNCTION civil.find_duplicates(p_hash bytea) RETURNS TABLE(reference text, status text) LANGUAGE sql STABLE AS $$
  SELECT d.reference, d.status FROM civil.birth_declarations d WHERE d.dup_hash = p_hash AND d.status NOT IN ('REJECTED','CANCELLED') $$;

-- ===== Déclencheurs, RLS =====
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON civil.birth_declarations FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON civil.rectifications FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON est.data_keys FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER workflow BEFORE INSERT OR UPDATE ON civil.birth_declarations FOR EACH ROW EXECUTE FUNCTION civil.birth_workflow();
CREATE TRIGGER workflow BEFORE INSERT OR UPDATE ON civil.rectifications FOR EACH ROW EXECUTE FUNCTION civil.rect_workflow();
CREATE TRIGGER zz_after AFTER INSERT OR UPDATE ON civil.birth_declarations FOR EACH ROW EXECUTE FUNCTION civil.birth_after();
CREATE TRIGGER zz_after AFTER INSERT OR UPDATE ON civil.rectifications FOR EACH ROW EXECUTE FUNCTION civil.rect_after();

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['civil.birth_declarations','civil.birth_events','civil.birth_acts','civil.rectifications','civil.registers','civil.dossier_counters','est.data_keys'] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;
CREATE POLICY scope ON civil.birth_declarations FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY scope ON civil.rectifications FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY scope ON est.data_keys FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY read_scope ON civil.birth_events FOR SELECT USING (app.in_scope(establishment_path));
CREATE POLICY read_scope ON civil.birth_acts FOR SELECT USING (app.in_scope(establishment_path));
CREATE POLICY read_scope ON civil.registers FOR SELECT USING (app.in_scope(establishment_path));
-- civil.dossier_counters : RLS forcée sans politique = inaccessible au compte applicatif.

-- ===== Privilèges (colonnes sensibles NON lisibles par SELECT) =====
GRANT USAGE ON SCHEMA civil, cfg TO civitas_app, civitas_auth;
GRANT SELECT ON cfg.legal_rules TO civitas_app, civitas_auth;
GRANT INSERT ON civil.birth_declarations TO civitas_app;
GRANT SELECT (id, reference, establishment_id, establishment_path, status, channel, zone_level, birth_date, declared_on, deadline_due, late, dup_hash,
              created_by, reviewed_by, approved_by, approved_at, rejected_by, registered_by, registered_at, cancelled_by, consent_at, version, created_at, updated_at)
  ON civil.birth_declarations TO civitas_app;
GRANT UPDATE (status, status_reason_enc, content_encrypted, content_sha256, dup_hash, birth_date) ON civil.birth_declarations TO civitas_app;
GRANT SELECT ON civil.birth_events TO civitas_app;
GRANT SELECT (id, declaration_id, establishment_id, establishment_path, register_id, act_number, seq, version, supersedes_id, content_sha256, registered_by, registered_at)
  ON civil.birth_acts TO civitas_app;
GRANT SELECT ON civil.registers TO civitas_app;
GRANT INSERT ON civil.rectifications TO civitas_app;
GRANT SELECT (id, act_id, establishment_id, establishment_path, status, requested_by, requested_at, decision_reference, decided_by, decided_at, new_act_id, new_content_sha256)
  ON civil.rectifications TO civitas_app;
GRANT UPDATE (status, decision_reference) ON civil.rectifications TO civitas_app;
GRANT SELECT ON civil.current_birth_acts TO civitas_app;
GRANT SELECT, INSERT ON est.data_keys TO civitas_app;  GRANT UPDATE (active) ON est.data_keys TO civitas_app;

GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA civil TO civitas_auth;
GRANT SELECT ON ALL TABLES IN SCHEMA est, iam TO civitas_auth;

ALTER FUNCTION civil.next_reference(uuid) OWNER TO civitas_auth;
ALTER FUNCTION civil.birth_after() OWNER TO civitas_auth;
ALTER FUNCTION civil.rect_after() OWNER TO civitas_auth;
ALTER FUNCTION civil.read_birth_content(uuid, text) OWNER TO civitas_auth;
ALTER FUNCTION civil.read_act_content(uuid, text) OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION civil.next_reference(uuid), civil.read_birth_content(uuid, text), civil.read_act_content(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION civil.next_reference(uuid), civil.read_birth_content(uuid, text), civil.read_act_content(uuid, text),
  civil.find_duplicates(bytea), cfg.rule(text, date) TO civitas_app;
