#!/bin/bash
# Moves Ad free player and its listening history to the Trash. Pear Desktop is left alone.
set -euo pipefail
NAME="Ad free player"
osascript -e 'tell application id "local.harshith.adfreeplayer" to quit' >/dev/null 2>&1 || true
sleep 2
N="$(date +%Y%m%d-%H%M%S)"
[ -e "$HOME/Applications/$NAME.app" ] && mv "$HOME/Applications/$NAME.app" "$HOME/.Trash/$NAME $N.app"
D="$HOME/Library/Application Support/$NAME"
[ -e "$D" ] && mv "$D" "$HOME/.Trash/$NAME data $N"
echo "Removed. If you don't use Pear Desktop for anything else, also delete \"YouTube Music\" from your Applications folder."
