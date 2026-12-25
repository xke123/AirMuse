#!/usr/bin/env bash
# M.log macOS – Unified Swift Testing runner
# Automatically wires TestingMacros plugin when running under CommandLineTools.
# Usage:
#   bash scripts/test.sh                      # run all Swift Testing suites
#   bash scripts/test.sh --filter DomainTests # run filtered suites
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(dirname "$SCRIPT_DIR")"
cd "$PKG_DIR"

EXTRA_ARGS=()
CLT_PLUGIN="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$CLT_PLUGIN" ]]; then
  EXTRA_ARGS+=(-Xswiftc -load-plugin-library -Xswiftc "$CLT_PLUGIN")
fi

exec swift test --disable-sandbox "${EXTRA_ARGS[@]}" "$@"
