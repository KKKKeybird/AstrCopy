#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -z "${SAFECOPY_PRIVATE_BUILD:-}" ]]; then
    exec python3 scripts/scratch.py "$0" "$@"
fi
work="$SAFECOPY_PRIVATE_BUILD"
export TMPDIR="$work"
xcrun swiftc -target "$(uname -m)-apple-macos14.0" -parse-as-library -swift-version 6 \
    -module-cache-path "$work/modules" Sources/AstrCopy/{Engine,UI}/*.swift \
    scripts/validation/Previews.swift -o "$work/previews"
mkdir -p docs/images
"$work/previews" "$PWD/docs/images"
