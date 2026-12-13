#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"

configuration="${1:-release}"
case "$configuration" in
  release) output="$project/dist" ;;
  ui-test) output="$project/.build/ui-test" ;;
  *) echo "Use release or ui-test" >&2; exit 64 ;;
esac
cache="$project/.build/modules"
mkdir -p "$cache" "$output"
scratch="$(mktemp -d /tmp/swimentry-build.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
bundle="$scratch/SwimEntry.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources/Web"

compile() {
  local target="$1"
  local binary="$2"
  shift 2
  xcrun swiftc -O -module-cache-path "$cache" -target "$target" \
    Sources/LenexArchive.swift Sources/LenexDocument.swift Sources/Report.swift Sources/main.swift \
    -o "$binary" "$@"
}
if [[ "$configuration" == "ui-test" ]]; then
  case "$(uname -m)" in
    arm64) host=arm64-apple-macos11.0 ;;
    x86_64) host=x86_64-apple-macos10.15 ;;
    *) echo "Unsupported Mac architecture" >&2; exit 1 ;;
  esac
  compile "$host" "$bundle/Contents/MacOS/SwimEntry" -D UI_TESTING
else
  compile arm64-apple-macos11.0 "$scratch/arm64"
  compile x86_64-apple-macos10.15 "$scratch/x86_64"
  xcrun lipo -create "$scratch/arm64" "$scratch/x86_64" -output "$bundle/Contents/MacOS/SwimEntry"
fi

cp -X Sources/Info.plist "$bundle/Contents/Info.plist"
cp -X Sources/Demo.lef "$bundle/Contents/Resources/"
cp -X Sources/Web/{index.html,style.css,app.js} "$bundle/Contents/Resources/Web/"

if [[ "$configuration" == "ui-test" ]]; then
  plutil -replace CFBundleIdentifier -string app.swimentry.mac.ui-tests "$bundle/Contents/Info.plist"
  if [[ -n "${SWIMENTRY_UI_WORKSPACE:-}" ]]; then
    printf '%s' "$SWIMENTRY_UI_WORKSPACE" > "$bundle/Contents/Resources/TestWorkspace.path"
  fi
fi

if [[ "$configuration" == "release" && -n "${SWIMENTRY_SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SWIMENTRY_SIGN_IDENTITY" "$bundle"
else
  codesign --force --sign - "$bundle"
fi
codesign --verify --strict --verbose=2 "$bundle"
if [[ "$configuration" == "release" ]]; then
  xcrun lipo -archs "$bundle/Contents/MacOS/SwimEntry"
  rm -f "$output/SwimEntry-macOS-universal.zip"
  ditto -c -k --sequesterRsrc --keepParent "$bundle" "$output/SwimEntry-macOS-universal.zip"
  unzip -tq "$output/SwimEntry-macOS-universal.zip"
  (
    cd "$output"
    shasum -a 256 SwimEntry-macOS-universal.zip > SHA256.txt
  )
else
  rm -f "$output/SwimEntry-UI.zip"
  ditto -c -k --sequesterRsrc --keepParent "$bundle" "$output/SwimEntry-UI.zip"
fi
