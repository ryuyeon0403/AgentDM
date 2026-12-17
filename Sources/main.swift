// AgentDM — 캐릭터 봇과 채팅하는 macOS 앱(알림 + 채팅별 창).
//
// 앱(한 인스턴스): agentdm:// URL 로 명령을 받는다(떠 있으면 그 인스턴스로, 아니면 띄워서).
//   new?key=K&fresh=1   새 일감 — 창을 열고 알림, fresh 면 봇에게 설명 요청
//   open?key=K          그 티켓 창 열기
//   post?key=K          봇 글이 추가됨 — 그 대화를 보고 있지 않으면 알림
//   send?key=K&text=T   오너 이름으로 봇에게 보내기(입력칸과 같은 경로)
//   notify?title&body&url  일반 알림만
// CLI(같은 실행 파일, 첫 인자 --cli): chat.sh / notify.sh 가 부른다. 파일을 쓰고 위 URL 을 연다.
import AppKit
import SwiftUI
import UserNotifications

let SCHEME = "agentdm"
let CATEGORY = "AGENTDM_CHAT"
let REPLY = "REPLY"

// ── CLI ───────────────────────────────────────────────────────────────────
func openURL(_ cmd: String, _ items: [String: String], background: Bool) -> Int32 {
  if ProcessInfo.processInfo.environment["AGENTDM_NO_URL"] == "1" { return 0 }
  var c = URLComponents()
  c.scheme = SCHEME; c.host = cmd
  c.queryItems = items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
  guard let u = c.url else { return 2 }
  let p = Process()
  p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
  p.arguments = (background ? ["-g"] : []) + [u.absoluteString]
  do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return 1 }
}

