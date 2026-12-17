# AgentDM 배포하기

[English](release.md)

AgentDM 은 **Apple Silicon 전용, macOS 14 이상**입니다. Intel 빌드는 없습니다.

지금은 **ad-hoc 서명만 하고 공증하지 않은** DMG 로 릴리스합니다. 사용자는 시스템 설정에서 한 번 허용해야 하고, 여는 방법은 릴리스 본문에 적힙니다. 서명과 공증은 나중에 스크립트를 고치지 않고 켤 수 있습니다.

## 지금: 서명 없이 릴리스하는 순서

Apple 계정도 비밀값도 필요 없습니다.

1. `VERSION` 을 고치고(버전은 여기 한 곳에만 있습니다) 커밋해 `main` 에 머지합니다.
2. (선택) 내 Mac 에서 먼저 확인합니다. `--launch` 는 앱을 임시 데이터 폴더로 뒤에서 띄웠다가 종료합니다.

```sh
scripts/package.sh
scripts/verify-dmg.sh "build/dist/AgentDM-$(cat VERSION).dmg" --launch
```

3. 그 커밋에 태그를 답니다. 태그가 `v` + `VERSION` 과 다르면 워크플로가 멈춥니다.

```sh
git checkout main && git pull
git tag "v$(cat VERSION)" && git push origin "v$(cat VERSION)"
```

4. **Release** 워크플로가 `AgentDM-<버전>.dmg` 와 `.sha256` 을 붙인 릴리스 **초안**을 만듭니다. 아직 공개되지 않습니다.
5. 초안을 확인합니다. 본문에 "not notarized" 경고와 **How to open it** 이 있어야 합니다. 브라우저로 DMG 를 내려받아 그 순서대로 직접 열어 보세요. 다른 Mac 이면 더 좋습니다.
6. **Publish release** 를 누릅니다.

### 사용자가 겪는 일

macOS 가 첫 실행을 막습니다. **시스템 설정 → 개인정보 보호 및 보안**에서 **그래도 열기**를 누르고 한 번 더 확인하면 열립니다. 업데이트할 때마다 다시 해야 합니다. 회사가 관리하는 Mac 에서는 아예 허용되지 않을 수 있습니다. ad-hoc 서명 앱은 macOS 알림도 거절될 수 있지만 채팅은 됩니다.

안내는 이 방법으로만 하세요. 터미널에서 quarantine 속성을 지우라고 권하지 마세요. macOS 의 검사를 통째로 건너뛰게 됩니다.

## 나중에(선택): 서명 · 공증 켜기

한 번만 하면 됩니다. 그 뒤에도 릴리스 순서는 위와 같지만 앱이 막히지 않고 열리고, 릴리스 본문도 저절로 "notarized" 로 바뀝니다.

### 1. Apple Developer Program 가입

<https://developer.apple.com/programs/enroll/> 에서 가입합니다(유료, 1년 단위). 가입이 승인되면 <https://developer.apple.com/account> 의 *멤버십 세부사항*에서 10자리 **팀 ID(Team ID)** 를 적어 둡니다.

멤버십에 등록된 이름은 앱 서명을 들여다보는 누구에게나 보입니다. 개인 계정이면 법적 실명입니다.

### 2. Developer ID Application 인증서 만들기

계정 소유자(Account Holder)만 만들 수 있습니다.

1. Xcode → 설정 → Accounts → 내 팀 선택 → **Manage Certificates…**
2. **+** → **Developer ID Application**. ("Apple Development"와 "Developer ID Installer"는 다른 인증서라 쓸 수 없습니다.)
3. 잘 만들어졌는지 확인하고, 따옴표 안의 이름 전체를 복사해 둡니다.

```sh
security find-identity -v -p codesigning | grep "Developer ID Application"
```

### 3. 앱 전용 암호 만들기

<https://account.apple.com> → 로그인 및 보안 → **앱 암호**에서 `agentdm-notary` 라는 이름으로 하나 만듭니다. Apple 계정 비밀번호와는 다른 것입니다.

### 4. 내 Mac 에 notarytool 프로필로 저장

```sh
xcrun notarytool store-credentials agentdm-notary
```

