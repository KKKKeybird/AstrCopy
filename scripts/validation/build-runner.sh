#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$1
export TMPDIR="$work"
xcrun swiftc -target "$(uname -m)-apple-macos14.0" -parse-as-library -O -swift-version 6 \
    -module-cache-path "$work/modules" Sources/SafeCopy/Engine/*.swift scripts/validation/Runner.swift -o "$work/runner"
