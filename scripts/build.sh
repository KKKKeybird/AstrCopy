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
app="$work/AstrCopy.app"
# The Swift Build multi-arch path can stamp the deployment target as the SDK.
# Link each slice against the actual SDK, with an independent minimum OS.
sdk=$(xcrun --sdk macosx --show-sdk-path)
minimum=$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
archs=("$(uname -m)")
if [[ "${UNIVERSAL:-1}" == 1 ]]; then archs=(arm64 x86_64); fi
opts=(-Onone -g)
if [[ "$configuration" == release ]]; then opts=(-O -whole-module-optimization); fi
bins=()
for arch in "${archs[@]}"; do
    exe="$work/AstrCopy-$arch"
    xcrun swiftc -target "$arch-apple-macos$minimum" -sdk "$sdk" -swift-version 6 -parse-as-library \
        -module-name AstrCopy -module-cache-path "$work/modules" -j "${BUILD_JOBS:-3}" "${opts[@]}" \
        Sources/AstrCopy/*.swift Sources/AstrCopy/{Engine,UI}/*.swift -o "$exe"
    bins+=("$exe")
done
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun lipo -create "${bins[@]}" -output "$app/Contents/MacOS/AstrCopy"
if [[ "$configuration" == release ]]; then
    xcrun strip -S "$app/Contents/MacOS/AstrCopy"
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
plutil -lint "$app/Contents/Info.plist"
xcrun swift -module-cache-path "$work/modules" scripts/AppIcon.swift "$work/AstrCopy.iconset"
iconutil -c icns "$work/AstrCopy.iconset" -o "$app/Contents/Resources/AstrCopy.icns"
identity=${SIGN_IDENTITY:--}
if [[ "$identity" == "-" ]]; then
    codesign --force --sign - --options runtime "$app"
else
    codesign --force --sign "$identity" --timestamp --options runtime "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
if [[ "${UNIVERSAL:-1}" == 1 ]]; then
    arch_list=" $(lipo -archs "$app/Contents/MacOS/AstrCopy") "
    [[ "$arch_list" == *" arm64 "* && "$arch_list" == *" x86_64 "* ]] || {
        echo "Incomplete universal binary: $arch_list" >&2
        exit 1
    }
fi
echo "$app"
