#!/usr/bin/env bash
# Builds GitDiffExtension.appex (Atelier's GitDiffViewer packaged as a Sunset ExtensionKit extension).
#
#   scripts/build-sunset-extension.sh [debug|release] [output-dir]
#
# Debug targets `studio.aemi.sunset.dev.sunset-pane` (Sunset Dev); Release targets `studio.aemi.sunset.sunset-pane`.
# Optionally embed directly into a Sunset.app bundle with:
#   scripts/build-sunset-extension.sh debug /path/to/Sunset.app/Contents/Extensions
set -euo pipefail

configuration="${1:-debug}"
output="${2:-.build/sunset-extension}"
cd "$(dirname "$0")/.."

case "$configuration" in
    release) scheme_configuration=Release ;;
    *) scheme_configuration=Debug ;;
esac

derived="${GITDIFF_EXT_DERIVED:-.build/xcode-extension}"
xcodegen generate --spec extension.yml --quiet
trap 'rm -rf GitDiffSunsetExtension.xcodeproj' EXIT

xcodebuild -project GitDiffSunsetExtension.xcodeproj \
    -scheme GitDiffExtension \
    -configuration "$scheme_configuration" \
    -derivedDataPath "$derived" \
    -skipPackagePluginValidation -skipMacroValidation \
    build >/dev/null

built="$derived/Build/Products/$scheme_configuration/GitDiffExtension.appex"
codesign --verify --deep --strict "$built"

mkdir -p "$output"
rm -rf "$output/GitDiffExtension.appex"
ditto "$built" "$output/GitDiffExtension.appex"
echo "$output/GitDiffExtension.appex"
