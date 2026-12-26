#!/bin/bash
set -euo pipefail
if [[ -z "${SAFECOPY_PRIVATE_BUILD:-}" ]]; then
    exec python3 "$(dirname "$0")/scratch.py" "$0" "$@"
fi
work="$SAFECOPY_PRIVATE_BUILD"
unset SAFECOPY_PRIVATE_BUILD
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
export TMPDIR="$work" CLANG_MODULE_CACHE_PATH="$work/clang" SWIFT_MODULECACHE_PATH="$work/modules"
swift test --scratch-path "$work/build" -j 3
scripts/validation/build-runner.sh "$work"
python3 scripts/validation/exercise.py "$work/runner" "$@"
