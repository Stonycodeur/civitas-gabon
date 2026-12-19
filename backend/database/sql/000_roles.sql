-- À exécuter par un SUPERUTILISATEUR, une seule fois par cluster (jamais par l'application).
-- Usage : psql -v migrator_pw=... -v app_pw=... -f 000_roles.sql   (mots de passe fournis par l'environnement)
\set ON_ERROR_STOP on
SELECT format('CREATE ROLE civitas_migrator LOGIN NOSUPERUSER NOBYPASSRLS PASSWORD %L', :'migrator_pw')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'civitas_migrator') \gexec
SELECT format('CREATE ROLE civitas_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS PASSWORD %L', :'app_pw')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'civitas_app') \gexec
-- Rôle technique sans connexion : propriétaire des SEULES fonctions SECURITY DEFINER d'avant-authentification.
SELECT 'CREATE ROLE civitas_auth NOLOGIN NOSUPERUSER BYPASSRLS'
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'civitas_auth') \gexec
GRANT civitas_auth TO civitas_migrator;
CREATE EXTENSION IF NOT EXISTS ltree;
CREATE EXTENSION IF NOT EXISTS pgcrypto;
