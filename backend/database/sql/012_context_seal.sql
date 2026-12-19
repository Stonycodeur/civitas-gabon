-- 012 : CONTEXTE SCELLÉ. L'isolation entre établissements repose sur des variables de session (app.est_path, app.user_id, app.nominative_scope) positionnées par
-- l'application. Sans scellement, quiconque exécute du SQL avec le compte applicatif (injection, application compromise) pourrait les écrire lui-même et se faire passer
-- pour n'importe quel utilisateur — attaque démontrée avant ce correctif (0 -> 232 dossiers visibles, droits du super-administrateur reconnus).
-- Désormais l'application SIGNE son contexte (HMAC-SHA256 sur « chemin|utilisateur|portée ») avec un secret que seule la base peut lire : le compte applicatif ne peut ni le lire,
-- ni l'écrire, ni l'installer. Signature absente ou fausse => contexte inexistant => échec fermé (aucune ligne, aucun droit).
GRANT CREATE ON SCHEMA app TO civitas_auth;   -- rôle de confiance (définisseur) : propriétaire du secret et des fonctions de vérification, comme pour les autres schémas
CREATE TABLE app.ctx_secret (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),                      -- une seule ligne
  secret bytea NOT NULL CHECK (octet_length(secret) >= 32),
  rotated_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE app.ctx_secret OWNER TO civitas_auth;
REVOKE ALL ON app.ctx_secret FROM PUBLIC;

CREATE FUNCTION app.ctx_ok() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  SELECT COALESCE((SELECT encode(hmac(convert_to(COALESCE(current_setting('app.est_path', true), '') || '|' || COALESCE(current_setting('app.user_id', true), '') || '|'
                                                 || COALESCE(current_setting('app.nominative_scope', true), ''), 'UTF8'), s.secret, 'sha256'), 'hex') = COALESCE(current_setting('app.ctx_sig', true), '')
                   FROM app.ctx_secret s), false) $$;
ALTER FUNCTION app.ctx_ok() OWNER TO civitas_auth;

-- Installation / rotation du secret : réservée au propriétaire et aux superutilisateurs (jamais au compte applicatif).
CREATE FUNCTION app.set_ctx_secret(p_secret bytea) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF octet_length(p_secret) < 32 THEN RAISE EXCEPTION 'Le secret de contexte doit faire au moins 32 octets'; END IF;
  INSERT INTO app.ctx_secret(id, secret) VALUES (true, p_secret) ON CONFLICT (id) DO UPDATE SET secret = EXCLUDED.secret, rotated_at = now();
END $$;
ALTER FUNCTION app.set_ctx_secret(bytea) OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION app.set_ctx_secret(bytea) FROM PUBLIC, civitas_app, civitas_migrator;

-- Accesseurs : TOUT passe par la vérification de signature (échec fermé).
CREATE OR REPLACE FUNCTION app.est_path() RETURNS ltree LANGUAGE sql STABLE AS
$$ SELECT CASE WHEN app.ctx_ok() THEN NULLIF(current_setting('app.est_path', true), '')::ltree END $$;
CREATE OR REPLACE FUNCTION app.user_id() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT CASE WHEN app.ctx_ok() THEN NULLIF(current_setting('app.user_id', true), '')::uuid END $$;
CREATE FUNCTION app.nominative() RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT app.ctx_ok() AND COALESCE(current_setting('app.nominative_scope', true), '') = 'descendants' $$;
-- DEUX formes de contrôle de périmètre, volontairement distinctes :
--  * app.in_scope(p)     : JAMAIS NULL (COALESCE). Pour le code PL/pgSQL : « IF NOT app.in_scope(x) THEN RAISE » — avec NULL, le contrôle ne se déclencherait pas (échec OUVERT).
--  * app.in_scope_rls(p) : sans COALESCE, pour les POLITIQUES uniquement (NULL = ligne refusée, même effet). Sans COALESCE ni sous-requête, la fonction est « inlinée » et le
--    planificateur peut utiliser l'index : la vérification de signature n'est alors évaluée qu'une fois par parcours d'index (mesuré : 300 000 lignes, 260-315 ms, comme avant le scellement ;
--    sans cette forme : 22 secondes, soit 75 fois plus lent).
CREATE OR REPLACE FUNCTION app.in_scope(p ltree) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT COALESCE(p = app.est_path() OR (app.nominative() AND p <@ app.est_path()), false) $$;
CREATE FUNCTION app.in_scope_rls(p ltree) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT p = app.est_path() OR (app.nominative() AND p <@ app.est_path()) $$;

-- Bascule les politiques « app.in_scope(...) » vers la forme exploitable par le planificateur et crée l'index GiST manquant sur establishment_path.
-- Réutilisable par les migrations futures : SELECT app.fast_scope_policies(ARRAY['monschema']);
CREATE FUNCTION app.fast_scope_policies(p_schemas text[]) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE r record; n integer := 0; q text; wc text; stmt text;
BEGIN
  FOR r IN SELECT * FROM pg_policies WHERE schemaname = ANY(p_schemas) AND (qual LIKE '%app.in_scope(%' OR with_check LIKE '%app.in_scope(%') LOOP
    q := replace(r.qual, 'app.in_scope(', 'app.in_scope_rls('); wc := replace(r.with_check, 'app.in_scope(', 'app.in_scope_rls(');
    stmt := format('ALTER POLICY %I ON %I.%I', r.policyname, r.schemaname, r.tablename);
    IF q IS NOT NULL THEN stmt := stmt || ' USING (' || q || ')'; END IF;
    IF wc IS NOT NULL THEN stmt := stmt || ' WITH CHECK (' || wc || ')'; END IF;
    EXECUTE stmt; n := n + 1;
  END LOOP;
  FOR r IN SELECT DISTINCT p.schemaname, p.tablename FROM pg_policies p WHERE p.schemaname = ANY(p_schemas) AND p.qual LIKE '%app.in_scope_rls(establishment_path)%'
           AND NOT EXISTS (SELECT 1 FROM pg_indexes i WHERE i.schemaname = p.schemaname AND i.tablename = p.tablename AND i.indexdef LIKE '%(establishment_path%') LOOP
    EXECUTE format('CREATE INDEX IF NOT EXISTS %I ON %I.%I USING gist (establishment_path)', 'ix_' || r.tablename || '_estpath', r.schemaname, r.tablename);
  END LOOP;
  RETURN n;
END $$;
GRANT EXECUTE ON FUNCTION app.in_scope_rls(ltree) TO civitas_app;
GRANT EXECUTE ON FUNCTION app.ctx_ok(), app.nominative() TO civitas_app;

SELECT app.fast_scope_policies(ARRAY['iam','est','geo','civil','doc','arch','fin','hr','mun','sync','audit','cfg','ntf','portal','stats']);
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname IN ('iam','est','geo','civil','doc','arch','fin','hr','mun','sync','audit','cfg','ntf','portal','stats') AND (qual LIKE '%app.in_scope(%' OR with_check LIKE '%app.in_scope(%')) THEN
    RAISE EXCEPTION 'Des politiques utilisent encore app.in_scope() (forme lente, sans index)'; END IF;
END $$;
