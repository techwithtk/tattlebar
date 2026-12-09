#!/bin/bash
# Checks that TattleBar shows a window when someone opens it, and stays out of the way when a
# command starts it.
#
#   1. started by `tattle run` (in the background)      -> no window
#   2. opened again while running (Finder, Spotlight,
#      Siri and `open` all send the same "reopen")      -> one window, on screen
#   3. opened when it was not running                   -> one window, on screen
#   4. `tattle show`, not running and then running      -> one window, on screen
#   5. the dropdown under the menu-bar icon             -> tall enough to show the list
#
# The window count comes from the window server (scripts/support/onscreen-windows.swift),
# not from the app, so a pass means the window is really on screen.
#
# Check 5 is different: nothing can click a menu-bar icon from a script. It asks the app what
# size the dropdown wants and how small it lets itself be squeezed, for the recorded demo
# session. The two must be equal: macOS has opened the dropdown at its smallest size, and when
# that was 93 points it showed the title and the footer with no list between them.
#
# It quits and restarts TattleBar several times. Do not run it during a session you are recording.
# It leaves TattleBar running with its window open.

set -uo pipefail
cd "$(dirname "$0")/.."

APP="$PWD/build/TattleBar.app"
TATTLE="$APP/Contents/MacOS/tattle"
[ -x "$TATTLE" ] || { echo "build/TattleBar.app is missing: run ./scripts/build-app.sh first" >&2; exit 2; }

mkdir -p .build/support
PROBE=".build/support/onscreen-windows"
if [ ! -x "$PROBE" ] || [ scripts/support/onscreen-windows.swift -nt "$PROBE" ]; then
  swiftc -O scripts/support/onscreen-windows.swift -o "$PROBE" 2>/dev/null \
    || { echo "could not compile scripts/support/onscreen-windows.swift" >&2; exit 2; }
fi

pass=0; fail=0
ok()  { echo "  ok    $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL  $1"; fail=$((fail + 1)); }

# The app's own process, with or without arguments (not the `tattle` command beside it).
app_pid() { pgrep -f "TattleBar.app/Contents/MacOS/TattleBar( |$)" | head -1; }

quit_app() {
  local pid; pid="$(app_pid)"
  [ -n "$pid" ] || return 0
  kill -TERM "$pid" 2>/dev/null
  for _ in $(seq 1 50); do [ -z "$(app_pid)" ] && return 0; sleep 0.1; done
  echo "TattleBar did not quit" >&2; exit 2
}

wait_for_pid() {
  for _ in $(seq 1 80); do [ -n "$(app_pid)" ] && return 0; sleep 0.1; done
  return 1
}

# Waits up to 6 s for the window count to equal $1. Prints the windows it last saw.
expect_windows() {
  local want="$1" label="$2" seen=""
  for _ in $(seq 1 30); do
    seen="$("$PROBE" "$(app_pid)" 2>/dev/null)"
    local count; count="$(printf '%s' "$seen" | grep -c . || true)"
    if [ "$count" = "$want" ]; then
      if [ "$want" = "0" ]; then ok "$label"; else ok "$label ($(echo "$seen" | awk '{print $1 "x" $2 " at " $3 "," $4}'))"; fi
      return 0
    fi
    sleep 0.2
  done
  bad "$label: wanted $want window(s), saw $(printf '%s' "$seen" | grep -c . || true)"
}

echo "1. started by a command"
quit_app
"$TATTLE" run --quiet --label window-check true
wait_for_pid || { echo "TattleBar did not start" >&2; exit 2; }
sleep 1.5
expect_windows 0 "no window when \`tattle run\` starts it"

echo "2. opened again while running"
open "$APP"
expect_windows 1 "a window after it is opened again"

echo "3. opened when it was not running"
quit_app
# Straight after a quit, `open` can fail with error -600 until macOS has noticed the app is gone.
for _ in 1 2 3 4 5; do open "$APP" 2>/dev/null && break; sleep 1; done
wait_for_pid || { echo "TattleBar did not start" >&2; exit 2; }
expect_windows 1 "a window at launch"

echo "4. tattle show"
quit_app
sleep 1
"$TATTLE" show >/dev/null 2>&1
if wait_for_pid; then expect_windows 1 "a window when \`tattle show\` starts it"; else bad "\`tattle show\` did not start TattleBar"; fi
"$TATTLE" show >/dev/null 2>&1
expect_windows 1 "still one window when \`tattle show\` runs again"

echo "5. the dropdown under the menu-bar icon"
sizes="$("$APP/Contents/MacOS/TattleBar" --render-dropdown-size --home docs/demo-session 2>/dev/null)"
if [ -z "$sizes" ]; then
  bad "the app did not report the dropdown's size"
else
  while IFS= read -r line; do
    label="$(echo "$line" | sed -E 's/^dropdown, ([^:]*):.*/\1/')"
    asks="$(echo "$line" | sed -E 's/.* x ([0-9]+) points.*/\1/')"
    least="$(echo "$line" | sed -E 's/.*squeezed to ([0-9]+).*/\1/')"
    full="$(echo "$line" | sed -E 's/.*full height: ([0-9]+).*/\1/')"
    want=$(( full < 653 ? full : 653 ))
    if [ "$least" = "$asks" ] && [ "$asks" = "$want" ]; then
      ok "$label: $asks points high, and cannot be squeezed"
    else
      bad "$label: wanted $want points and no squeezing; it asks for $asks and can be squeezed to $least"
    fi
  done <<< "$sizes"
fi

echo
echo "$pass passed, $fail failed"
[ "$fail" = "0" ]
