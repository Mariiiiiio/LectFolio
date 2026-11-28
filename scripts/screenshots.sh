#!/bin/bash
# Captures the README screenshots from the preview build: bash scripts/build.sh && bash scripts/screenshots.sh
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/dist/LectFolio.app"
OUT=docs/images
mkdir -p "$OUT"
for screen in main welcome setup settings; do
  args=(--preview)
  [ "$screen" = main ] || args+=(--show "$screen")
  # Launching the binary directly keeps the arguments; `open -n --args` did not always deliver them.
  "$APP/Contents/MacOS/ListeningDesk" "${args[@]}" >/dev/null 2>&1 &
  pid=$!
  window=""
  for _ in $(seq 30); do
    sleep 1
    window=$(swift scripts/window-id.swift "$pid")
    [ -n "$window" ] && break
  done
  [ -n "$window" ] || { echo "no window for $screen" >&2; exit 1; }
  sleep 2
  screencapture -x -o -l "$window" "$OUT/$screen.png"
  kill "$pid"
  wait "$pid" 2>/dev/null || true
  sips --resampleWidth 1600 "$OUT/$screen.png" >/dev/null
  echo "$OUT/$screen.png"
done
