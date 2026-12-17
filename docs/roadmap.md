# 로드맵 (2차 설계 메모)

1차(지금): Orca 없이 혼자 도는 채팅 앱 — `Engine`/`ClaudeEngine`, 채팅별 claude 세션, 첫 실행 마법사.

## 2차 ① 워커 — 작업 폴더를 만들어 claude 띄우기

봇이 긴 코드 작업을 맡길 때, 대화 세션과 분리된 "워커"를 띄운다.

- **만들기**: 봇이 `chat.sh worker start <KEY> --repo <경로> --title "<제목>" --prompt-file <파일>` 를 부르면 앱이
  `git worktree add <데이터 폴더>/workers/<id> -b <branchPrefix><KEY>` 로 작업 폴더를 만들고, 그 안에서
  `claude -p --output-format stream-json --permission-mode acceptEdits` 를 띄운다(엔진 계층 재사용 — `EngineRequest` 에 `cwd` 추가).
- **상태**: `workers/<id>/state.json` {id, key, title, repo, branch, pid, state: running|done|failed|stopped, startedAt, sessionId}.
  사이드바 아래 '워커 작업 중' 카드(지금은 `chat.sh workers set` 수동 표시)를 이 파일로 채운다(`Store.setAutoWorkers`).
- **보고**: 워커가 끝나면 결과 요약을 그 KEY 채팅의 스레드로 올리고(`Chats.append(... thread:)`), diff 는 `--diff-file` 경로를 재사용.
- **안전**: 동시 워커 수 제한(기본 2), 저장소는 config 의 허용 목록만, 작업 폴더 밖 쓰기는 기본 권한 모드로 막는다. 멈추기·지우기 버튼.

## 2차 ② 항목 장부

채팅·워커·Jira 일감을 한 장부로 묶어 "지금 무엇이 어디까지 왔나"를 본다.

- **저장**: `<데이터 폴더>/ledger.jsonl` — 한 줄 = {id, kind: chat|worker|jira|note, key, title, state, links[], updatedAt}. 덧붙이기만 하고 마지막 줄이 그 id 의 현재 상태.
- **쓰기**: 앱(채팅 생성·워커 시작/끝), 봇(`chat.sh ledger set <id> <state> "<메모>"`).
- **보기**: 대시보드 창에 '장부' 탭 — 상태별 묶음, 오래 멈춘 항목 강조.

## 그 밖에

- Codex 엔진(`CodexEngine`: `codex exec --json`) — 채팅마다 엔진 고르기.
- 마법사에 권한 프리셋(읽기 전용 / 편집 허용 / 직접 고르기)과 허용 도구 편집 화면.
- 알림: 개발자 서명 없이도 알림을 쓰는 방법 안내(또는 서명 빌드 배포).
- 사용량 막대(Claude `/usage` 읽기)는 숨은 PTY 로 claude 를 띄운다 — 앱을 닫을 때 남은 자식 프로세스를 정리.
