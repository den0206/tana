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

BUILD_SETTINGS=()
[[ "$CONFIG" != release ]] || BUILD_SETTINGS+=("CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO")
[[ -z "${MARKETING_VERSION:-}" ]] || BUILD_SETTINGS+=("MARKETING_VERSION=$MARKETING_VERSION")
[[ -z "${BUILD_NUMBER:-}" ]] || BUILD_SETTINGS+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
[[ -z "${TEAM_ID:-}" ]] || BUILD_SETTINGS+=("DEVELOPMENT_TEAM=$TEAM_ID")
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  BUILD_SETTINGS+=("CODE_SIGN_STYLE=Manual" "CODE_SIGN_IDENTITY=$SIGN_IDENTITY" "OTHER_CODE_SIGN_FLAGS=--timestamp")
fi

xcodebuild \
  -project "$ROOT/app/AgentSweep.xcodeproj" \
  -scheme AgentSweep \
  -configuration "$CONFIGURATION" \
  -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "$ROOT/.build/DerivedData" \
  CONFIGURATION_BUILD_DIR="$ROOT/.build/$CONFIG" \
  ${BUILD_SETTINGS[@]+"${BUILD_SETTINGS[@]}"} \
  -quiet \
  build

echo "Built $ROOT/.build/$CONFIG/AgentSweep.app"
