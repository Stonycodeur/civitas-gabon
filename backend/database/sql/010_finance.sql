-- 010 : finances (caisse, paiements, reçus), comptabilité en partie double, statistiques agrégées, supervision multisite.
-- Aucun code PIN, mot de passe ou numéro de carte n'existe dans ce schéma (RG16). Plan comptable : comptes TECHNIQUES, « non validé » (à remplacer par le plan officiel des collectivités).
CREATE SCHEMA IF NOT EXISTS fin; CREATE SCHEMA IF NOT EXISTS stats;
GRANT CREATE ON SCHEMA fin, stats TO civitas_auth;  GRANT USAGE ON SCHEMA fin, stats TO civitas_app, civitas_auth;
INSERT INTO cfg.legal_rules(code, version, valid_from, value, legal_reference) VALUES
 ('stats.min_group_size', 1, DATE '2023-07-12', '{"k":5}', 'Lois n° 001/2011 et n° 025/2023 (minimisation, risque de réidentification) : seuil minimal d''un groupe statistique, valeur prudente par défaut à valider par le délégué à la protection des données.');

CREATE TABLE fin.accounts (code text PRIMARY KEY, name text NOT NULL, kind text NOT NULL CHECK (kind IN ('ASSET','REVENUE','LIABILITY')), validated boolean NOT NULL DEFAULT false);
INSERT INTO fin.accounts(code, name, kind) VALUES ('CAISSE','Caisse (espèces)','ASSET'),('MOBILE_MONEY','Encaissements par mobile money','ASSET'),('BANQUE','Banque / Trésor','ASSET'),('A_REVERSER','Recettes à reverser','LIABILITY');
CREATE TABLE fin.periods (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  year integer NOT NULL, month integer NOT NULL CHECK (month BETWEEN 1 AND 12), status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','CLOSED')), closed_by uuid, closed_at timestamptz, UNIQUE (establishment_id, year, month));
CREATE TABLE fin.cash_registers (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  opened_by uuid NOT NULL, opened_at timestamptz NOT NULL DEFAULT now(), opening_float_xaf integer NOT NULL CHECK (opening_float_xaf >= 0), status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN','CLOSED')),
  closed_at timestamptz, counted_xaf integer CHECK (counted_xaf IS NULL OR counted_xaf >= 0), expected_xaf integer, difference_xaf integer);
CREATE UNIQUE INDEX one_open_register ON fin.cash_registers (opened_by) WHERE status = 'OPEN';
CREATE TABLE fin.payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), reference text NOT NULL UNIQUE, establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  request_id uuid NOT NULL REFERENCES doc.requests(id), register_id uuid REFERENCES fin.cash_registers(id), amount_xaf integer NOT NULL CHECK (amount_xaf > 0), currency text NOT NULL DEFAULT 'XAF' CHECK (currency = 'XAF'),
  channel text NOT NULL CHECK (channel IN ('CASH','MOBILE_MONEY','CARD','TRANSFER')), status text NOT NULL CHECK (status IN ('PENDING','CONFIRMED','FAILED','REFUNDED')),
  provider text, provider_ref text, initiated_by uuid, confirmed_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (provider, provider_ref), CHECK ((channel = 'CASH') = (register_id IS NOT NULL)), CHECK ((channel = 'CASH') = (provider IS NULL)));
CREATE UNIQUE INDEX one_active_payment ON fin.payments (request_id) WHERE status IN ('PENDING','CONFIRMED');
CREATE TABLE fin.receipts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), number text NOT NULL UNIQUE, payment_id uuid NOT NULL UNIQUE REFERENCES fin.payments(id), establishment_id uuid NOT NULL REFERENCES est.establishments(id),
  establishment_path ltree NOT NULL, amount_xaf integer NOT NULL CHECK (amount_xaf > 0), verification_code text NOT NULL UNIQUE CHECK (verification_code ~ '^[A-F0-9]{20}$'), seal bytea, issued_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE fin.journal_entries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), entry_number text NOT NULL UNIQUE, establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  period_id uuid NOT NULL REFERENCES fin.periods(id), entry_date date NOT NULL, label text NOT NULL, source text NOT NULL, source_id uuid, reverses_id uuid UNIQUE REFERENCES fin.journal_entries(id), posted_by uuid, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE fin.journal_lines (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), entry_id uuid NOT NULL REFERENCES fin.journal_entries(id), establishment_path ltree NOT NULL, account_code text NOT NULL REFERENCES fin.accounts(code),
  debit bigint NOT NULL DEFAULT 0 CHECK (debit >= 0), credit bigint NOT NULL DEFAULT 0 CHECK (credit >= 0), CHECK (debit = 0 OR credit = 0), CHECK (debit + credit > 0));
