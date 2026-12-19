-- 001 : socle (schémas, contexte, territoires, établissements, identité, audit). Exécuté par civitas_migrator.
CREATE SCHEMA IF NOT EXISTS app;   CREATE SCHEMA IF NOT EXISTS iam;  CREATE SCHEMA IF NOT EXISTS geo;
CREATE SCHEMA IF NOT EXISTS est;   CREATE SCHEMA IF NOT EXISTS civil; CREATE SCHEMA IF NOT EXISTS doc;
CREATE SCHEMA IF NOT EXISTS arch;  CREATE SCHEMA IF NOT EXISTS fin;  CREATE SCHEMA IF NOT EXISTS hr;
CREATE SCHEMA IF NOT EXISTS mun;   CREATE SCHEMA IF NOT EXISTS sync; CREATE SCHEMA IF NOT EXISTS audit;
CREATE SCHEMA IF NOT EXISTS cfg;   CREATE SCHEMA IF NOT EXISTS fm;   CREATE SCHEMA IF NOT EXISTS ntf;
GRANT CREATE ON SCHEMA iam, est, audit TO civitas_auth;   -- pour posséder les fonctions d'avant-authentification

-- Contexte positionné PAR TRANSACTION par l'intergiciel : app.est_path, app.nominative_scope.
CREATE FUNCTION app.est_path() RETURNS ltree LANGUAGE sql STABLE AS
$$ SELECT NULLIF(current_setting('app.est_path', true), '')::ltree $$;

-- Échec fermé : sans contexte => false. Périmètre = son établissement ; descendants SEULEMENT si le mode nominatif
-- transversal (permission + motif, journalisé côté application) est positionné.
CREATE FUNCTION app.in_scope(p ltree) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT COALESCE( p = app.est_path()
        OR (current_setting('app.nominative_scope', true) = 'descendants' AND p <@ app.est_path()), false) $$;

-- ===== Territoires (référentiel, non nominatif) =====
CREATE TABLE geo.territories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id uuid REFERENCES geo.territories(id),
  level text NOT NULL CHECK (level IN ('COUNTRY','PROVINCE','DEPARTEMENT','COMMUNE','ARRONDISSEMENT','QUARTIER_VILLAGE')),
  code text NOT NULL CHECK (code ~ '^[a-z][a-z0-9_]{0,62}$'),
  name text NOT NULL,
  path ltree NOT NULL UNIQUE,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (parent_id, code),
  CHECK ((level = 'COUNTRY') = (parent_id IS NULL))
);
CREATE INDEX territories_path_gist ON geo.territories USING gist (path);

CREATE FUNCTION geo.set_path() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v ltree;
BEGIN
  IF NEW.code !~ '^[a-z][a-z0-9_]{0,62}$' THEN RAISE EXCEPTION 'Code invalide : lettres minuscules, chiffres et _ uniquement' USING ERRCODE = '23514'; END IF;
  IF TG_OP = 'UPDATE' THEN
    IF NEW.code <> OLD.code OR NEW.parent_id IS DISTINCT FROM OLD.parent_id THEN
      RAISE EXCEPTION 'Le rattachement d''un territoire ne se modifie pas ici' USING ERRCODE = '23514'; END IF;
    NEW.path := OLD.path; RETURN NEW; END IF;
  IF NEW.parent_id IS NULL THEN NEW.path := NEW.code::ltree;
  ELSE SELECT path INTO v FROM geo.territories WHERE id = NEW.parent_id;
       IF v IS NULL THEN RAISE EXCEPTION 'Territoire parent introuvable' USING ERRCODE = '23503'; END IF;
       NEW.path := v || NEW.code::ltree; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER territories_path BEFORE INSERT OR UPDATE ON geo.territories FOR EACH ROW EXECUTE FUNCTION geo.set_path();

