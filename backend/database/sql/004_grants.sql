-- 004 : privilèges minimaux. Le compte applicatif n'est propriétaire de rien et n'a AUCUN DELETE.
GRANT USAGE ON SCHEMA app, iam, geo, est, audit TO civitas_app;
GRANT SELECT ON iam.permissions, iam.roles, iam.role_permissions TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON iam.users, iam.user_roles, iam.user_permissions, iam.legal_habilitations, iam.devices, iam.webauthn_credentials TO civitas_app;
GRANT SELECT, INSERT, UPDATE ON geo.territories, est.establishments TO civitas_app;
GRANT SELECT ON est.installation TO civitas_app;
GRANT SELECT, INSERT ON audit.logs TO civitas_app;          -- ajout seul (ni UPDATE, ni DELETE, ni TRUNCATE)

GRANT USAGE ON SCHEMA app, iam, geo, est, audit TO civitas_auth;
GRANT SELECT, INSERT, UPDATE ON ALL TABLES IN SCHEMA iam, est TO civitas_auth;
GRANT SELECT ON ALL TABLES IN SCHEMA geo TO civitas_auth;
GRANT SELECT, INSERT ON audit.logs TO civitas_auth;
GRANT SELECT ON audit.chain_head TO civitas_auth;

-- Fonctions sensibles : exécutables par le seul compte applicatif
REVOKE EXECUTE ON FUNCTION iam.find_login(text), iam.record_login_attempt(uuid, boolean), iam.confirm_totp(uuid),
  iam.start_session(uuid, uuid, bytea, bytea, interval, interval), iam.authenticate_token(bytea),
  iam.rotate_refresh_token(bytea, bytea, bytea, interval, interval), iam.end_session(uuid),
  iam.revoke_device(uuid, uuid, text), est.first_run(text, text, text, text, text), audit.verify_chain() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION iam.find_login(text), iam.record_login_attempt(uuid, boolean), iam.confirm_totp(uuid),
  iam.start_session(uuid, uuid, bytea, bytea, interval, interval), iam.authenticate_token(bytea),
  iam.rotate_refresh_token(bytea, bytea, bytea, interval, interval), iam.end_session(uuid),
  iam.revoke_device(uuid, uuid, text), est.first_run(text, text, text, text, text), audit.verify_chain(),
  iam.effective_permissions(uuid) TO civitas_app;
