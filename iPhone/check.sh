#!/bin/bash
# Looks if everything Hell NO gets from YouTube still works: songs, ads, search, suggestions, covers.
#   ./check.sh          the renewal job (renew.sh) runs this too
# It runs the real app, without sound or a window, in an iPhone simulator of its own on this Mac.
# Ends with 0: all fine, 1: something from YouTube is broken, 2: the check couldn't run, 3: no internet.
set -uo pipefail
cd "$(dirname "$0")" || exit 2
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(ls -d /Applications/Xcode*.app 2>/dev/null | head -1)/Contents/Developer}"
WORK="$HOME/Library/Application Support/Hell NO/check"; NAME="Hell NO check"; APP=com.harshith.hellnocheck
mkdir -p "$WORK"
stop() { echo "$2"; exit "$1"; }
limit() { local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }

curl -s -m 10 -o /dev/null https://www.apple.com/library/test/success.html || stop 3 "no internet"
command -v xcodegen >/dev/null || stop 2 "xcodegen is missing"
mkdir "$WORK/busy" 2>/dev/null || { [ -n "$(find "$WORK/busy" -maxdepth 0 -mmin -20)" ] && stop 2 "another check is running"; }
DEVICE=""
trap '[ -z "$DEVICE" ] || xcrun simctl shutdown "$DEVICE" 2>/dev/null; rmdir "$WORK/busy" 2>/dev/null' EXIT

# Build only when the app's code or Xcode has changed.
SUM=$( (cat App/*.swift ../Sources/{shared,taste,voice}.swift page.js ./*.json project.yml; xcodebuild -version) 2>/dev/null | shasum | cut -d' ' -f1)
BUILT="$WORK/build/Build/Products/Debug-iphonesimulator/AdFreePlayer.app"
if [ "$(cat "$WORK/sum" 2>/dev/null)" != "$SUM" ] || [ ! -d "$BUILT" ]; then
  mkdir -p "$WORK/code"; rsync -a --delete --exclude '*.xcodeproj' ../iPhone ../Sources "$WORK/code/"
  (cd "$WORK/code/iPhone" && ADFREE_BUNDLE=$APP ADFREE_TEAM="" xcodegen -q &&
    limit 600 xcodebuild -project AdFreePlayer.xcodeproj -scheme AdFreePlayer -sdk iphonesimulator -derivedDataPath "$WORK/build" build CODE_SIGNING_ALLOWED=NO) > "$WORK/build.log" 2>&1 \
    || stop 2 "the app couldn't be built for the check, see $WORK/build.log"
  echo "$SUM" > "$WORK/sum"
fi

DEVICE=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next((d["udid"] for l in json.load(sys.stdin)["devices"].values() for d in l if d["name"]==sys.argv[1]),""))' "$NAME")
if [ -z "$DEVICE" ]; then
  # The newest iPhone kind that this Xcode can run.
  for t in $(xcrun simctl list devicetypes | sed -n 's/^iPhone.*(\(com\.apple[^)]*\))$/\1/p' | tail -r); do DEVICE=$(xcrun simctl create "$NAME" "$t" 2>/dev/null) && break; DEVICE=""; done
  [ -n "$DEVICE" ] || stop 2 "no iPhone simulator, open Xcode once"
fi
xcrun simctl boot "$DEVICE" 2>/dev/null
limit 240 xcrun simctl bootstatus "$DEVICE" >/dev/null 2>&1 || stop 2 "the iPhone simulator didn't start"
xcrun simctl install "$DEVICE" "$BUILT" || stop 2 "the app couldn't be put in the simulator"
LOG="$(xcrun simctl get_app_container "$DEVICE" $APP data)/Library/Caches/player.log"

try() {
  local i
  rm -f "$LOG"
  xcrun simctl launch --terminate-running-process "$DEVICE" $APP -healthcheck ${CHECK_BREAK:+-break "$CHECK_BREAK"} >/dev/null || return 2
  for i in $(seq 240); do
    grep -q "HEALTH done" "$LOG" 2>/dev/null && break
    sleep 1
  done
  xcrun simctl terminate "$DEVICE" $APP 2>/dev/null
  sed -n 's/^.* HEALTH //p' "$LOG" | grep -E '^(ok|FAIL|limited) ' > "$1"
  grep -q "HEALTH done" "$LOG" || { [ -s "$1" ] && echo "FAIL whole app: it stopped or hung during the check" >> "$1" || return 2; }
}
try "$WORK/first.txt" || stop 2 "the app didn't start in the simulator"
RESULT="$WORK/first.txt"
# Things can fail for a moment. Only what fails twice counts.
if grep -qvE '^ok ' "$WORK/first.txt"; then
  sleep "${CHECK_WAIT:-45}"
  if try "$WORK/second.txt"; then RESULT="$WORK/second.txt"; fi
fi
cat "$RESULT"
BAD=$(grep '^FAIL ' "$RESULT" | sed -E 's/^FAIL ([^:]*):.*/\1/' | while read -r w; do grep -q "^FAIL $w:" "$WORK/first.txt" && echo "$w"; done | paste -sd, - | sed 's/,/, /g')
if [ -n "$BAD" ]; then echo "broken: $BAD"; exit 1; fi
if grep -q '^limited ' "$WORK/first.txt" && grep -q '^limited ' "$RESULT"; then echo "broken: search (YouTube is limiting it for now)"; exit 1; fi
echo "all fine"
