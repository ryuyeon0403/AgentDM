#!/bin/zsh
# 배포용 DMG 만들기: 릴리스 빌드 → 서명 → DMG → (자격 증명이 있으면) 공증·staple → SHA256.
#   사용법: scripts/package.sh            결과: build/dist/AgentDM-<VERSION>.dmg · .dmg.sha256
# 아무 변수도 주지 않으면 ad-hoc 서명(미공증) DMG 를 만든다 — 지금의 공개 방식. 아래는 나중에 공증을 켤 때만 쓴다.
#   SIGN_IDENTITY    "Developer ID Application: …" 이름 또는 그 인증서의 SHA-1. 없으면 ad-hoc('-') 서명 = 미공증.
#   NOTARY_PROFILE   notarytool store-credentials 로 만든 키체인 프로필 이름. 있을 때만 공증한다.
#   NOTARY_KEYCHAIN  (선택) 그 프로필이 든 키체인 파일. 없으면 로그인 키체인.
# 비밀번호·앱 암호는 이 스크립트가 받지도 저장하지도 않는다. 자세한 순서: docs/release.ko.md
#
# entitlements 는 일부러 주지 않는다(hardened runtime 만 켠다). 앱은 샌드박스가 아니므로
#   네트워크(URLSession) · 자식 프로세스(claude, codex, git …) · 파일 접근에는 entitlement 가 필요 없고,
#   WKWebView 의 JIT 는 시스템의 별도 프로세스에서 돈다. 카메라·마이크·Apple Events·외부 dylib 도 쓰지 않는다.
#   나중에 그런 기능을 넣으면 entitlements 파일을 만들어 아래 app 서명에 --entitlements 로 넘긴다.
set -euo pipefail
H="${0:A:h:h}"; cd "$H"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
NOTARY_KEYCHAIN="${NOTARY_KEYCHAIN:-}"
VERSION="$(<VERSION)"
NAME="AgentDM"
DIST="$H/build/dist"
APP="$H/build/release/$NAME.app"
DMG="$DIST/$NAME-$VERSION.dmg"
die() { print -u2 -- "오류: $*"; exit 1; }
step() { print -- "\n── $*"; }

if [[ -n "$NOTARY_PROFILE" && "$SIGN_IDENTITY" == "-" ]]; then
  die "NOTARY_PROFILE 이 있는데 SIGN_IDENTITY 가 없습니다. ad-hoc 서명은 공증할 수 없습니다."
fi
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

step "릴리스 빌드 $VERSION"
RELEASE=1 APP_NAME="$NAME" BUNDLE_ID=dev.agentdm.app SIGN_ID=- OUT_DIR="$H/build/release" ./build.sh
[[ -f "$APP/Contents/Resources/AppIcon.icns" ]] || die "앱 아이콘이 없습니다(scripts/make-icon.swift 실패)."
scripts/check-arch.sh "$APP"

step "앱 서명"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --options runtime -s - "$APP"
else
  codesign --force --options runtime --timestamp -s "$SIGN_IDENTITY" "$APP"
  codesign -dvv "$APP" 2>&1 | grep '^Authority=Developer ID Application:' >/dev/null \
    || die "SIGN_IDENTITY 가 Developer ID Application 인증서가 아닙니다(Apple Development 로는 배포할 수 없습니다)."
fi
codesign --verify --deep --strict --verbose=2 "$APP"

step "DMG 만들기"
mkdir -p "$DIST" "$WORK/dmg"
rm -f "$DMG" "$DMG.sha256"
ditto "$APP" "$WORK/dmg/$NAME.app"
ln -s /Applications "$WORK/dmg/Applications"
# CI 러너에서 hdiutil 이 가끔 'Resource busy' 로 실패해 몇 번 다시 해 본다.
for i in 1 2 3; do
  hdiutil create -quiet -volname "$NAME" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO -ov "$DMG" && break
  (( i < 3 )) || die "hdiutil create 실패"
  sleep 5
done
[[ "$SIGN_IDENTITY" == "-" ]] || codesign --force --timestamp -s "$SIGN_IDENTITY" "$DMG"

if [[ -n "$NOTARY_PROFILE" ]]; then
  step "공증(보통 몇 분 걸립니다)"
  cred=(--keychain-profile "$NOTARY_PROFILE")
  [[ -z "$NOTARY_KEYCHAIN" ]] || cred+=(--keychain "$NOTARY_KEYCHAIN")
  # 거절돼도 종료 코드가 0 일 수 있으므로 결과의 status 를 직접 본다.
  xcrun notarytool submit "$DMG" "${cred[@]}" --wait --output-format plist > "$WORK/notary.plist" \
    || { cat "$WORK/notary.plist" >&2; die "notarytool submit 실패"; }
  st="$(plutil -extract status raw "$WORK/notary.plist")"
  id="$(plutil -extract id raw "$WORK/notary.plist")"
  if [[ "$st" != "Accepted" ]]; then
    xcrun notarytool log "$id" "${cred[@]}" >&2 || true
    die "공증 거절: $st (제출 ID $id)"
  fi
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl -a -t open --context context:primary-signature -vv "$DMG"
fi

step "SHA256"
( cd "$DIST" && shasum -a 256 "${DMG:t}" | tee "${DMG:t}.sha256" )
print -- "DMG: $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
if [[ -z "$NOTARY_PROFILE" ]]; then
  print -- ""
  print -- "############################################################"
  print -- "##   미공증 DMG  /  NOT NOTARIZED                          ##"
  if [[ "$SIGN_IDENTITY" == "-" ]]; then
  print -- "##   ad-hoc 서명입니다. 받는 사람의 Mac 이 처음 실행을 막습니다.  ##"
  else
  print -- "##   서명은 됐지만 공증 전이라 처음 실행이 막힙니다.          ##"
  fi
  print -- "##   릴리스 본문에 여는 방법을 꼭 적으세요(docs/release.ko.md) ##"
  print -- "############################################################"
fi
