#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
PROJECT="$REPO_ROOT/OpenKeyboard.xcodeproj"
SCHEME="OpenKeyboard"

DEVICE_QUERY=""
CLEAN_BUILD=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --device)
      DEVICE_QUERY="${2:-}"
      shift 2
      ;;
    --clean)
      CLEAN_BUILD=1
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--device <udid|name|productType>] [--clean]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

TMP_JSON="$(mktemp -t devicectl-devices.XXXXXX.json)"
trap 'rm -f "$TMP_JSON"' EXIT

xcrun devicectl list devices --json-output "$TMP_JSON" >/dev/null 2>&1

DEVICE_INFO="$(python3 - "$TMP_JSON" "$DEVICE_QUERY" <<'PY'
import json, sys

path, query = sys.argv[1], sys.argv[2].strip().lower()
data = json.load(open(path))
physical = []
for d in data.get("result", {}).get("devices", []):
    hw = d.get("hardwareProperties", {})
    if hw.get("reality") != "physical":
        continue
    conn = d.get("connectionProperties", {})
    props = d.get("deviceProperties", {})
    physical.append({
        "name": props.get("name") or "Unknown",
        "udid": hw.get("udid") or "",
        "productType": hw.get("productType") or "",
        "marketingName": hw.get("marketingName") or "",
        "state": conn.get("tunnelState") or "unknown",
    })

connected = [d for d in physical if d["state"] == "connected"]
reachable = [d for d in physical if d["state"] in ("connected", "disconnected")]

def matches(d, q):
    if not q:
        return True
    haystack = " ".join([d["udid"], d["name"], d["productType"], d["marketingName"]]).lower()
    if q in ("duo", "iphone duo"):
        return "iphone19,4" in haystack or "duo" in haystack
    return q in haystack

candidates = [d for d in connected if matches(d, query)]
if not candidates:
    # `devicectl list devices` often reports paired Wi-Fi devices as `disconnected`
    # until `xcodebuild` / `devicectl device install` wakes the tunnel on demand.
    candidates = [d for d in reachable if matches(d, query)]
if not candidates:
    print("ERROR: No matching connected physical device found.", file=sys.stderr)
    if physical:
        print("Physical devices seen by devicectl:", file=sys.stderr)
        for d in physical:
            print(f"  - {d['name']} ({d['productType']} / {d['udid']}): {d['state']}", file=sys.stderr)
    sys.exit(1)

# Prefer iPhone Duo (iPhone19,4) when multiple devices match and no explicit query was given.
if not query and len(candidates) > 1:
    duo = [d for d in candidates if d["productType"] == "iPhone19,4"]
    if duo:
        candidates = duo

chosen = candidates[0]
print(f"{chosen['udid']}\t{chosen['name']}\t{chosen['productType']}")
PY
)"

IFS=$'\t' read -r UDID DEVICE_NAME PRODUCT_TYPE <<< "$DEVICE_INFO"
echo "Target device: $DEVICE_NAME ($PRODUCT_TYPE, $UDID)"

if [[ -x "$REPO_ROOT/Tools/sync-local-env.sh" ]]; then
  "$REPO_ROOT/Tools/sync-local-env.sh"
elif [[ -f "$REPO_ROOT/Tools/sync-local-env.sh" ]]; then
  bash "$REPO_ROOT/Tools/sync-local-env.sh"
fi

# In git worktrees where local signing edits aren't committed, fall back to the
# DEVELOPMENT_TEAM configured in another worktree (e.g. the primary checkout).
EXTRA_XCODE_ARGS=()
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  EXTRA_XCODE_ARGS+=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM")
elif ! grep -qE 'DEVELOPMENT_TEAM = [A-Z0-9]+;' "$PROJECT/project.pbxproj"; then
  DETECTED_TEAM="$(git -C "$REPO_ROOT" worktree list --porcelain 2>/dev/null | awk '/^worktree / { sub(/^worktree /, ""); print }' | while IFS= read -r wt; do
    pbx="$wt/OpenKeyboard.xcodeproj/project.pbxproj"
    if [[ -f "$pbx" ]]; then
      team="$(sed -nE 's/.*DEVELOPMENT_TEAM = ([A-Z0-9]+);.*/\1/p' "$pbx" | head -n 1)"
      if [[ -n "$team" ]]; then
        printf '%s\n' "$team"
        break
      fi
    fi
  done)"
  if [[ -n "$DETECTED_TEAM" ]]; then
    EXTRA_XCODE_ARGS+=("DEVELOPMENT_TEAM=$DETECTED_TEAM")
  fi
