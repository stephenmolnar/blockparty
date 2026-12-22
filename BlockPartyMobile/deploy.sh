#!/bin/bash
# Build + install + launch BlockPartyMobile on the connected iPhone.
# No secrets are handed over: users bring their own Last.fm / Spotify keys,
# entered in the app and stored in the iPhone Keychain.
#
#   ./deploy.sh            device build + install + launch
#   ./deploy.sh --sim      simulator (iPhone 17 Pro)
#
# Personal settings come from local.conf (see local.conf.example).
set -euo pipefail
cd "$(dirname "$0")"
if [ -f local.conf ]; then . ./local.conf; fi

SCHEME="BlockPartyMobile"
BUNDLE_ID="${BUNDLE_ID:-com.example.blockpartymobile}"
SOCIAL_API="${SOCIAL_API:-}"
SETTINGS=(PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" BP_SOCIAL_API="$SOCIAL_API")
# Profiles use Sign in with Apple, which needs the entitlement.
if [ -n "$SOCIAL_API" ]; then SETTINGS+=(CODE_SIGN_ENTITLEMENTS=BlockPartyMobile.entitlements); fi
DD="build/DerivedData"

if [ "${1:-}" = "--sim" ]; then
  SIM=$(xcrun simctl list devices available | awk -F'[()]' '/iPhone 17 Pro \(/{print $2; exit}')
  [ -n "$SIM" ] || { echo "ERROR: no iPhone 17 Pro simulator"; exit 1; }
  xcrun simctl boot "$SIM" 2>/dev/null || true
  echo "==> Building for simulator $SIM..."
  xcodebuild -project "$SCHEME.xcodeproj" -scheme "$SCHEME" -configuration Debug \
    -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath build/SimDD "${SETTINGS[@]}" build \
    >/tmp/blockpartymobile-sim-build.log 2>&1 || { echo "ERROR: Build failed. Tail:"; tail -30 /tmp/blockpartymobile-sim-build.log; exit 1; }
  xcrun simctl install "$SIM" "build/SimDD/Build/Products/Debug-iphonesimulator/$SCHEME.app"
  xcrun simctl launch --terminate-running-process "$SIM" "$BUNDLE_ID"
  echo "Installed + launched $SCHEME on simulator $SIM"
  exit 0
fi

[ -n "${DEVELOPMENT_TEAM:-}" ] || { echo "Set DEVELOPMENT_TEAM in local.conf (copy local.conf.example)"; exit 1; }
SETTINGS+=(DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM")

echo "==> Discovering a connected iPhone..."
TMP=$(mktemp)
xcrun devicectl list devices --json-output "$TMP" >/dev/null 2>&1 || true
DEV=$(python3 - "$TMP" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1]))
except Exception:
    print(""); sys.exit()
best=""
for x in d.get("result",{}).get("devices",[]):
    props=x.get("deviceProperties",{})
    conn=x.get("connectionProperties",{})
    name=props.get("name","")
    if "iphone" in name.lower() or x.get("hardwareProperties",{}).get("deviceType")=="iPhone":
        if x.get("hardwareProperties",{}).get("reality")=="virtual":
            continue
        if conn.get("tunnelState") in ("connected","available") or conn.get("pairingState")=="paired":
            best=x.get("identifier","")
            break
print(best)
PY
)
rm -f "$TMP"
if [ -z "$DEV" ]; then
  echo "ERROR: No paired/connected iPhone found."
  xcrun devicectl list devices 2>/dev/null | grep -iE "iphone|ipad" || true
  exit 1
fi
echo "    device: $DEV"

# App Store Connect API key: lets -allowProvisioningUpdates register the
# bundle id and mint a profile headlessly (no Xcode account sign-in).
AUTH=()
ASC_JSON="$HOME/.appstoreconnect/asc_api.json"
KEY_P8=$(ls "$HOME"/.appstoreconnect/private_keys/AuthKey_*.p8 2>/dev/null | head -1 || true)
if [ -f "$ASC_JSON" ] && [ -n "$KEY_P8" ]; then
  KEYID=$(python3 -c "import json;print(json.load(open('$ASC_JSON'))['keyId'])")
  ISSUER=$(python3 -c "import json;print(json.load(open('$ASC_JSON'))['issuerId'])")
  AUTH=(-authenticationKeyPath "$KEY_P8" -authenticationKeyID "$KEYID" -authenticationKeyIssuerID "$ISSUER")
fi

echo "==> Building for device (Debug, automatic signing)..."
xcodebuild -project "$SCHEME.xcodeproj" -scheme "$SCHEME" \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath "$DD" -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} "${SETTINGS[@]}" build \
  >/tmp/blockpartymobile-build.log 2>&1 || { echo "ERROR: Build failed. Tail:"; tail -30 /tmp/blockpartymobile-build.log; exit 1; }

APP="$DD/Build/Products/Debug-iphoneos/$SCHEME.app"
[ -d "$APP" ] || { echo "ERROR: Built .app not found at $APP"; exit 1; }

echo "==> Installing on device..."
xcrun devicectl device install app --device "$DEV" "$APP" >/tmp/blockpartymobile-install.log 2>&1 \
  || { echo "ERROR: Install failed. Tail:"; tail -20 /tmp/blockpartymobile-install.log; exit 1; }

echo "==> Launching..."
xcrun devicectl device process launch --device "$DEV" --terminate-existing \
  "$BUNDLE_ID" >/tmp/blockpartymobile-launch.log 2>&1 \
  || { echo "ERROR: Installed but launch failed. Tail:"; tail -10 /tmp/blockpartymobile-launch.log; exit 1; }

echo
echo "Installed + launched $SCHEME on device $DEV"
echo "   $(date '+%Y-%m-%d %H:%M:%S')  ($APP)"
