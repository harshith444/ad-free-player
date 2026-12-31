#!/bin/bash
# Keeps Hell NO alive on the iPhone with a free Apple account, which only allows 7 days at a time.
#   ./renew.sh setup    4 times a day: renew once a day, and check that YouTube still works with the app
#   ./renew.sh remove   stop doing that
#   ./renew.sh backup   copy playlists, listening history and settings from the iPhone to this Mac
#   ./renew.sh status   show how long the app still works
#   renew.sh run        what the job does
set -u
NAME=com.harshith.hellno.renew
KEEP="$HOME/Library/Application Support/Hell NO/renew"   # outside Desktop: background jobs may not read that
AGENT="$HOME/Library/LaunchAgents/$NAME.plist"; LOG="$KEEP/renew.log"
HERE="$(cd "$(dirname "$0")" && pwd)"
EVERY=144   # renew when this many hours or less of the 168 are left: once a day
NEAR="Unlock your iPhone near this Mac, on the same Wi-Fi. It tries again in a few hours."
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
say() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$LOG"; }
ALERT="Hell NO on iPhone"
tell() { "$HOME/Library/Application Support/Switchboard/notify" "$@" 2>/dev/null; }
left() { local e; e=$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$(cat "$KEEP/ends" 2>/dev/null)" +%s 2>/dev/null) || e=0; echo $(( (e - $(date +%s)) / 3600 )); }   # hours

phone() { xcrun devicectl device "$@" --device "$(cat "$KEEP/phone")" 2>&1; }
from_phone() { phone copy from --domain-type appDataContainer --domain-identifier "$(cat "$KEEP/app")" --source "$1" --destination "$2" >/dev/null; }
# A new install keeps the app's data. This copy is for the day something goes wrong. The last 10 are kept.
backup() {
  local to; to="$KEEP/backup/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$to"
  if from_phone "Library/Preferences" "$to/Preferences" && from_phone "Library/Application Support/Ad free player" "$to/Ad free player" && [ -n "$(find "$to" -name '*.plist' -size +0)" ]; then
    ls -d "$KEEP"/backup/*/ | sort -r | tail -n +11 | while read -r old; do rm -rf "$old"; done
  else rm -rf "$to"; return 1; fi
}
# Installing would stop the music.
playing() {
  phone info processes | grep -q "AdFreePlayer.app/" || return 1
  local f; f=$(mktemp -d)/log; from_phone "Library/Caches/player.log" "$f" || return 1
  grep -E " (playing|paused|start|resumed)( |$)" "$f" | tail -1 | grep -qvE " paused( |$)"
}

case "${1:-}" in
  copy)
    cd "$(dirname "$0")/.." || exit 1
    mkdir -p "$KEEP/source"
    for d in iPhone Sources; do rm -rf "$KEEP/source/$d"; cp -R "$d" "$KEEP/source/$d"; done ;;
  setup)
    mkdir -p "$KEEP"; "$0" copy || exit 1
    TIMES=$(for h in 9 13 18 22; do echo "<dict><key>Hour</key><integer>$h</integer><key>Minute</key><integer>40</integer></dict>"; done)
    cat > "$AGENT" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$NAME</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$KEEP/source/iPhone/renew.sh</string><string>run</string></array>
  <key>StartCalendarInterval</key><array>$TIMES</array>
  <key>ProcessType</key><string>Background</string>
</dict></plist>
P
    plutil -lint -s "$AGENT" || exit 1
    launchctl bootout "gui/$(id -u)/$NAME" 2>/dev/null
    launchctl bootstrap "gui/$(id -u)" "$AGENT" && say "renewal is on" ;;
  remove)
    launchctl bootout "gui/$(id -u)/$NAME" 2>/dev/null; rm -f "$AGENT"; xcrun simctl delete "Hell NO check" 2>/dev/null; say "renewal is off" ;;
  backup) backup && echo "Saved in $(ls -d "$KEEP"/backup/*/ | tail -1)" || { echo "Could not reach the iPhone. Unlock it and try again."; exit 1; } ;;
  status) echo "Works until $(cat "$KEEP/ends" 2>/dev/null || echo "?") ($(( $(left) / 24 )) days left)"; tail -5 "$LOG" 2>/dev/null ;;
  run)
    # 1. Renew. This comes first, whatever the check says later.
    H=$(left); D="$(( H / 24 )) days left"; BAD=0
    if [ "$H" -gt $EVERY ]; then DID="$D"
    elif ! backup; then
      if [ "$H" -gt 72 ]; then DID="iPhone not near, renewing later, $D"; else BAD=1; DID="not renewed: couldn't reach the iPhone, $D"; TIP="$NEAR"; fi
    elif [ "$H" -gt 12 ] && playing; then DID="a song is playing, renewing later, $D"
    else
      BEFORE=$(cat "$KEEP/ends" 2>/dev/null)
      if OUT=$(RENEW_FROM="$BEFORE" "$HERE/install.sh" 2>&1) && [ "$(cat "$KEEP/ends")" != "$BEFORE" ]; then DID="renewed until $(cat "$KEEP/ends")"
      else
        case "$OUT" in *iPhone.*) TIP="$NEAR"; FAR=1 ;; *) TIP="Open Xcode > Settings > Accounts and sign in again."; FAR=0 ;; esac
        if [ $FAR = 1 ] && [ "$H" -gt 72 ]; then DID="iPhone not near, renewing later, $D"
        else BAD=1; DID="not renewed: $(echo "$OUT" | tail -2 | tr '\n' ' ')"; fi
      fi
    fi
    say "$DID"
    # Only a message of its own when time is nearly up.
    if [ $BAD = 1 ] && [ "$(left)" -le 36 ]; then osascript -e "display notification \"$TIP\" with title \"Hell NO needs renewing\""; fi

    # 2. Look if YouTube changed something the app needs. Every step goes in the log.
    CHECK=$("$HERE/check.sh" 2>&1); CODE=$?
    echo "$CHECK" | sed '$d' | while read -r l; do say "  check $l"; done
    LAST=$(echo "$CHECK" | tail -1)
    [ $CODE = 2 ] && MISSED=$(( $(cat "$KEEP/missed" 2>/dev/null || echo 0) + 1 )) || MISSED=0
    [ $CODE = 3 ] || echo $MISSED > "$KEEP/missed"
    # 3. Tell Switchboard, once per problem, and again when it works. Its job list reads the last line of the log,
    # where "not renewed" and "couldn't reach" turn the job red.
    WHAT=""
    case $CODE in
      0) SEEN="YouTube check fine" ;;
      1) WHAT="YouTube changed something. Broken in the iPhone app: ${LAST#broken: }. Ask Claude to fix it, then run install.sh"; SEEN="YouTube check found a problem: ${LAST#broken: }" ;;
      3) SEEN="YouTube check skipped, no internet" ;;
      *) SEEN="YouTube check didn't run: $LAST"; [ $MISSED -lt 4 ] || WHAT="The YouTube check didn't run $MISSED times: $LAST" ;;
    esac
    if [ -n "$WHAT" ]; then
      # A count that goes up isn't a new problem.
      NOW="$CODE $LAST"
      if [ "$(cat "$KEEP/told" 2>/dev/null)" != "$NOW" ]; then
        if tell "$ALERT" "$WHAT"; then echo "$NOW" > "$KEEP/told"; else SEEN="couldn't reach Switchboard to say: $WHAT"; fi
      fi
    elif [ $CODE = 0 ] && [ -e "$KEEP/told" ]; then tell --fixed "$ALERT" && rm -f "$KEEP/told"
    fi
    say "$DID. $SEEN"
    exit $BAD ;;
  *) sed -n 2,7p "$0"; exit 2 ;;
esac
