#!/bin/bash
# Assemble and sign Lidless.app.
#
#   scripts/build-app.sh --identity "Apple Development: …" [--output DIR] [--products DIR] [--release]
#
#   --identity   Signing identity (see: security find-identity -v -p codesigning), or "-" for
#                ad-hoc signing (tests only: the root helper refuses to run ad-hoc signed).
#   --output     Where to put Lidless.app (default: ./build).
#   --products   Use already-built binaries from this folder instead of running `swift build`.
#   --release    Build the release configuration (default: debug).
#
# Layout:
#   Lidless.app/Contents/Info.plist
#   Lidless.app/Contents/MacOS/{Lidless, lidless-helper}
#   Lidless.app/Contents/Helpers/{lidless, lidless-bridge}   (not in MacOS: file names ignore
#                                                             case, so "lidless" == "Lidless")
#   Lidless.app/Contents/Library/LaunchDaemons/dev.lidless.helper.plist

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

app="$output/Lidless.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Library/LaunchDaemons"

cp "$repo/Resources/Info.plist" "$app/Contents/Info.plist"
cp "$repo/Resources/dev.lidless.helper.plist" "$app/Contents/Library/LaunchDaemons/"
cp "$products/LidlessApp" "$app/Contents/MacOS/Lidless"
cp "$products/lidless-helper" "$app/Contents/MacOS/lidless-helper"
cp "$products/lidless-bridge" "$app/Contents/Helpers/lidless-bridge"
cp "$products/lidless" "$app/Contents/Helpers/lidless"

sign() { # identifier, path
    codesign --force --options runtime --timestamp=none --sign "$identity" --identifier "$1" "$2"
}

# Inner programs first, then the bundle (whose signature covers them).
sign dev.lidless.helper "$app/Contents/MacOS/lidless-helper"
sign dev.lidless.bridge "$app/Contents/Helpers/lidless-bridge"
sign dev.lidless.cli "$app/Contents/Helpers/lidless"
sign dev.lidless.app "$app"

codesign --verify --deep --strict "$app"
echo "Built $app"
