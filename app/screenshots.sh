#!/bin/zsh
# README screenshots: renders the panel on a made-up board (HANDZOFF_DEMO=1,
# fictional tickets only) and frames it under a menu bar strip, over a still of
# the current desktop wallpaper (a gradient when it cannot be read).
#   cd app && ./screenshots.sh      → ../docs/screenshots/{board,inbox,prs,menubar}.png
#   PANEL_OPACITY=0 ./screenshots.sh  (panel opacity, default 0.5)
set -euo pipefail
cd "${0:A:h}"
swift build -q
out=../docs/screenshots
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out"
.build/debug/handzoff-app --menubar-preview "$tmp/menubar.png" >/dev/null
wall=()
swift Screenshots/wallpaper.swift "$tmp/wallpaper.png" && wall=("$tmp/wallpaper.png")
# panel opacity as set by the Settings slider: 0 is full glass, 1 solid
opacity=${PANEL_OPACITY:-0.5}
# board: a failed run among running agents; inbox: calm, nothing running or failed;
# prs: the pull requests to review and your own
for tab demo in board board inbox calm prs board; do
  # scratch home, no config, offline: nothing real is read or written
  HANDZOFF_HOME="$tmp/home" HANDZOFF_CONFIG="$tmp/none.env" HANDZOFF_CONTEXT_DIR="$tmp/ctx" \
  HANDZOFF_FORCE_OFFLINE=1 HANDZOFF_DEMO=$demo HANDZOFF_SNAPSHOT_TAB=$tab \
  HANDZOFF_SNAPSHOT="$tmp/$tab.png" HANDZOFF_SNAPSHOT_MENUBAR="$tmp/$tab-item.png" \
  .build/debug/handzoff-app -panelOpacity $opacity >/dev/null
  swift Screenshots/frame.swift "$tmp/$tab.png" "$tmp/$tab-item.png" "$out/$tab.png" $wall
done
swift Screenshots/menubar.swift "$tmp/menubar.png" "$out/menubar.png" $wall
