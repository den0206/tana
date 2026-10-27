#!/bin/bash
# Apply the listing in appstore/ to App Store Connect for version X.Y.Z, or --pull it back into appstore/.
# Screenshots, App Privacy, pricing and review submission stay in App Store Connect.
#
#   bash scripts/appstore-metadata.sh [X.Y.Z]          # appstore/ -> App Store Connect
#   bash scripts/appstore-metadata.sh --pull [X.Y.Z]   # App Store Connect -> appstore/ (read only)
# Without X.Y.Z, the version being edited is used (--pull falls back to the newest).
# Give X.Y.Z to rename the editable version, such as the "1.0" a new app starts with.
#
# ASC_KEY_ID / ASC_ISSUER_ID come from the environment or .secret (KEY=value); ASC_KEY_P8 is the
# .p8 path (or ASC_KEY_P8_BASE64 from the environment or .secret); otherwise the .p8 is
# found in ~/.appstoreconnect/private_keys or ~/Downloads.
# Optional App Review contact in .secret: REVIEW_FIRST_NAME, REVIEW_LAST_NAME, REVIEW_PHONE, REVIEW_EMAIL.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/appstore"
PULL=false
if [[ "${1:-}" == --pull ]]; then PULL=true; shift; fi
VERSION="${1:-}"
[[ -z "$VERSION" || "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: appstore-metadata.sh [--pull] [X.Y.Z]" >&2; exit 2; }
LOCALES=()
for d in "$DIR"/*/; do LOCALES+=("$(basename "$d")"); done

# Check limits before changing anything.
$PULL || for locale in "${LOCALES[@]}"; do
  python3 - "$DIR/$locale" <<'PY'
import pathlib, sys
d = pathlib.Path(sys.argv[1])
limits = {'name.txt': 30, 'subtitle.txt': 30, 'promotional_text.txt': 170, 'description.txt': 4000, 'whats_new.txt': 4000}
for name, limit in limits.items():
    if (d / name).exists() and len((d / name).read_text().strip()) > limit:
        raise SystemExit(f'{d.name}/{name} exceeds {limit} characters')
if len((d / 'keywords.txt').read_text().strip().encode()) > 100:
    raise SystemExit(f'{d.name}/keywords.txt exceeds 100 bytes')
PY
done

# Values may be quoted, as in the Xkeys CI env file.
secret() { [[ -f "$ROOT/.secret" ]] && grep -m1 "^$1=" "$ROOT/.secret" | cut -d= -f2- | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\\(.*\\)'\$/\\1/" || true; }
ASC_KEY_ID="${ASC_KEY_ID:-$(secret ASC_KEY_ID)}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-$(secret ASC_ISSUER_ID)}"
ASC_KEY_P8_BASE64="${ASC_KEY_P8_BASE64:-$(secret ASC_KEY_P8_BASE64)}"
if [[ -z "${ASC_KEY_P8:-}" && -n "${ASC_KEY_P8_BASE64:-}" ]]; then
  ASC_KEY_P8="$(mktemp)"
  trap 'rm -f "$ASC_KEY_P8"' EXIT
  printf '%s' "$ASC_KEY_P8_BASE64" | base64 --decode > "$ASC_KEY_P8"
fi
ASC_KEY_P8="${ASC_KEY_P8:-$(find "$HOME/.appstoreconnect/private_keys" "$HOME/Downloads" -maxdepth 3 -name "AuthKey_$ASC_KEY_ID.p8" 2>/dev/null | head -1 || true)}"
[[ -n "$ASC_KEY_ID" && -n "$ASC_ISSUER_ID" && -f "$ASC_KEY_P8" ]] \
  || { echo "Set ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (path to AuthKey_<id>.p8)." >&2; exit 2; }
# ponytail: one token per run (valid 20 min); refresh per call if this ever runs longer.
TOKEN="$(python3 "$ROOT/scripts/asc-token.py" "$ASC_KEY_ID" "$ASC_ISSUER_ID" "$ASC_KEY_P8")"

asc() {
  local args=(--fail-with-body --silent --show-error -X "$1" -H "Authorization: Bearer $TOKEN")
  [[ -z "${3:-}" ]] || args+=(-H "Content-Type: application/json" -d "$3")
  local body
  body="$(curl "${args[@]}" "https://api.appstoreconnect.apple.com/v1$2")" || { echo "$1 $2: $body" >&2; return 1; }
  printf '%s\n' "$body"
}
text() { jq -Rs 'rtrimstr("\n")' < "$1"; }

# PATCH an existing resource, or POST a new one under its parent. A new localization also needs its locale.
upsert() {
  local type="$1" id="$2" attributes="$3" parent="$4" parent_id="$5" locale="${6:-}"
  if [[ -n "$id" ]]; then
    asc PATCH "/$type/$id" "$(jq -n --arg t "$type" --arg id "$id" --argjson a "$attributes" \
      '{data: {type: $t, id: $id, attributes: $a}}')" >/dev/null
  else
    asc POST "/$type" "$(jq -n --arg t "$type" --argjson a "$attributes" --arg p "$parent" --arg pid "$parent_id" --arg l "$locale" \
      '{data: {type: $t, attributes: ($a + (if $l == "" then {} else {locale: $l} end)),
        relationships: {($p): {data: {type: ($p + "s"), id: $pid}}}}}')" >/dev/null
  fi
}

APP_ID="$(asc GET "/apps?filter%5BbundleId%5D=com.den0206.tana" | jq -r '.data[0].id // empty')"
[[ -n "$APP_ID" ]] || { echo "No App Store Connect app for com.den0206.tana" >&2; exit 1; }

APP_INFO_ID="$(asc GET "/apps/$APP_ID/appInfos" | jq -r '[.data[] | select((.attributes.state // .attributes.appStoreState)
  | IN("READY_FOR_DISTRIBUTION", "READY_FOR_SALE") | not) | .id][0] // empty')"
[[ -n "$APP_INFO_ID" ]] || { echo "No editable app information" >&2; exit 1; }
VERSIONS="$(asc GET "/apps/$APP_ID/appStoreVersions?filter%5Bplatform%5D=MAC_OS&limit=200")"
EDITABLE_ID="$(jq -r '[.data[] | select(.attributes.appStoreState | IN("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED",
  "REJECTED", "METADATA_REJECTED", "INVALID_BINARY")) | .id][0] // empty' <<<"$VERSIONS")"
if [[ -n "$VERSION" ]]; then
  VERSION_ID="$(jq -r --arg v "$VERSION" '[.data[] | select(.attributes.versionString == $v) | .id][0] // empty' <<<"$VERSIONS")"
else
  VERSION_ID="$EDITABLE_ID"
  $PULL && VERSION_ID="${VERSION_ID:-$(jq -r '.data | max_by(.attributes.createdDate) | .id // empty' <<<"$VERSIONS")}"
  [[ -n "$VERSION_ID" ]] || { echo "No version being edited; give X.Y.Z" >&2; exit 1; }
  VERSION="$(jq -r --arg id "$VERSION_ID" '.data[] | select(.id == $id) | .attributes.versionString' <<<"$VERSIONS")"
fi

if $PULL; then
  [[ -n "$VERSION_ID" ]] || { echo "No App Store version $VERSION" >&2; exit 1; }
  save() { jq -r "$2 // \"\"" <<<"$3" > "$1"; }
  INFO="$(asc GET "/appInfos/$APP_INFO_ID?include=primaryCategory,secondaryCategory")"
  save "$DIR/primary_category.txt" .data.relationships.primaryCategory.data.id "$INFO"
  save "$DIR/secondary_category.txt" .data.relationships.secondaryCategory.data.id "$INFO"
  asc GET "/appInfos/$APP_INFO_ID/ageRatingDeclaration" | jq --sort-keys '.data.attributes | del(.ageRatingOverride) | with_entries(select(.value != null))' \
    > "$DIR/age_rating.json"
  save "$DIR/copyright.txt" .data.attributes.copyright "$(asc GET "/appStoreVersions/$VERSION_ID")"
  save "$DIR/review_notes.txt" .data.attributes.notes "$(asc GET "/appStoreVersions/$VERSION_ID/appStoreReviewDetail")"
  while read -r item; do
    d="$DIR/$(jq -r .attributes.locale <<<"$item")"; mkdir -p "$d"
    save "$d/name.txt" .attributes.name "$item"
    save "$d/subtitle.txt" .attributes.subtitle "$item"
    save "$d/privacy_url.txt" .attributes.privacyPolicyUrl "$item"
  done < <(asc GET "/appInfos/$APP_INFO_ID/appInfoLocalizations" | jq -c '.data[]')
  while read -r item; do
    d="$DIR/$(jq -r .attributes.locale <<<"$item")"; mkdir -p "$d"
    save "$d/description.txt" .attributes.description "$item"
    save "$d/keywords.txt" .attributes.keywords "$item"
    save "$d/promotional_text.txt" .attributes.promotionalText "$item"
    save "$d/marketing_url.txt" .attributes.marketingUrl "$item"
    save "$d/support_url.txt" .attributes.supportUrl "$item"
    save "$d/whats_new.txt" .attributes.whatsNew "$item"
    echo "pulled [$(basename "$d")]"
  done < <(asc GET "/appStoreVersions/$VERSION_ID/appStoreVersionLocalizations" | jq -c '.data[]')
  echo "Pulled $VERSION into appstore/. Review with git diff."
  exit 0
fi

# App information: categories, content rights, age rating, and name / subtitle / privacy policy per locale.
asc PATCH "/appInfos/$APP_INFO_ID" "$(jq -n --arg id "$APP_INFO_ID" --argjson p "$(text "$DIR/primary_category.txt")" \
  --argjson s "$(text "$DIR/secondary_category.txt")" '{data: {type: "appInfos", id: $id, relationships: {
  primaryCategory: {data: {type: "appCategories", id: $p}},
  secondaryCategory: {data: (if $s == "" then null else {type: "appCategories", id: $s} end)}}}}')" >/dev/null
asc PATCH "/apps/$APP_ID" "$(jq -n --arg id "$APP_ID" \
  '{data: {type: "apps", id: $id, attributes: {contentRightsDeclaration: "DOES_NOT_USE_THIRD_PARTY_CONTENT"}}}')" >/dev/null
AGE_RATING_ID="$(asc GET "/appInfos/$APP_INFO_ID/ageRatingDeclaration" | jq -r .data.id)"
asc PATCH "/ageRatingDeclarations/$AGE_RATING_ID" "$(jq --arg id "$AGE_RATING_ID" \
  '{data: {type: "ageRatingDeclarations", id: $id, attributes: .}}' "$DIR/age_rating.json")" >/dev/null
echo "age rating"
INFO_LOCALIZATIONS="$(asc GET "/appInfos/$APP_INFO_ID/appInfoLocalizations")"
for locale in "${LOCALES[@]}"; do
  d="$DIR/$locale"
  id="$(jq -r --arg l "$locale" '.data[] | select(.attributes.locale == $l) | .id' <<<"$INFO_LOCALIZATIONS")"
  upsert appInfoLocalizations "$id" "$(jq -n --argjson n "$(text "$d/name.txt")" --argjson s "$(text "$d/subtitle.txt")" \
    --argjson p "$(text "$d/privacy_url.txt")" '{name: $n, subtitle: $s, privacyPolicyUrl: $p}')" appInfo "$APP_INFO_ID" "$locale"
  echo "app information [$locale]"
done

# Version: reuse X.Y.Z, or renumber the one editable version (a new app starts with "1.0").
if [[ -z "$VERSION_ID" ]]; then
  VERSION_ID="$EDITABLE_ID"
  [[ -n "$VERSION_ID" ]] || { echo "No editable App Store version; create $VERSION in App Store Connect" >&2; exit 1; }
  asc PATCH "/appStoreVersions/$VERSION_ID" "$(jq -n --arg id "$VERSION_ID" --arg v "$VERSION" \
    '{data: {type: "appStoreVersions", id: $id, attributes: {versionString: $v}}}')" >/dev/null
fi
asc PATCH "/appStoreVersions/$VERSION_ID" "$(jq -n --arg id "$VERSION_ID" --argjson c "$(text "$DIR/copyright.txt")" \
  '{data: {type: "appStoreVersions", id: $id, attributes: {copyright: $c}}}')" >/dev/null
echo "version $VERSION"

VERSION_LOCALIZATIONS="$(asc GET "/appStoreVersions/$VERSION_ID/appStoreVersionLocalizations")"
for locale in "${LOCALES[@]}"; do
  d="$DIR/$locale"
  id="$(jq -r --arg l "$locale" '.data[] | select(.attributes.locale == $l) | .id' <<<"$VERSION_LOCALIZATIONS")"
  upsert appStoreVersionLocalizations "$id" "$(jq -n --argjson d "$(text "$d/description.txt")" \
    --argjson k "$(text "$d/keywords.txt")" --argjson p "$(text "$d/promotional_text.txt")" \
    --argjson m "$(text "$d/marketing_url.txt")" --argjson s "$(text "$d/support_url.txt")" \
    --argjson w "$([[ -s "$d/whats_new.txt" ]] && text "$d/whats_new.txt" || echo null)" \
    '{description: $d, keywords: $k, promotionalText: $p, marketingUrl: $m, supportUrl: $s}
      + if $w then {whatsNew: $w} else {} end')" appStoreVersion "$VERSION_ID" "$locale"
  echo "version text [$locale]"
done

# App Review information. An update must resend the contact, so keep the saved one unless .secret sets it.
REVIEW="$(curl --silent -H "Authorization: Bearer $TOKEN" \
  "https://api.appstoreconnect.apple.com/v1/appStoreVersions/$VERSION_ID/appStoreReviewDetail")"
REVIEW_ID="$(jq -r '.data.id // empty' <<<"$REVIEW")"
REVIEW_ATTRIBUTES="$(jq -n --argjson saved "$(jq '.data.attributes // {}' <<<"$REVIEW")" --argjson n "$(text "$DIR/review_notes.txt")" \
  --arg f "$(secret REVIEW_FIRST_NAME)" --arg l "$(secret REVIEW_LAST_NAME)" --arg p "$(secret REVIEW_PHONE)" --arg e "$(secret REVIEW_EMAIL)" \
  '($saved | {contactFirstName, contactLastName, contactPhone, contactEmail})
   + ({contactFirstName: $f, contactLastName: $l, contactPhone: $p, contactEmail: $e} | with_entries(select(.value != "")))
   | with_entries(select(.value != null and .value != "")) + {notes: $n, demoAccountRequired: false}')"
if [[ -n "$REVIEW_ID" ]] && [[ "$(jq 'length' <<<"$REVIEW_ATTRIBUTES")" -lt 6 ]]; then
  echo "App Review contact missing: enter it in App Store Connect, or set REVIEW_FIRST_NAME, REVIEW_LAST_NAME," >&2
  echo "REVIEW_PHONE (+81 ...) and REVIEW_EMAIL in .secret, then run again." >&2
  exit 1
fi
upsert appStoreReviewDetails "$REVIEW_ID" "$REVIEW_ATTRIBUTES" appStoreVersion "$VERSION_ID"
echo "App Review information"
echo "Done. Set screenshots, App Privacy, pricing and availability in App Store Connect, then submit."
