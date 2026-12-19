#!/usr/bin/env sh
# Installe (ou fait tourner) le secret de scellement du contexte dans la base. À lancer par un superutilisateur, APRÈS les migrations.
# Usage : PGHOST=... PGUSER=postgres PGPASSWORD=... DB_DATABASE=civitas CTX_SECRET=<64 caractères hexadécimaux au moins> sh infra/scripts/install-ctx-secret.sh
# Le même CTX_SECRET doit être fourni à l'application. Rotation : réinstaller ET redéployer l'application ensemble (courte interruption : l'ancien secret cesse d'être valide).
set -eu
: "${DB_DATABASE:?}" "${CTX_SECRET:?}"
case "$CTX_SECRET" in *[!0-9a-fA-F]*) echo "CTX_SECRET doit être hexadécimal" >&2; exit 1;; esac
[ "${#CTX_SECRET}" -ge 64 ] || { echo "CTX_SECRET : 64 caractères hexadécimaux au moins" >&2; exit 1; }
printf "SELECT app.set_ctx_secret(decode('%s','hex'));\n" "$CTX_SECRET" | psql -v ON_ERROR_STOP=1 -qtAX -d "$DB_DATABASE" >/dev/null   # via l'entrée standard : le secret n'apparaît pas dans la liste des processus
echo "Secret de contexte installé."
