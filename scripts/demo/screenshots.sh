#!/bin/zsh
# Retake every screenshot in docs/images with demo data.   needs ffmpeg (to crop the usage bar)
#   scripts/demo/screenshots.sh <app> <work folder> <out folder> <en|ko>
# Use a copy of the app with its own bundle ID, as described in record.sh.
set -u
H="${0:A:h}"; APP="${1:A}"; W="$2"; OUT="${3:A}"; L="$4"
export LOCALE="$([[ $L == ko ]] && echo ko_KR || echo en_US)"
mkdir -p "$W" "$OUT"
one() { local n=$1 d="$W/$L-$1"; shift; rm -rf "$d"; python3 "$H/make-data.py" "$d" > /dev/null && "$H/shot.sh" "$APP" "$d" "$OUT/$n.png" "$L" "$@"; }
one claude-session AGENTDM_STRESS_KEYS=MOON-101 &
one thread AGENTDM_STRESS_KEYS=MOON-101 AGENTDM_OPEN_THREAD=MOON-101:a3 AGENTDM_CAPTURE_W=1300 AGENTDM_CAPTURE_H=780 &
one reactions AGENTDM_STRESS_KEYS=MOON-103 AGENTDM_HOVER_MSG=c2 AGENTDM_CAPTURE_W=1100 AGENTDM_CAPTURE_H=760 &
one columns AGENTDM_STRESS_KEYS=MOON-101,MOON-102,MOON-103 AGENTDM_STRESS_COLUMNS=3 AGENTDM_CAPTURE_W=1500 AGENTDM_CAPTURE_H=820 AGENTDM_HOVER_MSG=b2 &
wait
ARGS="-showArchived YES" one chat-tree AGENTDM_STRESS_KEYS=MOON-101 &
one at-complete AGENTDM_ATC_HARNESS=1 AGENTDM_ATC_KEY=MOON-101 AGENTDM_ATC_TYPE=@re &
one jira-dashboard AGENTDM_DASH_HARNESS=1 AGENTDM_DASH_FRAME=0,0,1200,900 AGENTDM_DASH_LEVEL=desktop &
one diff AGENTDM_STRESS_KEYS=MOON-102 AGENTDM_CAPTURE_W=1200 AGENTDM_CAPTURE_H=800 &
wait
ffmpeg -y -v error -i "$OUT/claude-session.png" -vf "crop=1060:50:0:ih-50" -frames:v 1 "$OUT/usage-bar.png"

# Setup wizard, step 1. The engines are hidden so no account is read. The data folder is visible in the picture: keep <work folder> short.
D="$W/home"; C="$W/wizard"; rm -rf "$D" "$C"; mkdir -p "$C/requests"
open -g -n --env AGENTDM_HOME="$D" --env AGENTDM_CAPTURE_DIR="$C" --env AGENTDM_CAPTURE_OWNER=Mina --env AGENTDM_DEMO_USAGE=1 \
  --env AGENTDM_CLAUDE_BIN=/none/claude --env AGENTDM_CODEX_BIN=/none/codex "$APP" --args -AppleLanguages "($L)" -AppleLocale "$LOCALE" -demoTag "$C"
for i in {1..100}; do
  for r in "$C"/requests/*.req(N); do read -r w p < "$r"; screencapture -x -o -l "$w" "$p"; rm -f "$r"; done
  f=("$C"/wizard-1-*.png(N)); (( $#f )) && { cp "$f[1]" "$OUT/setup-wizard.png"; break; }
  sleep 0.2
done
pkill -f -- "-demoTag $C\$"
ls "$OUT"