func cli(_ a: [String]) -> Int32 {
  let usage = """
  사용법:
    chat.sh post <KEY> "<text>" [--image <path>]... [--thread <부모 id>]   봇 글(이미지 여러 장 가능, 글 없이 이미지만도)을 올린다 (창을 안 보고 있으면 알림).
                                    새 메시지 id 를 출력한다. --thread: 그 메시지의 스레드 답글로(오너 답글 알림에 부모 id 가 온다)
    chat.sh react <KEY> <메시지 id> <이모지> [--remove]   봇 이름으로 이모지 반응을 단다(--remove 로 뗀다). 알림·깨우기 없음
    chat.sh ids <KEY> [<개수>]       최근 메시지 id · 보낸 이 · 첫 줄(기본 10개, 스레드 답글은 ↳ 로)
    chat.sh post <KEY> "<설명>" --diff <repo> <commit> [-- <파일>...]   코드 변경을 diff 로 (VS Code 처럼 보임, -- 뒤는 끝까지 파일)
    chat.sh post <KEY> "<설명>" --diff-file <patch|->                    미커밋 변경 등 patch 파일로 (git diff > x.patch)
    chat.sh open <KEY>              그 티켓 대화창을 연다
    chat.sh archive <KEY> [--reason "운영 반영"]   목록에서 정리(chats/archive/ 로 보관, 새 메시지가 오면 자동으로 다시 나타남)
    chat.sh unarchive <KEY>         정리한 채팅을 목록으로 되돌린다
    chat.sh list [--archived]       KEY · 제목 · 마지막 시각 · 상태
    chat.sh dashboard open          Jira 대시보드 창 (⌘D)
    chat.sh dashboard refresh [--file <json>]   Jira(읽기 전용)에서 다시 불러오기 · 또는 봇이 만든 JSON 넣기
    chat.sh deploy-refresh [--fetch]  일감 배포 단계(dev/fin/master) 바로 다시 계산 → 목록 배지 갱신 (--fetch: 먼저 git fetch origin)
    chat.sh workers [list]          지금 일하는 워커(수동 표시)
    chat.sh workers set "<제목>"     워커 작업 중 표시를 직접 켠다(감지 실패 대비, 3시간 뒤 자동 해제)
    chat.sh workers clear ["<제목>"] 직접 켠 표시를 끈다(제목 없으면 전부)
    chat.sh status <KEY> working "<문구>" [--anim alternate|random|swim|dance|draw]   봇이 일하는 중(날기·춤·그리기 봇 그림 + 문구, 기본 alternate: 직전과 다르게 + 20초마다 번갈아, 30분 지나면 자동 해제)
    chat.sh status <KEY> idle               진행 표시 끄기 (post 하면 자동으로 꺼짐)
    chat.sh send <KEY> "<text>" [--image <path>]...   오너 이름으로 봇에게 보낸다 (창 입력칸과 같음)
    chat.sh new <KEY> "<제목>" ["<요약>"] ["<url>"] [--parent <부모KEY>]   새 일감 대화를 열고 봇에게 설명을 부탁한다
                                    (--parent: 왼쪽 목록에서 그 채팅 아래에 묶어 보인다. 이미 있는 대화면 부모만 바꾼다)
    chat.sh parent <KEY> <부모KEY>   채팅을 다른 채팅 아래로 묶는다(트리) · chat.sh parent <KEY> --clear 로 풀기
    chat.sh rename <옛KEY> <새KEY> ["<제목>"] ["<url>"]   채팅 KEY 를 바꾼다(빈 CHAT-… 채팅을 Jira 번호로 이어 가기 등).
                                    대화·첨부·진행 표시·자식 채팅의 parent 를 함께 옮긴다. 새KEY 채팅이 이미 있으면 에러
    chat.sh delete <KEY>            채팅 삭제(영구 삭제 아님: chats/trash/<KEY>-<시각>/ 로 옮김, 자식 채팅의 parent 는 풀림)
    chat.sh delete-msg <KEY> <메시지 id>...   메시지만 삭제(스레드 답글·반응도 함께). 지운 줄은 chats/trash/<KEY>-messages.jsonl 에
                                    원문 그대로(deletedAt 추가) 남는다. id 는 chat.sh ids 로
    chat.sh notify "<제목>" "<내용>" ["<url>"]        일반 알림만
  """
  guard let cmd = a.first else { FileHandle.standardError.write(usage.data(using: .utf8)!); return 2 }
  let arg = { (i: Int) in a.count > i ? a[i] : "" }
  switch cmd {
  case "post", "send":
    let key = arg(1)
    guard validKey(key) else { print(usage); return 2 }
    // 나머지: --image <path> 는 그림, 그 밖은 글(여러 개면 줄바꿈으로 잇는다).
    var texts: [String] = [], images: [String] = [], diffs: [DiffPayload] = []
    var thread: String?
    var i = 2
    while i < a.count {
      if a[i] == "--thread" {
        guard i + 1 < a.count, !a[i + 1].isEmpty else { print(usage); return 2 }
        thread = a[i + 1]; i += 2
      } else if a[i] == "--diff" {
        // --diff <repo> <commit> [-- <파일>...]  (-- 뒤는 끝까지 파일)
        guard i + 2 < a.count else { print(usage); return 2 }
        let repo = (a[i + 1] as NSString).expandingTildeInPath, commit = a[i + 2]
        var files: [String] = []
        i += 3
        if i < a.count && a[i] == "--" { files = Array(a[(i + 1)...]); i = a.count }
        switch gitDiff(repo: repo, commit: commit, files: files) {
        case .success(let d): diffs.append(d)
        case .failure(let e): FileHandle.standardError.write("\(e.msg)\n".data(using: .utf8)!); return 2
        }
      } else if a[i] == "--diff-file" {
        // --diff-file <patch 파일|->  (워크트리 미커밋 변경: git diff > x.patch)
        guard i + 1 < a.count else { print(usage); return 2 }
        let path = (a[i + 1] as NSString).expandingTildeInPath
        let data = path == "-" ? FileHandle.standardInput.readDataToEndOfFile() : FileManager.default.contents(atPath: path)
        guard let patch = data.flatMap({ String(data: $0, encoding: .utf8) }), looksLikePatch(patch) else {
          FileHandle.standardError.write("diff 형식이 아니에요: \(path)\n".data(using: .utf8)!); return 2
        }
        diffs.append(DiffPayload(title: path == "-" ? "변경 사항" : (path as NSString).lastPathComponent, repo: "", commit: "", patch: patch))
        i += 2
      } else if a[i] == "--image" || a[i] == "-i" {
        guard i + 1 < a.count else { print(usage); return 2 }
        let src = URL(fileURLWithPath: (a[i + 1] as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: src.path) else {
          FileHandle.standardError.write("이미지가 없어요: \(src.path)\n".data(using: .utf8)!); return 2
        }
        guard let saved = Chats.saveAttachment(key, file: src) else {
          FileHandle.standardError.write("이미지 형식이 아니에요: \(src.path)\n".data(using: .utf8)!); return 2
        }
        images.append(saved); i += 2
      } else { texts.append(a[i]); i += 1 }
    }
    let text = texts.joined(separator: "\n")
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty || !diffs.isEmpty else { print(usage); return 2 }
    // diff 여러 개는 한 메시지로 합친다(제목·커밋은 첫 것).
    let diff: DiffPayload? = diffs.isEmpty ? nil : {
      var d = diffs[0]
      if diffs.count > 1 {
        d.patch = diffs.map(\.patch).joined(separator: "\n")
        d.commit = diffs.map(\.commit).filter { !$0.isEmpty }.joined(separator: ", ")
      }
      return d
    }()
    if let t = thread, !Chats.read(key).flatMap(\.flat).contains(where: { $0.uid == t }) {
      FileHandle.standardError.write("그런 메시지가 없어요: \(key) \(t)\n".data(using: .utf8)!); return 2
    }
    if cmd == "post" {
      let id = Chats.append(key, from: "bot", text: text, images: images, diff: diff, thread: thread)
      Chats.writeStatus(key, working: false)
      print(id)
      return openURL("post", ["key": key], background: true)
    }
    return openURL("send", ["key": key, "text": text, "images": images.joined(separator: "\n")], background: true)
  case "ids":
    let key = arg(1)
    guard validKey(key) else { print(usage); return 2 }
    let n = Int(arg(2)) ?? 10
    for m in Chats.read(key).suffix(n) {
      let r = m.reactions.map { "\($0.emoji)\($0.count)" }.joined(separator: " ")
      print("\(m.uid)\t\(m.from)\t\(firstLine(m.text).prefix(60))\(r.isEmpty ? "" : "\t" + r)")
      for x in m.replies { print("  ↳ \(x.uid)\t\(x.from)\t\(firstLine(x.text).prefix(60))") }
    }
    return 0
  case "react":
    // chat.sh react <KEY> <메시지 id> <이모지> [--remove] — 봇 반응. 앱은 파일 감시로 바로 그린다(알림 없음).
    let key = arg(1), target = arg(2), emoji = arg(3)
    guard validKey(key), !target.isEmpty, !emoji.isEmpty else { print(usage); return 2 }
    guard Chats.read(key).flatMap(\.flat).contains(where: { $0.uid == target }) else {
      FileHandle.standardError.write("그런 메시지가 없어요: \(key) \(target) (id 는 chat.sh post 출력 · 오너 답글 알림의 부모 id)\n".data(using: .utf8)!); return 2
    }
    Chats.react(key, target: target, emoji: emoji, by: "bot", add: !a.contains("--remove"))
    return 0
  case "status":
    let key = arg(1), state = arg(2)
    guard validKey(key), state == "working" || state == "idle" else { print(usage); return 2 }
    // 나머지: --anim swim|dance|random, 그 밖은 문구
    var text = "", anim = "alternate", i = 3
    while i < a.count {
      if a[i] == "--anim" {
        guard i + 1 < a.count, ["swim", "dance", "draw", "alternate", "random"].contains(a[i + 1]) else {
          FileHandle.standardError.write("--anim 은 swim | dance | draw | alternate | random 이에요\n".data(using: .utf8)!); return 2
        }
        anim = a[i + 1]; i += 2
      } else { text = text.isEmpty ? a[i] : text + " " + a[i]; i += 1 }
    }
    Chats.writeStatus(key, working: state == "working", text: state == "working" ? (text.isEmpty ? "작업 중…" : text) : "",
                      anim: anim)
    return 0
  case "archive":
    let key = arg(1)
    guard validKey(key) else { print(usage); return 2 }
    var reason = "", i = 2
    while i < a.count {
      if a[i] == "--reason", i + 1 < a.count { reason = a[i + 1]; i += 2 } else { reason = reason.isEmpty ? a[i] : reason + " " + a[i]; i += 1 }
    }
    if Chats.isArchived(key) { print("이미 정리된 채팅이에요: \(key)"); return 0 }
    guard Chats.archive(key, reason: reason) else { FileHandle.standardError.write("그런 채팅이 없어요: \(key)\n".data(using: .utf8)!); return 2 }
    print("정리했어요: \(key) (되돌리기: chat.sh unarchive \(key))")
    return 0
  case "unarchive":
    let key = arg(1)
    guard validKey(key) else { print(usage); return 2 }
    if Chats.exists(Chats.jsonl(key)) && !Chats.exists(Chats.jsonl(key, in: Chats.archiveDir)) { print("이미 목록에 있어요: \(key)"); return 0 }
    guard Chats.unarchive(key) else { FileHandle.standardError.write("정리된 채팅이 아니에요: \(key)\n".data(using: .utf8)!); return 2 }
    print("목록으로 되돌렸어요: \(key)")
    return 0
  case "list":
    // KEY · 제목 · 마지막 시각 · 상태 (탭으로 구분)
    let archivedOnly = a.contains("--archived")
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"
    let rows: [(Ticket, String)] = archivedOnly
      ? Chats.tickets(in: Chats.archiveDir).filter { Chats.isArchived($0.key) }.map { ($0, "정리됨") }
      : Chats.tickets().map { t in
          let st = Chats.readStatus(t.key)
          return (t, st?.active == true ? "진행 중: \(st!.text)" : "대기")
        }
    for (t, state) in rows.sorted(by: { $0.0.lastTs > $1.0.lastTs }) {
      print([t.key, t.title, t.lastTs == .distantPast ? "-" : f.string(from: t.lastTs), state].joined(separator: "\t"))
    }
    return 0
  case "workers":
    switch arg(1) {
    case "set":
      guard !arg(2).isEmpty else { print(usage); return 2 }
      Workers.set(a[2...].joined(separator: " ")); return 0
    case "clear":
      Workers.clear(a.count > 2 ? a[2...].joined(separator: " ") : nil); return 0
    case "", "list":
      let f = DateFormatter(); f.dateFormat = "HH:mm"
      for w in Workers.manual() {
        print([w.title, "\(Int(Date().timeIntervalSince(w.since) / 60))분째", f.string(from: w.since), w.source].joined(separator: "\t"))
      }
      return 0
    default: print(usage); return 2
    }
  case "dashboard":
    switch arg(1) {
    case "open": return openURL("dashboard", [:], background: false)
    case "refresh":
      if a.count > 3 && a[2] == "--file" {
        if let err = Dash.importFile((a[3] as NSString).expandingTildeInPath) { FileHandle.standardError.write("\(err)\n".data(using: .utf8)!); return 2 }
      } else {
        let o = Dash.refresh()
        if let e = o["error"] as? String { FileHandle.standardError.write("갱신 실패(이전 데이터 유지): \(e)\n".data(using: .utf8)!); return 1 }
      }
      let o = Dash.previous() ?? [:]
      print("갱신했어요: 일감 \((o["issues"] as? [Any])?.count ?? 0)건 · \(o["source"] ?? "") · \(DASH_DATA)")
      _ = openURL("dashboard-reload", [:], background: true)
      return 0
    default: print(usage); return 2
    }
  case "deploy-refresh", "deploy":
    // git 은 메인 스레드에서 부르지 않는다(앱과 같은 규칙) — CLI 도 백그라운드 큐에서 기다린다.
    var r: Deploy.Result?
    let sem = DispatchSemaphore(value: 0)
    let doFetch = a.contains("--fetch")
    DispatchQueue.global(qos: .userInitiated).async {
      if doFetch { Deploy.fetch() }
      r = Deploy.compute(keys: Deploy.chatKeys()); sem.signal()
    }
    sem.wait()
    guard let r else { return 1 }
    if cmd == "deploy-refresh" { Deploy.write(r, force: true) }
    for k in Deploy.chatKeys().sorted() {
      let d = (r.detail[k] ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key):\($0.value.joined(separator: ",").isEmpty ? "-" : $0.value.joined(separator: ","))" }
      print([k, r.stages[k] ?? "-", d.isEmpty ? "(커밋 없음)" : d.joined(separator: " ")].joined(separator: "\t"))
    }
    if cmd == "deploy-refresh" { print("갱신했어요: \(Deploy.cachePath)") }
    return 0
  case "open":
    guard validKey(arg(1)) else { print(usage); return 2 }
    return openURL("open", ["key": arg(1)], background: false)
  case "parent":
    let key = arg(1), p = arg(2)
    guard validKey(key), p == "--clear" || validKey(p), a.count == 3 else { print(usage); return 2 }
    guard p != key else { FileHandle.standardError.write("자기 자신을 부모로 둘 수 없어요\n".data(using: .utf8)!); return 2 }
    guard Chats.exists(Chats.jsonl(key)) || Chats.exists(Chats.metaPath(key)) else {
      FileHandle.standardError.write("그런 채팅이 없어요(정리된 채팅이면 먼저 unarchive): \(key)\n".data(using: .utf8)!); return 2
    }
    if p != "--clear" && !Chats.exists(Chats.jsonl(p)) && !Chats.isArchived(p) {
      FileHandle.standardError.write("(참고) 부모 채팅 \(p) 이 아직 없어요 — 생기면 그 아래로 묶여요\n".data(using: .utf8)!)
    }
    let m = Chats.meta(key)
    // writeMeta 는 정리된 채팅을 되살리므로 여기서는 쓰지 않는 경로만: 위 guard 로 활성 채팅만 온다.
    Chats.writeMeta(key, title: m["title"] ?? "", summary: m["summary"] ?? "", url: m["url"] ?? "", parent: p == "--clear" ? "" : p)
    print(p == "--clear" ? "부모 연결을 풀었어요: \(key)" : "\(key) → \(p) 아래로 묶었어요")
    return 0
  case "new":
    // --parent <KEY> 는 위치와 상관없이 뽑아 낸다(나머지는 순서대로 제목·요약·url).
    var parent: String? = nil, pos: [String] = []
    var j = 1
    while j < a.count {
      if a[j] == "--parent" {
        guard j + 1 < a.count, validKey(a[j + 1]) else { print(usage); return 2 }
        parent = a[j + 1]; j += 2
      } else { pos.append(a[j]); j += 1 }
    }
    let pa = { (i: Int) in pos.count > i ? pos[i] : "" }
    let key = pa(0), title = pa(1), summary = pa(2), url = pa(3)
    guard validKey(key), parent != key else { print(usage); return 2 }
    let fresh = Chats.create(key, title: title, summary: summary, url: url, parent: parent)
    return openURL("new", ["key": key, "fresh": fresh ? "1" : "0"], background: true)  // 포커스 뺏지 않기
  case "delete":
    guard a.count == 2, validKey(arg(1)) else { print(usage); return 2 }
    guard let dst = Chats.delete(arg(1)) else { FileHandle.standardError.write("그런 채팅이 없어요: \(arg(1))\n".data(using: .utf8)!); return 2 }
    print("삭제했어요(휴지통): \(dst)")
    return 0
  case "delete-msg":
    // chat.sh delete-msg <KEY> <id>... — 앱의 '메시지 삭제'와 같은 처리(휴지통에 남기고 jsonl 을 바꿔 끼움). 앱은 파일 감시로 다시 그린다.
    let key = arg(1), ids = Array(a.dropFirst(2)).filter { !$0.isEmpty }
    guard validKey(key), !ids.isEmpty else { print(usage); return 2 }
    do {
      let r = try Chats.deleteMessages(key, uids: ids)
      let missing = ids.filter { !r.uids.contains($0) }
      print("삭제했어요: 메시지 \(r.uids.count - r.replies)개" + (r.replies > 0 ? " + 스레드 답글 \(r.replies)개" : "")
            + (r.reactionLines > 0 ? " · 반응 줄 \(r.reactionLines)개" : "") + " → \(Chats.messageTrashPath(key))")
      print(r.uids.joined(separator: " "))
      if !missing.isEmpty { FileHandle.standardError.write("없는 id(건너뜀): \(missing.joined(separator: " "))\n".data(using: .utf8)!) }
      return 0
    } catch let e as Chats.MsgDeleteError {
      FileHandle.standardError.write("\(e.msg)\n".data(using: .utf8)!); return 1
    } catch {
      FileHandle.standardError.write("\(error)\n".data(using: .utf8)!); return 1
    }
  case "rename":
    guard (3...5).contains(a.count), validKey(arg(1)), validKey(arg(2)) else { print(usage); return 2 }
    if let err = Chats.rename(arg(1), to: arg(2), title: arg(3), url: arg(4)) {
      FileHandle.standardError.write("\(err)\n".data(using: .utf8)!); return 1
    }
    print("\(arg(1)) → \(arg(2)) 로 바꿨어요")
    return 0
  case "notify":
    return openURL("notify", ["title": arg(1), "body": arg(2), "url": arg(3)], background: true)
  default:
    print(usage); return 2
  }
}

struct CLIError: Error { let msg: String }

func looksLikePatch(_ p: String) -> Bool { p.contains("\n@@ ") || p.hasPrefix("@@ ") || p.contains("diff --git ") }

func git(_ repo: String, _ args: [String]) -> (Int32, String, String) {
  let p = Process()
  p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
  p.arguments = ["-C", repo] + args
  let o = Pipe(), e = Pipe()
  p.standardOutput = o; p.standardError = e
  do { try p.run() } catch { return (-1, "", "\(error)") }
  let out = String(data: o.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
  let err = String(data: e.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
  p.waitUntilExit()
  return (p.terminationStatus, out, err)
}

/// git show -U3 <commit> -- <파일> 로 patch 를 만든다(제목 = 커밋 제목).
func gitDiff(repo: String, commit: String, files: [String]) -> Result<DiffPayload, CLIError> {
  let (c1, patch, e1) = git(repo, ["show", "-U3", "--no-color", "--no-ext-diff", "--format=", commit, "--"] + files)
  guard c1 == 0 else { return .failure(CLIError(msg: "git show 실패: \(e1.trimmingCharacters(in: .whitespacesAndNewlines))")) }
  guard looksLikePatch(patch) else { return .failure(CLIError(msg: "바뀐 내용이 없어요: \(commit) \(files.joined(separator: " "))")) }
  let subject = git(repo, ["log", "-1", "--format=%s", commit]).1.trimmingCharacters(in: .whitespacesAndNewlines)
  let short = git(repo, ["rev-parse", "--short", commit]).1.trimmingCharacters(in: .whitespacesAndNewlines)
  return .success(DiffPayload(title: subject, repo: repo, commit: short.isEmpty ? commit : short, patch: patch))
}

let argv = Array(CommandLine.arguments.dropFirst())
if argv.first == "--cli" {
  // 시험용: 별도 데이터 폴더, 앱에 URL 을 보내지 않기(실제 창에 영향 없음).
  if let d = ProcessInfo.processInfo.environment["AGENTDM_CHATS_DIR"], !d.isEmpty { CHATS_DIR = d }
  exit(cli(Array(argv.dropFirst())))
}

/// 시험 하네스 창은 화면 밖 좌표에 둔다 — AppKit 이 화면 안으로 끌어오지 않게(평소 앱은 기본 동작 그대로).
final class ChatWindow: NSWindow {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    Harness.on ? frameRect : super.constrainFrameRect(frameRect, to: screen)
  }
}

// ── App ───────────────────────────────────────────────────────────────────
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
  static let shared = App()
  lazy var store = Store()
  var window: NSWindow?
  var busy = 0
  var handled = false
  var quietLaunch = ProcessInfo.processInfo.environment["AGENTDM_QUIET_LAUNCH"] == "1"

  func applicationDidFinishLaunching(_ n: Notification) {
    MainWatchdog.start()
    BotHome.ensure()         // 데이터 폴더 · SOUL/MEMORY 템플릿 · bot/bin/chat.sh
    EngineStatus.shared.refresh()   // 깔린 엔진(claude · codex) — 기본 엔진 · 사용량 막대 · @ 목록이 쓴다
    SlackFont.register()     // Lato(이 프로세스 전용) — 화면을 만들기 전에
    AppearanceMode.apply()   // 화면 모드(시스템/라이트/다크) — 저장된 선택
    buildMenu()
    openDashboardAction = { App.shared.showDashboard() }
    let reply = UNTextInputNotificationAction(identifier: REPLY, title: "답장", options: [],
                                              textInputButtonTitle: "보내기", textInputPlaceholder: "\(DISPLAY_NAME)에게")
    UNUserNotificationCenter.current().setNotificationCategories(
      [UNNotificationCategory(identifier: CATEGORY, actions: [reply], intentIdentifiers: [], options: [])])
    // 시험 하네스(별도 번들 사본)는 알림 권한을 묻지 않고, 창은 하네스가 띄운다.
    if Harness.on { Harness.start(); return }
    // 확인용 캡처(AGENTDM_CAPTURE_DIR): 마법사 각 단계와 채팅 한 번 왕복을 창 캡처로 남긴다(사용자 입력 없이).
    if Capture.on { handled = true; Capture.start(); return }
    Deploy.startMonitor()
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, err in
      if !ok { log("auth=\(ok) err=\(String(describing: err))") }
    }
    // 첫 실행이면 마법사부터.
    if !Config.shared.setupDone { handled = true; showSetup(step: 0); return }
    // URL 이나 알림 응답 없이 그냥 띄워졌으면(Finder 에서 열기 등) 창을 연다.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { if !self.handled { log("plain launch"); self.showWindow(nil) } }
  }

  func application(_ app: NSApplication, open urls: [URL]) {
    for u in urls where u.scheme == SCHEME { handle(u) }
  }

  // 독 아이콘을 다시 누르면 창.
  func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
    log("reopen"); showWindow(nil); return false
  }

  func handle(_ u: URL) {
    handled = true
    let q = Dictionary(URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.map { ($0.name, $0.value ?? "") } ?? [],
                       uniquingKeysWith: { a, _ in a })
    let key = q["key"] ?? ""
    log("url \(u.host ?? "") key=\(key)")
    switch u.host ?? "" {
    case "new":
      guard validKey(key) else { break }
      // 창을 앞으로 띄우지 않는다(사용자가 보던 창의 포커스를 뺏지 않게) — 알림만, 누르면 그 대화가 열린다.
      store.reload()
      // 이미 있는 대화면 post 가 알림을 보냈으니 '새 일감' 알림을 또 띄우지 않는다.
      guard q["fresh"] == "1" else { break }
      let m = Chats.meta(key)
      notify(title: "새 Jira 일감 \(key)", body: m["title"] ?? "", key: key, url: m["url"] ?? "", id: "new-\(key)")
      if q["fresh"] == "1" { askBotToExplain(key) }
    case "open":
      if validKey(key) { showWindow(key) }
    case "dashboard":
      showDashboard()
    case "dashboard-reload":
      if DashboardWindow.shared.isVisible { DashboardWindow.shared.push() }
    case "post":
      guard validKey(key) else { break }
      botPosted(key)
    case "send":
      if validKey(key) {
        let imgs = (q["images"] ?? "").split(separator: "\n").map(String.init).filter { FileManager.default.fileExists(atPath: $0) }
        ownerSays(key, q["text"] ?? "", images: imgs); store.reload()
      }
    case "notify":
      notify(title: (q["title"] ?? "").isEmpty ? DISPLAY_NAME : q["title"]!, body: q["body"] ?? "", key: "", url: q["url"] ?? "", id: UUID().uuidString)
    default: break
    }
    maybeQuit(after: 5)
  }

  /// 봇 글이 올라옴: 그 대화를 보고 있지 않으면 알림.
  func botPosted(_ key: String) {
    store.reload()
    let watching = (window?.isVisible ?? false) && NSApp.isActive && store.selected == key
    guard !watching else { return }
    let lm = Chats.read(key).flatMap(\.flat).filter { $0.from == "bot" }.max { $0.ts < $1.ts }
    notify(title: "\(DISPLAY_NAME) · \(key)", body: lm.map(preview) ?? "", key: key, url: "", id: "chat-\(key)", image: lm?.images.first)
  }

  func notify(title: String, body: String, key: String, url: String, id: String, image: String? = nil) {
    let c = UNMutableNotificationContent()
    c.title = title; c.body = body; c.sound = .default
    // 첨부는 알림 센터가 파일을 옮겨 가므로 임시 복사본을 준다.
    if let image, FileManager.default.fileExists(atPath: image) {
      let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("agentdm-\(UUID().uuidString).\((image as NSString).pathExtension)")
      do {
        try FileManager.default.copyItem(at: URL(fileURLWithPath: image), to: tmp)
        c.attachments = [try UNNotificationAttachment(identifier: "image", url: tmp, options: nil)]
      } catch { log("attachment \(error)") }
    }
    c.userInfo = ["key": key, "url": url]
    if !key.isEmpty { c.categoryIdentifier = CATEGORY }
    busy += 1
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil)) { e in
      log("notify id=\(id) err=\(String(describing: e))")
      DispatchQueue.main.async { self.busy -= 1; self.maybeQuit(after: 5) }
    }
  }

  // ── Window ──
  func showWindow(_ key: String?) {
    handled = true
    if let key { store.reload(); store.selected = key }
    if window == nil {
      let w = ChatWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                       styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                       backing: .buffered, defer: false)
      w.title = APP_NAME
      w.titleVisibility = .hidden
      w.titlebarAppearsTransparent = true
      WindowButtonColors.install(on: w)
      w.isMovableByWindowBackground = true
      w.contentMinSize = NSSize(width: 760, height: SplitLayout.minHeight)
      w.isReleasedWhenClosed = false
      w.contentView = NSHostingView(rootView: RootView(store: store))
      w.center()
      w.setFrameAutosaveName("AgentDMMain")
      w.delegate = self
      window = w
    }
    if !Harness.on { NSApp.setActivationPolicy(.regular) }
    // "@" 자동완성 하네스: 앞으로 띄우지 않는다(하네스가 맨 뒤로 둔다).
    if Harness.atc { return }
    // 시험(성능 측정·캡처 하네스 등): 다른 앱의 포커스를 뺏지 않고 창만 띄운다(사용자 키 입력이 섞이지 않게).
    if Harness.on || ProcessInfo.processInfo.environment["AGENTDM_NO_ACTIVATE"] == "1" { window?.orderFront(nil); return }
    // 재빌드 후 재실행(open -g --env AGENTDM_QUIET_LAUNCH=1): 첫 창만 포커스를 뺏지 않고 띄운다(이후 클릭·알림은 평소대로).
    if quietLaunch { quietLaunch = false; window?.orderFront(nil); return }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    // 창이 뜨면 바로 입력칸에 쓸 수 있게.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.focusInput() }
  }

  func focusInput() {
    func find(_ v: NSView) -> NSTextView? {
      if let t = v as? NSTextView, t.isEditable { return t }
      for s in v.subviews { if let t = find(s) { return t } }
      return nil
    }
    if let w = window, let c = w.contentView, let t = find(c) { w.makeFirstResponder(t) }
  }

  func windowWillClose(_ n: Notification) {
    if !DashboardWindow.shared.isVisible { NSApp.setActivationPolicy(.accessory) }
    maybeQuit(after: 1)
  }

  @objc func toggleColumns() { store.toggleMultiColumn() }

  /// 창 내용 최소 너비(목록 + 열 n개 최소폭). 지금 창이 더 좁으면 오른쪽으로 넓히되 화면 밖으로 나가면 왼쪽으로 민다.
  /// 화면보다 넓을 수는 없으니 화면 폭까지만(그땐 열이 비율대로 최소폭 아래로 줄어든다 — 잘리지는 않음). 창을 앞으로 올리지 않는다.
  func applyMinContentWidth(_ w: CGFloat) {
    guard let win = window else { return }
    let vf = win.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let m = min(w, vf.width)
    win.contentMinSize = NSSize(width: m, height: SplitLayout.minHeight)
    var f = win.frame
    let cw = win.contentRect(forFrameRect: f).width
    guard cw < m - 0.5, !Harness.on || ProcessInfo.processInfo.environment["AGENTDM_STRESS_GROW"] == "1" else { return }
    f.size.width += m - cw
    if f.maxX > vf.maxX { f.origin.x = max(vf.minX, vf.maxX - f.width) }
    win.setFrame(f, display: true, animate: false)
  }

  // ── 설정 마법사 ──
  @objc func openSetup() { showSetup(step: 0) }
  func showSetup(step: Int) {
    handled = true
    MainActor.assumeIsolated { SetupWindow.shared.show(step: step, activate: !quietLaunch) }
    quietLaunch = false
  }
  /// 마법사 완료: 이름·그림이 바뀌었을 수 있으니 화면을 다시 그리고 채팅 창을 연다.
  func setupFinished() {
    EngineStatus.shared.refresh()
    reloadAvatar()
    window?.title = APP_NAME
    store.objectWillChange.send()
    if Chats.tickets().isEmpty { NewChat.create(store: store) }
    showWindow(nil)
  }

  /// ⌘. : 지금 채팅의 응답 멈추기.
  @objc func stopReply() { if let k = store.selected { ChatRunner.shared.cancel(k) } }

  // ── Jira 대시보드 ──
  @objc func showDashboard() { handled = true; DashboardWindow.shared.show() }

  /// ⌘⌫: 선택된 채팅 삭제. 입력칸에 글이 있으면 원래대로 '줄 앞까지 지우기'(실수로 채팅이 지워지지 않게).
  @objc func deleteChat() {
    if let w = NSApp.keyWindow, let tv = w.firstResponder as? NSTextView, !tv.string.isEmpty {
      tv.deleteToBeginningOfLine(nil); return
    }
    guard window?.isKeyWindow ?? false, let key = store.selected else { return }
    store.requestDelete(key)
  }

  /// ⌘N: 바로 빈 '새 채팅'을 만들고 입력칸에 포커스(창이 없으면 먼저 연다 — 앱이 앞에 있을 때만 메뉴가 동작한다).
  @objc func newChat() {
    if !(window?.isVisible ?? false) { showWindow(nil) }
    NewChat.create(store: store)
  }

  /// 대시보드 [채팅 열기]: 그 KEY 채팅을 연다. 없으면 chat.sh new 처럼 대화를 만든다
  /// (봇에게 설명 요청은 보내지 않는다 — 대시보드를 둘러보다 누른 것이므로).
  func openChatFromDashboard(key: String, title: String, url: String) {
    Dash.ensureChat(key: key, title: title, url: url)
    showWindow(key)
  }

  /// 창이 닫혀 있고 할 일이 없으면 끝낸다(알림 클릭·URL 이 오면 macOS 가 다시 띄운다).
  func maybeQuit(after s: Double = 1) {
    DispatchQueue.main.asyncAfter(deadline: .now() + s) {
      if !(self.window?.isVisible ?? false) && !DashboardWindow.shared.isVisible && !SetupWindow.shared.isVisible && self.busy == 0 { NSApp.terminate(nil) }
    }
  }

  // ── Notifications ──
  func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                              withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
    done([.banner, .list, .sound])
  }

  func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse,
                              withCompletionHandler done: @escaping () -> Void) {
    handled = true
    let info = r.notification.request.content.userInfo
    let key = info["key"] as? String ?? "", url = info["url"] as? String ?? ""
    DispatchQueue.main.async {
      switch r.actionIdentifier {
      case REPLY:
        let text = (r as? UNTextInputNotificationResponse)?.userText ?? ""
        if validKey(key) { ownerSays(key, text) }
        log("reply key=\(key)")
        self.maybeQuit(after: 2)
      case UNNotificationDefaultActionIdentifier:
        if validKey(key) { self.showWindow(key) }
        else if let u = URL(string: url), !url.isEmpty { NSWorkspace.shared.open(u); self.maybeQuit(after: 1) }
        else { self.maybeQuit(after: 1) }
      default:
        self.maybeQuit(after: 1)
      }
      done()
    }
  }

  func buildMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem(); main.addItem(appItem)
    let appMenu = NSMenu()
    let setup = NSMenuItem(title: "설정 마법사…", action: #selector(App.openSetup), keyEquivalent: ","); setup.target = self
    appMenu.addItem(setup)
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "\(APP_NAME) 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    let fileItem = NSMenuItem(); main.addItem(fileItem)
    let file = NSMenu(title: "파일")
    let nc = NSMenuItem(title: "새 채팅", action: #selector(App.newChat), keyEquivalent: "n"); nc.target = self
    file.addItem(nc)
    let stop = NSMenuItem(title: "응답 멈추기", action: #selector(App.stopReply), keyEquivalent: "."); stop.target = self
    file.addItem(stop)
    file.addItem(.separator())
    let del = NSMenuItem(title: "채팅 삭제", action: #selector(App.deleteChat), keyEquivalent: "\u{8}")
    del.keyEquivalentModifierMask = [.command]; del.target = self
    file.addItem(del)
    fileItem.submenu = file
    let editItem = NSMenuItem(); main.addItem(editItem)
    let edit = NSMenu(title: "편집")
    edit.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "실행 복귀", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: "오려두기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "복사하기", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    let winItem = NSMenuItem(); main.addItem(winItem)
    let win = NSMenu(title: "윈도우")
    let dash = NSMenuItem(title: "Jira 대시보드", action: #selector(App.showDashboard), keyEquivalent: "d"); dash.target = self
    win.addItem(dash)
    // 여러 열 보기 ↔ 한 채팅 보기(⌘\). 연 열 목록은 모드를 바꿔도 기억한다.
    let cols = NSMenuItem(title: "여러 열 보기 전환", action: #selector(App.toggleColumns), keyEquivalent: "\\"); cols.target = self
    win.addItem(cols)
    win.addItem(.separator())
    win.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    win.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    winItem.submenu = win
    NSApp.mainMenu = main
  }
}

// 시험(복사본 앱 캡처·CPU 측정): 창이 가려져 있어도 애니메이션을 계속 그린다.
if ProcessInfo.processInfo.environment["AGENTDM_ANIM_IGNORE_OCCLUSION"] == "1" { animIgnoreOcclusion = true }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
// 알림 응답으로 다시 띄워졌을 때 놓치지 않도록 delegate 는 시작하자마자.
UNUserNotificationCenter.current().delegate = App.shared
app.delegate = App.shared
app.run()
