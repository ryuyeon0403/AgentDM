# AgentDM

내 AI 동료에게 DM 하듯 일을 맡기는 macOS 채팅 앱. 나만의 캐릭터 봇과 채팅하며 일합니다. 봇은 이 Mac 의 [Claude Code](https://docs.anthropic.com/en/docs/claude-code/overview)(`claude` 명령) 또는 [Codex CLI](https://github.com/openai/codex)(`codex` 명령)로 답합니다. 둘 중 하나만 있으면 됩니다.

DM your own AI coworker — a macOS chat app powered by your local Claude Code or Codex CLI (either one is enough).

**핵심 기능 / Highlights**

- 여러 채팅을 열로 나란히 보기(⌘클릭으로 열 추가) · Side-by-side chat columns (⌘-click to add)
- Slack 같은 스레드 답글과 이모지 반응 · Slack-style thread replies and emoji reactions
- 입력칸 `@` 로 스킬·에이전트·명령 자동완성 · `@` autocomplete for skills, agents and commands
- 채팅 목록 트리(부모 아래 묶기)와 정리(보관) · Chat tree (group under a parent) and archive
- 채팅마다 엔진(Claude Code 또는 Codex CLI)과 세션을 따로 이어 감, 코드 diff 카드, 하단 사용량 막대 · Per-chat engine (Claude Code or Codex CLI) and session, code diff cards, usage bar
- 첫 실행 마법사(캐릭터·도구 연결), 선택: Jira 대시보드 · First-run wizard (character, tool setup), optional Jira dashboard

자세히 / Details: [주요 기능](docs/features.md) · [Features](docs/features.en.md)

![여러 열 보기 / Side-by-side columns](docs/images/columns.png)

## 무엇 / What

- 채팅마다 따로 이어지는 세션: Claude Code 는 첫 답의 `session_id` 를 저장해 `claude --resume`, Codex CLI 는 `thread_id` 를 저장해 `codex exec resume`. 답을 실시간으로 그립니다.
- 엔진은 채팅마다 고릅니다(새 채팅 옆 메뉴 · 채팅 머리의 엔진 메뉴). 고르지 않으면 마법사에서 정한 기본 엔진.
- 봇 캐릭터는 `SOUL.md`(이름·호칭·말투·성격·하지 말 것), 기억은 `MEMORY.md`. 첫 실행 마법사가 만들어 줍니다.
- 봇은 답 외에도 `chat.sh post` 로 진행 상황·그림·코드 diff 를 채팅에 올릴 수 있습니다.
- 스레드 답글, 이모지 반응, 여러 열 보기, 선택: Jira 대시보드·배포 단계 배지.

- One session per chat, streamed live: Claude Code resumes with `claude --resume`, Codex CLI with `codex exec resume`.
- Pick the engine per chat (menu next to "새 채팅" or in the chat header); otherwise the default engine from the wizard is used.
- The bot's character lives in `SOUL.md`, its memory in `MEMORY.md`; the first-run wizard creates both.

## 설치 / Install

요구 사항:
- macOS 14 이상, Xcode 명령줄 도구(`xcode-select --install`)
- **Claude Code 또는 Codex CLI 중 하나**(설치 · 로그인). 둘 다 있으면 기본 엔진을 고르고 채팅마다 바꿀 수 있습니다.

```sh
git clone https://github.com/ryuyeon0403/AgentDM.git && cd AgentDM
./build.sh                       # → build/AgentDM.app (ad-hoc 서명)
cp -R build/AgentDM.app /Applications/
open /Applications/AgentDM.app
```

`APP_NAME`, `BUNDLE_ID`, `SIGN_ID`(코드 서명 인증서) 환경 변수로 이름·번들 ID·서명을 바꿀 수 있습니다. ad-hoc 서명이면 macOS 알림이 막힐 수 있어요(채팅은 됩니다).

Requirements: macOS 14+, Xcode command line tools, and **either Claude Code or Codex CLI** (installed and signed in). With both, pick a default engine and switch per chat. `./build.sh` builds `build/AgentDM.app`.

## 첫 실행 / First run

마법사가 차례로 안내합니다(설정 메뉴 `⌘,` 로 다시 열 수 있고, 연결 단계는 건너뛸 수 있어요).

1. 캐릭터 — 봇 이름, 나를 부를 호칭, 성격 프리셋(차분한 비서·밝은 친구·깐깐한 리뷰어·직접 쓰기), 그림
2. 엔진 연결 — Claude Code(`claude --version` · `claude auth status`)와 Codex CLI(`codex --version` · `codex login status`) 상태를 함께 보여 줍니다. 하나만 연결돼도 다음으로 갈 수 있고, 둘 다면 기본 엔진을 고릅니다. 둘 다 없으면 공식 설치·로그인 안내만 보입니다.
3. GitHub 연결(선택) — `gh auth status`, `gh auth login --web`
4. Jira 연결(선택) — claude.ai 커넥터 · `claude mcp add`(Claude Code) 또는 `codex mcp add`(Codex CLI)로 Atlassian 원격 MCP, 사이트 주소·프로젝트 키
5. 그 밖의 도구(선택) — Slack · Notion · Figma · Google 등 MCP 서버 안내와 추가 명령

앱은 토큰·비밀번호를 받거나 저장하지 않습니다. 로그인은 각 도구의 공식 흐름(브라우저)에 맡깁니다.

The wizard walks through character setup and checks the engine (Claude Code or Codex CLI — one is enough), GitHub and MCP connections. The app never asks for or stores tokens; sign-in always goes through each tool's official flow.

## 데이터 위치 / Data

```
~/Library/Application Support/AgentDM/
  config.json              앱 설정(봇 이름, 호칭, 기본 엔진·엔진 권한, Jira, 배포 저장소)
  bot/                     봇 홈 — claude · codex 를 여기서 실행
    SOUL.md  MEMORY.md  skills/  avatar.png  bin/chat.sh
  chats/                   대화(<KEY>.jsonl · <KEY>.meta.json · <KEY>.status)
```

`AGENTDM_HOME=<폴더>` 로 다른 폴더를 쓸 수 있습니다(시험용).

## 연결 안내 / Connections

- **권한(Claude Code)**: 기본 `--permission-mode acceptEdits` + 묻지 않고 쓸 도구 `Read, Grep, Glob, WebSearch, WebFetch, Bash(chat.sh:*)`.
- **권한(Codex CLI)**: `codex exec` 를 샌드박스 `workspace-write`(봇 홈 + 채팅 폴더만 쓰기), 승인 묻기 없음(`approval_policy=never`)으로 돌립니다.
- 둘 다 `config.json` 의 `engine`(`defaultEngine`, `permissionMode`, `allowedTools`, `model`, `codexSandbox`, `codexModel`)에서 바꿉니다. 모든 권한을 건너뛰는 모드는 기본으로 켜지 않습니다.
- **엔진 실패**: 그 채팅의 엔진(claude · codex)이 없거나 로그인이 안 됐으면 채팅에 안내 문장과 [설정 열기] 버튼이 나옵니다. 없는 엔진은 사용량 막대 · `@` 목록에서 "연결 안 됨"으로 보이거나 숨겨집니다.
- **MCP**: claude.ai 커넥터로 켠 도구는 같은 계정으로 로그인한 Claude Code 에서도 보입니다. 직접 붙일 때는 `claude mcp add --scope user --transport http <이름> <주소>` 후 `claude` 안에서 `/mcp` 로 로그인합니다. Codex CLI 는 `codex mcp add <이름> --url <주소>` 후 `codex mcp login <이름>`.

## 개발 / Development

- `scripts/capture-run.sh <임시 데이터 폴더> <캡처 폴더>` — 임시 폴더로 앱을 뒤에서 띄워 마법사 5단계와 채팅 한 번 왕복(`AGENTDM_CAPTURE_ENGINE=claude|codex` 로 엔진 지정, `AGENTDM_CAPTURE_SECOND` 로 이어가기 확인)을 창 캡처(`screencapture -l`)로 남깁니다. 앱은 화면을 직접 캡처하지 않습니다.
- 앞으로의 계획: [docs/roadmap.md](docs/roadmap.md)

## License

MIT. 글꼴은 macOS 시스템 글꼴(SF Pro · Apple SD Gothic Neo)을 쓰며 앱에 따로 넣는 글꼴 파일은 없습니다.

MIT licensed. The app uses the macOS system fonts (SF Pro, Apple SD Gothic Neo); no font files are bundled.

---

Slack 은 Slack Technologies, LLC 의 상표입니다. AgentDM 은 Slack 과 제휴 관계가 없으며 Slack 의 보증을 받지 않았습니다.

Slack is a trademark of Slack Technologies, LLC. AgentDM is not affiliated with or endorsed by Slack.
