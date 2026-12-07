-- 007 : appareils protégés + synchronisation Offline-First (opérations signées, idempotentes, anti-rejeu, conflits, quarantaine).
GRANT CREATE ON SCHEMA sync TO civitas_auth;
GRANT USAGE ON SCHEMA sync TO civitas_app, civitas_auth;

-- ===== Appareils : approbation par un administrateur, jamais par soi-même (S-08) =====
CREATE FUNCTION iam.devices_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id();
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF v_user IS NULL OR NEW.user_id <> v_user THEN RAISE EXCEPTION 'Un appareil ne s''enregistre que pour son propre compte' USING ERRCODE = 'CV003'; END IF;
    NEW.approved_at := NULL; NEW.approved_by := NULL; NEW.revoked_at := NULL; NEW.revoked_by := NULL; NEW.revoke_reason := NULL;
    RETURN NEW;
  END IF;
  IF NEW.user_id <> OLD.user_id OR NEW.establishment_id <> OLD.establishment_id OR NEW.public_key IS DISTINCT FROM OLD.public_key THEN
    RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  IF (NEW.revoked_at IS DISTINCT FROM OLD.revoked_at OR NEW.revoked_by IS DISTINCT FROM OLD.revoked_by OR NEW.revoke_reason IS DISTINCT FROM OLD.revoke_reason)
     AND current_user <> 'civitas_auth' THEN
    RAISE EXCEPTION 'La révocation passe par la procédure dédiée' USING ERRCODE = 'CV002'; END IF;
  IF OLD.approved_at IS NULL AND NEW.approved_at IS NOT NULL THEN
    IF NOT civil.has_perm('users.manage') THEN RAISE EXCEPTION 'L''approbation d''un appareil est réservée à l''administrateur' USING ERRCODE = 'CV002'; END IF;
    IF v_user = OLD.user_id THEN RAISE EXCEPTION 'Un utilisateur ne peut pas approuver son propre appareil' USING ERRCODE = 'CV003'; END IF;
    NEW.approved_by := v_user; NEW.approved_at := now();
  ELSIF NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
    RAISE EXCEPTION 'L''approbation ne se modifie pas' USING ERRCODE = 'CV005'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER guard BEFORE INSERT OR UPDATE ON iam.devices FOR EACH ROW EXECUTE FUNCTION iam.devices_guard();

-- ===== Tables de synchronisation =====
CREATE TABLE sync.operations (   -- journal des opérations reçues : ajout seul
  id uuid PRIMARY KEY,                                              -- UUID généré par l'appareil
  device_id uuid NOT NULL REFERENCES iam.devices(id), user_id uuid NOT NULL,
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  idempotency_key text NOT NULL CHECK (length(idempotency_key) BETWEEN 8 AND 100), nonce text NOT NULL CHECK (length(nonce) BETWEEN 8 AND 100),
  client_ts timestamptz NOT NULL, entity text NOT NULL CHECK (entity = 'birth_declaration'), action text NOT NULL,
  entity_id uuid, base_version integer, payload jsonb NOT NULL, signature bytea,
  status text NOT NULL CHECK (status IN ('ACCEPTED','APPLIED','PENDING_REVIEW','CONFLICT','REJECTED','DUPLICATE','QUARANTINED')),
  detail text, server_version integer, received_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (device_id, idempotency_key), UNIQUE (device_id, nonce));
CREATE INDEX operations_path_gist ON sync.operations USING gist (establishment_path);
CREATE INDEX operations_status_idx ON sync.operations (status);
CREATE TRIGGER operations_append_only BEFORE UPDATE OR DELETE ON sync.operations FOR EACH ROW EXECUTE FUNCTION app.append_only();
CREATE TRIGGER operations_no_truncate BEFORE TRUNCATE ON sync.operations FOR EACH STATEMENT EXECUTE FUNCTION app.append_only();
CREATE FUNCTION sync.operations_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.user_id := app.user_id(); RETURN NEW; END $$;
CREATE TRIGGER a_guard BEFORE INSERT ON sync.operations FOR EACH ROW EXECUTE FUNCTION sync.operations_guard();
CREATE TRIGGER b_fill_path BEFORE INSERT ON sync.operations FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();

