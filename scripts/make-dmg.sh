#!/bin/bash
set -euo pipefail

if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "Usage: $0 <app-path> <output.dmg> [volume-name]" >&2
  exit 2
fi
[[ -d "$1" && "$2" == *.dmg ]] || { echo "App bundle and .dmg output are required" >&2; exit 1; }
[[ ! -e "$2" ]] || { echo "Output already exists: $2" >&2; exit 1; }
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
ditto "$1" "$WORK_DIR/$(basename "$1")"
ln -s /Applications "$WORK_DIR/Applications"
hdiutil create -volname "${3:-Agent Sweep}" -srcfolder "$WORK_DIR" -format UDZO "$2"
