#!/bin/zsh
# 채팅앱 @ 자동완성의 Claude 명령(/status /cost /mcp /doctor /help)을 봇이 대신 답할 때 쓰는 도우미.
# 사용법: cli-status.sh status|usage|cost|mcp|doctor|help   (앱 번들 Resources/scripts/ 에 들어 있다)
# CLI 화면 명령은 채팅으로 실행되지 않으니 같은 내용을 명령으로 뽑아 답한다.
# 계정 이메일·조직 ID·토큰은 출력하지 않는다.
# claude 나 codex 중 없는 쪽은 'not connected'로만 알리고 넘어간다(엔진은 둘 중 하나만 있어도 된다).
cmd="${1:-help}"
# AGENTDM_CLAUDE_BIN · AGENTDM_CODEX_BIN(시험용 덮어쓰기)이 있으면 그 경로로만 판단한다.
has_claude() { if [[ -n "${AGENTDM_CLAUDE_BIN:-}" ]]; then [[ -x "$AGENTDM_CLAUDE_BIN" ]]; else command -v claude >/dev/null 2>&1; fi; }
has_codex() { if [[ -n "${AGENTDM_CODEX_BIN:-}" ]]; then [[ -x "$AGENTDM_CODEX_BIN" ]]; else command -v codex >/dev/null 2>&1; fi; }
case "$cmd" in
  status)
    if has_codex; then
      echo "Codex: $(codex --version 2>/dev/null) · $(codex login status 2>&1 | head -1)"
    else
      echo "Codex: not connected"
    fi
    if ! has_claude; then echo "Claude Code: not connected"; exit 0; fi
    echo "Version: $(claude --version 2>/dev/null)"
    echo "Path: $(command -v claude)"
    claude auth status 2>/dev/null | python3 -c '
import json,sys
d=json.load(sys.stdin)
print("Signed in:", "yes" if d.get("loggedIn") else "no", "/", d.get("authMethod",""), "/", d.get("planTier") or d.get("subscriptionType",""))
print("Sign-in expires:", (d.get("loginExpiresAt") or "")[:10])'
    ;;
  usage)
    # 남은 사용량: 숨은 PTY로 claude /usage 를 열어 읽는다(토큰 안 씀, 약 20초). 출력 = 이름|사용%|남은%|초기화
    d="$(dirname "$0")"; out=$(mktemp)
    has_claude && python3 "$d/usage-pty.py" "${AGENTDM_BOT_HOME:-$HOME}" "$out" 2>/dev/null
    python3 "$d/usage-parse.py" "$out"
    rm -f "$out"
    ;;
  cost)
    python3 - <<'EOF'
import json,glob,os,datetime
today=datetime.datetime.now().astimezone().date()
tot={"input":0,"output":0,"cache_read":0,"cache_write":0}; msgs=0
for f in glob.glob(os.path.expanduser("~/.claude/projects/*/*.jsonl")):
    if datetime.date.fromtimestamp(os.path.getmtime(f))<today: continue
    for line in open(f,errors="ignore"):
        try: o=json.loads(line)
        except Exception: continue
        ts=o.get("timestamp","")
        if not ts: continue
        try: d=datetime.datetime.fromisoformat(ts.replace("Z","+00:00")).astimezone().date()
        except Exception: continue
        if d!=today: continue
        u=(o.get("message") or {}).get("usage")
        if not u: continue
        msgs+=1
        tot["input"]+=u.get("input_tokens",0); tot["output"]+=u.get("output_tokens",0)
        tot["cache_read"]+=u.get("cache_read_input_tokens",0); tot["cache_write"]+=u.get("cache_creation_input_tokens",0)
print(f"Today ({today}): {msgs:,} Claude Code responses")
print(f"Input {tot['input']:,} · output {tot['output']:,} · cache read {tot['cache_read']:,} · cache write {tot['cache_write']:,} tokens")
EOF
    ;;
  mcp)
    if ! has_claude; then
      echo "Claude Code: not connected"
      has_codex && codex mcp list 2>&1 | sed '/^$/d'
      exit 0
    fi
    ( cd /tmp && claude mcp list 2>&1 | grep -v "Checking MCP" | sed '/^$/d' ) &
    p=$!; ( sleep 60; kill $p 2>/dev/null ) & w=$!; wait $p; kill $w 2>/dev/null
    ;;
  doctor)
    has_codex && echo "Codex: $(codex --version 2>/dev/null) · $(codex login status 2>&1 | head -1)" || echo "Codex: not connected"
    if ! has_claude; then echo "Claude Code: not connected"; exit 0; fi
    echo "Version: $(claude --version 2>/dev/null)"
    echo "Path: $(command -v claude)"
    echo "Config folder: $HOME/.claude"
    claude auth status >/dev/null 2>&1 && echo "Sign-in: OK" || echo "Sign-in: problem"
    echo "MCP connection problems:"
    ( cd /tmp && claude mcp list 2>&1 | grep -E "Needs authentication|Failed|✘" | sed 's/^/  /' ) || true
    ;;
  help|*)
    has_claude || { echo "Claude Code is not connected, so Claude commands are unavailable. /status, /mcp and /doctor show the Codex status."; exit 0; }
    echo "Claude commands that work in chat: /status /usage /cost /mcp /doctor /help"
    echo "/clear, /model, /resume and similar only work in the Claude terminal UI."
    ;;
esac
