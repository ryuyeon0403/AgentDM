# 남은 사용량 읽기. 출력 한 줄 = 공급자|구간|사용%|초기화(유닉스 초, 모르면 0)
#  claude: usage-pty.py 가 뽑은 /usage 화면 글자(인자 1)에서 세션·주간·Fable
#  codex : ~/.codex/sessions 최신 기록의 rate_limits(primary=5시간, secondary=주간)
import datetime as dt
import glob
import json
import os
import re
import sys

now = dt.datetime.now().astimezone()


def parse_reset(s):
    """'2:30pm (Asia/Seoul) · …' 또는 'Dec 18 at 8pm (Asia/Seoul)' → 유닉스 초."""
    s = s.split(" (")[0].strip()
    m = re.match(r"(?:([A-Z][a-z]{2}) (\d{1,2}) at )?(\d{1,2})(?::(\d{2}))?\s*([ap]m)", s, re.I)
    if not m:
        return 0
    mon, day, h, mi, ap = m.groups()
    h = int(h) % 12 + (12 if ap.lower() == "pm" else 0)
    mi = int(mi or 0)
    if mon:
        d = dt.datetime.strptime(f"{mon} {day} {now.year}", "%b %d %Y").replace(tzinfo=now.tzinfo)
        t = d.replace(hour=h, minute=mi)
        if t < now - dt.timedelta(days=180):
            t = t.replace(year=now.year + 1)
    else:
        t = now.replace(hour=h, minute=mi, second=0, microsecond=0)
        if t < now:
            t += dt.timedelta(days=1)
    return int(t.timestamp())


found = False
if len(sys.argv) > 1 and os.path.exists(sys.argv[1]):
    t = re.sub(r"\s+", " ", open(sys.argv[1], errors="ignore").read())
    rows = [
        ("session", r"Current session.*?(\d+)% ?used ?Resets (.*?)(?= Current| What|$)"),
        ("week", r"Current week \(all models\).*?(\d+)% ?used ?Resets (.*?)(?= What| Current|$)"),
        ("fable", r"Current week \(Fable\).*?(\d+)% ?used ?Resets (.*?)(?= What| Current|$)"),
    ]
    for name, pat in rows:
        m = re.search(pat, t)
        if m:
            found = True
            print(f"claude|{name}|{int(m.group(1))}|{parse_reset(m.group(2))}")
if not found:
    print("claude|error|0|0")

# Codex: 가장 최근 세션 파일부터 codex 한도 기록을 찾는다.
files = sorted(glob.glob(os.path.expanduser("~/.codex/sessions/*/*/*/*.jsonl")), key=os.path.getmtime, reverse=True)[:10]
rl = None
for f in files:
    for line in open(f, errors="ignore"):
        if '"limit_id":"codex"' not in line:
            continue
        try:
            o = json.loads(line)
        except Exception:
            continue
        stack = [o]
        while stack:
            x = stack.pop()
            if isinstance(x, dict):
                r = x.get("rate_limits")
                if isinstance(r, dict) and r.get("limit_id") == "codex" and r.get("primary"):
                    rl = r
                stack.extend(x.values())
            elif isinstance(x, list):
                stack.extend(x)
    if rl:
        break
if rl:
    ts = int(now.timestamp())
    for key, name in (("primary", "session"), ("secondary", "week")):
        w = rl.get(key) or {}
        used = int(round(w.get("used_percent", 0)))
        reset = int(w.get("resets_at") or 0)
        if reset and reset <= ts:  # 이미 초기화됨
            used, reset = 0, 0
        print(f"codex|{name}|{used}|{reset}")
