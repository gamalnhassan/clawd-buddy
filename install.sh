#!/bin/bash
# Builds Clawd Buddy, puts it in Applications and starts it. Run it again to update.
# --login / --no-login: start at login or not, without asking.
set -euo pipefail
cd "$(dirname "$0")"

LOGIN=ask
case "${1:-}" in
  "") ;;
  --login) LOGIN=on ;;
  --no-login) LOGIN=off ;;
  *) echo "Usage: ./install.sh [--login | --no-login]" >&2; exit 1 ;;
esac

DEST=/Applications
if [ ! -w "$DEST" ]; then DEST="$HOME/Applications"; mkdir -p "$DEST"; fi
APP="$DEST/ClawdBuddy.app"
BIN="$APP/Contents/MacOS/clawd-buddy"
UPDATE=no
if [ -d "$APP" ]; then UPDATE=yes; fi

./build.sh
pkill -x clawd-buddy || true
rm -rf "$APP"
mv build/ClawdBuddy.app "$APP" # moved, so there is only one copy
echo "Installed $APP"

# An update keeps the current choice.
if [ "$LOGIN" = ask ] && [ "$UPDATE" = no ] && [ -t 0 ]; then
  read -r -p "Start it when you log in? [Y/n] " answer
  case "$answer" in [nN]*) LOGIN=off ;; *) LOGIN=on ;; esac
fi
if [ "$LOGIN" != ask ]; then
  "$BIN" --launch-at-login "$LOGIN" || true # turning it off fails if it was never on
fi

open "$APP"

SETTINGS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
if ! grep -qF "$BIN --capture" "$SETTINGS" 2>/dev/null; then
  cat <<EOF

For usage limits and cost, add this to $SETTINGS
(it takes the place of any status line you have):

  "statusLine": {
    "type": "command",
    "command": "$BIN --capture"
  }
EOF
fi
