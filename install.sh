#!/bin/bash
# Sets up Ad free player. Safe to run again: it updates what is there.
#   ./install.sh            install and open
#   ./install.sh --no-open  install only
set -euo pipefail
cd "$(dirname "$0")"
NAME="Ad free player"
APPS="${ADFREE_APPS:-$HOME/Applications}"
PEAR_ID=com.github.th-ch.youtube-music
PEAR_VERSION=3.12.1
fail() { echo "Error: $*" >&2; exit 1; }

[ "$(uname)" = Darwin ] || fail "this app only works on a Mac."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || fail "macOS 13 or newer is needed."
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swiftc >/dev/null; then
  xcode-select --install 2>/dev/null || true
  fail "Apple's Command Line Tools are needed. Finish the install window that just opened, then run ./install.sh again."
fi
mkdir -p "$APPS"

# 1. Pear Desktop, which plays the music
PEAR=""
for a in "$APPS/YouTube Music.app" "$APPS/Pear Desktop.app" "/Applications/YouTube Music.app" "/Applications/Pear Desktop.app"; do
  [ "${ADFREE_APPS:-}" ] && [[ "$a" == /Applications/* ]] && continue
  if [ "$(defaults read "$a/Contents/Info" CFBundleIdentifier 2>/dev/null || true)" = $PEAR_ID ]; then PEAR="$a"; break; fi
done
if [ -n "$PEAR" ]; then
  echo "1/3 Pear Desktop is already installed"
else
  echo "1/3 Downloading Pear Desktop $PEAR_VERSION (about 130 MB)"
  if [ "$(uname -m)" = arm64 ]; then
    FILE="YouTube-Music-$PEAR_VERSION-arm64.dmg"; SHA=81392bd1e1dfe56befa7373c4b0a31fe8972cc6bb36edc55aa923dde183bce78
  else
    FILE="YouTube-Music-$PEAR_VERSION.dmg"; SHA=573021f8fd8c9fad4c38b65d17de007f6a973ada66aa931a03d8bc028b009ee9
  fi
  T="$(mktemp -d)"; mkdir "$T/mnt"
  trap 'hdiutil detach "$T/mnt" -quiet 2>/dev/null || true; rm -rf "$T"' EXIT
  curl -fL --progress-bar -o "$T/pear.dmg" "https://github.com/pear-devs/pear-desktop/releases/download/v$PEAR_VERSION/$FILE"
  # Make sure this is exactly the file this app was tested with.
  [ "$(shasum -a 256 "$T/pear.dmg" | cut -d' ' -f1)" = $SHA ] || fail "the Pear download doesn't match its known fingerprint. Nothing was installed."
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$T/mnt" "$T/pear.dmg"
  PEAR="$APPS/YouTube Music.app"
  ditto "$T/mnt/YouTube Music.app" "$PEAR"
fi

# 2. This app
echo "2/3 Building $NAME"
./build.sh >/dev/null

echo "3/3 Installing"
if [ -z "${ADFREE_APPS:-}" ] && pgrep -x AdFreePlayer >/dev/null; then
  osascript -e 'tell application id "local.harshith.adfreeplayer" to quit' >/dev/null 2>&1 || pkill -x AdFreePlayer || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x AdFreePlayer >/dev/null || break; sleep 1; done
fi
rm -rf "$APPS/$NAME.app"
ditto "build/$NAME.app" "$APPS/$NAME.app"
if [ -z "${ADFREE_APPS:-}" ]; then
  # Tell macOS about both apps right away, so this one can find Pear.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$PEAR" "$APPS/$NAME.app" || true
fi
echo "Done: $APPS/$NAME.app"
if [ "${1:-}" != --no-open ]; then
  open -g "$APPS/$NAME.app"
  echo "Look for the music note in your menu bar. Search for a song to begin."
fi
