#!/bin/bash
# Archive and export a signed Mac App Store package; does not upload or submit.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${MARKETING_VERSION:?Required}"
: "${BUILD_NUMBER:?Required}"
: "${MAS_TEAM_ID:?Required}"
: "${MAS_SIGN_IDENTITY:?Required}"
: "${MAS_INSTALLER_IDENTITY:?Required}"
: "${PROVISIONING_PROFILE:?Required profile path}"
OUT="$ROOT/.build/appstore"
mkdir -p "$OUT"
security cms -D -i "$PROVISIONING_PROFILE" > "$OUT/profile.plist"
PROFILE_UUID="$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$OUT/profile.plist")"
PROFILE_DIR="$HOME/Library/MobileDevice/Provisioning Profiles"
mkdir -p "$PROFILE_DIR"
PROFILE_COPY="$PROFILE_DIR/$PROFILE_UUID.provisionprofile"
[[ ! -e "$PROFILE_COPY" ]] || { echo "Profile already installed; use an isolated runner" >&2; exit 1; }
cp "$PROVISIONING_PROFILE" "$PROFILE_COPY"
trap 'rm -f "$PROFILE_COPY"' EXIT
xcodebuild -project "$ROOT/app/AgentSweep.xcodeproj" -scheme AgentSweep \
  -configuration Release -destination "platform=macOS,arch=arm64" \
  -archivePath "$OUT/AgentSweep.xcarchive" -derivedDataPath "$ROOT/.build/AppStoreDerivedData" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$MAS_SIGN_IDENTITY" \
  DEVELOPMENT_TEAM="$MAS_TEAM_ID" PROVISIONING_PROFILE_SPECIFIER="$PROFILE_UUID" \
  MARKETING_VERSION="$MARKETING_VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  -quiet archive
export MAS_PROFILE_UUID="$PROFILE_UUID" MAS_EXPORT_OPTIONS="$OUT/ExportOptions.plist"
python3 - <<'PY'
import os, plistlib
with open(os.environ['MAS_EXPORT_OPTIONS'], 'wb') as f:
    plistlib.dump(dict(method='app-store-connect', destination='export',
        signingStyle='manual', teamID=os.environ['MAS_TEAM_ID'],
        signingCertificate=os.environ['MAS_SIGN_IDENTITY'],
        installerSigningCertificate=os.environ['MAS_INSTALLER_IDENTITY'],
        provisioningProfiles={'dev.agentsweep.AgentSweep': os.environ['MAS_PROFILE_UUID']},
        manageAppVersionAndBuildNumber=False), f)
PY
xcodebuild -exportArchive -archivePath "$OUT/AgentSweep.xcarchive" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -exportPath "$OUT/export" -quiet
