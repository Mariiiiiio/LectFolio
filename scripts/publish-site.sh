#!/bin/bash
# Builds the public product site from site/ and the README screenshots, then pushes it to the GitHub Pages repo.
# bash scripts/publish-site.sh            publish
# bash scripts/publish-site.sh <folder>   only assemble into <folder>, for a local preview
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="${SITE_REPO:-Mariiiiiio/lectfolio-site}"
assemble() {
  rsync -a --delete --exclude .git site/ "$1/"
  mkdir -p "$1/images"
  cp docs/images/main.png docs/images/welcome.png docs/images/setup.png docs/images/settings.png "$1/images/"
  sips -Z 256 Resources/LectFolio.png --out "$1/images/logo.png" >/dev/null
  touch "$1/.nojekyll"
}
if [ $# -eq 1 ]; then mkdir -p "$1"; assemble "$1"; exit 0; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh repo clone "$REPO" "$work" -- -q
assemble "$work"
cd "$work"
git checkout -q -B main
git add -A
if git diff --cached --quiet; then echo "Site unchanged."; exit 0; fi
git -c user.name=Mariiiiiio -c user.email=91246882+Mariiiiiio@users.noreply.github.com commit -qm "Publish site"
git push -q -u origin main
echo "Published to https://github.com/$REPO"
