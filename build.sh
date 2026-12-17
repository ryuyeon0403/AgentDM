#!/bin/zsh
# AgentDM.app 빌드 · 서명 · 등록.   사용법: ./build.sh
#   APP_NAME   앱 이름(기본 AgentDM)               BUNDLE_ID  번들 ID(기본 dev.agentdm.app)
#   SIGN_ID    코드 서명 인증서(기본 '-' = ad-hoc)  OUT_DIR    .app 을 만들 폴더(기본 ./build)
#   RELEASE=1  배포용: 앱 안에 LICENSE 포함, LaunchServices 등록 생략(scripts/package.sh 가 쓴다)
# Apple Silicon(arm64) 전용이다. Info.plist 도 네이티브 실행만 허용한다(LSRequiresNativeExecution).
# 버전은 VERSION 파일 한 곳에서만 고친다(Info.plist 의 __VERSION__ 자리에 들어간다).
# ad-hoc 서명이면 macOS 알림 권한이 거부될 수 있다(채팅은 그대로 된다). 알림까지 쓰려면 개발자 인증서로 SIGN_ID 를 주자.
set -euo pipefail
H="${0:A:h}"; cd "$H"
APP_NAME="${APP_NAME:-AgentDM}"
BUNDLE_ID="${BUNDLE_ID:-dev.agentdm.app}"
SIGN_ID="${SIGN_ID:--}"
OUT_DIR="${OUT_DIR:-$H/build}"
APP="$OUT_DIR/$APP_NAME.app"
EXE="agentdm"
RELEASE="${RELEASE:-0}"
VERSION="$(<VERSION)"
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "VERSION 은 1.2.3 꼴이어야 합니다: '$VERSION'" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/scripts" "$APP/Contents/Resources/dashboard/parts"
sed -e "s/__APP_NAME__/$APP_NAME/g" -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" -e "s/__EXE__/$EXE/g" -e "s/__VERSION__/$VERSION/g" Info.plist > "$APP/Contents/Info.plist"
# 화면 글자: Resources/<언어>.lproj (영어가 기본, 새 언어는 폴더만 더하면 된다). 키 검사는 scripts/check-l10n.sh
for D in Resources/*.lproj; do
  L="${D:t:r}"
  cp -R "$D" "$APP/Contents/Resources/$L.lproj"
  printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n' "$APP_NAME" "$APP_NAME" > "$APP/Contents/Resources/$L.lproj/InfoPlist.strings"
done
# 글꼴은 시스템 글꼴(SF Pro · Apple SD Gothic Neo)만 쓴다 — 번들에 넣는 글꼴 파일은 없다.
cp scripts/cli-status.sh scripts/usage-pty.py scripts/usage-parse.py "$APP/Contents/Resources/scripts/"
chmod +x "$APP/Contents/Resources/scripts/cli-status.sh"
cp dashboard/index.html dashboard/i18n.js dashboard/dash.js "$APP/Contents/Resources/dashboard/"
cp dashboard/parts/drawer.css dashboard/parts/drawer.html dashboard/parts/drawer.js "$APP/Contents/Resources/dashboard/parts/"
# 앱 아이콘: 저작권 없는 기본 도형으로 만든다(scripts/make-icon.swift). 실패해도 빌드는 계속.
if [[ ! -f build/AppIcon.icns ]]; then
  mkdir -p build
  swift scripts/make-icon.swift build/AppIcon.iconset >/dev/null 2>&1 && iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns || true
fi
[[ -f build/AppIcon.icns ]] && cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

[[ "$RELEASE" == 1 ]] && cp LICENSE "$APP/Contents/Resources/LICENSE"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o "$APP/Contents/MacOS/$EXE"
codesign --force --options runtime -s "$SIGN_ID" "$APP"
[[ "$RELEASE" == 1 ]] || /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" || true
codesign --verify --strict "$APP" && echo "built: $APP"