-- ===== Établissements =====
CREATE TABLE est.establishments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id uuid REFERENCES est.establishments(id),
  territory_id uuid REFERENCES geo.territories(id),
  type text NOT NULL CHECK (type IN ('NATIONAL','PROVINCE','DEPARTEMENT','COMMUNE','ARRONDISSEMENT','CENTRE_ETAT_CIVIL','POINT_RELAIS')),
  code text NOT NULL CHECK (code ~ '^[a-z][a-z0-9_]{0,62}$'),
  name text NOT NULL,
  status text NOT NULL DEFAULT 'BROUILLON' CHECK (status IN ('BROUILLON','ACTIF','SUSPENDU','CLOTURE')),
  hosting_mode text NOT NULL DEFAULT 'A_CENTRAL' CHECK (hosting_mode IN ('A_CENTRAL','B_LOCAL','C_HYBRIDE')),
  timezone text NOT NULL DEFAULT 'Africa/Libreville',
  settings jsonb NOT NULL DEFAULT '{}',
  path ltree NOT NULL UNIQUE,
  version integer NOT NULL DEFAULT 1,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((type = 'NATIONAL') = (parent_id IS NULL)),                       -- RG13 : tout établissement non national a un parent
  CHECK (type = 'NATIONAL' OR territory_id IS NOT NULL),
  UNIQUE (parent_id, code)
);
CREATE UNIQUE INDEX one_national ON est.establishments ((true)) WHERE type = 'NATIONAL';
CREATE INDEX establishments_path_gist ON est.establishments USING gist (path);

CREATE FUNCTION est.set_path() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v ltree;
BEGIN
  IF NEW.code !~ '^[a-z][a-z0-9_]{0,62}$' THEN RAISE EXCEPTION 'Code invalide : lettres minuscules, chiffres et _ uniquement' USING ERRCODE = '23514'; END IF;
  IF TG_OP = 'UPDATE' THEN
    IF NEW.code <> OLD.code OR NEW.parent_id IS DISTINCT FROM OLD.parent_id THEN
      RAISE EXCEPTION 'Le rattachement d''un établissement ne se modifie pas ici' USING ERRCODE = '23514'; END IF;
    NEW.path := OLD.path; NEW.version := OLD.version + 1; NEW.updated_at := now(); RETURN NEW; END IF;
  IF NEW.parent_id IS NULL THEN NEW.path := NEW.code::ltree;
  ELSE SELECT path INTO v FROM est.establishments WHERE id = NEW.parent_id;
       IF v IS NULL THEN RAISE EXCEPTION 'Établissement parent introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
       NEW.path := v || NEW.code::ltree; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER establishments_path BEFORE INSERT OR UPDATE ON est.establishments FOR EACH ROW EXECUTE FUNCTION est.set_path();

-- Remplit establishment_path depuis establishment_id (impossible à falsifier ; l'établissement doit être visible).
CREATE FUNCTION app.fill_establishment_path() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE v ltree;
BEGIN
  SELECT path INTO v FROM est.establishments WHERE id = NEW.establishment_id;
  IF v IS NULL THEN RAISE EXCEPTION 'Établissement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  NEW.establishment_path := v; RETURN NEW;
END $$;

CREATE TABLE est.installation (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  initialized_at timestamptz NOT NULL DEFAULT now(),
  national_establishment_id uuid NOT NULL REFERENCES est.establishments(id)
);

-- ===== Identité =====
CREATE TABLE iam.permissions (code text PRIMARY KEY, family text NOT NULL, description text NOT NULL DEFAULT '', legal boolean NOT NULL DEFAULT false);
CREATE TABLE iam.roles (code text PRIMARY KEY, name text NOT NULL, description text NOT NULL DEFAULT '');
CREATE TABLE iam.role_permissions (role_code text NOT NULL REFERENCES iam.roles(code), permission_code text NOT NULL REFERENCES iam.permissions(code), PRIMARY KEY (role_code, permission_code));

CREATE TABLE iam.users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id),
  establishment_path ltree NOT NULL,
  email text NOT NULL CHECK (email = lower(email)),
  full_name text NOT NULL,
  phone text,
  password_hash text NOT NULL CHECK (password_hash LIKE '$argon2id$%'),      -- Argon2id imposé jusque dans la base
  must_change_password boolean NOT NULL DEFAULT true,
  password_changed_at timestamptz,
  totp_secret_encrypted bytea,
  totp_confirmed_at timestamptz,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','SUSPENDED','DISABLED')),
  failed_attempts integer NOT NULL DEFAULT 0,
  locked_until timestamptz,
  last_login_at timestamptz,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  version integer NOT NULL DEFAULT 1
);
CREATE UNIQUE INDEX users_email_uq ON iam.users (email);
CREATE INDEX users_path_gist ON iam.users USING gist (establishment_path);

