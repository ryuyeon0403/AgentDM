#!/bin/zsh
# 앱 안의 모든 Mach-O(실행 파일 · 라이브러리)가 arm64 하나뿐인지 검사한다. 사용법: scripts/check-arch.sh <앱>
set -euo pipefail
n=0
for f in "$1"/**/*(.DN); do
  a="$(lipo -archs "$f" 2>/dev/null)" || continue   # Mach-O 가 아닌 파일
  [[ "$a" == arm64 ]] || { print -u2 "실패: $f 아키텍처가 '$a' (arm64 만 허용)"; exit 1; }
  (( ++n ))
done
(( n > 0 )) || { print -u2 "실패: $1 에 실행 파일이 없음"; exit 1; }
print "아키텍처 arm64 단독 (Mach-O ${n}개 검사)"