API 키를 묻는 질문은 Return 을 눌러 건너뛰고, Apple 계정 · 앱 전용 암호 · 팀 ID 를 차례로 입력합니다. 값은 이 저장소가 아니라 내 로그인 키체인에 저장됩니다.

이제 내 Mac 에서 공증된 DMG 를 이렇게 만들 수 있습니다.

```sh
SIGN_IDENTITY="Developer ID Application: 이름 (팀ID)" \
NOTARY_PROFILE=agentdm-notary \
scripts/package.sh
```

### 5. GitHub Secrets 등록

GitHub Actions 로 릴리스를 만들 때만 필요합니다.

1. 키체인 접근 → 로그인 → 나의 인증서에서 Developer ID Application 인증서를 오른쪽 클릭 → **내보내기…** → `.p12` 로 저장하면서 암호를 정합니다. **이 저장소 바깥**에 저장하세요.
2. 비밀값 다섯 개를 등록합니다. 아래 명령은 값을 따로 물어보므로 셸 기록에 남지 않습니다.

```sh
base64 -i ~/Desktop/certificate.p12 | gh secret set MACOS_CERTIFICATE_P12 -R ryuyeon0403/AgentDM
gh secret set MACOS_CERTIFICATE_PASSWORD -R ryuyeon0403/AgentDM
gh secret set APPLE_ID -R ryuyeon0403/AgentDM
gh secret set APPLE_TEAM_ID -R ryuyeon0403/AgentDM
gh secret set APPLE_APP_PASSWORD -R ryuyeon0403/AgentDM
```

| 이름 | 값 |
|---|---|
| `MACOS_CERTIFICATE_P12` | `.p12` 파일을 base64 로 바꾼 것 |
| `MACOS_CERTIFICATE_PASSWORD` | 내보낼 때 정한 암호 |
| `APPLE_ID` | 내 Apple 계정 |
| `APPLE_TEAM_ID` | 1단계의 팀 ID |
| `APPLE_APP_PASSWORD` | 3단계의 앱 전용 암호 |

3. `.p12` 는 안전한 곳(암호 관리자)으로 옮기고 데스크탑에 있는 파일은 지웁니다. 이 파일과 암호를 가진 사람은 내 이름으로 앱에 서명할 수 있습니다.

다섯 개를 모두 넣거나 하나도 넣지 마세요. 하나도 없으면 미공증 DMG 를 만들고 릴리스 본문에 그렇게 적습니다. 일부만 있으면 멈춥니다.

## Homebrew cask

`packaging/agentdm.rb` 는 초안입니다. 공증된 릴리스를 공개하기 전에는 배포하지 마세요. 공개한 다음 `homebrew-tap` 저장소를 만들어 `Casks/agentdm.rb` 로 복사하고, `version` 과 `sha256`(`.sha256` 파일의 값)을 채웁니다.

## 스크립트

| 명령 | 하는 일 |
|---|---|
| `./build.sh` | 개발용 로컬 빌드 |
| `scripts/package.sh` | 릴리스 빌드 → 서명 → DMG → 공증(설정했을 때) → SHA-256. 결과는 `build/dist/` |
| `scripts/verify-dmg.sh <dmg> [--launch]` | 마운트해서 내용 · 버전 · 아키텍처 · 서명 확인, 원하면 앱을 띄웠다 종료 |

앱은 hardened runtime 을 켜고 entitlements 없이 서명합니다. 샌드박스 앱이 아니라서 네트워크 접근이나 `claude` · `codex` · `git` 실행에는 entitlement 가 필요 없습니다. 대신 에이전트가 AppleScript(`osascript`)로 다른 앱을 조작하려 하면 macOS 가 거절할 수 있습니다. 허용하려면 `com.apple.security.automation.apple-events` entitlement 와 `NSAppleEventsUsageDescription` 문구를 넣어야 합니다.

## 공증이 실패하면

`scripts/package.sh` 가 Apple 의 로그를 보여 줍니다. 다시 보려면:

```sh
xcrun notarytool history --keychain-profile agentdm-notary
xcrun notarytool log <제출 ID> --keychain-profile agentdm-notary
```