fi

BUILD_SETTINGS="$(xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -destination "id=$UDID" \
  ${EXTRA_XCODE_ARGS[@]+"${EXTRA_XCODE_ARGS[@]}"} \
  -showBuildSettings 2>/dev/null)"

BUILT_PRODUCTS_DIR="$(printf '%s\n' "$BUILD_SETTINGS" | awk -F ' = ' '$1 ~ /BUILT_PRODUCTS_DIR$/ { print $2; exit }')"
FULL_PRODUCT_NAME="$(printf '%s\n' "$BUILD_SETTINGS" | awk -F ' = ' '$1 ~ /FULL_PRODUCT_NAME$/ { print $2; exit }')"

if [[ -z "$BUILT_PRODUCTS_DIR" || -z "$FULL_PRODUCT_NAME" ]]; then
  echo "ERROR: Could not resolve BUILT_PRODUCTS_DIR / FULL_PRODUCT_NAME from xcodebuild." >&2
  exit 1
fi

APP_PATH="$BUILT_PRODUCTS_DIR/$FULL_PRODUCT_NAME"
SOURCE_BUNDLE="$BUILT_PRODUCTS_DIR/KeyboardCore_KeyboardCore.bundle"
EMBEDDED_BUNDLE="$APP_PATH/PlugIns/Keyboard.appex/KeyboardCore_KeyboardCore.bundle"

REQUIRED_FILES=(
  "pinyin.dict"
  "en.txt"
  "en_lm.bin"
  "Emoji/catalog.json"
  "Emoji/keywords-en.json"
  "Emoji/keywords-zh-Hans.json"
)
REQUIRED_DIRS=(
  "KeySounds"
)

resources_ready() {
  local rel src dst
  for rel in "${REQUIRED_FILES[@]}"; do
    src="$SOURCE_BUNDLE/$rel"
    dst="$EMBEDDED_BUNDLE/$rel"
    if [[ ! -f "$dst" ]]; then
      return 1
    fi
    if [[ -f "$src" ]] && ! cmp -s "$src" "$dst"; then
      return 1
    fi
  done
  for rel in "${REQUIRED_DIRS[@]}"; do
    dst="$EMBEDDED_BUNDLE/$rel"
    if [[ ! -d "$dst" ]] || [[ -z "$(ls -A "$dst" 2>/dev/null)" ]]; then
      return 1
    fi
  done
  return 0
}

run_build() {
  local actions=("$@")
  echo "Running: xcodebuild ${actions[*]} ($SCHEME -> $UDID)"
  xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "id=$UDID" \
    ${EXTRA_XCODE_ARGS[@]+"${EXTRA_XCODE_ARGS[@]}"} \
    -allowProvisioningUpdates \
    "${actions[@]}"
}

if [[ "$CLEAN_BUILD" -eq 1 ]]; then
  run_build clean build
else
  run_build build
  if ! resources_ready; then
    echo "Detected missing or stale KeyboardCore resources inside Keyboard.appex; re-running clean build..."
    run_build clean build
  fi
fi

for rel in "${REQUIRED_FILES[@]}"; do
  if [[ ! -f "$EMBEDDED_BUNDLE/$rel" ]]; then
    echo "ERROR: Required KeyboardCore resource is still missing at $EMBEDDED_BUNDLE/$rel" >&2
    exit 1
  fi
done
for rel in "${REQUIRED_DIRS[@]}"; do
  if [[ ! -d "$EMBEDDED_BUNDLE/$rel" ]] || [[ -z "$(ls -A "$EMBEDDED_BUNDLE/$rel" 2>/dev/null)" ]]; then
    echo "ERROR: Required KeyboardCore resource directory is missing or empty at $EMBEDDED_BUNDLE/$rel" >&2
    exit 1
  fi
done

DICT_SIZE="$(ls -lh "$EMBEDDED_BUNDLE/pinyin.dict" | awk '{print $5}')"
LM_SIZE="$(ls -lh "$EMBEDDED_BUNDLE/en_lm.bin" | awk '{print $5}')"
echo "Verified Keyboard.appex bundle includes pinyin.dict ($DICT_SIZE), en_lm.bin ($LM_SIZE), en.txt, Emoji data, and KeySounds"

echo "Installing $APP_PATH onto $DEVICE_NAME ($UDID)..."
xcrun devicectl device install app --device "$UDID" "$APP_PATH"
echo "Done."
