#!/bin/zsh
# 확인용: 임시 데이터 폴더로 앱을 뒤에서(open -g) 띄워 마법사 6단계와 채팅 왕복을 창 캡처로 남긴다.
# 사용자 키보드·마우스·클립보드를 쓰지 않는다. 캡처는 screencapture -l <창 번호>(앱이 요청하면 여기서 찍는다).
#   사용법: scripts/capture-run.sh <임시 데이터 폴더> <캡처 폴더> ["질문"]
set -u
H="${0:A:h}/.."
HOME_DIR="$1"; OUT="$2"; ASK="${3:-안녕! 한 문장으로 너를 소개해 줘.}"
rm -rf "$HOME_DIR" "$OUT"; mkdir -p "$OUT/requests"
EXTRA=(); [[ -n "${BOTCHAT_CLAUDE_BIN:-}" ]] && EXTRA=(--env BOTCHAT_CLAUDE_BIN="$BOTCHAT_CLAUDE_BIN")
open -g -n "${EXTRA[@]}" --env BOTCHAT_HOME="$HOME_DIR" --env BOTCHAT_CAPTURE_DIR="$OUT" --env BOTCHAT_CAPTURE_ASK="$ASK" \
  ${BOTCHAT_CAPTURE_SECOND:+--env "BOTCHAT_CAPTURE_SECOND=$BOTCHAT_CAPTURE_SECOND"} "$H/build/BotChat.app"
end=$((SECONDS + 600))
sleep 3
while (( SECONDS < end )); do
  for r in "$OUT"/requests/*.req(N); do
    read -r wid png < "$r"
    screencapture -x -o -l "$wid" "$png" 2>/dev/null
    rm -f "$r"
  done
  pgrep -f "$H/build/BotChat.app/Contents/MacOS/botchat" >/dev/null || pgrep -f "BotChat.app/Contents/MacOS/botchat" >/dev/null || break
  sleep 0.5
done
cat "$OUT/capture.log"
