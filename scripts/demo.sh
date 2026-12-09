#!/bin/bash
# One command to see it work:
#   1. builds build/TattleBar.app (skipped when it is already built; pass --rebuild to force)
#   2. starts it: an icon appears in the menu bar, a proxy listens on 127.0.0.1
#   3. routes real commands through it: curl, plus `claude doctor` and `codex doctor`
#      when those CLIs are installed. Neither sends a prompt, so no tokens are spent.
#   4. prints what was recorded
#   5. opens the TattleBar window, showing the same data
#
# It changes no system setting and no shell profile. Data goes to
# ~/Library/Application Support/TattleBar. Quit with the Quit button in the window when done.

set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/TattleBar.app"
TATTLE="$APP/Contents/MacOS/tattle"
if [ "${1:-}" = "--rebuild" ] || [ ! -x "$TATTLE" ]; then ./scripts/build-app.sh; fi

"$TATTLE" run --label curl curl -sS -o /dev/null https://example.com/
if command -v claude >/dev/null; then "$TATTLE" run claude doctor </dev/null >/dev/null || true; fi
if command -v codex >/dev/null; then "$TATTLE" run codex doctor --summary </dev/null >/dev/null || true; fi

echo
"$TATTLE" status
echo
"$TATTLE" show
echo "The TattleBar window is open: one card per agent, one row per host."
echo "Closing it leaves TattleBar running in the menu bar."
echo
echo "Bring the window back:   \"$PWD/$TATTLE\" show"
echo "Watch a real session:    \"$PWD/$TATTLE\" run claude"
