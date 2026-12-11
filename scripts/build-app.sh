#!/bin/bash
# Assemble and sign Overnight.app.
#
#   scripts/build-app.sh --identity "Apple Development: …" [--output DIR] [--products DIR] [--release]
#
#   --identity   Signing identity (see: security find-identity -v -p codesigning), or "-" for
#                ad-hoc signing (tests only: the root helper refuses to run ad-hoc signed).
#   --output     Where to put Overnight.app (default: ./build).
#   --products   Use already-built binaries from this folder instead of running `swift build`.
#   --release    Build the release configuration (default: debug).
#
# Layout:
#   Overnight.app/Contents/Info.plist
#   Overnight.app/Contents/Resources/AppIcon.icns
#   Overnight.app/Contents/MacOS/{Overnight, overnight-helper}
#   Overnight.app/Contents/Helpers/{overnight, overnight-bridge}   (not in MacOS: file names ignore
#                                                             case, so "overnight" == "Overnight")
#   Overnight.app/Contents/Library/LaunchDaemons/tech.tushargirdhar.overnight.helper.plist

set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
identity=""
output="$repo/build"
products=""
configuration="debug"

while [ $# -gt 0 ]; do
    case "$1" in
        --identity) identity="${2:-}"; shift 2 ;;
        --output) output="${2:-}"; shift 2 ;;
        --products) products="${2:-}"; shift 2 ;;
        --release) configuration="release"; shift ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

if [ -z "$identity" ]; then
    echo "Missing --identity. Pick one from: security find-identity -v -p codesigning (or \"-\" for ad-hoc)." >&2
    exit 2
fi

if [ -z "$products" ]; then
    (cd "$repo" && swift build -c "$configuration")
    products="$(cd "$repo" && swift build -c "$configuration" --show-bin-path)"
fi

app="$output/Overnight.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Library/LaunchDaemons" "$app/Contents/Resources"

cp "$repo/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$repo/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$repo/Resources/tech.tushargirdhar.overnight.helper.plist" "$app/Contents/Library/LaunchDaemons/"
cp "$products/OvernightApp" "$app/Contents/MacOS/Overnight"
cp "$products/overnight-helper" "$app/Contents/MacOS/overnight-helper"
cp "$products/overnight-bridge" "$app/Contents/Helpers/overnight-bridge"
cp "$products/overnight" "$app/Contents/Helpers/overnight"

sign() { # identifier, path
    codesign --force --options runtime --timestamp=none --sign "$identity" --identifier "$1" "$2"
}

# Inner programs first, then the bundle (whose signature covers them).
sign tech.tushargirdhar.overnight.helper "$app/Contents/MacOS/overnight-helper"
sign tech.tushargirdhar.overnight.bridge "$app/Contents/Helpers/overnight-bridge"
sign tech.tushargirdhar.overnight.cli "$app/Contents/Helpers/overnight"
sign tech.tushargirdhar.overnight "$app"

codesign --verify --deep --strict "$app"
echo "Built $app"
