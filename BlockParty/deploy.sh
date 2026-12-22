#!/bin/bash
# Builds, signs and relaunches /Applications/BlockParty.app, and installs the
# daily update LaunchAgent. Personal settings come from local.conf
# (see local.conf.example).
set -euo pipefail
cd "$(dirname "$0")"
if [ -f local.conf ]; then . ./local.conf; fi
APP="/Applications/BlockParty.app"
BUNDLE_ID="${BUNDLE_ID:-com.example.blockparty}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
LABEL="$BUNDLE_ID-daily"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"

swift build -c release --product BlockParty

pkill -x BlockParty 2>/dev/null || true
sleep 1

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/BlockParty "$APP/Contents/MacOS/BlockParty"
cp Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" \
  -c "Set :BPVaultBundleID ${VAULT_BUNDLE_ID:-com.example.vault}" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
SIGN=(--force --options runtime --entitlements Resources/BlockParty.entitlements --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" = "-" ]; then
  echo "WARNING: ad-hoc signed; Vault won't hand over your Spotify Client ID. Set SIGN_IDENTITY in local.conf."
else
  SIGN+=(--timestamp)
fi
codesign "${SIGN[@]}" "$APP"
codesign --verify --strict "$APP"
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [ "${DAILY_UPDATE:-1}" = 1 ]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  sed "s/__LABEL__/$LABEL/" launchd/daily.plist > "$AGENT"
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
else
  rm -f "$AGENT"
fi

open "$APP"
echo "BlockParty deployed"
