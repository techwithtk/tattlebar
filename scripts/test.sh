#!/bin/bash
# Runs the test suite (Swift Testing).
# With full Xcode, `swift test` is enough. With only the Command Line Tools,
# SwiftPM does not find the Swift Testing macro plugin on its own, so this adds its path.
set -euo pipefail
cd "$(dirname "$0")/.."

FLAGS=()
PLUGINS="$(xcode-select -p 2>/dev/null)/usr/lib/swift/host/plugins/testing"
if [ -f "$PLUGINS/libTestingMacros.dylib" ]; then
  FLAGS=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS")
fi
exec swift test "${FLAGS[@]}" "$@"
