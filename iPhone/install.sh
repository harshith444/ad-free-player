#!/bin/bash
# Builds the iPhone app and puts it on your iPhone.
#   ./install.sh
# Needs: Xcode signed in with your Apple account (Xcode > Settings > Accounts), Developer Mode on in the
# iPhone's Settings > Privacy & Security, and the iPhone unlocked, by cable or on the same Wi-Fi.
# With a free Apple account the app stops opening after 7 days: run this again to renew it, or let
# ./renew.sh setup do that for you. Paid accounts get a year.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(ls -d /Applications/Xcode*.app 2>/dev/null | head -1)/Contents/Developer}"
stop() { echo "$1" >&2; exit 1; }
[ -d "$DEVELOPER_DIR" ] || stop "Install Xcode from the App Store first."
command -v xcodegen >/dev/null || stop "Install xcodegen first:  brew install xcodegen"

# A paid team comes before a free one.
if [ -z "${ADFREE_TEAM:-}" ]; then
  ADFREE_TEAM=$(defaults export com.apple.dt.Xcode - | python3 -c '
import plistlib,sys
t=[x for l in plistlib.loads(sys.stdin.buffer.read()).get("IDEProvisioningTeamByIdentifier",{}).values() for x in l]
t.sort(key=lambda x: x.get("isFreeProvisioningTeam",False)); print(t[0]["teamID"] if t else "")')
fi
[ -n "$ADFREE_TEAM" ] || stop "Sign in to Xcode first: Xcode > Settings > Accounts."
# Every Apple account needs its own app id.
export ADFREE_TEAM ADFREE_BUNDLE="${ADFREE_BUNDLE:-com.adfreeplayer.$(echo "$ADFREE_TEAM" | tr A-Z a-z)}"

LIST=$(mktemp); xcrun devicectl list devices --json-output "$LIST" >/dev/null 2>&1 || true
DEVICE="${DEVICE:-$(python3 -c '
import json,sys
d=[x for x in json.load(open(sys.argv[1]))["result"]["devices"] if x["hardwareProperties"].get("deviceType")=="iPhone" and x["hardwareProperties"].get("reality")!="simulated" and x["connectionProperties"].get("pairingState")=="paired"]
print(d[0]["hardwareProperties"]["udid"] if d else "")' "$LIST")}"
[ -n "$DEVICE" ] || stop "No iPhone found. Connect it with a cable, unlock it and tap Trust."

# macOS can stop Xcode's tools from reading these folders, so build from a copy somewhere else.
case "$PWD" in "$HOME/Desktop/"*|"$HOME/Documents/"*|"$HOME/Downloads/"*)
  WORK="$HOME/Library/Caches/Hell NO/build"; mkdir -p "$WORK"
  rsync -a --delete ../iPhone ../Sources "$WORK/"; cd "$WORK/iPhone" ;;
esac
echo "1/2 Building"
xcodegen -q
LOG=../build/ios-device.log; mkdir -p ../build
make_app() { xcodebuild -project AdFreePlayer.xcodeproj -scheme AdFreePlayer -configuration "${CONFIG:-Release}" -destination "generic/platform=iOS" \
  -derivedDataPath ../build/ios-device "$@" build > "$LOG" 2>&1; }
# Xcode keeps using Apple's 7-day pass until it runs out. Put it aside, so that Xcode gets one with a full 7 days.
PASSES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"; ASIDE=$(mktemp -d)
put_back() { find "$ASIDE" -name '*.mobileprovision' -exec mv {} "$PASSES/" \;; }
trap put_back EXIT
for f in "$PASSES"/*.mobileprovision; do
  [ -e "$f" ] || continue
  if [ "$(security cms -D -i "$f" 2>/dev/null | plutil -extract Entitlements.application-identifier raw - 2>/dev/null)" = "$ADFREE_TEAM.$ADFREE_BUNDLE" ]; then mv "$f" "$ASIDE/"; fi
done
if make_app -allowProvisioningUpdates; then find "$ASIDE" -name '*.mobileprovision' -delete
else
  WHY=$(grep -m1 "error:" "$LOG" | sed -E 's/.*error: //; s/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+/<your Apple account>/g') || true
  # The old pass may still have days left.
  put_back
  make_app || { echo "$WHY" >&2; stop "Build failed. Details: $(cd .. && pwd)/build/ios-device.log"; }
  echo "No new pass from Apple, using the old one: $WHY" >&2
fi
APP="../build/ios-device/Build/Products/${CONFIG:-Release}-iphoneos/AdFreePlayer.app"
ENDS=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null | plutil -extract ExpirationDate raw -)
# For the renewal job: installing only helps when Apple gave more days.
if [ -n "${RENEW_FROM:-}" ] && [ "$ENDS" = "$RENEW_FROM" ]; then stop "Apple gave no new days. Sign in again in Xcode > Settings > Accounts."; fi
echo "2/2 Installing"
xcrun devicectl device install app --device "$DEVICE" "$APP" >> "$LOG" 2>&1 || { tail -4 "$LOG" >&2; stop "Couldn't reach the iPhone. Unlock it and try again."; }
# The renewal job (renew.sh) keeps its own copy of the app's code: bring it up to date.
KEEP="$HOME/Library/Application Support/Hell NO/renew"
if [ -d "$KEEP" ]; then
  echo "$ENDS" > "$KEEP/ends"; echo "$DEVICE" > "$KEEP/phone"; echo "$ADFREE_BUNDLE" > "$KEEP/app"
  if [ "$PWD" != "$KEEP/source/iPhone" ]; then ./renew.sh copy; fi
fi
echo "Done. Open \"Hell NO\" on your iPhone. It works until $ENDS"
