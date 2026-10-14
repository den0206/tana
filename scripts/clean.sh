#!/bin/bash
# Removes build outputs and test leftovers.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
rm -rf "$ROOT/.build" "$ROOT/app/TanaCore/.build" "$ROOT/app/TanaCore/.swiftpm"
rm -rf "${TMPDIR:-/tmp}"/tana-test-*
echo "Cleaned build outputs"
