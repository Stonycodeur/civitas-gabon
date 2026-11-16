#!/usr/bin/env sh
# Initialise les rôles et extensions (UNE fois par cluster, par un superutilisateur). Les mots de passe viennent de l'environnement.
# Usage : PGHOST=... PGUSER=postgres PGPASSWORD=... DB_MIGRATION_PASSWORD=... DB_PASSWORD=... DB_DATABASE=civitas sh infra/scripts/db-init.sh
set -eu
: "${DB_DATABASE:?}" "${DB_MIGRATION_PASSWORD:?}" "${DB_PASSWORD:?}"
D=$(dirname "$0")/../../backend/database/sql
psql -v ON_ERROR_STOP=1 -d postgres -c "CREATE DATABASE \"$DB_DATABASE\"" 2>/dev/null || true
psql -v ON_ERROR_STOP=1 -d "$DB_DATABASE" -v migrator_pw="$DB_MIGRATION_PASSWORD" -v app_pw="$DB_PASSWORD" -f "$D/000_roles.sql"
psql -v ON_ERROR_STOP=1 -d "$DB_DATABASE" -c "ALTER DATABASE \"$DB_DATABASE\" OWNER TO civitas_migrator" -c "GRANT ALL ON SCHEMA public TO civitas_migrator"
echo "Rôles prêts. Lancer ensuite : php artisan migrate --database=migrator"
