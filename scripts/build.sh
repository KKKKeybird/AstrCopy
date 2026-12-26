#!/bin/bash
# Only the built application is deliverable. Intermediate products stay outside iCloud.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
work=${SAFECOPY_BUILD_DIR:-$(mktemp -d /private/tmp/safecopy-build.XXXXXXXX)}
mkdir -p "$work"
work=$(cd "$work" && pwd -P)
case "$work" in
    /private/tmp/*) ;;
    *) echo "Use a dedicated build directory in /private/tmp" >&2; exit 2 ;;
esac
export TMPDIR="$work" CLANG_MODULE_CACHE_PATH="$work/clang" SWIFT_MODULECACHE_PATH="$work/modules"
configuration=${CONFIGURATION:-release}
app="$work/SafeCopy.app"
archs=(--arch "$(uname -m)")
if [[ "${UNIVERSAL:-1}" == 1 ]]; then archs=(--arch arm64 --arch x86_64); fi
flags=(-c "$configuration" "${archs[@]}" --scratch-path "$work/build")
swift build "${flags[@]}" -j "${BUILD_JOBS:-3}"
bin=$(swift build "${flags[@]}" --show-bin-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/SafeCopy" "$app/Contents/MacOS/SafeCopy"
# SwiftPM emits a debug map with absolute source and object paths.
# Remove it before signing either slice of a release build.
if [[ "$configuration" == release ]]; then
    xcrun strip -S "$app/Contents/MacOS/SafeCopy"
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
plutil -lint "$app/Contents/Info.plist"
xcrun swift -module-cache-path "$work/modules" scripts/AppIcon.swift "$work/SafeCopy.iconset"
iconutil -c icns "$work/SafeCopy.iconset" -o "$app/Contents/Resources/SafeCopy.icns"
identity=${SIGN_IDENTITY:--}
if [[ "$identity" == "-" ]]; then
    codesign --force --sign - --options runtime "$app"
else
    codesign --force --sign "$identity" --timestamp --options runtime "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
if [[ "${UNIVERSAL:-1}" == 1 ]]; then
    arch_list=" $(lipo -archs "$app/Contents/MacOS/SafeCopy") "
    [[ "$arch_list" == *" arm64 "* && "$arch_list" == *" x86_64 "* ]] || {
        echo "Incomplete universal binary: $arch_list" >&2
        exit 1
    }
fi
echo "$app"
