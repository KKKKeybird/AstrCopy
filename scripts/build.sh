#!/bin/bash
# Keep all generated sources, module caches and intermediate files out of iCloud.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
work=${SAFECOPY_BUILD_DIR:-$(mktemp -d /private/tmp/safecopy-build.XXXXXXXX)}
mkdir -p "$work"
export TMPDIR="$work" CLANG_MODULE_CACHE_PATH="$work/clang" SWIFT_MODULECACHE_PATH="$work/modules"
configuration=${CONFIGURATION:-release}
app="$work/SafeCopy.app"
swift build -c "$configuration" --scratch-path "$work/build" -j "${BUILD_JOBS:-3}"
bin=$(swift build -c "$configuration" --scratch-path "$work/build" --show-bin-path)
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/SafeCopy" "$app/Contents/MacOS/SafeCopy"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
xcrun swift -module-cache-path "$work/modules" scripts/AppIcon.swift "$work/SafeCopy.iconset"
iconutil -c icns "$work/SafeCopy.iconset" -o "$app/Contents/Resources/SafeCopy.icns"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime "$app"
codesign --verify --deep --strict --verbose=2 "$app"
echo "$app"
