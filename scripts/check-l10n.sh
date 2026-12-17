#!/bin/zsh
# Checks translations against the source: ./scripts/check-l10n.sh
#   - every L("…") key in Sources/ has an entry in each Resources/<lang>.lproj/Localizable.strings (except en, the source language)
#   - no unused entries, and placeholders (%@, %lld …) match the key
#   - every t('…') key in dashboard/ has an entry in Dashboard.strings
#   - no Korean left in string literals or page markup (data lists that match Jira status names are allowed below)
set -euo pipefail
cd "${0:A:h}/.."
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir "$T/data"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -Onone -j "$(sysctl -n hw.ncpu)" Sources/*.swift -o "$T/app" \
  -emit-localized-strings -emit-localized-strings-path "$T/data" 2> "$T/err" || { cat "$T/err"; exit 1; }
for f in Resources/*.lproj/*.strings*(N); do plutil -lint -s "$f"; plutil -convert json -o "$T/${f:h:t:r}.${f:t}.json" "$f"; done
python3 scripts/check-l10n.py "$T"
