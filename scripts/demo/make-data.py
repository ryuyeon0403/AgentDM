#!/usr/bin/env python3
"""Fill an empty folder with made-up chats for screenshots: make-data.py <folder>

Everything here is fictional (project "Moonlight Garden", bot Luna, user Mina). Use the folder as AGENTDM_HOME and
<folder>/tools as AGENTDM_TOOLS_HOME so neither your chats nor your own skills appear in a picture.
"""
import datetime as dt
import json
import os
import sys

home = os.path.abspath(sys.argv[1])
if os.path.exists(home) and os.listdir(home):
    sys.exit(f"{home} is not empty")
chats = home + "/chats"
for d in (chats + "/archive", home + "/bot/skills", home + "/dashboard/data"):
    os.makedirs(d, exist_ok=True)
now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
# Keep "today's" chats on today's date, even just after midnight.
since_midnight = dt.datetime.now().hour * 60 + dt.datetime.now().minute
scale = min(1.0, since_midnight / 240)
iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%S.000Z")
ago = lambda m: iso(now - dt.timedelta(minutes=m * (scale if m < 1000 else 1)))

PATCH = """diff --git a/app/src/login/LoginButton.swift b/app/src/login/LoginButton.swift
--- a/app/src/login/LoginButton.swift
+++ b/app/src/login/LoginButton.swift
@@ -12,11 +12,11 @@ struct LoginButton: View {
   var body: some View {
     Button(action: action) {
       Text(title)
         .font(.system(size: 16, weight: .semibold))
-        .foregroundStyle(Color(hex: 0x9AA0A6))
+        .foregroundStyle(Color(hex: 0xE8EAED))
         .frame(maxWidth: .infinity, minHeight: 48)
     }
-    .background(Color(hex: 0x3C4043))
+    .background(Color(hex: 0x2B2F33))
     .clipShape(RoundedRectangle(cornerRadius: 12))
   }
 }
"""


def chat(key, title, lines, parent=None, archived=False):
    """lines: (minutes ago, id, from, text, extra) or (minutes ago, 'react', target, emoji, by)"""
    d = chats + ("/archive" if archived else "")
    meta = {"key": key, "title": title, "summary": "", "url": "", "engine": "claude"}
    if key.startswith("MOON"):
        meta["url"] = f"https://example.atlassian.net/browse/{key}"
    if parent:
        meta["parent"] = parent
    json.dump(meta, open(f"{d}/{key}.meta.json", "w"), indent=2)
    with open(f"{d}/{key}.jsonl", "w") as f:
        for m, i, a, b, c in lines:
            o = ({"ts": ago(m), "type": "reaction", "target": a, "emoji": b, "by": c, "op": "add"} if i == "react"
                 else {"ts": ago(m), "id": i, "from": a, "text": b, **(c or {})})
            f.write(json.dumps(o, ensure_ascii=False) + "\n")


chat("MOON-101", "Moonlight Garden: sign-in redesign", [
    (180, "a1", "owner", "Luna, can we pin down the scope of the sign-in redesign first?", None),
    (178, "a2", "bot", "Sure! It splits nicely into three pieces 🌙\n\n1. **Social sign-in buttons** — same order everywhere, 48 pt tall\n"
     "2. **Password reset** — shorter copy, plus a resend button\n3. **Accessibility** — button contrast of at least 4.5:1\n\nLet’s give 2 and 3 their own chats.", None),
    (177, "react", "a2", "👍", "owner"),
    (170, "a3", "owner", "Theo says the final mockups land on Thursday.", None),
    (169, "react", "a3", "👀", "bot"),
    (165, "a4", "bot", "Got it. I’ll start with the parts that don’t depend on them.", {"thread": "a3"}),
    (160, "a5", "owner", "Perfect. Ping me if anything blocks you.", {"thread": "a3"}),
    (150, "a6", "bot", "Today so far: scope agreed ✅ · two chats split off ✅ · waiting on mockups ⏳", None),
])
chat("MOON-102", "Fix sign-in button contrast", [
    (140, "b1", "owner", "The sign-in button is hard to read in dark mode. Can you fix it?", None),
    (132, "b2", "bot", "Done — I changed the label from `#9AA0A6` to `#E8EAED`, which brings the contrast to 11:1. Here’s the diff 👇", None),
    (131, "b3", "bot", "Want me to update the design tokens too?",
     {"diff": {"title": "Raise sign-in button contrast", "repo": "", "commit": "", "patch": PATCH}}),
], parent="MOON-101")
chat("MOON-103", "Shorten the password reset copy", [
    (120, "c1", "owner", "The password reset message is too long. Can you get it down to two lines?", None),
    (118, "c2", "bot", "How about this?\n\n**We’ve emailed you a reset link.**\nCan’t find it? Check your spam folder.", None),
    (117, "c3", "owner", "Love it 👍 Let’s go with that.", None),
    (116, "react", "c3", "🎉", "bot"),
], parent="MOON-101")
chat("CHAT-demo-1452", "Plan the release notes", [
    (60, "d1", "owner", "Help me outline the release notes for 2.4.", None),
    (58, "d2", "bot", "Here’s a first pass:\n\n1. **New sign-in screen**\n2. **Clearer password reset**\n3. **Better contrast in dark mode**\n\nShould I add screenshots?", None),
])
chat("MOON-104", "Pick a flower for the home screen", [
    (100, "e1", "owner", "I need a flower illustration for the home screen.", None),
    (98, "e2", "bot", "Let me sketch a few and see what fits.", None),
])
chat("WEEKLY", "Weekly review", [
    (110, "f1", "bot", "This week: 5 issues shipped, 2 in review, nothing overdue.", None),
    (109, "f2", "bot", "Next week: finish sign-in, then start on push notifications.", None),
])
chat("MOON-090", "Trim the onboarding copy", [
    (1600, "g1", "owner", "Can each onboarding card be a single sentence?", None),
    (1590, "g2", "bot", "All three cards are one sentence now.", None),
], archived=True)

