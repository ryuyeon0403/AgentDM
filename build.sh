#!/bin/zsh
# BotChat.app 빌드 · 서명 · 등록.   사용법: ./build.sh
#   APP_NAME   앱 이름(기본 BotChat)               BUNDLE_ID  번들 ID(기본 dev.botchat.app)
#   SIGN_ID    코드 서명 인증서(기본 '-' = ad-hoc)  OUT_DIR    .app 을 만들 폴더(기본 ./build)
#   RELEASE=1  배포용: 글꼴 라이선스 원문(fonts/OFL.txt)도 번들에 넣는다
# ad-hoc 서명이면 macOS 알림 권한이 거부될 수 있다(채팅은 그대로 된다). 알림까지 쓰려면 개발자 인증서로 SIGN_ID 를 주자.
set -euo pipefail
H="${0:A:h}"; cd "$H"
APP_NAME="${APP_NAME:-BotChat}"
BUNDLE_ID="${BUNDLE_ID:-dev.botchat.app}"
SIGN_ID="${SIGN_ID:--}"
OUT_DIR="${OUT_DIR:-$H/build}"
APP="$OUT_DIR/$APP_NAME.app"
EXE="botchat"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/scripts" "$APP/Contents/Resources/dashboard/parts"
sed -e "s/__APP_NAME__/$APP_NAME/g" -e "s/__BUNDLE_ID__/$BUNDLE_ID/g" -e "s/__EXE__/$EXE/g" Info.plist > "$APP/Contents/Info.plist"
for L in ko en Base; do
  mkdir -p "$APP/Contents/Resources/$L.lproj"
  printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n' "$APP_NAME" "$APP_NAME" > "$APP/Contents/Resources/$L.lproj/InfoPlist.strings"
done
# Lato (SIL OFL 1.1) — 앱이 시작할 때 이 프로세스에만 등록한다. 라이선스 원문은 fonts/OFL.txt.
# 평소 빌드에는 ttf 만 넣는다(OFL.txt 첫 줄의 연락처 메일이 일부 보안 프로그램의 민감정보 검출에 걸린다).
# 배포용 패키지를 만들 때만 RELEASE=1 로 라이선스 원문을 함께 넣는다.
cp fonts/Lato-Regular.ttf fonts/Lato-Bold.ttf fonts/Lato-Black.ttf "$APP/Contents/Resources/"
[[ "${RELEASE:-}" == 1 ]] && cp fonts/OFL.txt "$APP/Contents/Resources/OFL.txt"
cp scripts/cli-status.sh scripts/usage-pty.py scripts/usage-parse.py "$APP/Contents/Resources/scripts/"
chmod +x "$APP/Contents/Resources/scripts/cli-status.sh"
cp dashboard/index.html dashboard/dash.js "$APP/Contents/Resources/dashboard/"
cp dashboard/parts/drawer.css dashboard/parts/drawer.html dashboard/parts/drawer.js "$APP/Contents/Resources/dashboard/parts/"
# 앱 아이콘: 저작권 없는 기본 도형으로 만든다(scripts/make-icon.swift). 실패해도 빌드는 계속.
if [[ ! -f build/AppIcon.icns ]]; then
  mkdir -p build
  swift scripts/make-icon.swift build/AppIcon.iconset >/dev/null 2>&1 && iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns || true
fi
[[ -f build/AppIcon.icns ]] && cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$APP/Contents/MacOS/$EXE"
codesign --force --options runtime -s "$SIGN_ID" "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" || true
codesign --verify --strict "$APP" && echo "built: $APP"
