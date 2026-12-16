#!/usr/bin/env sh
# Génère le squelette Laravel (dernière version majeure) sous backend/ SANS écraser les fichiers du dépôt,
# installe les dépendances, puis enregistre le module Core. Nécessite PHP 8.4+, Composer, rsync.
# Après exécution : committer composer.lock (dépendances épinglées, cahier 6.2 ; examiner toute version publiée depuis < 14 jours).
set -eu
cd "$(dirname "$0")/../../backend"
if [ ! -f artisan ]; then
  T=$(mktemp -d)
  composer create-project laravel/laravel "$T/skel" --no-interaction --prefer-dist
  rsync -a --ignore-existing "$T/skel/" ./
fi
composer require pragmarx/google2fa --no-interaction
composer require --dev pestphp/pest pestphp/pest-plugin-laravel larastan/larastan laravel/pint dedoc/scramble --with-all-dependencies --no-interaction
grep -q CoreServiceProvider bootstrap/providers.php || sed -i 's/^\];/    App\\Modules\\Core\\CoreServiceProvider::class,\n];/' bootstrap/providers.php
# le sed ci-dessus insère un nom de classe complet : Pint (contrôle de style de la CI) exige un « use » ; on repasse Pint sur ce seul fichier
vendor/bin/pint --quiet bootstrap/providers.php
[ -f .env ] || cp ../.env.example .env
echo "Squelette prêt. Configurer .env (mots de passe de DEV), puis db-init.sh et : php artisan migrate --database=migrator"