CREATE TABLE fin.remittances (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), establishment_id uuid NOT NULL REFERENCES est.establishments(id), establishment_path ltree NOT NULL,
  period_id uuid NOT NULL UNIQUE REFERENCES fin.periods(id), amount_xaf bigint NOT NULL CHECK (amount_xaf >= 0), created_by uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['fin.journal_entries','fin.journal_lines','fin.receipts','fin.remittances'] LOOP
    EXECUTE format('CREATE TRIGGER append_only BEFORE UPDATE OR DELETE ON %s FOR EACH ROW EXECUTE FUNCTION app.append_only()', t);
    EXECUTE format('CREATE TRIGGER no_truncate BEFORE TRUNCATE ON %s FOR EACH STATEMENT EXECUTE FUNCTION app.append_only()', t); END LOOP; END $$;

-- Un reçu est immuable : seul le sceau (HMAC calculé par l'application, jamais la clé en base) peut être posé UNE fois.
DROP TRIGGER append_only ON fin.receipts;
CREATE FUNCTION fin.receipts_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Enregistrement immuable : ajout seul' USING ERRCODE = 'CV005'; END IF;
  IF current_user <> 'civitas_auth' OR OLD.seal IS NOT NULL OR NEW.seal IS NULL OR NEW.number <> OLD.number OR NEW.amount_xaf <> OLD.amount_xaf OR NEW.payment_id <> OLD.payment_id OR NEW.verification_code <> OLD.verification_code THEN
    RAISE EXCEPTION 'Enregistrement immuable : ajout seul' USING ERRCODE = 'CV005'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER receipts_guard BEFORE UPDATE OR DELETE ON fin.receipts FOR EACH ROW EXECUTE FUNCTION fin.receipts_guard();
CREATE FUNCTION fin.payments_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'Un paiement ne se supprime pas' USING ERRCODE = 'CV005'; END IF;
  IF current_user <> 'civitas_auth' THEN RAISE EXCEPTION 'Un paiement ne se modifie que par les procédures dédiées' USING ERRCODE = 'CV005'; END IF;
  IF NEW.amount_xaf <> OLD.amount_xaf OR NEW.request_id <> OLD.request_id OR NEW.channel <> OLD.channel OR NEW.currency <> OLD.currency THEN RAISE EXCEPTION 'Ces informations ne peuvent pas être modifiées' USING ERRCODE = 'CV005'; END IF;
  IF NOT (OLD.status = 'PENDING' AND NEW.status IN ('CONFIRMED','FAILED')) AND NOT (OLD.status = 'CONFIRMED' AND NEW.status = 'REFUNDED') AND NEW.status <> OLD.status THEN RAISE EXCEPTION 'Changement d''état interdit' USING ERRCODE = 'CV001'; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER guard BEFORE UPDATE OR DELETE ON fin.payments FOR EACH ROW EXECUTE FUNCTION fin.payments_guard();

CREATE FUNCTION fin.check_balanced() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF (SELECT COALESCE(sum(debit) - sum(credit), 0) FROM fin.journal_lines WHERE entry_id = NEW.entry_id) <> 0 THEN RAISE EXCEPTION 'Écriture déséquilibrée : total des débits différent du total des crédits' USING ERRCODE = 'CV001'; END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER balanced AFTER INSERT ON fin.journal_lines DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION fin.check_balanced();

-- ===== Procédures INTERNES (non accordées à l'application) =====
CREATE FUNCTION fin.next_seq(p_est uuid, p_kind text, p_year integer) RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
  INSERT INTO doc.counters(establishment_id, year, kind) VALUES (p_est, p_year, p_kind) ON CONFLICT (establishment_id, year, kind) DO UPDATE SET next_number = doc.counters.next_number + 1 RETURNING next_number $$;
CREATE FUNCTION fin.post_entry(p_est uuid, p_date date, p_label text, p_source text, p_source_id uuid, p_lines jsonb, p_reverses uuid DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_path ltree; v_code text; v_period uuid; v_status text; v_id uuid; l jsonb; v_y integer := extract(year FROM p_date)::int; v_m integer := extract(month FROM p_date)::int;
BEGIN
  SELECT path, code INTO v_path, v_code FROM est.establishments WHERE id = p_est;
  INSERT INTO fin.periods(establishment_id, establishment_path, year, month) VALUES (p_est, v_path, v_y, v_m) ON CONFLICT (establishment_id, year, month) DO NOTHING;
  SELECT id, status INTO v_period, v_status FROM fin.periods WHERE establishment_id = p_est AND year = v_y AND month = v_m;
  IF v_status <> 'OPEN' THEN RAISE EXCEPTION 'La période comptable est clôturée' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO fin.journal_entries(entry_number, establishment_id, establishment_path, period_id, entry_date, label, source, source_id, reverses_id, posted_by)
    VALUES ('J-' || upper(v_code) || '-' || v_y || '-' || lpad(fin.next_seq(p_est, 'JOURNAL', v_y)::text, 6, '0'), p_est, v_path, v_period, p_date, p_label, p_source, p_source_id, p_reverses, app.user_id()) RETURNING id INTO v_id;
  FOR l IN SELECT * FROM jsonb_array_elements(p_lines) LOOP
    INSERT INTO fin.journal_lines(entry_id, establishment_path, account_code, debit, credit) VALUES (v_id, v_path, l->>'account', COALESCE((l->>'debit')::bigint, 0), COALESCE((l->>'credit')::bigint, 0)); END LOOP;
  RETURN v_id;
END $$;
CREATE FUNCTION fin.create_receipt(p_payment uuid) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE p fin.payments; v_code text; v_num text; v_y integer := extract(year FROM current_date)::int;
BEGIN
  SELECT * INTO p FROM fin.payments WHERE id = p_payment; SELECT code INTO v_code FROM est.establishments WHERE id = p.establishment_id;
  v_num := 'REC-' || upper(v_code) || '-' || v_y || '-' || lpad(fin.next_seq(p.establishment_id, 'RECEIPT', v_y)::text, 6, '0');
  INSERT INTO fin.receipts(number, payment_id, establishment_id, establishment_path, amount_xaf, verification_code) VALUES (v_num, p_payment, p.establishment_id, p.establishment_path, p.amount_xaf, upper(encode(gen_random_bytes(10), 'hex')));
  PERFORM fin.post_entry(p.establishment_id, current_date, 'Encaissement ' || v_num, 'RECEIPT', p_payment,
    jsonb_build_array(jsonb_build_object('account', CASE p.channel WHEN 'CASH' THEN 'CAISSE' ELSE 'MOBILE_MONEY' END, 'debit', p.amount_xaf), jsonb_build_object('account', 'A_REVERSER', 'credit', p.amount_xaf)));
  RETURN v_num;
END $$;

-- ===== Caisse et encaissement =====
CREATE FUNCTION fin.open_cash_register(p_float integer) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_id uuid; v_est uuid; v_path ltree;
BEGIN
  IF NOT civil.has_perm('payments.collect') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''encaisser' USING ERRCODE = 'CV002'; END IF;
  SELECT u.establishment_id, u.establishment_path INTO v_est, v_path FROM iam.users u WHERE u.id = app.user_id();
  IF NOT app.in_scope(v_path) THEN RAISE EXCEPTION 'Hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF EXISTS (SELECT 1 FROM fin.cash_registers WHERE opened_by = app.user_id() AND status = 'OPEN') THEN RAISE EXCEPTION 'Vous avez déjà une caisse ouverte' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO fin.cash_registers(establishment_id, establishment_path, opened_by, opening_float_xaf) VALUES (v_est, v_path, app.user_id(), p_float) RETURNING id INTO v_id;
  RETURN v_id;
END $$;
CREATE FUNCTION fin.close_cash_register(p_id uuid, p_counted integer) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r fin.cash_registers; v_expected integer;
BEGIN
  SELECT * INTO r FROM fin.cash_registers WHERE id = p_id FOR UPDATE;
  IF NOT FOUND OR NOT app.in_scope(r.establishment_path) THEN RAISE EXCEPTION 'Caisse introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF r.opened_by <> app.user_id() THEN RAISE EXCEPTION 'Séparation des tâches : une caisse est fermée par son titulaire' USING ERRCODE = 'CV003'; END IF;
  IF r.status <> 'OPEN' THEN RAISE EXCEPTION 'Cette caisse est déjà fermée' USING ERRCODE = 'CV005'; END IF;
  SELECT r.opening_float_xaf + COALESCE(sum(amount_xaf), 0) INTO v_expected FROM fin.payments WHERE register_id = p_id AND status = 'CONFIRMED';
  UPDATE fin.cash_registers SET status = 'CLOSED', closed_at = now(), counted_xaf = p_counted, expected_xaf = v_expected, difference_xaf = p_counted - v_expected WHERE id = p_id;
  IF p_counted <> v_expected THEN INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id, details) VALUES (r.establishment_path, app.user_id(), 'fin.cash_difference', 'cash_register', p_id::text, jsonb_build_object('difference', p_counted - v_expected)); END IF;
  RETURN p_counted - v_expected;
END $$;
CREATE FUNCTION fin.collect_cash(p_request uuid, p_register uuid) RETURNS TABLE(r_payment uuid, r_receipt text) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE q doc.requests; reg fin.cash_registers; v_fee integer; v_pay uuid; v_y integer := extract(year FROM current_date)::int;
BEGIN
  SELECT * INTO q FROM doc.requests WHERE id = p_request;
  IF NOT FOUND OR NOT app.in_scope(q.establishment_path) THEN RAISE EXCEPTION 'Demande introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT (civil.has_perm('payments.collect') AND civil.has_perm('receipts.issue')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''encaisser' USING ERRCODE = 'CV002'; END IF;
  SELECT * INTO reg FROM fin.cash_registers WHERE id = p_register FOR UPDATE;
  IF NOT FOUND OR reg.establishment_id <> q.establishment_id THEN RAISE EXCEPTION 'Caisse introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF reg.status <> 'OPEN' THEN RAISE EXCEPTION 'Cette caisse est fermée' USING ERRCODE = 'CV005'; END IF;
  IF reg.opened_by <> app.user_id() THEN RAISE EXCEPTION 'Vous ne pouvez encaisser que dans votre propre caisse' USING ERRCODE = 'CV003'; END IF;
  IF q.status = 'REJECTED' THEN RAISE EXCEPTION 'Cette demande a été refusée' USING ERRCODE = 'CV001'; END IF;
  v_fee := doc.fee_due(q.type_code);
  IF v_fee IS NULL OR v_fee <= 0 THEN RAISE EXCEPTION 'Cette prestation est gratuite : aucun paiement n''est possible' USING ERRCODE = 'CV001'; END IF;   -- RG8, J13
  IF EXISTS (SELECT 1 FROM fin.payments WHERE request_id = p_request AND status IN ('PENDING','CONFIRMED')) THEN RAISE EXCEPTION 'Cette demande fait déjà l''objet d''un paiement' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO fin.payments(reference, establishment_id, establishment_path, request_id, register_id, amount_xaf, channel, status, initiated_by, confirmed_at)
    VALUES ('PAY-' || upper((SELECT code FROM est.establishments WHERE id = q.establishment_id)) || '-' || v_y || '-' || lpad(fin.next_seq(q.establishment_id, 'PAYMENT', v_y)::text, 6, '0'),
            q.establishment_id, q.establishment_path, p_request, p_register, v_fee, 'CASH', 'CONFIRMED', app.user_id(), now()) RETURNING id INTO v_pay;
  RETURN QUERY SELECT v_pay, fin.create_receipt(v_pay);
END $$;

-- ===== Paiement en ligne : initiation par l'agent, confirmation par le prestataire (webhook signé vérifié côté application) =====
CREATE FUNCTION fin.initiate_payment(p_request uuid, p_channel text, p_provider text, p_provider_ref text) RETURNS TABLE(r_payment uuid, r_amount integer) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE q doc.requests; v_fee integer; v_pay uuid; v_y integer := extract(year FROM current_date)::int;
BEGIN
  SELECT * INTO q FROM doc.requests WHERE id = p_request;
  IF NOT FOUND OR NOT app.in_scope(q.establishment_path) THEN RAISE EXCEPTION 'Demande introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('payments.collect') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''encaisser' USING ERRCODE = 'CV002'; END IF;
  IF p_channel NOT IN ('MOBILE_MONEY','CARD','TRANSFER') THEN RAISE EXCEPTION 'Canal de paiement inconnu' USING ERRCODE = 'CV001'; END IF;
  IF p_provider IS NULL OR length(btrim(p_provider)) = 0 OR p_provider_ref IS NULL OR length(p_provider_ref) < 8 THEN RAISE EXCEPTION 'Référence du prestataire invalide' USING ERRCODE = 'CV004'; END IF;
  v_fee := doc.fee_due(q.type_code);
  IF v_fee IS NULL OR v_fee <= 0 THEN RAISE EXCEPTION 'Cette prestation est gratuite : aucun paiement n''est possible' USING ERRCODE = 'CV001'; END IF;
  IF EXISTS (SELECT 1 FROM fin.payments WHERE request_id = p_request AND status IN ('PENDING','CONFIRMED')) THEN RAISE EXCEPTION 'Cette demande fait déjà l''objet d''un paiement' USING ERRCODE = 'CV005'; END IF;
  BEGIN
    INSERT INTO fin.payments(reference, establishment_id, establishment_path, request_id, amount_xaf, channel, status, provider, provider_ref, initiated_by)
      VALUES ('PAY-' || upper((SELECT code FROM est.establishments WHERE id = q.establishment_id)) || '-' || v_y || '-' || lpad(fin.next_seq(q.establishment_id, 'PAYMENT', v_y)::text, 6, '0'),
              q.establishment_id, q.establishment_path, p_request, v_fee, p_channel, 'PENDING', p_provider, p_provider_ref, app.user_id()) RETURNING id INTO v_pay;
  EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'Cette référence de paiement est déjà utilisée' USING ERRCODE = 'CV005'; END;
  RETURN QUERY SELECT v_pay, v_fee;
END $$;
-- Appelée SANS utilisateur (retour du prestataire) : l'authenticité est vérifiée par l'application (HMAC-SHA256 + horodatage) ; ici : montant, devise, idempotence.
CREATE FUNCTION fin.confirm_payment_webhook(p_provider text, p_ref text, p_amount bigint, p_currency text, p_success boolean) RETURNS TABLE(r_status text, r_receipt text) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE p fin.payments; v_num text;
BEGIN
  SELECT * INTO p FROM fin.payments WHERE provider = p_provider AND provider_ref = p_ref FOR UPDATE;
  IF NOT FOUND THEN RETURN QUERY SELECT 'REJECTED'::text, NULL::text; RETURN; END IF;
  IF p.status = 'CONFIRMED' THEN RETURN QUERY SELECT 'DUPLICATE'::text, (SELECT number FROM fin.receipts WHERE payment_id = p.id); RETURN; END IF;   -- rejeu du webhook : sans effet
  IF p.status <> 'PENDING' THEN RETURN QUERY SELECT 'REJECTED'::text, NULL::text; RETURN; END IF;
  IF p_currency <> 'XAF' OR p_amount <> p.amount_xaf THEN
    INSERT INTO audit.logs(establishment_path, action, resource, resource_id, details) VALUES (p.establishment_path, 'fin.webhook_mismatch', 'payment', p.id::text, jsonb_build_object('expected', p.amount_xaf, 'received', p_amount, 'currency', p_currency));
    RETURN QUERY SELECT 'REJECTED'::text, NULL::text; RETURN; END IF;
  IF NOT p_success THEN UPDATE fin.payments SET status = 'FAILED' WHERE id = p.id; RETURN QUERY SELECT 'FAILED'::text, NULL::text; RETURN; END IF;
  UPDATE fin.payments SET status = 'CONFIRMED', confirmed_at = now() WHERE id = p.id;
  v_num := fin.create_receipt(p.id);
  RETURN QUERY SELECT 'CONFIRMED'::text, v_num;
END $$;
CREATE FUNCTION fin.seal_receipt(p_id uuid, p_seal bytea) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r fin.receipts;
BEGIN
  SELECT * INTO r FROM fin.receipts WHERE id = p_id;
  IF NOT FOUND OR NOT app.in_scope(r.establishment_path) THEN RAISE EXCEPTION 'Reçu introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('receipts.issue') THEN RAISE EXCEPTION 'Vous n''avez pas le droit d''émettre un reçu' USING ERRCODE = 'CV002'; END IF;
  IF r.seal IS NOT NULL THEN RAISE EXCEPTION 'Ce reçu est déjà scellé' USING ERRCODE = 'CV005'; END IF;
  UPDATE fin.receipts SET seal = p_seal WHERE id = p_id;
END $$;
-- Vérification publique d'un reçu : aucune donnée personnelle, même forme si inconnu
CREATE FUNCTION fin.verify_receipt(p_code text) RETURNS TABLE(r_authentic boolean, r_number text, r_amount_xaf integer, r_issued_on date, r_establishment text) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE r fin.receipts;
BEGIN
  SELECT * INTO r FROM fin.receipts WHERE verification_code = upper(btrim(COALESCE(p_code, '')));
  IF NOT FOUND THEN RETURN QUERY SELECT false, NULL::text, NULL::integer, NULL::date, NULL::text; RETURN; END IF;
  RETURN QUERY SELECT true, r.number, r.amount_xaf, r.issued_at::date, (SELECT name FROM est.establishments WHERE id = r.establishment_id);
END $$;

-- ===== Comptabilité =====
CREATE FUNCTION fin.close_period(p_est uuid, p_year integer, p_month integer) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_path ltree; v_id uuid; v_first date := make_date(p_year, p_month, 1);
BEGIN
  SELECT path INTO v_path FROM est.establishments WHERE id = p_est;
  IF v_path IS NULL OR NOT app.in_scope(v_path) THEN RAISE EXCEPTION 'Établissement introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('accounting.close') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de clôturer une période' USING ERRCODE = 'CV002'; END IF;
  IF current_date < (v_first + interval '1 month')::date THEN RAISE EXCEPTION 'Le mois n''est pas terminé' USING ERRCODE = 'CV001'; END IF;
  IF EXISTS (SELECT 1 FROM fin.cash_registers WHERE establishment_id = p_est AND status = 'OPEN' AND opened_at < (v_first + interval '1 month')) THEN RAISE EXCEPTION 'Une caisse est encore ouverte' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO fin.periods(establishment_id, establishment_path, year, month) VALUES (p_est, v_path, p_year, p_month) ON CONFLICT (establishment_id, year, month) DO NOTHING;
  UPDATE fin.periods SET status = 'CLOSED', closed_by = app.user_id(), closed_at = now() WHERE establishment_id = p_est AND year = p_year AND month = p_month AND status = 'OPEN' RETURNING id INTO v_id;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Cette période est déjà clôturée' USING ERRCODE = 'CV005'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource, resource_id) VALUES (v_path, app.user_id(), 'fin.period_closed', 'period', v_id::text);
  RETURN v_id;
END $$;
CREATE FUNCTION fin.reverse_entry(p_entry uuid, p_label text) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE e fin.journal_entries; v_lines jsonb;
BEGIN
  SELECT * INTO e FROM fin.journal_entries WHERE id = p_entry;
  IF NOT FOUND OR NOT app.in_scope(e.establishment_path) THEN RAISE EXCEPTION 'Écriture introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('accounting.close') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de contrepasser une écriture' USING ERRCODE = 'CV002'; END IF;
  IF e.reverses_id IS NOT NULL THEN RAISE EXCEPTION 'On ne contrepasse pas une contrepassation' USING ERRCODE = 'CV001'; END IF;
  IF EXISTS (SELECT 1 FROM fin.journal_entries WHERE reverses_id = p_entry) THEN RAISE EXCEPTION 'Cette écriture a déjà été contrepassée' USING ERRCODE = 'CV005'; END IF;
  SELECT jsonb_agg(jsonb_build_object('account', account_code, 'debit', credit, 'credit', debit)) INTO v_lines FROM fin.journal_lines WHERE entry_id = p_entry;   -- l'écriture d'origine n'est jamais modifiée
  RETURN fin.post_entry(e.establishment_id, current_date, 'Contrepassation : ' || COALESCE(p_label, e.label), 'REVERSAL', p_entry, v_lines, p_entry);
END $$;
CREATE FUNCTION fin.create_remittance(p_period uuid) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE p fin.periods; v_amount bigint;
BEGIN
  SELECT * INTO p FROM fin.periods WHERE id = p_period;
  IF NOT FOUND OR NOT app.in_scope(p.establishment_path) THEN RAISE EXCEPTION 'Période introuvable ou hors de votre périmètre' USING ERRCODE = '42501'; END IF;
  IF NOT civil.has_perm('accounting.close') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de reverser les recettes' USING ERRCODE = 'CV002'; END IF;
  IF p.status <> 'CLOSED' THEN RAISE EXCEPTION 'La période doit être clôturée avant le reversement' USING ERRCODE = 'CV001'; END IF;
  IF EXISTS (SELECT 1 FROM fin.remittances WHERE period_id = p_period) THEN RAISE EXCEPTION 'Cette période a déjà été reversée' USING ERRCODE = 'CV005'; END IF;
  SELECT COALESCE(sum(l.credit - l.debit), 0) INTO v_amount FROM fin.journal_lines l JOIN fin.journal_entries e ON e.id = l.entry_id WHERE e.period_id = p_period AND l.account_code = 'A_REVERSER';
  INSERT INTO fin.remittances(establishment_id, establishment_path, period_id, amount_xaf, created_by) VALUES (p.establishment_id, p.establishment_path, p_period, v_amount, app.user_id());
  IF v_amount > 0 THEN   -- l'écriture de reversement est datée du jour : la période clôturée n'est pas rouverte
    PERFORM fin.post_entry(p.establishment_id, current_date, 'Reversement des recettes de ' || p.year || '-' || lpad(p.month::text, 2, '0'), 'REMITTANCE', p_period,
      jsonb_build_array(jsonb_build_object('account', 'A_REVERSER', 'debit', v_amount), jsonb_build_object('account', 'BANQUE', 'credit', v_amount)));
  END IF;
  RETURN v_amount;
END $$;
CREATE FUNCTION fin.trial_balance(p_est uuid, p_year integer) RETURNS TABLE(r_account text, r_debit bigint, r_credit bigint) LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF NOT civil.has_perm('accounting.read') THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter la comptabilité' USING ERRCODE = 'CV002'; END IF;
  RETURN QUERY SELECT l.account_code, sum(l.debit)::bigint, sum(l.credit)::bigint FROM fin.journal_lines l JOIN fin.journal_entries e ON e.id = l.entry_id
   WHERE e.establishment_id = p_est AND extract(year FROM e.entry_date) = p_year GROUP BY l.account_code ORDER BY l.account_code;
END $$;

-- ===== Statistiques agrégées (seuil minimal) et supervision multisite =====
CREATE FUNCTION stats.min_k() RETURNS integer LANGUAGE sql STABLE AS $$ SELECT COALESCE((cfg.rule('stats.min_group_size')->>'k')::integer, 5) $$;
CREATE FUNCTION stats.births_summary(p_from date, p_to date) RETURNS TABLE(r_code text, r_name text, r_total bigint, r_registered bigint, r_late bigint, r_avg_days numeric) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_root ltree := app.est_path(); v_k integer := stats.min_k();
BEGIN
  IF v_root IS NULL OR NOT (civil.has_perm('national.analytics.read') OR civil.has_perm('export.aggregate')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de consulter les statistiques' USING ERRCODE = 'CV002'; END IF;
  INSERT INTO audit.logs(establishment_path, user_id, action, resource) VALUES (v_root, app.user_id(), 'stats.read', 'births_summary');
  RETURN QUERY
  SELECT e.code, e.name,
    CASE WHEN c.total >= v_k THEN c.total END, CASE WHEN c.total >= v_k THEN c.registered END, CASE WHEN c.total >= v_k THEN c.late END,   -- groupe trop petit : supprimé (risque de réidentification)
    CASE WHEN c.total >= v_k AND c.registered >= v_k THEN round(c.avg_days::numeric, 1) END
  FROM est.establishments e
  CROSS JOIN LATERAL (SELECT count(*) FILTER (WHERE d.status <> 'DRAFT') AS total, count(*) FILTER (WHERE d.status = 'REGISTERED') AS registered, count(*) FILTER (WHERE d.late) AS late,
      avg(extract(epoch FROM (d.registered_at - d.created_at)) / 86400) FILTER (WHERE d.status = 'REGISTERED') AS avg_days
    FROM civil.birth_declarations d WHERE d.establishment_id = e.id AND d.declared_on BETWEEN p_from AND p_to) c
  WHERE e.path <@ v_root AND e.type <> 'NATIONAL' ORDER BY e.path;
END $$;
CREATE FUNCTION stats.supervision() RETURNS TABLE(r_code text, r_name text, r_status text, r_devices bigint, r_last_seen timestamptz, r_open_conflicts bigint, r_quarantined bigint, r_stale boolean) LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v_root ltree := app.est_path();
BEGIN
  IF v_root IS NULL OR NOT (civil.has_perm('national.analytics.read') OR civil.has_perm('audit.read')) THEN RAISE EXCEPTION 'Vous n''avez pas le droit de superviser les établissements' USING ERRCODE = 'CV002'; END IF;
  RETURN QUERY
  SELECT e.code, e.name, e.status, COALESCE(dv.n, 0), dv.last_seen, COALESCE(cf.n, 0), COALESCE(q.n, 0), (COALESCE(dv.n, 0) > 0 AND (dv.last_seen IS NULL OR dv.last_seen < now() - interval '24 hours'))
  FROM est.establishments e
  LEFT JOIN LATERAL (SELECT count(*) AS n, max(last_seen_at) AS last_seen FROM iam.devices x WHERE x.establishment_id = e.id AND x.revoked_at IS NULL AND x.approved_at IS NOT NULL) dv ON true
  LEFT JOIN LATERAL (SELECT count(*) AS n FROM sync.conflicts y WHERE y.establishment_id = e.id AND y.status = 'OPEN') cf ON true
  LEFT JOIN LATERAL (SELECT count(*) AS n FROM sync.operations z WHERE z.establishment_id = e.id AND z.status = 'QUARANTINED') q ON true
  WHERE e.path <@ v_root ORDER BY e.path;
END $$;

-- ===== RLS, privilèges =====
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['fin.periods','fin.cash_registers','fin.payments','fin.receipts','fin.journal_entries','fin.journal_lines','fin.remittances'] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t); EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY read_scope ON %s FOR SELECT USING (app.in_scope(establishment_path))', t); END LOOP; END $$;
GRANT SELECT ON fin.accounts, fin.periods, fin.cash_registers, fin.journal_entries, fin.journal_lines, fin.remittances TO civitas_app;
GRANT SELECT (id, reference, establishment_id, establishment_path, request_id, register_id, amount_xaf, currency, channel, status, provider, initiated_by, confirmed_at, created_at) ON fin.payments TO civitas_app;
GRANT SELECT (id, number, payment_id, establishment_id, establishment_path, amount_xaf, verification_code, issued_at) ON fin.receipts TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA fin TO civitas_auth;  GRANT SELECT ON ALL TABLES IN SCHEMA sync, iam TO civitas_auth;  GRANT SELECT, INSERT ON audit.logs TO civitas_auth;
ALTER FUNCTION fin.check_balanced() OWNER TO civitas_auth;  ALTER FUNCTION fin.next_seq(uuid, text, integer) OWNER TO civitas_auth;
ALTER FUNCTION fin.post_entry(uuid, date, text, text, uuid, jsonb, uuid) OWNER TO civitas_auth;  ALTER FUNCTION fin.create_receipt(uuid) OWNER TO civitas_auth;
ALTER FUNCTION fin.open_cash_register(integer) OWNER TO civitas_auth;  ALTER FUNCTION fin.close_cash_register(uuid, integer) OWNER TO civitas_auth;  ALTER FUNCTION fin.collect_cash(uuid, uuid) OWNER TO civitas_auth;
ALTER FUNCTION fin.initiate_payment(uuid, text, text, text) OWNER TO civitas_auth;  ALTER FUNCTION fin.confirm_payment_webhook(text, text, bigint, text, boolean) OWNER TO civitas_auth;
ALTER FUNCTION fin.seal_receipt(uuid, bytea) OWNER TO civitas_auth;  ALTER FUNCTION fin.verify_receipt(text) OWNER TO civitas_auth;  ALTER FUNCTION fin.close_period(uuid, integer, integer) OWNER TO civitas_auth;
ALTER FUNCTION fin.reverse_entry(uuid, text) OWNER TO civitas_auth;  ALTER FUNCTION fin.create_remittance(uuid) OWNER TO civitas_auth;
ALTER FUNCTION stats.births_summary(date, date) OWNER TO civitas_auth;  ALTER FUNCTION stats.supervision() OWNER TO civitas_auth;
REVOKE EXECUTE ON FUNCTION fin.check_balanced(), fin.next_seq(uuid, text, integer), fin.post_entry(uuid, date, text, text, uuid, jsonb, uuid), fin.create_receipt(uuid),
  fin.open_cash_register(integer), fin.close_cash_register(uuid, integer), fin.collect_cash(uuid, uuid), fin.initiate_payment(uuid, text, text, text), fin.confirm_payment_webhook(text, text, bigint, text, boolean),
  fin.seal_receipt(uuid, bytea), fin.verify_receipt(text), fin.close_period(uuid, integer, integer), fin.reverse_entry(uuid, text), fin.create_remittance(uuid), fin.trial_balance(uuid, integer),
  stats.births_summary(date, date), stats.supervision() FROM PUBLIC;
-- fin.next_seq, fin.post_entry et fin.create_receipt restent INTERNES : jamais accordées à l'application.
GRANT EXECUTE ON FUNCTION fin.open_cash_register(integer), fin.close_cash_register(uuid, integer), fin.collect_cash(uuid, uuid), fin.initiate_payment(uuid, text, text, text),
  fin.confirm_payment_webhook(text, text, bigint, text, boolean), fin.seal_receipt(uuid, bytea), fin.verify_receipt(text), fin.close_period(uuid, integer, integer), fin.reverse_entry(uuid, text),
  fin.create_remittance(uuid), fin.trial_balance(uuid, integer), stats.births_summary(date, date), stats.supervision(), stats.min_k() TO civitas_app;
