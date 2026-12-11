#!/bin/zsh
# README demo: one made-up ticket walked from new to merged (HANDZOFF_DEMO=story,
# fictional tickets only), a caption under every step, assembled into a GIF and
# an MP4. Needs ffmpeg (`brew install ffmpeg`).
#   cd app && ./demo.sh             → ../docs/screenshots/demo.gif
#   DEMO_MP4=demo.mp4 ./demo.sh     also writes the video, for posts that take one
#   DEMO_SECONDS=2.6 ./demo.sh      how long a step stays (default 2.6)
set -euo pipefail
cd "${0:A:h}"
command -v ffmpeg >/dev/null || { echo "error: ffmpeg is needed (brew install ffmpeg)"; exit 1; }
swift build -q
out=../docs/screenshots
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$out" "$tmp/raw" "$tmp/framed"
wall=()
swift Screenshots/wallpaper.swift "$tmp/wallpaper.png" && wall=("$tmp/wallpaper.png")

# scratch home, no config, offline: nothing real is read or written
HANDZOFF_HOME="$tmp/home" HANDZOFF_CONFIG="$tmp/none.env" HANDZOFF_CONTEXT_DIR="$tmp/ctx" \
HANDZOFF_FORCE_OFFLINE=1 HANDZOFF_DEMO=story HANDZOFF_SNAPSHOT_TAB=board \
HANDZOFF_SNAPSHOT_DIR="$tmp/raw" \
.build/debug/handzoff-app -panelOpacity ${PANEL_OPACITY:-0.5} >/dev/null

# every frame gets the room of the tallest panel, so the picture keeps its size
# while the panel grows and shrinks as it does on screen
slot=0
for panel in "$tmp"/raw/??.png; do
  height=$(sips -g pixelHeight "$panel" | awk '/pixelHeight/ {print $2}')
  (( height > slot )) && slot=$height
done
seconds=${DEMO_SECONDS:-2.6}
: >"$tmp/frames.txt"
for panel in "$tmp"/raw/??.png; do
  step=${panel:t:r}
  FRAME_PANEL_SLOT=$slot FRAME_CAPTION="$(<"$tmp/raw/$step.txt")" \
    swift Screenshots/frame.swift "$panel" "$tmp/raw/$step-item.png" "$tmp/framed/$step.png" $wall >/dev/null
  print "file '$tmp/framed/$step.png'\nduration $seconds" >>"$tmp/frames.txt"
  last="$tmp/framed/$step.png"
done
# the concat demuxer drops the last duration unless the frame is named again
print "file '$last'" >>"$tmp/frames.txt"

width=${DEMO_WIDTH:-720}
ffmpeg -loglevel error -y -f concat -safe 0 -i "$tmp/frames.txt" \
  -vf "scale=$width:-2:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
  -loop 0 "$out/demo.gif"
echo "demo $out/demo.gif ($(du -h "$out/demo.gif" | cut -f1))"
if [[ -n "${DEMO_MP4:-}" ]]; then
  ffmpeg -loglevel error -y -f concat -safe 0 -i "$tmp/frames.txt" \
    -vf "scale=1080:-2:flags=lanczos,fps=30,format=yuv420p" -c:v libx264 -crf 20 -movflags +faststart "$DEMO_MP4"
  echo "demo $DEMO_MP4 ($(du -h "$DEMO_MP4" | cut -f1))"
fi
