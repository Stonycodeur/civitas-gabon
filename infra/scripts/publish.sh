#!/usr/bin/env sh
# Publie les branches et les tags sur GitHub avec VOTRE authentification. Aucun jeton n'est lu, écrit ou affiché par ce script.
# Prérequis : GitHub CLI (https://cli.github.com) puis « gh auth login ». Si le dépôt distant a été initialisé séparément
# (historique différent), préférer l'application des fichiers .patch : git am etapeN.patch
set -eu
REPO=${1:-Stonycodeur/civitas-gabon}
gh auth status >/dev/null 2>&1 || { echo "Authentifiez-vous d'abord : gh auth login"; exit 1; }
gh auth setup-git
git remote get-url origin >/dev/null 2>&1 || git remote add origin "https://github.com/$REPO.git"
git push -u origin --all
git push origin --tags
echo "Publié. Ouvrez une Pull Request vers main : la CI se lance automatiquement."
