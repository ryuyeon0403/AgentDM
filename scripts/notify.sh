#!/bin/zsh
# 사용법: notify.sh "제목" "내용" [url] [ticketKey]
#  ticketKey 가 있으면(한 개) 그 일감 채팅을 만들고 알림, 처음이면 봇에게 설명을 부탁한다.
#  없으면(또는 "A-1,A-2" 처럼 여러 개면) 알림만 — 누르면 url 을 연다.
H="${0:A:h}"
if [[ -n "${4:-}" && "$4" != *,* ]]; then
  exec "$H/chat.sh" new "$4" "${2:-}" "" "${3:-}"
fi
exec "$H/chat.sh" notify "${1:-BotChat}" "${2:-}" "${3:-}"
