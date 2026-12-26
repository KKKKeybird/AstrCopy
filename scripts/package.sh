#!/bin/bash
# Local preview by default. Only --notarize sends an artifact to Apple.
set -euo pipefail
if [[ -z "${SAFECOPY_PRIVATE_BUILD:-}" ]]; then
    exec python3 "$(dirname "$0")/scratch.py" "$0" "$@"
fi
work="$SAFECOPY_PRIVATE_BUILD"
unset SAFECOPY_PRIVATE_BUILD
cd "$(dirname "$0")/.."
mode=${1:---local}
case "$mode" in
    --notarize)
        [[ "${SIGN_IDENTITY:-}" == "Developer ID Application:"* && -n "${NOTARY_PROFILE:-}" ]] ||
            { echo 'Set SIGN_IDENTITY and NOTARY_PROFILE for distribution.' >&2; exit 2; }
        suffix=universal
        ;;
    --local) export SIGN_IDENTITY=-; suffix=universal-local ;;
    *) echo "Usage: $0 [--local|--notarize]" >&2; exit 2 ;;
esac
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
label="SafeCopy-$version-beta.1-$suffix"
out="$PWD/releases/$label"
if [[ -e "$out" ]]; then echo "Destination already exists: $out" >&2; exit 1; fi
export TMPDIR="$work" UNIVERSAL=1 CONFIGURATION=release SAFECOPY_BUILD_DIR="$work"
scripts/build.sh
app="$work/SafeCopy.app"
zip="$work/$label.zip"
dmg="$work/$label.dmg"
if [[ "$mode" == --notarize ]]; then
    ditto -c -k --keepParent --sequesterRsrc "$app" "$work/to-notarize.zip"
    xcrun notarytool submit "$work/to-notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
fi
ditto -c -k --keepParent --sequesterRsrc "$app" "$zip"
ditto -x -k "$zip" "$work/unpacked"
codesign --verify --deep --strict "$work/unpacked/SafeCopy.app"
mkdir -p "$work/image"
ditto "$app" "$work/image/SafeCopy.app"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -format UDZO -fs HFS+ -volname SafeCopy -srcfolder "$work/image" "$dmg"
if [[ "$mode" == --notarize ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi
hdiutil verify "$dmg"
mkdir -p "$(dirname "$out")"
mkdir "$out"
cp "$dmg" "$zip" "$out/"
(cd "$out" && shasum -a 256 "$label.dmg" "$label.zip" >SHA256SUMS && shasum -a 256 -c SHA256SUMS)
echo "$out"
