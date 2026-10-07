#!/bin/bash
# Removes build outputs and test leftovers.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
rm -rf "$ROOT/.build" "$ROOT/app/AgentSweepCore/.build" "$ROOT/app/AgentSweepCore/.swiftpm"
rm -rf "${TMPDIR:-/tmp}"/agent-sweep-test-*
echo "Cleaned build outputs"
