-- 002 : audit chaîné, RLS activée ET forcée, fonctions d'avant-authentification. Exécuté par civitas_migrator.

-- ===== Audit : empreinte chaînée =====
CREATE FUNCTION audit.canonical(r audit.logs) RETURNS text LANGUAGE sql STABLE AS $$
 SELECT concat_ws('|', r.chain_pos, r.id,
   to_char(r.occurred_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US'),
   COALESCE(r.establishment_path::text,''), COALESCE(r.user_id::text,''), r.action,
   COALESCE(r.resource,''), COALESCE(r.resource_id,''), COALESCE(r.motive,''),
   COALESCE(host(r.ip),''), COALESCE(r.correlation_id,''), r.details::text) $$;
CREATE FUNCTION audit.row_hash(r audit.logs, prev bytea) RETURNS bytea LANGUAGE sql STABLE
 SET search_path = pg_catalog, public AS $$ SELECT digest(prev || convert_to(audit.canonical(r),'UTF8'), 'sha256') $$;

CREATE FUNCTION audit.chain_before_insert() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
 SET search_path = pg_catalog, public AS $$
DECLARE v_pos bigint; v_prev bytea;
BEGIN
  SELECT last_pos, last_hash INTO v_pos, v_prev FROM audit.chain_head FOR UPDATE;   -- sérialise la chaîne
  NEW.establishment_path := COALESCE(NEW.establishment_path, app.est_path());
  NEW.chain_pos := v_pos + 1; NEW.prev_hash := v_prev;
  NEW.hash := audit.row_hash(NEW, v_prev);
  UPDATE audit.chain_head SET last_pos = NEW.chain_pos, last_hash = NEW.hash;
  RETURN NEW;
END $$;
CREATE TRIGGER logs_chain BEFORE INSERT ON audit.logs FOR EACH ROW EXECUTE FUNCTION audit.chain_before_insert();

CREATE FUNCTION audit.forbid_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Le journal d''audit est en ajout seul' USING ERRCODE = '42501'; END $$;
CREATE TRIGGER logs_no_update_delete BEFORE UPDATE OR DELETE ON audit.logs FOR EACH ROW EXECUTE FUNCTION audit.forbid_change();
CREATE TRIGGER logs_no_truncate BEFORE TRUNCATE ON audit.logs FOR EACH STATEMENT EXECUTE FUNCTION audit.forbid_change();

-- Renvoie NULL si la chaîne est intacte, sinon la position de la première rupture.
CREATE FUNCTION audit.verify_chain() RETURNS bigint LANGUAGE plpgsql STABLE SECURITY DEFINER
 SET search_path = pg_catalog, public AS $$
DECLARE r audit.logs; prev bytea := '\x00'; n bigint := 0;
BEGIN
  FOR r IN SELECT * FROM audit.logs ORDER BY chain_pos LOOP
    n := n + 1;
    IF r.chain_pos <> n OR r.prev_hash <> prev OR r.hash <> audit.row_hash(r, prev) THEN RETURN r.chain_pos; END IF;
    prev := r.hash;
  END LOOP;
  IF prev <> (SELECT last_hash FROM audit.chain_head) OR n <> (SELECT last_pos FROM audit.chain_head) THEN RETURN n + 1; END IF;
  RETURN NULL;
END $$;

-- ===== Remplissage du chemin + RLS forcée =====
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['iam.users','iam.user_roles','iam.user_permissions','iam.legal_habilitations','iam.devices','iam.webauthn_credentials'] LOOP
    EXECUTE format('CREATE TRIGGER fill_path BEFORE INSERT OR UPDATE ON %s FOR EACH ROW EXECUTE FUNCTION app.fill_establishment_path()', t);
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY scope ON %s FOR ALL USING (app.in_scope(establishment_path)) WITH CHECK (app.in_scope(establishment_path))', t);
  END LOOP;
END $$;
ALTER TABLE est.establishments ENABLE ROW LEVEL SECURITY;  ALTER TABLE est.establishments FORCE ROW LEVEL SECURITY;
CREATE POLICY hierarchy ON est.establishments FOR ALL
  USING (COALESCE(path <@ app.est_path(), false)) WITH CHECK (COALESCE(path <@ app.est_path(), false));
ALTER TABLE audit.logs ENABLE ROW LEVEL SECURITY;  ALTER TABLE audit.logs FORCE ROW LEVEL SECURITY;
CREATE POLICY append ON audit.logs FOR INSERT WITH CHECK (true);
CREATE POLICY read_scope ON audit.logs FOR SELECT USING (app.in_scope(establishment_path));
-- Jetons : RLS forcée sans aucune politique = refus total pour tout compte soumis à la RLS.
ALTER TABLE iam.refresh_tokens ENABLE ROW LEVEL SECURITY; ALTER TABLE iam.refresh_tokens FORCE ROW LEVEL SECURITY;
ALTER TABLE iam.access_tokens  ENABLE ROW LEVEL SECURITY; ALTER TABLE iam.access_tokens  FORCE ROW LEVEL SECURITY;

-- ===== Permissions effectives (RG14 / S-13 : une permission « légale » exige une habilitation valide) =====
CREATE FUNCTION iam.effective_permissions(p_user uuid) RETURNS SETOF text LANGUAGE sql STABLE AS $$
 WITH u AS (SELECT id FROM iam.users WHERE id = p_user AND status = 'ACTIVE' AND (locked_until IS NULL OR locked_until <= now())),
 perms AS (
   SELECT rp.permission_code AS code FROM u
     JOIN iam.user_roles ur ON ur.user_id = u.id AND (ur.expires_at IS NULL OR ur.expires_at > now())
     JOIN iam.role_permissions rp ON rp.role_code = ur.role_code
   UNION
   SELECT up.permission_code FROM u JOIN iam.user_permissions up ON up.user_id = u.id AND (up.expires_at IS NULL OR up.expires_at > now())),
 hab AS (SELECT EXISTS (SELECT 1 FROM iam.legal_habilitations h WHERE h.user_id = p_user AND h.revoked_at IS NULL
          AND h.valid_from <= now() AND (h.valid_to IS NULL OR h.valid_to > now())) AS ok)
 SELECT p.code FROM perms p JOIN iam.permissions d ON d.code = p.code CROSS JOIN hab WHERE NOT d.legal OR hab.ok $$;

-- ===== Fonctions d'avant-authentification (propriétaire : civitas_auth, BYPASSRLS ; périmètre minimal) =====
CREATE FUNCTION iam.find_login(p_email text)
RETURNS TABLE(r_user_id uuid, r_establishment_id uuid, r_establishment_path ltree, r_password_hash text, r_status text,
              r_must_change_password boolean, r_totp_secret_encrypted bytea, r_totp_confirmed_at timestamptz, r_locked_until timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
 SELECT u.id, u.establishment_id, u.establishment_path, u.password_hash, u.status, u.must_change_password,
        u.totp_secret_encrypted, u.totp_confirmed_at, u.locked_until
   FROM iam.users u WHERE u.email = lower(p_email) $$;

-- Verrouillage progressif : dès le 5e échec, 1, 2, 4… minutes (plafond 60).
CREATE FUNCTION iam.record_login_attempt(p_user uuid, p_success boolean) RETURNS timestamptz
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v timestamptz;
BEGIN
  IF p_success THEN
    UPDATE iam.users SET failed_attempts = 0, locked_until = NULL, last_login_at = now() WHERE id = p_user;
    RETURN NULL;
  END IF;
  UPDATE iam.users SET failed_attempts = failed_attempts + 1,
    locked_until = CASE WHEN failed_attempts + 1 >= 5
      THEN now() + make_interval(mins => LEAST(60, (2 ^ (failed_attempts + 1 - 5))::int)) ELSE locked_until END
  WHERE id = p_user RETURNING locked_until INTO v;
  RETURN v;
END $$;

CREATE FUNCTION iam.confirm_totp(p_user uuid) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
 UPDATE iam.users SET totp_confirmed_at = COALESCE(totp_confirmed_at, now()) WHERE id = p_user $$;

CREATE FUNCTION iam.start_session(p_user uuid, p_device uuid, p_access bytea, p_refresh bytea, p_access_ttl interval, p_refresh_ttl interval)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE fam uuid := gen_random_uuid();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM iam.users WHERE id = p_user AND status = 'ACTIVE') THEN
    RAISE EXCEPTION 'Compte inactif' USING ERRCODE = '42501'; END IF;
  INSERT INTO iam.access_tokens(token_hash, family_id, user_id, device_id, expires_at) VALUES (p_access, fam, p_user, p_device, now() + p_access_ttl);
  INSERT INTO iam.refresh_tokens(token_hash, family_id, user_id, device_id, expires_at) VALUES (p_refresh, fam, p_user, p_device, now() + p_refresh_ttl);
  RETURN fam;
END $$;

CREATE FUNCTION iam.authenticate_token(p_hash bytea)
RETURNS TABLE(r_user_id uuid, r_establishment_id uuid, r_establishment_path ltree, r_must_change_password boolean, r_device_id uuid, r_family_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
 SELECT u.id, u.establishment_id, u.establishment_path, u.must_change_password, t.device_id, t.family_id
   FROM iam.access_tokens t
   JOIN iam.users u ON u.id = t.user_id
   JOIN est.establishments e ON e.id = u.establishment_id
   LEFT JOIN iam.devices d ON d.id = t.device_id
  WHERE t.token_hash = p_hash AND t.revoked_at IS NULL AND t.expires_at > now()
    AND u.status = 'ACTIVE' AND (u.locked_until IS NULL OR u.locked_until <= now())
    AND e.status = 'ACTIF'                                           -- R12 : établissement suspendu => accès bloqués
    AND (t.device_id IS NULL OR (d.revoked_at IS NULL AND d.approved_at IS NOT NULL)) $$;

-- Rotation du jeton de renouvellement avec détection de réutilisation (toute réutilisation révoque la famille).
CREATE FUNCTION iam.rotate_refresh_token(p_old bytea, p_new_refresh bytea, p_new_access bytea, p_access_ttl interval, p_refresh_ttl interval)
RETURNS TABLE(r_status text, r_user_id uuid, r_family_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE t iam.refresh_tokens;
BEGIN
  SELECT * INTO t FROM iam.refresh_tokens WHERE token_hash = p_old FOR UPDATE;
  IF NOT FOUND THEN RETURN QUERY SELECT 'UNKNOWN'::text, NULL::uuid, NULL::uuid; RETURN; END IF;
  IF t.revoked_at IS NOT NULL THEN RETURN QUERY SELECT 'REVOKED'::text, t.user_id, t.family_id; RETURN; END IF;
  IF t.used_at IS NOT NULL THEN
    UPDATE iam.refresh_tokens SET revoked_at = now() WHERE family_id = t.family_id AND revoked_at IS NULL;
    UPDATE iam.access_tokens  SET revoked_at = now() WHERE family_id = t.family_id AND revoked_at IS NULL;
    INSERT INTO audit.logs(user_id, action, resource, resource_id, details)
      VALUES (t.user_id, 'auth.refresh_reuse_detected', 'session_family', t.family_id::text, '{}');
    RETURN QUERY SELECT 'REUSED'::text, t.user_id, t.family_id; RETURN;
  END IF;
  IF t.expires_at <= now() THEN RETURN QUERY SELECT 'EXPIRED'::text, t.user_id, t.family_id; RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM iam.users u JOIN est.establishments e ON e.id = u.establishment_id
                  WHERE u.id = t.user_id AND u.status = 'ACTIVE' AND e.status = 'ACTIF')
     OR (t.device_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM iam.devices d WHERE d.id = t.device_id AND d.revoked_at IS NULL AND d.approved_at IS NOT NULL))
  THEN RETURN QUERY SELECT 'REVOKED'::text, t.user_id, t.family_id; RETURN; END IF;
  UPDATE iam.refresh_tokens SET used_at = now() WHERE token_hash = p_old;
  INSERT INTO iam.refresh_tokens(token_hash, family_id, user_id, device_id, expires_at) VALUES (p_new_refresh, t.family_id, t.user_id, t.device_id, now() + p_refresh_ttl);
  INSERT INTO iam.access_tokens(token_hash, family_id, user_id, device_id, expires_at) VALUES (p_new_access, t.family_id, t.user_id, t.device_id, now() + p_access_ttl);
  RETURN QUERY SELECT 'OK'::text, t.user_id, t.family_id;
END $$;

CREATE FUNCTION iam.end_session(p_family uuid) RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
 UPDATE iam.refresh_tokens SET revoked_at = now() WHERE family_id = p_family AND revoked_at IS NULL;
 UPDATE iam.access_tokens  SET revoked_at = now() WHERE family_id = p_family AND revoked_at IS NULL $$;

-- Révocation d'un appareil (S-08/S-09) : le périmètre de l'appelant est vérifié explicitement.
CREATE FUNCTION iam.revoke_device(p_device uuid, p_by uuid, p_reason text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM iam.devices d WHERE d.id = p_device AND app.in_scope(d.establishment_path)) THEN RETURN false; END IF;
  UPDATE iam.devices SET revoked_at = now(), revoked_by = p_by, revoke_reason = p_reason WHERE id = p_device AND revoked_at IS NULL;
  UPDATE iam.refresh_tokens SET revoked_at = now() WHERE device_id = p_device AND revoked_at IS NULL;
  UPDATE iam.access_tokens  SET revoked_at = now() WHERE device_id = p_device AND revoked_at IS NULL;
  RETURN true;
END $$;

-- Première configuration (une seule fois) : établissement NATIONAL + super-administrateur. Aucune donnée de démo.
CREATE FUNCTION est.first_run(p_code text, p_name text, p_email text, p_full_name text, p_password_hash text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_est uuid; v_user uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM est.installation) THEN RAISE EXCEPTION 'Installation déjà initialisée' USING ERRCODE = 'P0001'; END IF;
  INSERT INTO est.establishments(type, code, name, status) VALUES ('NATIONAL', p_code, p_name, 'ACTIF') RETURNING id INTO v_est;
  INSERT INTO est.installation(national_establishment_id) VALUES (v_est);
  INSERT INTO iam.users(establishment_id, email, full_name, password_hash) VALUES (v_est, lower(p_email), p_full_name, p_password_hash) RETURNING id INTO v_user;
  INSERT INTO iam.user_roles(user_id, role_code, establishment_id) VALUES (v_user, 'SUPER_ADMIN', v_est);
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id) VALUES (p_code::ltree, v_user, 'setup.first_run', 'establishment', v_est::text);
  RETURN v_user;
END $$;

-- Propriété des fonctions d'avant-authentification
ALTER FUNCTION audit.verify_chain() OWNER TO civitas_auth;
ALTER FUNCTION iam.find_login(text) OWNER TO civitas_auth;
ALTER FUNCTION iam.record_login_attempt(uuid, boolean) OWNER TO civitas_auth;
ALTER FUNCTION iam.confirm_totp(uuid) OWNER TO civitas_auth;
ALTER FUNCTION iam.start_session(uuid, uuid, bytea, bytea, interval, interval) OWNER TO civitas_auth;
ALTER FUNCTION iam.authenticate_token(bytea) OWNER TO civitas_auth;
ALTER FUNCTION iam.rotate_refresh_token(bytea, bytea, bytea, interval, interval) OWNER TO civitas_auth;
ALTER FUNCTION iam.end_session(uuid) OWNER TO civitas_auth;
ALTER FUNCTION iam.revoke_device(uuid, uuid, text) OWNER TO civitas_auth;
ALTER FUNCTION est.first_run(text, text, text, text, text) OWNER TO civitas_auth;
