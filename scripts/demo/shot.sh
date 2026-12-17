#!/bin/zsh
# Take one screenshot of the app with demo data, without touching the user's screen, focus, keyboard or clipboard.
#   scripts/demo/shot.sh <app> <data folder> <out.png> <en|ko> [NAME=value ...]
# The app opens behind every other window (see Sources/Harness.swift for the variables) and never captures the screen itself:
# it writes a window number to <out.png>.req and this script runs screencapture -l on it, then quits that copy of the app.
set -u
APP="${1:A}"; DATA="${2:A}"; OUT="${3:A}"; LANG_CODE="$4"; shift 4
rm -f "$OUT" "$OUT.req"; mkdir -p "${OUT:h}"
E=(); for v in "$@"; do E+=(--env "$v"); done
open -g -n --env AGENTDM_STRESS=1 --env AGENTDM_HOME="$DATA" --env AGENTDM_TOOLS_HOME="$DATA/tools" --env AGENTDM_DEMO_USAGE=1 \
  --env AGENTDM_DEMO_AVATAR=cat --env AGENTDM_NO_DRAWGEN=1 --env AGENTDM_APPEARANCE=dark --env AGENTDM_CAPTURE="$OUT" \
  --env AGENTDM_CAPTURE_AFTER=3 "${E[@]}" "$APP" --args -AppleLanguages "($LANG_CODE)" -AppleLocale "${LOCALE:-en_US}" ${=ARGS:-} -demoTag "$OUT"
for i in {1..100}; do [[ -f "$OUT.req" ]] && break; sleep 0.2; done
if [[ -f "$OUT.req" ]]; then read -r WID _ < "$OUT.req"; screencapture -x -o -l "$WID" "$OUT"; rm -f "$OUT.req"; fi
pkill -f -- "-demoTag $OUT\$"
[[ -f "$OUT" ]] && echo "$OUT" || { echo "no capture: $OUT" >&2; exit 1; }
