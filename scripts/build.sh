#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
swift build --disable-sandbox --configuration release --scratch-path .build
APP="${LISTENING_DESK_APP_PATH:-$PWD/dist/LectFolio.app}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ICON_WORK="$(mktemp -d)"
trap 'rm -rf "$ICON_WORK"' EXIT
ICONSET="$ICON_WORK/AppIcon.iconset"
mkdir "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/LectFolio.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  retina=$((size * 2))
  sips -z "$retina" "$retina" Resources/LectFolio.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cp .build/release/ListeningDesk "$APP/Contents/MacOS/ListeningDesk"
ditto .build/release/SwiftMath_SwiftMath.bundle "$APP/Contents/Resources/SwiftMath_SwiftMath.bundle"
install -m 644 Vendor/SwiftMath/LICENSE "$APP/Contents/Resources/SwiftMath-LICENSE.txt"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# A stable development certificate keeps Keychain and microphone approvals across rebuilds; without one, sign ad hoc.
IDENTITY="${LECTFOLIO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { print $2; exit }')}"
codesign --force --sign "${IDENTITY:--}" --identifier local.Lectfolio --entitlements Resources/LectFolio.entitlements "$APP"
printf 'Built: %s\n' "$APP"