json.dump({"appName": "AgentDM", "botName": "Luna", "ownerName": "Mina", "setupDone": True,
           "engine": {"defaultEngine": "claude"}, "jira": {"site": "https://example.atlassian.net", "projectKeys": ["MOON"]}},
          open(home + "/config.json", "w"), indent=2)

day = lambda n: iso(now - dt.timedelta(days=n))
ISSUES = [("MOON-107", "Tidy up dark mode color tokens", "todo", 12, 2, None), ("MOON-105", "Review push notification copy", "todo", 9, 3, None),
          ("MOON-106", "Replace the store screenshots", "todo", 4, 1, None), ("MOON-104", "Pick a flower for the home screen", "todo", 1, 0, None),
          ("MOON-101", "Moonlight Garden: sign-in redesign", "progress", 6, 0, "develop"), ("MOON-103", "Shorten the password reset copy", "progress", 5, 1, None),
          ("MOON-102", "Fix sign-in button contrast", "review", 5, 0, None), ("MOON-099", "Clean up the QA checklist", "review", 8, 1, None),
          ("MOON-098", "Speed up the photo picker", "done", 14, 2, "master"), ("MOON-097", "Fix the calendar time zone", "done", 16, 3, "master"),
          ("MOON-096", "Add haptics to the timer", "done", 18, 6, "master"), ("MOON-095", "Update the privacy page", "done", 20, 9, "master")]
NAMES = {"todo": "To Do", "progress": "In Progress", "review": "In Review", "done": "Done"}
json.dump({"updatedAt": iso(now), "source": "file", "site": "https://example.atlassian.net", "deploy": {"develop": 5, "final": 4, "master": 4},
           "issues": [{"key": k, "title": t, "status": s, "statusName": NAMES[s], "prio": "Medium", "created": day(c), "updated": day(u), "reporter": "Theo",
                       "desc": "", "comments": [], "attachments": [], "url": f"https://example.atlassian.net/browse/{k}", **({"deploy": p} if p else {}),
                       **({"doneAt": day(u)} if s == "done" else {})} for k, t, s, c, u, p in ISSUES]},
          open(home + "/dashboard/data/jira.json", "w"), ensure_ascii=False, indent=1)

SKILLS = {"bot/skills": [("release-notes", "Draft release notes from merged pull requests"), ("weekly-review", "Summarize the week and plan the next one")],
          "tools/.claude/skills": [("code-review", "Review a diff for bugs and risky changes"), ("copy-edit", "Tighten UI copy without losing meaning")],
          "tools/.codex/skills": [("refactor", "Restructure code without changing behavior")]}
for root, items in SKILLS.items():
    for name, desc in items:
        os.makedirs(f"{home}/{root}/{name}", exist_ok=True)
        open(f"{home}/{root}/{name}/SKILL.md", "w").write(f"---\nname: {name}\ndescription: {desc}\n---\n")
os.makedirs(home + "/tools/.claude/agents", exist_ok=True)
open(home + "/tools/.claude/agents/researcher.md", "w").write("---\nname: researcher\ndescription: Look things up and report back with sources\n---\n")
print(home)
