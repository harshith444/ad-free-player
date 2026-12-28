#!/bin/bash
# Keeps Hell NO alive on the iPhone with a free Apple account, which only allows 7 days at a time.
#   ./renew.sh setup    look 4 times a day, and renew when 3 days or less are left
#   ./renew.sh remove   stop doing that
#   ./renew.sh backup   copy playlists, listening history and settings from the iPhone to this Mac
#   ./renew.sh status   show how long the app still works
#   renew.sh run        what the job does
set -u
NAME=com.harshith.hellno.renew
KEEP="$HOME/Library/Application Support/Hell NO/renew"   # outside Desktop: background jobs may not read that
AGENT="$HOME/Library/LaunchAgents/$NAME.plist"; LOG="$KEEP/renew.log"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
say() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$LOG"; }
left() { local e; e=$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$(cat "$KEEP/ends" 2>/dev/null)" +%s 2>/dev/null) || e=0; echo $(( (e - $(date +%s)) / 3600 )); }   # hours

phone() { xcrun devicectl device "$@" --device "$(cat "$KEEP/phone")" 2>&1; }
from_phone() { phone copy from --domain-type appDataContainer --domain-identifier "$(cat "$KEEP/app")" --source "$1" --destination "$2" >/dev/null; }
# A new install keeps the app's data. This copy is for the day something goes wrong. The last 5 are kept.
backup() {
  local to; to="$KEEP/backup/$(date +%Y%m%d-%H%M%S)"; mkdir -p "$to"
  if from_phone "Library/Preferences" "$to/Preferences" && from_phone "Library/Application Support/Ad free player" "$to/Ad free player" && [ -n "$(find "$to" -name '*.plist' -size +0)" ]; then
    ls -d "$KEEP"/backup/*/ | sort -r | tail -n +6 | while read -r old; do rm -rf "$old"; done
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
    launchctl bootout "gui/$(id -u)/$NAME" 2>/dev/null; rm -f "$AGENT"; say "renewal is off" ;;
  backup) backup && echo "Saved in $(ls -d "$KEEP"/backup/*/ | tail -1)" || { echo "Could not reach the iPhone. Unlock it and try again."; exit 1; } ;;
  status) echo "Works until $(cat "$KEEP/ends" 2>/dev/null || echo "?") ($(( $(left) / 24 )) days left)"; tail -5 "$LOG" 2>/dev/null ;;
  run)
    [ "$(left)" -gt 72 ] && exit 0
    if ! backup; then OUT="iPhone."; say "waiting: couldn't reach the iPhone to back up"
    elif [ "$(left)" -gt 12 ] && playing; then say "waiting: a song is playing"; exit 0
    else
    BEFORE=$(cat "$KEEP/ends" 2>/dev/null)
    if OUT=$(RENEW_FROM="$BEFORE" "$KEEP/source/iPhone/install.sh" 2>&1) && [ "$(cat "$KEEP/ends")" != "$BEFORE" ]; then say "renewed until $(cat "$KEEP/ends")"; exit 0; fi
    say "not renewed: $(echo "$OUT" | tail -2 | tr '\n' ' ')"
    fi
    # Only a message when time is nearly up.
    if [ "$(left)" -le 36 ]; then
      case "$OUT" in
        *iPhone.*) TIP="Unlock your iPhone near this Mac, on the same Wi-Fi. It tries again in a few hours." ;;
        *) TIP="Open Xcode > Settings > Accounts and sign in again." ;;
      esac
      osascript -e "display notification \"$TIP\" with title \"Hell NO needs renewing\""
    fi
    exit 1 ;;
  *) sed -n 2,7p "$0"; exit 2 ;;
esac
