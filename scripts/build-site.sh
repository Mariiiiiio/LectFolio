#!/bin/bash
# Assembles the product site from site/, the README screenshots and the logo into a folder.
# GitHub Actions runs it on every push to main and publishes the folder with GitHub Pages.
# bash scripts/build-site.sh <folder>   also works locally, for a preview
set -euo pipefail
cd "$(dirname "$0")/.."
[ $# -eq 1 ] || { echo "usage: bash scripts/build-site.sh <folder>" >&2; exit 1; }
mkdir -p "$1"
rsync -a --delete site/ "$1/"
mkdir -p "$1/images"
cp docs/images/main.png docs/images/welcome.png docs/images/setup.png docs/images/settings.png "$1/images/"
sips -Z 256 Resources/LectFolio.png --out "$1/images/logo.png" >/dev/null
touch "$1/.nojekyll"
