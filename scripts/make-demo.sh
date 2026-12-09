#!/bin/bash
# Draws the README pictures from recorded data. Every number in them comes from connections.jsonl.
#
#   scripts/make-demo.sh                      # from the recorded session shipped in docs/demo-session
#   scripts/make-demo.sh --home DIR           # from another data folder, for example
#                                             #   "$HOME/Library/Application Support/TattleBar"
#   scripts/make-demo.sh --session ID         # which session the receipt is for
#
# Writes docs/panel.png, docs/panel-all-time.png, docs/receipt.png, docs/receipt.md,
# and (when ffmpeg is installed) docs/demo.gif and docs/demo.mp4.
#
# The pictures are the app's own SwiftUI views drawn off-screen with ImageRenderer.
# No screen recording, so no screen-recording permission. demo.gif is a replay of the
# recorded session, not a capture of the screen.

set -euo pipefail
cd "$(dirname "$0")/.."

HOME_DIR="docs/demo-session"
SESSION=""
while [ $# -gt 0 ]; do
  case "$1" in
    --home) HOME_DIR="$2"; shift 2 ;;
    --session) SESSION="$2"; shift 2 ;;
    *) echo "unknown option $1"; exit 2 ;;
  esac
done
# The shipped session: one `claude -p` prompt recorded on 2026-12-08.
if [ "$HOME_DIR" = "docs/demo-session" ] && [ -z "$SESSION" ]; then SESSION="823ca856"; fi

BIN="build/TattleBar.app/Contents/MacOS/TattleBar"
[ -x "$BIN" ] || ./scripts/build-app.sh >/dev/null

"$BIN" --render-menu docs/panel.png --home "$HOME_DIR" --scope latest
"$BIN" --render-menu docs/panel-all-time.png --home "$HOME_DIR" --scope all
if [ -n "$SESSION" ]; then
  "$BIN" --render-receipt docs/receipt.png --md docs/receipt.md --home "$HOME_DIR" --session "$SESSION"
else
  "$BIN" --render-receipt docs/receipt.png --md docs/receipt.md --home "$HOME_DIR"
fi

FRAMES="$(mktemp -d "${TMPDIR:-/tmp}/tattle-frames.XXXXXX")"
trap 'rm -rf "$FRAMES"' EXIT
"$BIN" --render-frames "$FRAMES" --frames 36 --home "$HOME_DIR" --scope all

if ! command -v ffmpeg >/dev/null; then
  echo "ffmpeg not found: skipped docs/demo.gif and docs/demo.mp4 (brew install ffmpeg)"
  exit 0
fi

# Frames grow as hosts appear. Pad them all to the tallest one, on the panel's background colour.
HEIGHT="$(for f in "$FRAMES"/frame-*.png; do sips -g pixelHeight "$f" | awk '/pixelHeight/ {print $2}'; done | sort -n | tail -1)"
HEIGHT=$(( (HEIGHT + 1) / 2 * 2 ))
PAD="pad=920:${HEIGHT}:0:0:color=0x101216,tpad=stop_mode=clone:stop_duration=3"
ffmpeg -v error -y -framerate 4 -i "$FRAMES/frame-%04d.png" \
  -vf "${PAD},scale=540:-2:flags=lanczos,split[a][b];[a]palettegen=max_colors=64[p];[b][p]paletteuse=dither=none" \
  docs/demo.gif
ffmpeg -v error -y -framerate 4 -i "$FRAMES/frame-%04d.png" \
  -vf "${PAD},fps=30,format=yuv420p" -c:v libx264 -crf 20 -movflags +faststart docs/demo.mp4
ls -lh docs/demo.gif docs/demo.mp4 | awk '{print $5, $9}'