CREATE TABLE iam.user_roles (
  user_id uuid NOT NULL REFERENCES iam.users(id), role_code text NOT NULL REFERENCES iam.roles(code),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  granted_by uuid, granted_at timestamptz NOT NULL DEFAULT now(), expires_at timestamptz,
  PRIMARY KEY (user_id, role_code));
CREATE TABLE iam.user_permissions (
  user_id uuid NOT NULL REFERENCES iam.users(id), permission_code text NOT NULL REFERENCES iam.permissions(code),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  granted_by uuid, granted_at timestamptz NOT NULL DEFAULT now(), expires_at timestamptz, motive text,
  PRIMARY KEY (user_id, permission_code));
-- Habilitation légale nominative (J2, RG14, S-13) : décision, durée de validité, révocable.
CREATE TABLE iam.legal_habilitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES iam.users(id),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  kind text NOT NULL CHECK (kind IN ('OFFICIER_ETAT_CIVIL')),
  decision_reference text NOT NULL CHECK (length(btrim(decision_reference)) > 0),
  valid_from timestamptz NOT NULL, valid_to timestamptz, revoked_at timestamptz,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (valid_to IS NULL OR valid_to > valid_from));
CREATE TABLE iam.devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES iam.users(id),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  label text NOT NULL, platform text NOT NULL, public_key bytea, attestation jsonb,
  approved_by uuid, approved_at timestamptz,
  revoked_at timestamptz, revoked_by uuid, revoke_reason text,
  last_seen_at timestamptz, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE iam.webauthn_credentials (   -- table prête ; cérémonies WebAuthn : NON FAIT à l'Étape 1
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES iam.users(id),
  establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  credential_id bytea NOT NULL UNIQUE, public_key bytea NOT NULL, sign_count bigint NOT NULL DEFAULT 0,
  label text NOT NULL, created_at timestamptz NOT NULL DEFAULT now());

-- Jetons : jamais accessibles au compte applicatif (uniquement via fonctions SECURITY DEFINER).
CREATE TABLE iam.refresh_tokens (
  token_hash bytea PRIMARY KEY, family_id uuid NOT NULL, user_id uuid NOT NULL REFERENCES iam.users(id),
  device_id uuid REFERENCES iam.devices(id), issued_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL, used_at timestamptz, revoked_at timestamptz);
CREATE INDEX refresh_family_idx ON iam.refresh_tokens (family_id);
CREATE TABLE iam.access_tokens (
  token_hash bytea PRIMARY KEY, family_id uuid NOT NULL, user_id uuid NOT NULL REFERENCES iam.users(id),
  device_id uuid REFERENCES iam.devices(id), issued_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL, revoked_at timestamptz);
CREATE INDEX access_family_idx ON iam.access_tokens (family_id);

-- ===== Audit chaîné, ajout seul =====
CREATE TABLE audit.chain_head (singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  last_pos bigint NOT NULL DEFAULT 0, last_hash bytea NOT NULL DEFAULT '\x00');
INSERT INTO audit.chain_head DEFAULT VALUES;
CREATE TABLE audit.logs (
  chain_pos bigint PRIMARY KEY,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  occurred_at timestamptz NOT NULL DEFAULT now(),
  establishment_path ltree, user_id uuid,
  action text NOT NULL, resource text, resource_id text, motive text,
  ip inet, device jsonb, correlation_id text, details jsonb NOT NULL DEFAULT '{}',
  prev_hash bytea NOT NULL, hash bytea NOT NULL);
CREATE INDEX audit_path_gist ON audit.logs USING gist (establishment_path);
CREATE INDEX audit_user_idx ON audit.logs (user_id, occurred_at);
