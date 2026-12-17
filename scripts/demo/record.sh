#!/bin/zsh
# Record docs/images/demo.gif from the storyboard, without touching the user's screen, focus, mouse, keyboard or clipboard.
#   scripts/demo/record.sh <app> <work folder> <out.gif>        needs ffmpeg
# Use a copy of the app with its own bundle ID so your real settings stay untouched:
#   APP_NAME=AgentDM BUNDLE_ID=dev.agentdm.demo OUT_DIR=/tmp/agentdm-demo ./build.sh
# The app steps a virtual clock one frame at a time and waits while this script runs screencapture -l on its window.
set -euo pipefail
H="${0:A:h}"; APP="${1:A}"; W="${2:A}"; OUT="${3:A}"; FPS="${FPS:-20}"; STORY="${STORY:-$H/tour.txt}"
F="$W/frames"; D="$W/home"
rm -rf "$F" "$D"; mkdir -p "$F"
python3 "$H/make-data.py" "$D" > /dev/null
open -g -n --env AGENTDM_STRESS=1 --env AGENTDM_HOME="$D" --env AGENTDM_TOOLS_HOME="$D/tools" --env AGENTDM_DEMO_USAGE=1 \
  --env AGENTDM_DEMO_AVATAR=cat --env AGENTDM_NO_DRAWGEN=1 --env AGENTDM_APPEARANCE=dark \
  --env AGENTDM_CAPTURE="$F/unused.png" --env AGENTDM_CAPTURE_W=1100 --env AGENTDM_CAPTURE_H=688 --env AGENTDM_STRESS_KEYS=WEEKLY \
  --env AGENTDM_DEMO_TOUR="$STORY" --env AGENTDM_DEMO_FRAMES="$F" --env AGENTDM_DEMO_FPS="$FPS" \
  "$APP" --args -AppleLanguages "(en)" -AppleLocale en_US -threadPaneWidth 330 -columns "()" -demoTag "$F"
trap 'pkill -f -- "-demoTag $F\$" || true' EXIT
end=$((SECONDS + 240))
while [[ ! -f "$F/done" ]]; do
  (( SECONDS < end )) || { echo "timed out" >&2; exit 1; }
  if [[ -f "$F/frame.req" ]]; then
    read -r WID PNG < "$F/frame.req"
    screencapture -x -o -l "$WID" "$PNG"
    rm -f "$F/frame.req"
  else sleep 0.01; fi
done
ffmpeg -y -v error -framerate "$FPS" -i "$F/%04d.png" -filter_complex \
  "color=0x0d1117:s=1200x750:r=${FPS}[bg];[0]scale=1200:-2:flags=lanczos[v];[bg][v]overlay=0:(H-h)/2:shortest=1,split[a][b];[a]palettegen=max_colors=256:stats_mode=full[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
  "$OUT"
ls -l "$OUT"
