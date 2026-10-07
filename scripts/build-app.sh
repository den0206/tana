#!/bin/bash
# Builds Agent Sweep into .build/<config>/AgentSweep.app.
#   CONFIG=debug ./scripts/build-app.sh     (default: "Agent Sweep Debug", bundle ID *.debug)
#   CONFIG=release ./scripts/build-app.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-debug}"

case "$CONFIG" in
  debug) CONFIGURATION=Debug ;;
  release) CONFIGURATION=Release ;;
  *) echo "CONFIG must be debug or release" >&2; exit 1 ;;
esac

xcodebuild \
  -project "$ROOT/app/AgentSweep.xcodeproj" \
  -scheme AgentSweep \
  -configuration "$CONFIGURATION" \
  -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "$ROOT/.build/DerivedData" \
  CONFIGURATION_BUILD_DIR="$ROOT/.build/$CONFIG" \
  -quiet \
  build

echo "Built $ROOT/.build/$CONFIG/AgentSweep.app"