CREATE TABLE sync.conflicts (   -- file d'arbitrage humain : aucun écrasement silencieux (S-11)
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), operation_id uuid NOT NULL UNIQUE REFERENCES sync.operations(id),
  entity_id uuid NOT NULL, establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  base_version integer, server_version integer, status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','RESOLVED')),
  resolution text CHECK (resolution IN ('KEEP_SERVER','DEVICE_REBASE','MANUAL_MERGE')), resolved_by uuid, resolved_at timestamptz, note text,
  created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE sync.checkpoints (device_id uuid PRIMARY KEY REFERENCES iam.devices(id), establishment_id uuid NOT NULL REFERENCES est.establishments(id),
  establishment_path ltree NOT NULL, last_seq bigint NOT NULL DEFAULT 0, updated_at timestamptz NOT NULL DEFAULT now());
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON sync.checkpoints FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON sync.conflicts FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path();
CREATE TABLE sync.changes (     -- flux de changements pour le tirage (pull)
  seq bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, establishment_id uuid NOT NULL, establishment_path ltree NOT NULL,
  entity text NOT NULL, entity_id uuid NOT NULL, created_by uuid NOT NULL, version integer NOT NULL, status text NOT NULL, changed_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX changes_user_idx ON sync.changes (created_by, seq);
CREATE FUNCTION sync.log_birth_change() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  INSERT INTO sync.changes(establishment_id, establishment_path, entity, entity_id, created_by, version, status)
    VALUES (NEW.establishment_id, NEW.establishment_path, 'birth_declaration', NEW.id, NEW.created_by, NEW.version, NEW.status);
  RETURN NULL;
END $$;
CREATE TRIGGER zz_sync AFTER INSERT OR UPDATE ON civil.birth_declarations FOR EACH ROW EXECUTE FUNCTION sync.log_birth_change();

-- ===== Application d'une opération : le SERVEUR REVALIDE TOUT (droits, périmètre, état, versions) =====
CREATE FUNCTION sync.apply_operation(p_op uuid, p_device uuid, p_idem text, p_nonce text, p_client_ts timestamptz,
  p_action text, p_entity_id uuid, p_base_version integer, p_payload jsonb, p_signature bytea)
RETURNS TABLE(r_status text, r_detail text, r_version integer) LANGUAGE plpgsql AS $$
DECLARE v_user uuid := app.user_id(); d iam.devices; prior sync.operations; v_status text := 'APPLIED'; v_detail text; v_ver integer;
        v_cur integer; v_state text; v_msg text; v_conflict boolean := false;
BEGIN
  IF v_user IS NULL THEN RAISE EXCEPTION 'Utilisateur non identifié' USING ERRCODE = 'CV002'; END IF;
  IF p_idem IS NULL OR p_nonce IS NULL OR length(p_idem) NOT BETWEEN 8 AND 100 OR length(p_nonce) NOT BETWEEN 8 AND 100 OR p_client_ts IS NULL THEN
    RETURN QUERY SELECT 'REJECTED'::text, 'Clé d''idempotence ou valeur unique invalide'::text, NULL::integer; RETURN; END IF;   -- jamais d'erreur serveur sur entrée client
  SELECT * INTO prior FROM sync.operations o WHERE o.device_id = p_device AND (o.id = p_op OR o.idempotency_key = p_idem);
  IF FOUND THEN RETURN QUERY SELECT 'DUPLICATE'::text, ('Déjà reçue (' || prior.status || ')')::text, prior.server_version; RETURN; END IF;   -- idempotence
  SELECT * INTO d FROM iam.devices WHERE id = p_device;
  IF NOT FOUND THEN RETURN QUERY SELECT 'REJECTED'::text, 'Appareil inconnu'::text, NULL::integer; RETURN; END IF;
  IF EXISTS (SELECT 1 FROM sync.operations o WHERE o.device_id = p_device AND o.nonce = p_nonce) THEN                                   -- anti-rejeu
    RETURN QUERY SELECT 'REJECTED'::text, 'Opération rejouée (valeur unique déjà utilisée)'::text, NULL::integer; RETURN; END IF;

  IF d.user_id <> v_user THEN v_status := 'REJECTED'; v_detail := 'Cet appareil n''appartient pas à l''utilisateur connecté';
  ELSIF d.revoked_at IS NOT NULL THEN v_status := 'QUARANTINED'; v_detail := 'Appareil révoqué : opération isolée en attente de revue';   -- S-09
  ELSIF d.approved_at IS NULL THEN v_status := 'REJECTED'; v_detail := 'Appareil non approuvé';
  ELSIF p_client_ts > now() + interval '5 minutes' THEN v_status := 'REJECTED'; v_detail := 'Horodatage dans le futur';
  ELSIF p_client_ts < now() - interval '30 days' THEN v_status := 'REJECTED'; v_detail := 'Opération trop ancienne : à ressaisir';
  ELSIF p_action NOT IN ('CREATE_DRAFT','UPDATE_DRAFT','SUBMIT') THEN                                                                    -- RG3 : jamais de validation hors connexion
    v_status := 'REJECTED'; v_detail := 'Cette action exige une connexion au serveur de l''établissement';
  ELSE
    BEGIN
      IF p_action = 'CREATE_DRAFT' THEN
        INSERT INTO civil.birth_declarations(id, establishment_id, status, channel, zone_level, birth_date, declared_on, content_encrypted, content_sha256, dup_hash, consent_at)
        VALUES (p_entity_id, d.establishment_id, 'DRAFT', p_payload->>'channel', (p_payload->>'zone_level')::smallint, (p_payload->>'birth_date')::date,
                COALESCE((p_payload->>'declared_on')::date, current_date), decode(p_payload->>'content_b64', 'base64'),
                decode(p_payload->>'content_sha256', 'hex'), decode(NULLIF(p_payload->>'dup_hash', ''), 'hex'), NULLIF(p_payload->>'consent_at', '')::timestamptz);
        v_ver := 1;
      ELSE
        SELECT version INTO v_cur FROM civil.birth_declarations WHERE id = p_entity_id FOR UPDATE;   -- verrou : pas de course entre deux appareils
        IF NOT FOUND THEN RAISE EXCEPTION 'Dossier introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
        IF v_cur <> p_base_version THEN
          v_status := 'CONFLICT'; v_conflict := true; v_ver := v_cur; v_detail := 'Le dossier a été modifié ailleurs (version du serveur : ' || v_cur || ')';
        ELSIF p_action = 'UPDATE_DRAFT' THEN
          UPDATE civil.birth_declarations SET content_encrypted = decode(p_payload->>'content_b64', 'base64'), content_sha256 = decode(p_payload->>'content_sha256', 'hex'),
            dup_hash = decode(NULLIF(p_payload->>'dup_hash', ''), 'hex'), birth_date = (p_payload->>'birth_date')::date WHERE id = p_entity_id RETURNING version INTO v_ver;
        ELSE
          UPDATE civil.birth_declarations SET status = 'SUBMITTED' WHERE id = p_entity_id RETURNING version INTO v_ver;
        END IF;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
      v_status := 'REJECTED'; v_conflict := false; v_ver := NULL;
      v_detail := CASE WHEN v_state IN ('22P02','22007','22008','22023','22003','23502','22001','22026') THEN 'Données de l''opération invalides'
                       WHEN v_state = '23505' THEN 'Ce dossier existe déjà' ELSE v_msg END;
    END;
  END IF;

  INSERT INTO sync.operations(id, device_id, establishment_id, idempotency_key, nonce, client_ts, entity, action, entity_id, base_version, payload, signature, status, detail, server_version)
  VALUES (p_op, p_device, d.establishment_id, p_idem, p_nonce, p_client_ts, 'birth_declaration', p_action, p_entity_id, p_base_version, p_payload, p_signature, v_status, v_detail, v_ver);
  IF v_conflict THEN
    INSERT INTO sync.conflicts(operation_id, entity_id, establishment_id, base_version, server_version) VALUES (p_op, p_entity_id, d.establishment_id, p_base_version, v_ver);
  END IF;
  RETURN QUERY SELECT v_status, v_detail, v_ver;
END $$;

-- Tirage : uniquement les dossiers de l'utilisateur (minimisation, cahier 2.4)
CREATE FUNCTION sync.pull(p_since bigint, p_limit integer DEFAULT 100) RETURNS TABLE(seq bigint, entity text, entity_id uuid, version integer, status text, changed_at timestamptz)
LANGUAGE sql STABLE AS $$
  SELECT c.seq, c.entity, c.entity_id, c.version, c.status, c.changed_at FROM sync.changes c
   WHERE c.seq > p_since AND c.created_by = app.user_id() ORDER BY c.seq LIMIT LEAST(GREATEST(p_limit, 1), 500) $$;

CREATE FUNCTION sync.save_checkpoint(p_device uuid, p_seq bigint) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE d iam.devices; v bigint;
BEGIN
  SELECT * INTO d FROM iam.devices WHERE id = p_device;
  IF NOT FOUND OR d.user_id <> app.user_id() THEN RAISE EXCEPTION 'Appareil introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  INSERT INTO sync.checkpoints(device_id, establishment_id, last_seq) VALUES (p_device, d.establishment_id, p_seq)
    ON CONFLICT (device_id) DO UPDATE SET last_seq = GREATEST(sync.checkpoints.last_seq, EXCLUDED.last_seq), updated_at = now() RETURNING last_seq INTO v;   -- ne recule jamais
  RETURN v;
END $$;

CREATE FUNCTION sync.resolve_conflict(p_id uuid, p_resolution text, p_note text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE c sync.conflicts;
BEGIN
  SELECT * INTO c FROM sync.conflicts WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(c.establishment_path) THEN RAISE EXCEPTION 'Conflit introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('sync.conflicts.resolve') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''arbitrer ce conflit' USING ERRCODE = 'CV002'; END IF;
  IF c.status = 'RESOLVED' THEN RAISE EXCEPTION 'Ce conflit est déjà résolu' USING ERRCODE = 'CV005'; END IF;
  IF p_resolution NOT IN ('KEEP_SERVER','DEVICE_REBASE','MANUAL_MERGE') THEN RAISE EXCEPTION 'Résolution inconnue' USING ERRCODE = 'CV001'; END IF;
  UPDATE sync.conflicts SET status = 'RESOLVED', resolution = p_resolution, resolved_by = app.user_id(), resolved_at = now(), note = p_note WHERE id = p_id;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, details) VALUES (c.establishment_path, app.user_id(), 'sync.conflict_resolved', 'conflict', p_id::text, jsonb_build_object('resolution', p_resolution));
END $$;

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['sync.operations','sync.conflicts','sync.checkpoints','sync.changes'] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t); EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t); END LOOP; END $$;
CREATE POLICY scope ON sync.operations FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY scope ON sync.conflicts FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY scope ON sync.checkpoints FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path));
CREATE POLICY read_scope ON sync.changes FOR SELECT USING (app.in_scope(establishment_path));

GRANT SELECT, INSERT ON sync.operations, sync.conflicts TO civitas_app;
GRANT SELECT, INSERT ON sync.checkpoints TO civitas_app;  GRANT UPDATE (last_seq, updated_at) ON sync.checkpoints TO civitas_app;
GRANT SELECT ON sync.changes TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA sync TO civitas_auth;
ALTER FUNCTION sync.log_birth_change() OWNER TO civitas_auth;  ALTER FUNCTION sync.resolve_conflict(uuid, text, text) OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION sync.resolve_conflict(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION sync.apply_operation(uuid, uuid, text, text, timestamptz, text, uuid, integer, jsonb, bytea), sync.pull(bigint, integer),
  sync.save_checkpoint(uuid, bigint), sync.resolve_conflict(uuid, text, text) TO civitas_app;
