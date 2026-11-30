#!/bin/bash
#
# Publie le projet Harmony Native sur https://github.com/oliv2776/Harmonie
#
# Le dépôt local est déjà prêt (18 commits). Il ne manque qu'un identifiant
# ayant le droit d'écriture. Ce script utilise un jeton d'accès personnel.
#
# Créer le jeton : GitHub → Settings → Developer settings → Personal access
# tokens → Fine-grained tokens → Generate new token
#   • Repository access : Only select repositories → « Harmonie »
#   • Permissions       : Contents = Read and write
#
# Usage :
#   ./pousser-vers-github.sh            (demande le jeton de façon masquée)
#
set -euo pipefail
cd "$(dirname "$0")"

REPO="oliv2776/Harmonie"
BRANCHE="main"

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  echo "Ce script doit être lancé depuis le dépôt du projet." >&2
  exit 1
fi

echo "Dépôt local : $(git rev-parse --short HEAD) — $(git log -1 --pretty=%s)"
echo "Destination : https://github.com/$REPO (branche $BRANCHE)"
echo

read -r -s -p "Colle ton jeton GitHub (l'affichage est masqué) : " TOKEN
echo
if [[ -z "${TOKEN}" ]]; then
  echo "Aucun jeton fourni." >&2
  exit 1
fi

# On évite d'écrire le jeton dans .git/config : il passe par un en-tête HTTP.
git remote remove origin 2>/dev/null || true
git remote add origin "https://github.com/$REPO.git"

echo "Envoi en cours…"
if git -c http.extraheader="Authorization: Bearer ${TOKEN}" push -u origin "HEAD:${BRANCHE}"; then
  echo
  echo "✅ Publié : https://github.com/$REPO"
else
  echo
  echo "❌ Échec. Vérifie que le jeton possède bien « Contents : Read and write »" >&2
  echo "   sur le dépôt $REPO." >&2
  exit 1
fi
