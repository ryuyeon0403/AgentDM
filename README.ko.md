# AgentDM

**내 AI 동료에게 DM 하듯 일을 맡기는 macOS 네이티브 채팅 앱. Claude Code 와 Codex CLI 로 움직입니다.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-only-lightgrey)

[English](README.md) · 한국어

![AgentDM 데모: 채팅 열기, 스레드, 이모지 반응, 화면 분할, @ 자동완성](docs/images/demo.gif)

봇에게 이름과 얼굴, 성격을 정해 주고 동료에게 메시지 보내듯 일을 맡기세요. 답은 이 Mac 에 깔린 `claude` 또는 `codex` 명령이 만듭니다. 따로 만들 계정이나 API 키가 없고, 둘 중 하나만 있으면 됩니다.

## 핵심 기능

- **여러 채팅 나란히 보기** — ⌘클릭으로 열을 더해 여러 일을 한 화면에서
- **Slack 같은 스레드 답글과 이모지 반응** — 나도, 봇도
- **`@` 자동완성** — 스킬·에이전트·명령을 이름으로 넣기
- **채팅마다 따로 이어지는 세션** — 채팅별로 Claude Code 나 Codex CLI 를 골라 하던 데서 이어 가기
- **코드 diff 카드** — 채팅 안에서 좌우 또는 한 줄로 변경 확인
- **채팅 트리와 정리** — 하위 작업은 부모 채팅 아래로, 끝난 채팅은 보관

![채팅 세 개를 나란히 본 화면](docs/images/ko/columns.png)

하단 사용량 막대와 Jira 대시보드(선택)도 있습니다. [전체 기능 보기](docs/features.ko.md). 앱은 영어와 한국어를 지원합니다.

## 설치

### 요구 사항

- **Apple Silicon** Mac, **macOS 14 이상**
- **Claude Code 또는 Codex CLI 중 하나**(설치 · 로그인). 설정 마법사가 공식 설치 방법을 안내합니다.
- 소스에서 빌드한다면 Xcode 명령줄 도구: `xcode-select --install`

### 1. 소스에서 빌드 (권장)

```sh
git clone https://github.com/ryuyeon0403/AgentDM.git
cd AgentDM
./build.sh                                  # build/AgentDM.app 이 만들어집니다
cp -R build/AgentDM.app /Applications/
open /Applications/AgentDM.app
```

ad-hoc 서명이라 macOS 가 알림을 막을 수 있습니다. 다른 기능은 그대로 됩니다. 서명 인증서가 있으면 `SIGN_ID="<인증서 이름>" ./build.sh` 로 빌드하세요.

### 2. DMG 내려받기 (아직 릴리스 전)

[Releases](https://github.com/ryuyeon0403/AgentDM/releases) 에 DMG 가 올라오면, 열어서 AgentDM 을 응용 프로그램 폴더로 끌어다 놓으면 됩니다.

이 DMG 는 Apple 공증을 받지 않아 처음 열 때 macOS 가 막습니다. 업데이트한 뒤에도 한 번 더 막습니다. 여는 방법은 이렇습니다.

1. AgentDM 을 한 번 열어 보고 경고 창을 닫습니다.
2. **시스템 설정 → 개인정보 보호 및 보안**으로 갑니다.
3. 아래로 내려 AgentDM 안내 옆의 **그래도 열기**를 누르고 한 번 더 확인합니다.

회사가 관리하는 Mac 이라 허용되지 않거나 이 과정이 내키지 않으면 소스에서 빌드하세요.

## 첫 실행

![설정 마법사: 캐릭터 고르기](docs/images/ko/setup-wizard.png)

짧은 마법사를 마치면 바로 첫 채팅을 시작합니다.

1. **캐릭터** — 이름, 나를 부를 호칭, 성격, 그림
2. **엔진 연결** — Claude Code 와 Codex CLI 상태 확인. 하나만 있으면 됩니다
3. **GitHub · Jira · 그 밖의 도구** — 선택. 필요 없으면 건너뛰세요

로그인은 각 도구의 공식 흐름에서 합니다. AgentDM 은 비밀번호나 토큰을 묻거나 저장하지 않습니다. **⌘,** 로 마법사를 다시 열 수 있습니다.

## 데이터와 권한

채팅과 설정, 봇 캐릭터는 모두 이 Mac 에 있는 일반 파일입니다.

```
~/Library/Application Support/AgentDM/
  config.json    설정: 이름, 기본 엔진, 권한, Jira
  bot/           봇 홈: SOUL.md(캐릭터), MEMORY.md(기억), skills/
  chats/         채팅마다 .jsonl 파일 하나
```

보낸 메시지는 고른 엔진으로 전달되며 그 서비스의 약관을 따릅니다.

**명령 실행 권한**(설정 마법사 → 엔진, 또는 `config.json` 의 `engine.commandAccess`). 앱은 터미널 없이 엔진을 실행하므로 도중에 승인을 물을 수 없습니다. 여기서 허용하지 않은 일은 거절됩니다.

| 설정 | Claude Code | Codex CLI |
| --- | --- | --- |
| **전부 허용**(기본, `all`) | `--permission-mode bypassPermissions` | `danger-full-access` 샌드박스 |
| **파일 편집만 자동 허용**(`edits`) | `--permission-mode acceptEdits`. `git fetch` 같은 명령은 거절 | `workspace-write` 샌드박스(봇 홈·채팅 폴더·임시 폴더, 네트워크 없음) |
| **매번 거절**(`none`) | `--permission-mode default`. 읽기·검색만 | `read-only` 샌드박스 |

**전부 허용**이면 봇이 묻지 않고 이 Mac 에서 내 계정 권한으로 명령을 실행합니다. `claude`·`codex` 를 모든 확인을 끄고 실행하는 것과 같습니다. 부담스러우면 좁은 설정을 고르세요. 읽기·검색·웹 보기는 늘 허용되고, Codex 는 승인을 묻지 않습니다.

## 로드맵

- **워커** — 긴 코딩 작업을 별도 git worktree 에서 돌리고 스레드로 보고
- **항목 장부** — 채팅·워커·일감이 어디까지 왔는지 한곳에서 보기

자세한 내용은 [로드맵](docs/roadmap.ko.md)에 있습니다.

## 기여하기

버그 제보, 아이디어, 번역, 풀 리퀘스트 모두 환영합니다. 빌드·확인·언어 추가 방법은 [CONTRIBUTING.md](CONTRIBUTING.md)(영어)에 있습니다. 이슈는 한국어로 써도 됩니다.

## 라이선스

[MIT](LICENSE). 글꼴은 macOS 시스템 글꼴을 쓰며 앱에 따로 넣은 글꼴은 없습니다.

## 상표

AgentDM 은 독립 프로젝트이며 Anthropic, OpenAI, Atlassian, Slack 과 제휴하거나 보증받은 관계가 아닙니다. Claude, Codex, Jira, Slack 은 각 소유자의 상표입니다.
