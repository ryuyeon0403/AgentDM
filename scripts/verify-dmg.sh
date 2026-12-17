#!/bin/zsh
# DMG 확인: 마운트 → 내용·버전·서명 확인 → (--launch) 앱을 뒤에서 띄웠다 종료 → 언마운트.
#   사용법: scripts/verify-dmg.sh <dmg> [--launch]
# Finder 창을 열지 않고(-nobrowse), 앱은 시험 하네스 모드(거의 투명한 창 · 포커스와 알림 권한을 건드리지 않음)와
# 임시 AGENTDM_HOME 으로 띄운다. 하네스가 창 위치 등을 사용자 설정에 남기므로 실행 전 설정을 떠 두었다가 되돌린다.
# 오너가 쓰는 다른 AgentDM 은 건드리지 않는다(마운트 경로의 프로세스만 종료).
set -euo pipefail
H="${0:A:h:h}"
(( $# >= 1 )) || { print -u2 "사용법: $0 <dmg> [--launch]"; exit 2; }
DMG="${1:A}"; LAUNCH="${2:-}"
VERSION="$(<"$H/VERSION")"
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
WORK="$(mktemp -d)"; WORK="${WORK:A}"; MNT="$WORK/mnt"; mkdir "$MNT"
DOMAIN=dev.agentdm.app; PREFS=""
APP="$MNT/AgentDM.app"; EXE="$APP/Contents/MacOS/agentdm"; PID=""
die() { print -u2 -- "실패: $*"; exit 1; }
restore_prefs() {
  [[ -n "$PREFS" ]] || return 0
  defaults delete "$DOMAIN" 2>/dev/null || true
  defaults import "$DOMAIN" "$PREFS" || { cp "$PREFS" "$TMPDIR/agentdm-prefs-backup.plist"; print -u2 "설정 되돌리기 실패: 백업 $TMPDIR/agentdm-prefs-backup.plist"; }
  PREFS=""
}
# 앱이 끝나도 앱이 띄운 사용량 조회(번들 안 cli-status.sh, 약 20초)가 남아 볼륨을 잡는다(hdiutil exit 16 = busy).
# 이 마운트의 파일을 연 zsh · python3 만 끝내고 언마운트한다.
unmount() {
  local i p
  for i in {1..10}; do
    for p in $(lsof -t -a -c '/^(zsh|python3?)$/i' -- "$MNT" 2>/dev/null || true); do kill "$p" 2>/dev/null || true; done
    hdiutil detach -quiet "$MNT" && return 0
    sleep 1
  done
  return 1
}
cleanup() {
  [[ -z "$PID" ]] || { kill "$PID" 2>/dev/null && sleep 1; } || true
  restore_prefs
  if mount | grep -qF " on $MNT "; then
    [[ -z "$LAUNCH" ]] || "$LSREG" -u "$APP" 2>/dev/null || true
    unmount || hdiutil detach -quiet -force "$MNT" || return 0
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

hdiutil verify -quiet "$DMG"
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$MNT" "$DMG"
print "마운트: $MNT"
[[ "$(readlink "$MNT/Applications")" == /Applications ]] || die "Applications 바로가기 없음"
for k in CFBundleShortVersionString CFBundleVersion; do
  v="$(plutil -extract $k raw "$APP/Contents/Info.plist")"
  [[ "$v" == "$VERSION" ]] || die "$k=$v, VERSION=$VERSION"
done
[[ -f "$APP/Contents/Resources/LICENSE" ]] || die "LICENSE 없음"
# 화면 언어: 저장소의 Resources/<언어>.lproj 와 대시보드 번역이 빠짐없이 들어갔는지 본다.
for f in "$H"/Resources/*.lproj/*; do
  cmp -s "$f" "$APP/Contents/Resources/${f:h:t}/${f:t}" || die "언어 파일 없음 또는 다름: ${f:h:t}/${f:t}"
done
cmp -s "$H/dashboard/i18n.js" "$APP/Contents/Resources/dashboard/i18n.js" || die "대시보드 i18n.js 없음 또는 다름"
print "언어 $(print -- "$APP"/Contents/Resources/*.lproj(N:t:r))"
print "버전 $VERSION"
"$H/scripts/check-arch.sh" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dvv "$APP" 2>&1 | grep -E '^(CodeDirectory|Signature|Authority|TeamIdentifier)'
codesign -dvv "$APP" 2>&1 | grep 'flags=.*runtime' >/dev/null || die "hardened runtime 이 꺼져 있음"
# 미공증이면 거절되는 것이 정상이라 결과만 보여 준다.
print "spctl(앱): $(spctl -a -t exec -vv "$APP" 2>&1 | tr '\n' ' ' || true)"
print "spctl(DMG): $(spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1 | tr '\n' ' ' || true)"

if [[ "$LAUNCH" == "--launch" ]]; then
  DATA="$WORK/home"; mkdir "$DATA"
  ps -axo comm= | grep '/AgentDM.app/Contents/MacOS/agentdm$' >/dev/null && die "다른 AgentDM 이 실행 중 — 설정이 섞이지 않게 종료한 뒤 다시 하세요"
  defaults export "$DOMAIN" "$WORK/prefs.plist"; PREFS="$WORK/prefs.plist"
  open -g -n --env AGENTDM_HOME="$DATA" --env AGENTDM_STRESS=1 --env AGENTDM_DEMO_USAGE=1 "$APP"
  for i in {1..40}; do PID="$(pgrep -f "^$EXE" | head -1 || true)"; [[ -n "$PID" ]] && break; sleep 0.25; done
  [[ -n "$PID" ]] || die "앱이 뜨지 않음"
  sleep 6
  kill -0 "$PID" 2>/dev/null || die "앱이 곧바로 죽음: $(cat "$DATA/agentdm.log" 2>/dev/null)"
  [[ -x "$DATA/bot/bin/chat.sh" ]] || die "첫 실행 초기화가 안 됨(bot/bin/chat.sh 없음)"
  print "실행 확인: pid $PID, 6초 동안 살아 있고 임시 데이터 폴더를 만듦"
  kill "$PID"
  for i in {1..40}; do kill -0 "$PID" 2>/dev/null || break; sleep 0.25; done
  kill -0 "$PID" 2>/dev/null && die "앱이 종료되지 않음"
  PID=""; restore_prefs; print "종료 확인"
  "$LSREG" -u "$APP" 2>/dev/null || true
fi
unmount || die "언마운트 실패"
print "언마운트 확인 · 모두 통과"
