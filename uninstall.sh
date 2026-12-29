#!/bin/bash
# Removes Clawd Buddy, its login item and its saved position.
set -euo pipefail
for APP in /Applications/ClawdBuddy.app "$HOME/Applications/ClawdBuddy.app"; do
  [ -d "$APP" ] || continue
  "$APP/Contents/MacOS/clawd-buddy" --launch-at-login off 2>/dev/null || true
  pkill -x clawd-buddy || true
  rm -rf "$APP"
  echo "Removed $APP"
done
defaults delete local.clawd-buddy >/dev/null 2>&1 || true
echo "Left for you: the \"statusLine\" entry in ~/.claude/settings.json, and ~/.clawd-buddy"
echo "(saved usage reports, and your own sprites if you added any)."
