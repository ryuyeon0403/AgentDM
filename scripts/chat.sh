#!/bin/zsh
# BotChat 채팅 CLI(저장소 사본). 앱은 시작할 때 <데이터 폴더>/bot/bin/chat.sh 를 자기 위치로 다시 만든다 — 봇은 그쪽을 쓴다.
# 이 파일은 개발·스크립트용: 앱 위치는 BOTCHAT_APP, 데이터 위치는 BOTCHAT_HOME 으로 바꿀 수 있다.
#   chat.sh post <KEY> "<text>" [--image <경로>]... [--thread <부모 id>]   봇 글 올리기(새 메시지 id 출력)
#   chat.sh status <KEY> working "<문구>" | idle                          진행 표시
#   chat.sh send <KEY> "<text>"                                           사용자 이름으로 봇에게 보내기
#   chat.sh new <KEY> "<제목>" ["<요약>"] ["<url>"]                         새 대화
#   chat.sh help                                                          전체 사용법
H="${0:A:h}"
APP="${BOTCHAT_APP:-}"
if [[ -z "$APP" ]]; then
  for c in "/Applications/BotChat.app" "$HOME/Applications/BotChat.app" "$H/../build/BotChat.app"; do
    [[ -x "$c/Contents/MacOS/botchat" ]] && { APP="$c"; break; }
  done
fi
[[ -n "$APP" ]] || { echo "BotChat.app 을 찾지 못했어요(BOTCHAT_APP 로 지정)" >&2; exit 2; }
exec "$APP/Contents/MacOS/botchat" --cli "$@"
