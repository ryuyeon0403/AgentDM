// 대화 저장소: <데이터 폴더>/chats/<KEY>.jsonl (한 줄 = {"ts","from":"owner"|"bot"|"system","text"[,"kind"]})
// 티켓 정보: <데이터 폴더>/chats/<KEY>.meta.json {"key","title","summary","url"[,"parent"]}  (parent: 부모 채팅 KEY — 트리 표시)
import Foundation
import AppKit
import CoreServices

// 시험 하네스는 이 값을 바꿔 별도 데이터 폴더를 쓴다.
var CHATS_DIR = ProcessInfo.processInfo.environment["AGENTDM_CHATS_DIR"] ?? (DATA_DIR + "/chats")
// 시험 하네스: 오너 글을 봇에게 실제로 보내지 않고 가로챈다.
var ownerSaysOverride: ((String, String, [String]) -> Void)?
/// 봇이 채팅에 글을 올릴 때 쓰는 도구(BotHome.installChatTool 이 만든다).
var CHAT_SH: String { BotHome.binDir + "/chat.sh" }
// 시험 하네스는 AGENTDM_LOG_PATH 로 따로 쓴다.
let LOG_PATH = ProcessInfo.processInfo.environment["AGENTDM_LOG_PATH"] ?? (DATA_DIR + "/agentdm.log")
// 이 시간이 지나도 답이 없으면 "생각 중…" 을 내린다.
let THINKING_TIMEOUT: TimeInterval = 30 * 60

func log(_ s: String) {
  let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
  if let h = FileHandle(forWritingAtPath: LOG_PATH) {
    h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile()
  } else {
    try? line.write(toFile: LOG_PATH, atomically: true, encoding: .utf8)
  }
}

func validKey(_ k: String) -> Bool {
  !k.isEmpty && k.count <= 64 && k.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil
}

struct Msg: Identifiable, Equatable {
  /// 화면용 번호(파일 줄 번호 — 줄은 덧붙이기만 하므로 바뀌지 않는다).
  let id: Int
  let ts: Date
  let from: String
  var text: String
  let kind: String
  var images: [String] = []
  var diff: DiffPayload? = nil
  /// 2026-12-11 반응·스레드용 고정 id: 새 줄은 "id" 필드(m + 16진 8자리), 예전 줄은 "L<줄 번호>".
  var uid: String = ""
  /// 스레드 답글이면 부모 uid.
  var thread: String? = nil
  /// 이모지 반응(처음 단 순서).
  var reactions: [Reaction] = []
  /// 스레드 답글(부모에만 — 본문 타임라인에는 안 나온다).
  var replies: [Msg] = []
  /// 자기 + 답글(안 읽음·알림 계산용).
  var flat: [Msg] { [self] + replies }
}

/// 이모지 반응 하나: 이모지 · 단 사람들(owner|bot).
struct Reaction: Equatable {
  let emoji: String
  let by: [String]
  var count: Int { by.count }
  var mine: Bool { by.contains("owner") }
}

/// 코드 변경: patch 원문을 그대로 저장(저장소가 바뀌어도 그대로 보이게).
struct DiffPayload: Equatable {
  var title: String
  var repo: String
  var commit: String
  var patch: String
  var json: [String: Any] { ["title": title, "repo": repo, "commit": commit, "patch": patch] }
  init(title: String, repo: String, commit: String, patch: String) { self.title = title; self.repo = repo; self.commit = commit; self.patch = patch }
  init?(_ o: Any?) {
    guard let o = o as? [String: Any], let patch = o["patch"] as? String else { return nil }
    self.init(title: o["title"] as? String ?? "", repo: o["repo"] as? String ?? "", commit: o["commit"] as? String ?? "", patch: patch)
  }
  /// 바뀐 파일 수(diff --git 줄, 없으면 +++ 줄).
  var fileCount: Int {
    let n = patch.components(separatedBy: "\n").filter { $0.hasPrefix("diff --git ") }.count
    return n > 0 ? n : patch.components(separatedBy: "\n").filter { $0.hasPrefix("+++ ") }.count
  }
}

/// 목록 미리보기·알림 본문: 글 → 이미지 → 코드 변경 순.
func preview(_ m: Msg) -> String {
  if !m.text.isEmpty { return m.diff.map { L("\(m.text) · \($0.fileCount) files changed") } ?? m.text }
  if let d = m.diff { return L("🧩 \(d.fileCount) files changed") }
  if !m.images.isEmpty { return L("🖼 \(m.images.count) images") }
  return ""
}

/// 봇 진행 상태: chats/<KEY>.status {"state":"working"|"idle","text","ts","since","anim"}
///  ts: 마지막 갱신(30분 만료 기준) · since: 이번 working 이 시작된 때 · anim: swim(날기) | dance | draw(그리기)
/// 한 working 이 길어지면 SWITCH_EVERY 초마다 날기→춤→그리기 순으로 FADE 초 크로스페이드하며 바꾼다.
let ANIM_SWITCH_EVERY: TimeInterval = 20
let ANIM_FADE: TimeInterval = 0.4

struct WorkStatus: Equatable {
  var working: Bool
  var text: String
  var ts: Date
  var since: Date? = nil
  var thread: String? = nil
  var anim: String = "swim"
  /// 시각 d 에 보일 동작: 시작 동작에서 20초마다 다음 동작으로(날기→춤→그리기→…).
  func anim(at d: Date) -> String {
    let k = Int(max(0, d.timeIntervalSince(since ?? ts)) / ANIM_SWITCH_EVERY)
    return Chats.next(anim, by: k)
  }
  /// 크로스페이드 때 사라지는 이전 동작.
  func previousAnim(at d: Date) -> String {
    let k = Int(max(0, d.timeIntervalSince(since ?? ts)) / ANIM_SWITCH_EVERY)
    return Chats.next(anim, by: max(0, k - 1))
  }
  /// 바뀌는 순간 0.4초 동안 이전 동작의 불투명도(1→0). 그 밖엔 0.
  func fadeOut(at d: Date) -> Double {
    let el = max(0, d.timeIntervalSince(since ?? ts))
    let r = el.truncatingRemainder(dividingBy: ANIM_SWITCH_EVERY)
    return el >= ANIM_SWITCH_EVERY && r < ANIM_FADE ? 1 - r / ANIM_FADE : 0
  }
  /// 멈춘 표시가 남지 않게 THINKING_TIMEOUT 이 지나면 idle 로 본다.
  var active: Bool { working && Date().timeIntervalSince(ts) < THINKING_TIMEOUT }
}

struct Ticket: Identifiable, Equatable {
  var id: String { key }
  let key: String
  var title: String
  var summary: String
  var url: String
  var updated: Date
  var last: String
  var lastTs: Date = .distantPast
  var lastFrom: String = ""
  var parent: String = ""
  /// chat.sh rename 으로 바뀌기 전 KEY(앱이 선택·입력 중인 글 등을 옮길 때 쓴다).
  var renamedFrom: String = ""
  /// 안 읽은 개수용(2026-12-11): 최근 bot/system 메시지 시각(최대 10개 — 배지는 9+ 까지) · 마지막 owner 메시지 시각.
  /// 목록을 만들 때(백그라운드 reloadInBackground) 같이 담아 두어 메인 스레드는 파일을 읽지 않고 비교만 한다.
  var inTs: [Date] = []
  var lastOwnerTs: Date = .distantPast
}

enum Chats {
  static let iso: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
  }()

  static func jsonl(_ key: String, in dir: String = CHATS_DIR) -> String { "\(dir)/\(key).jsonl" }
  static func metaPath(_ key: String, in dir: String = CHATS_DIR) -> String { "\(dir)/\(key).meta.json" }

  // ── 보관(정리): chats/archive/ 로 옮겨 목록에서 뺀다. 지우지 않으니 되돌릴 수 있다. ──
  // 첨부 이미지(chats/attachments/<KEY>/)는 메시지에 절대 경로로 적혀 있어 그대로 둔다.
  static var archiveDir: String { "\(CHATS_DIR)/archive" }
  static func exists(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }
  static func isArchived(_ key: String) -> Bool { exists(jsonl(key, in: archiveDir)) && !exists(jsonl(key)) }

  private static func moveFiles(_ key: String, from: String, to: String) {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: to, withIntermediateDirectories: true)
    for name in ["\(key).jsonl", "\(key).meta.json", "\(key).status"] {
      let src = "\(from)/\(name)", dst = "\(to)/\(name)"
      guard fm.fileExists(atPath: src) else { continue }
      try? fm.removeItem(atPath: dst)
      try? fm.moveItem(atPath: src, toPath: dst)
    }
  }

  /// 목록에서 정리: '정리됨: <이유>' 를 남기고 보관 폴더로. 대화가 없으면 false.
  @discardableResult
  static func archive(_ key: String, reason: String = "") -> Bool {
    guard validKey(key), exists(jsonl(key)) else { return false }
    let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
    append(key, from: "system", text: L("Archived: \(why.isEmpty ? L("removed from the list") : why)"), kind: "archive")
    if let st = readStatus(key), st.working { writeStatus(key, working: false) }
    moveFiles(key, from: CHATS_DIR, to: archiveDir)
    return true
  }

  /// 목록으로 되돌리기. undo 면 방금 남긴 '정리됨' 줄도 지운다(되돌리기 토스트).
  @discardableResult
  static func unarchive(_ key: String, undo: Bool = false) -> Bool {
    guard validKey(key), exists(jsonl(key, in: archiveDir)), !exists(jsonl(key)) else { return false }
    moveFiles(key, from: archiveDir, to: CHATS_DIR)
    if undo, let text = try? String(contentsOfFile: jsonl(key), encoding: .utf8) {
      var lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
      if let last = lines.last, last.contains("\"kind\":\"archive\"") || last.contains("\"kind\" : \"archive\"") {
        lines.removeLast()
        try? (lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).write(toFile: jsonl(key), atomically: true, encoding: .utf8)
      }
    }
    return true
  }

  // ── 삭제: 영구 삭제가 아니라 chats/trash/<KEY>-<시각>/ 로 옮긴다(실수로 연 채팅 치우기). ──
  static var trashDir: String { "\(CHATS_DIR)/trash" }

  /// 오너가 쓴 글이 하나라도 있으면 true(없으면 확인 없이 지워도 되는 빈 채팅).
  static func hasOwnerMessages(_ key: String) -> Bool {
    let dir = exists(jsonl(key)) ? CHATS_DIR : archiveDir
    return read(key, in: dir).contains { $0.from == "owner" }
  }

  /// 활성·정리된 채팅을 휴지통으로. 자식 채팅의 parent 는 푼다. 옮긴 폴더 경로(없는 채팅이면 nil).
  @discardableResult
  static func delete(_ key: String) -> String? {
    guard validKey(key) else { return nil }
    let src = exists(jsonl(key)) ? CHATS_DIR : isArchived(key) ? archiveDir : nil
    guard let src else { return nil }
    let fm = FileManager.default
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
    var dst = "\(trashDir)/\(key)-\(f.string(from: Date()))", n = 2
    while exists(dst) { dst = "\(trashDir)/\(key)-\(f.string(from: Date()))-\(n)"; n += 1 }
    try? fm.createDirectory(atPath: dst, withIntermediateDirectories: true)
    // meta 를 먼저 옮기면 잠깐 제목 없는 줄이 보이니 jsonl 부터(목록에서 바로 빠지게).
    for (from, name) in [(src, "\(key).jsonl"), (src, "\(key).meta.json"), (src, "\(key).status"), (CHATS_DIR, "\(key).status")] {
      let p = "\(from)/\(name)"
      if exists(p) { try? fm.moveItem(atPath: p, toPath: "\(dst)/\(name)") }
    }
    if exists(attachDir(key)) { try? fm.moveItem(atPath: attachDir(key), toPath: "\(dst)/attachments") }
    for dir in [CHATS_DIR, archiveDir] {
      for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".meta.json") {
        let p = "\(dir)/\(name)"
        guard let d = fm.contents(atPath: p), var m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (m["parent"] as? String) == key else { continue }
        m.removeValue(forKey: "parent")
        if let nd = try? JSONSerialization.data(withJSONObject: m, options: [.prettyPrinted, .withoutEscapingSlashes]) {
          fm.createFile(atPath: p, contents: nd)
        }
      }
    }
    log("delete key=\(key) -> \(dst)")
    return dst
  }

  /// 보관된 KEY 로 새 소식이 오면 목록에 다시 나타나게.
  static func unarchiveIfNeeded(_ key: String) { if isArchived(key) { unarchive(key) } }

  static func statusPath(_ key: String) -> String { "\(CHATS_DIR)/\(key).status" }

  /// 순환 순서: 날기 → 춤 → 그리기.
  // 그림 그리는 동안 날기·춤이 끼지 않게 잠시 그리기만. 되돌리려면 ["swim", "dance", "draw"].
  static let anims = ["draw"]
  static func lastAnimPath() -> String { "\(CHATS_DIR)/.last-anim" }

  /// 순환에서 k 번째 다음 동작.
  static func next(_ a: String, by k: Int = 1) -> String {
    let i = anims.firstIndex(of: a) ?? 0
    return anims[(i + k) % anims.count]
  }

  /// random 모드: 직전(어느 티켓이든)과 70% 확률로 다르게(다른 것 둘 중 하나).
  static func pickAnim(previous: String?, roll: Double = Double.random(in: 0..<1)) -> String {
    guard let p = previous, anims.contains(p) else { return anims[min(anims.count - 1, Int(roll * Double(anims.count)))] }
    return roll < 0.7 ? next(p, by: roll < 0.35 ? 1 : 2) : p
  }

  /// alternate 모드(기본): 직전과 반드시 다르게 — 날기→춤→그리기→날기…
  static func alternateAnim(previous: String?) -> String {
    guard let p = previous, anims.contains(p) else { return "swim" }
    return next(p)
  }

  /// anim: nil·"alternate"(기본) · "random" · "swim" · "dance" · "draw".
  /// 이미 진행 중인 working 이면 그 동작을 그대로(문구만 바뀜), 새로 시작이면 고른다.
  /// 직접 지정(swim·dance)은 .last-anim(직전 기록)을 덮지 않는다 — 시연용으로 지정해도 번갈아 순서가 꼬이지 않게.
  static func writeStatus(_ key: String, working: Bool, text: String = "", anim: String? = nil, thread: String? = nil) {
    ensureDir()
    let now = Date()
    var o: [String: Any] = ["state": working ? "working" : "idle", "text": text, "ts": iso.string(from: now)]
    let prev = readStatus(key)
    if working {
      let context = thread ?? (prev?.active == true ? prev?.thread : nil)
      if let context, !context.isEmpty { o["thread"] = context }
      let forced = anim.flatMap { anims.contains($0) ? $0 : nil }
      if let p = prev, p.active {
        o["since"] = iso.string(from: p.since ?? p.ts)
        o["anim"] = forced ?? p.anim
      } else {
        o["since"] = iso.string(from: now)
        if let forced {
          o["anim"] = forced
        } else {
          let last = (try? String(contentsOfFile: lastAnimPath(), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
          let pick = anim == "random" ? pickAnim(previous: last) : alternateAnim(previous: last)
          o["anim"] = pick
          try? pick.write(toFile: lastAnimPath(), atomically: true, encoding: .utf8)
        }
      }
    } else if let p = prev {
      o["anim"] = p.anim
    }
    if let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) {
      try? d.write(to: URL(fileURLWithPath: statusPath(key)), options: .atomic)
    }
  }

  static func readStatus(_ key: String) -> WorkStatus? {
    guard let d = FileManager.default.contents(atPath: statusPath(key)),
          let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
    let ts = (o["ts"] as? String).flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } ?? .distantPast
    let since = (o["since"] as? String).flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
    // 예전 파일(anim 없음): 시작 시각으로 고정되게 고른다.
    let anim = (o["anim"] as? String).flatMap { anims.contains($0) ? $0 : nil }
      ?? (Int((since ?? ts).timeIntervalSince1970) % 2 == 0 ? "swim" : "dance")
    return WorkStatus(working: (o["state"] as? String) == "working", text: o["text"] as? String ?? "", ts: ts, since: since, thread: o["thread"] as? String, anim: anim)
  }

  static func ensureDir() {
    try? FileManager.default.createDirectory(atPath: CHATS_DIR, withIntermediateDirectories: true)
  }

  /// 한 줄 덧붙인다. O_APPEND 라 앱과 CLI 가 동시에 써도 줄이 섞이지 않는다. 새 메시지 id 를 돌려준다.
  @discardableResult
  static func append(_ key: String, from: String, text: String, kind: String? = nil, images: [String] = [], diff: DiffPayload? = nil,
                     thread: String? = nil) -> String {
    let id = newMessageId()
    var obj: [String: Any] = ["ts": iso.string(from: Date()), "id": id, "from": from, "text": text]
    if let kind { obj["kind"] = kind }
    if !images.isEmpty { obj["images"] = images }
    if let diff { obj["diff"] = diff.json }
    if let thread { obj["thread"] = thread }
    appendObject(key, obj)
    return id
  }

  /// 이모지 반응 줄: {"type":"reaction","target":<메시지 id>,"emoji","by":"owner"|"bot","op":"add"|"remove"}.
  /// 반응은 봇을 깨우지 않는다(슬랙처럼 조용히) — 줄만 덧붙인다.
  static func react(_ key: String, target: String, emoji: String, by: String, add: Bool) {
    appendObject(key, ["ts": iso.string(from: Date()), "type": "reaction", "target": target, "emoji": emoji, "by": by, "op": add ? "add" : "remove"])
  }

  static func newMessageId() -> String { "m" + String(format: "%08x", UInt32.random(in: 0...UInt32.max)) }

  private static func appendObject(_ key: String, _ obj: [String: Any]) {
    unarchiveIfNeeded(key)
    ensureDir()
    guard var data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0a)
    // 2026-12-15 메시지 삭제가 파일을 통째로 바꿔 끼우므로(rename) 잠금 안에서 열고 써야 옛 파일에 써서 잃어버리지 않는다.
    withWriteLock {
      let fd = open(jsonl(key), O_WRONLY | O_APPEND | O_CREAT, 0o644)
      guard fd >= 0 else { return }
      data.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
      close(fd)
    }
  }

  // ── 메시지 삭제(2026-12-15): 고른 메시지 + 그 스레드 답글 + 그 메시지들의 반응 줄을 지운다. ──
  // 지운 줄은 chats/trash/<KEY>-messages.jsonl 에 원문 그대로(앞에 "deletedAt" 만 붙여) 덧붙인다 — 되살리기는 그 줄에서
  // deletedAt(·deletedUid) 를 빼고 <KEY>.jsonl 에 다시 넣으면 된다.
  /// jsonl 쓰기 잠금(chats/.jsonl.lock, flock). 덧붙이기(appendObject)와 메시지 삭제가 같이 쓴다.
  static func withWriteLock<T>(_ body: () throws -> T) rethrows -> T {
    ensureDir()
    let fd = open("\(CHATS_DIR)/.jsonl.lock", O_RDWR | O_CREAT, 0o644)
    if fd >= 0 { flock(fd, LOCK_EX) }
    defer { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
    return try body()
  }

  static func messageTrashPath(_ key: String) -> String { "\(trashDir)/\(key)-messages.jsonl" }

  struct MsgDeleteError: Error { let msg: String }
  struct MsgDeleteResult { var uids: [String]; var replies: Int; var reactionLines: Int }

  /// JSON 객체 줄 맨 앞에 문자열 필드를 끼운다(나머지 바이트는 그대로).
  static func injectFields(_ line: String, _ fields: [(String, String)]) -> String {
    guard line.hasPrefix("{"), !fields.isEmpty else { return line }
    let pre = fields.map { "\"\($0.0)\":\"\($0.1)\"" }.joined(separator: ",")
    let rest = line.dropFirst()
    return "{" + pre + (rest.trimmingCharacters(in: .whitespaces).hasPrefix("}") ? "" : ",") + rest
  }

  /// 메시지 삭제. 바로 앞에 파일을 다시 읽어 고른 id 만 빼고 임시 파일 → rename 으로 바꿔 끼운다.
  /// 그 사이 다른 쪽이 덧붙였으면(잠금을 안 쓰는 예전 앱 등) 크기·시각이 달라진 것을 보고 처음부터 다시 한다.
  /// id 없는 예전 줄("L<줄 번호>")은 줄 번호가 밀리므로 지운 줄 뒤에 있으면 "id":"L<옛 번호>" 를 박아 반응·스레드 연결을 지킨다.
  static func deleteMessages(_ key: String, uids: [String]) throws -> MsgDeleteResult {
    guard validKey(key) else { throw MsgDeleteError(msg: L("Invalid KEY: \(key)")) }
    let path = jsonl(key)
    guard exists(path) else {
      throw MsgDeleteError(msg: isArchived(key) ? L("This chat is archived — run chat.sh unarchive \(key) first") : L("No such chat: \(key)"))
    }
    let fm = FileManager.default
    return try withWriteLock {
      for attempt in 1...5 {
        let before = try? fm.attributesOfItem(atPath: path)
        guard let data = fm.contents(atPath: path), let text = String(data: data, encoding: .utf8) else {
          throw MsgDeleteError(msg: L("Couldn’t read the chat file: \(path)"))
        }
        // read() 와 같은 줄 나누기(같은 줄 번호 → 같은 "L<i>").
        let lines = text.split(separator: "\n").map(String.init)
        let objs: [[String: Any]?] = lines.map { l in
          l.data(using: .utf8).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        }
        var uidAt: [Int: String] = [:], parentOf: [String: String] = [:]
        for (i, o) in objs.enumerated() {
          guard let o, o["type"] == nil else { continue }
          let u = o["id"] as? String ?? "L\(i)"
          uidAt[i] = u
          if let t = o["thread"] as? String, !t.isEmpty { parentOf[u] = t }
        }
        let existing = Set(uidAt.values)
        let chosen = Set(uids).intersection(existing)
        guard !chosen.isEmpty else { throw MsgDeleteError(msg: L("No such message: \(key) \(uids.joined(separator: " "))")) }
        // 답글(답글의 답글까지) 모으기.
        var gone = chosen
        var grew = true
        while grew {
          grew = false
          for (u, p) in parentOf where !gone.contains(u) && gone.contains(p) { gone.insert(u); grew = true }
        }
        var removeIdx = Set<Int>(), reactionLines = 0
        for (i, o) in objs.enumerated() {
          guard let o else { continue }
          if let u = uidAt[i], gone.contains(u) { removeIdx.insert(i) }
          else if o["type"] != nil, let t = o["target"] as? String, gone.contains(t) { removeIdx.insert(i); reactionLines += 1 }
        }
        let firstRemoved = removeIdx.min() ?? lines.count
        let stamp = iso.string(from: Date())
        var kept: [String] = [], trashed: [String] = []
        for (i, l) in lines.enumerated() {
          let noId = uidAt[i] != nil && objs[i]?["id"] == nil
          if removeIdx.contains(i) {
            trashed.append(injectFields(l, [("deletedAt", stamp)] + (noId ? [("deletedUid", "L\(i)")] : [])))
          } else {
            kept.append(noId && i > firstRemoved ? injectFields(l, [("id", "L\(i)")]) : l)
          }
        }
        let tmp = "\(CHATS_DIR)/.\(key).jsonl.tmp-\(getpid())"
        let out = kept.isEmpty ? "" : kept.joined(separator: "\n") + "\n"
        guard fm.createFile(atPath: tmp, contents: out.data(using: .utf8), attributes: [.posixPermissions: 0o644]) else {
          throw MsgDeleteError(msg: L("Couldn’t write a temporary file: \(tmp)"))
        }
        // 하네스: 읽은 뒤 잠깐 멈춰 그 사이 덧붙이기를 흉내 낼 수 있게(AGENTDM_MSGDEL_DELAY=<초>).
        if ProcessInfo.processInfo.environment["AGENTDM_STRESS"] == "1",
           let d = Double(ProcessInfo.processInfo.environment["AGENTDM_MSGDEL_DELAY"] ?? ""), d > 0 {
          log("msgdel harness delay \(d)s key=\(key) attempt=\(attempt)")
          Thread.sleep(forTimeInterval: d)
        }
        let after = try? fm.attributesOfItem(atPath: path)
        let same = (after?[.size] as? Int) == data.count && (after?[.size] as? Int) == (before?[.size] as? Int)
          && (after?[.modificationDate] as? Date) == (before?[.modificationDate] as? Date)
        guard same else {
          try? fm.removeItem(atPath: tmp)
          log("msgdel key=\(key) file changed while reading, retrying attempt=\(attempt)")
          continue
        }
        // 휴지통에 먼저 남긴다(실패하면 지우지 않는다).
        try? fm.createDirectory(atPath: trashDir, withIntermediateDirectories: true)
        let fd = open(messageTrashPath(key), O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { try? fm.removeItem(atPath: tmp); throw MsgDeleteError(msg: L("Couldn’t open the trash file")) }
        let td = Data((trashed.joined(separator: "\n") + "\n").utf8)
        let wrote = td.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        fsync(fd); close(fd)
        guard wrote == td.count else { try? fm.removeItem(atPath: tmp); throw MsgDeleteError(msg: L("Couldn’t write to the trash")) }
        guard Darwin.rename(tmp, path) == 0 else {
          try? fm.removeItem(atPath: tmp)
          throw MsgDeleteError(msg: L("Couldn’t replace the chat file (errno \(errno))"))
        }
        let ordered = uidAt.keys.sorted().compactMap { uidAt[$0] }.filter { gone.contains($0) }
        log("msgdel key=\(key) chosen=\(chosen.sorted()) removed=\(ordered) reactions=\(reactionLines) lines=\(removeIdx.count) kept=\(kept.count) attempt=\(attempt)")
        return MsgDeleteResult(uids: ordered, replies: gone.count - chosen.count, reactionLines: reactionLines)
      }
      throw MsgDeleteError(msg: L("The chat keeps changing, so nothing was deleted. Try again in a moment."))
    }
  }

  static func read(_ key: String, in dir: String = CHATS_DIR) -> [Msg] {
    guard let text = try? String(contentsOfFile: jsonl(key, in: dir), encoding: .utf8) else { return [] }
    var out: [Msg] = []
    // 반응: 대상 → [(이모지, 단 사람 순서)] — add/remove 를 파일 순서대로 적용.
    var reacts: [String: [(String, [String])]] = [:]
    for (i, line) in text.split(separator: "\n").enumerated() {
      guard let d = line.data(using: .utf8),
            let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
      if let type = o["type"] as? String {
        if type == "reaction", let t = o["target"] as? String, let e = o["emoji"] as? String, !e.isEmpty {
          let by = o["by"] as? String ?? "owner", add = (o["op"] as? String ?? "add") != "remove"
          var list = reacts[t] ?? []
          if let j = list.firstIndex(where: { $0.0 == e }) {
            var who = list[j].1.filter { $0 != by }
            if add { who.append(by) }
            if who.isEmpty { list.remove(at: j) } else { list[j].1 = who }
          } else if add { list.append((e, [by])) }
          reacts[t] = list
        }
        continue   // 이벤트 줄(반응 등)은 메시지가 아니다
      }
      let ts = (o["ts"] as? String).flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } ?? Date.distantPast
      let from = o["from"] as? String ?? "system"
      var text = o["text"] as? String ?? ""
      // 예전 이름으로 저장된 시스템 줄('…에게 설명을 부탁했어요')은 지금 이름으로 보이게.
      out.append(Msg(id: i, ts: ts, from: from, text: text, kind: o["kind"] as? String ?? "",
                     images: (o["images"] as? [Any] ?? []).compactMap { $0 as? String }, diff: DiffPayload(o["diff"]),
                     uid: o["id"] as? String ?? "L\(i)", thread: (o["thread"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
    }
    if !reacts.isEmpty {
      for i in out.indices { if let r = reacts[out[i].uid] { out[i].reactions = r.map { Reaction(emoji: $0.0, by: $0.1) } } }
    }
    // 스레드: 2패스 연결. 1패스에서 모든 메시지를 수집하고, 2패스에서 부모를 연결한다.
    // 답글의 답글은 맨 위 부모(replies)에 평탄하게 붙인다. 부모를 못 찾은 고아 답글은
    // 조용히 최상위로 올리지 않고 thread 를 유지한 채 본문에 고아 표시로 둔다.
    guard out.contains(where: { $0.thread != nil }) else { return out }
    var byUid: [String: Msg] = [:]
    for m in out { byUid[m.uid] = m }
    func rootUid(of uid: String, seen: inout Set<String>) -> String? {
      var cur = uid
      while let p = byUid[cur]?.thread {
        if seen.contains(p) { return nil }
        seen.insert(p)
        cur = p
      }
      return byUid[cur] == nil ? nil : cur
    }
    // 1패스: 최상위 메시지만 타임라인에. 2패스: 답글을 최상위 부모 replies 에 평탄하게 붙인다.
    // (부모가 파일 뒤쪽에 있어도 붙는다 — 1패스에서 순서와 무관하게 연결한다.)
    var at: [String: Int] = [:]
    var timeline: [Msg] = []
    for m in out where m.thread == nil {
      at[m.uid] = timeline.count
      timeline.append(m)
    }
    for m in out where m.thread != nil {
      var seen: Set<String> = []
      if let root = rootUid(of: m.thread!, seen: &seen), let j = at[root] {
        timeline[j].replies.append(m)
        continue
      }
      // 고아 답글: thread 유지 + 원문 표시용 접두어(본문에서 스레드가 사라진 것처럼 보이지 않게).
      var orphan = m
      orphan.text = L("[Reply to a missing message] ") + orphan.text
      at[orphan.uid] = timeline.count
      timeline.append(orphan)
    }
    return timeline
  }

  static func meta(_ key: String, in dir: String = CHATS_DIR) -> [String: String] {
    guard let d = FileManager.default.contents(atPath: metaPath(key, in: dir)),
          let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return [:] }
    return o.compactMapValues { $0 as? String }
  }

  /// parent: nil 이면 기존 값 유지, "" 이면 지움. 그 밖의 키(나중에 생길 것 포함)도 그대로 둔다.
  static func writeMeta(_ key: String, title: String, summary: String, url: String, parent: String? = nil) {
    unarchiveIfNeeded(key)
    ensureDir()
    var o: [String: Any] = FileManager.default.contents(atPath: metaPath(key))
      .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
    o["key"] = key; o["title"] = title; o["summary"] = summary; o["url"] = url
    if let parent { if parent.isEmpty { o.removeValue(forKey: "parent") } else { o["parent"] = parent } }
    if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .withoutEscapingSlashes]) {
      FileManager.default.createFile(atPath: metaPath(key), contents: d)
    }
  }

  /// meta 의 값 하나만 바꾼다(빈 값이면 지움). 다른 키는 그대로.
  static func setMetaValue(_ key: String, _ name: String, _ value: String) {
    ensureDir()
    var o: [String: Any] = FileManager.default.contents(atPath: metaPath(key))
      .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? ["key": key]
    if value.isEmpty { o.removeValue(forKey: name) } else { o[name] = value }
    if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .withoutEscapingSlashes]) {
      try? d.write(to: URL(fileURLWithPath: metaPath(key)), options: .atomic)
    }
  }

  /// 새 대화 만들기 — chat.sh new 와 앱의 '새 채팅'이 같이 쓴다. 새로 만들었으면 true.
  /// 정리된 일감이 다시 오면 목록으로(새 대화로 치지 않는다). 이미 있는 대화면 제목·요약·url 은 덮어쓰지 않는다
  /// (알림 문구가 제목이 되던 문제). parent: nil 이면 그대로.
  @discardableResult
  static func create(_ key: String, title: String, summary: String = "", url: String = "", parent: String? = nil,
                     headline: String = L("New Jira issue")) -> Bool {
    unarchiveIfNeeded(key)
    let fresh = !exists(jsonl(key))
    var m = meta(key)
    if !title.isEmpty && (fresh || (m["title"] ?? "").isEmpty) { m["title"] = title }
    if !summary.isEmpty && (fresh || (m["summary"] ?? "").isEmpty) { m["summary"] = summary }
    if !url.isEmpty && (fresh || (m["url"] ?? "").isEmpty) { m["url"] = url }
    writeMeta(key, title: m["title"] ?? "", summary: m["summary"] ?? "", url: m["url"] ?? "", parent: parent)
    if fresh {
      append(key, from: "system", text: ["\(headline) \(key)", m["title"] ?? "", m["url"] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
    return fresh
  }

  /// 채팅 KEY 바꾸기(빈 CHAT-… 채팅을 Jira 번호로 이어 가기 등). 실패하면 이유를 돌려준다.
  /// 순서가 중요하다: 새 meta(renamedFrom) → jsonl 이동 — 앱이 목록에서 새 KEY 를 볼 때 이미 renamedFrom 이 있어 선택이 따라간다.
  static func rename(_ old: String, to new: String, title: String = "", url: String = "") -> String? {
    guard validKey(old), validKey(new), old != new else { return L("Invalid KEY") }
    guard exists(jsonl(old)) else { return isArchived(old) ? L("This chat is archived — run chat.sh unarchive \(old) first") : L("No such chat: \(old)") }
    guard !exists(jsonl(new)), !exists(metaPath(new)), !isArchived(new), !exists(statusPath(new)), !exists(attachDir(new)) else {
      return L("That chat already exists (not overwriting it): \(new)")
    }
    let fm = FileManager.default
    // 1) meta
    var o: [String: Any] = fm.contents(atPath: metaPath(old))
      .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
    o["key"] = new; o["renamedFrom"] = old
    for k in ["title", "summary", "url"] where o[k] == nil { o[k] = "" }
    if !title.isEmpty { o["title"] = title }
    if !url.isEmpty { o["url"] = url }
    guard let md = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .withoutEscapingSlashes]),
          fm.createFile(atPath: metaPath(new), contents: md) else { return L("Couldn’t write the chat’s metadata") }
    // 2) 첨부 폴더(메시지에 절대 경로로 적혀 있어 jsonl 안의 경로도 고친다)
    let oldDir = attachDir(old), newDir = attachDir(new)
    if exists(oldDir) {
      do { try fm.moveItem(atPath: oldDir, toPath: newDir) } catch { try? fm.removeItem(atPath: metaPath(new)); return L("Couldn’t move the attachments folder: \(error.localizedDescription)") }
    }
    // 3) 대화 기록
    do { try fm.moveItem(atPath: jsonl(old), toPath: jsonl(new)) } catch {
      if exists(newDir) { try? fm.moveItem(atPath: newDir, toPath: oldDir) }
      try? fm.removeItem(atPath: metaPath(new))
      return L("Couldn’t move the chat history: \(error.localizedDescription)")
    }
    if exists(newDir), let text = try? String(contentsOfFile: jsonl(new), encoding: .utf8) {
      let esc = { (s: String) in s.replacingOccurrences(of: "/", with: "\\/") }
      let fixed = text.replacingOccurrences(of: oldDir + "/", with: newDir + "/")
                      .replacingOccurrences(of: esc(oldDir + "/"), with: esc(newDir + "/"))
      if fixed != text { try? fixed.write(toFile: jsonl(new), atomically: true, encoding: .utf8) }
    }
    // 4) 진행 표시 · 옛 meta
    if exists(statusPath(old)) { try? fm.moveItem(atPath: statusPath(old), toPath: statusPath(new)) }
    try? fm.removeItem(atPath: metaPath(old))
    // 5) 다른 채팅(정리된 것 포함)의 parent
    for dir in [CHATS_DIR, archiveDir] {
      for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".meta.json") {
        let p = "\(dir)/\(name)"
        guard let d = fm.contents(atPath: p), var m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              (m["parent"] as? String) == old else { continue }
        m["parent"] = new
        if let nd = try? JSONSerialization.data(withJSONObject: m, options: [.prettyPrinted, .withoutEscapingSlashes]) {
          fm.createFile(atPath: p, contents: nd)
        }
      }
    }
    append(new, from: "system", text: L("Renamed this chat from \(old) to \(new)."))
    return nil
  }

  /// 이름이 바뀐 채팅이면 새 KEY(옛 알림의 답장 등이 옛 KEY 로 와도 새 채팅으로 가게).
  static func resolve(_ key: String) -> String {
    guard !exists(jsonl(key)), !isArchived(key) else { return key }
    return tickets().first { $0.renamedFrom == key }?.key ?? key
  }

  // ── 첨부 이미지: chats/attachments/<KEY>/ ──
  static let imageExts: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "webp", "bmp"]
  static func attachDir(_ key: String) -> String { "\(CHATS_DIR)/attachments/\(key)" }

  static func uniquePath(_ key: String, ext: String) -> String {
    try? FileManager.default.createDirectory(atPath: attachDir(key), withIntermediateDirectories: true)
    let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
    let stem = "\(f.string(from: Date()))-\(UUID().uuidString.prefix(6))"
    return "\(attachDir(key))/\(stem).\(ext.lowercased())"
  }

  /// 파일을 첨부 폴더로 복사해 그 절대 경로를 돌려준다.
  static func saveAttachment(_ key: String, file: URL) -> String? {
    let ext = file.pathExtension.isEmpty ? "png" : file.pathExtension
    guard imageExts.contains(ext.lowercased()) else { return nil }
    let dst = uniquePath(key, ext: ext)
    do { try FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: dst)); return dst } catch { log("attach copy \(error)"); return nil }
  }

  /// 클립보드 그림 등: PNG 로 저장.
  static func saveAttachment(_ key: String, image: NSImage) -> String? {
    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { return nil }
    let dst = uniquePath(key, ext: "png")
    return FileManager.default.createFile(atPath: dst, contents: png) ? dst : nil
  }

  /// 클립보드 그림 원본(PNG·JPEG·GIF·HEIC 는 그대로, 그 밖은 PNG 로 바꿔서) 저장.
  static func saveAttachment(_ key: String, data: Data, ext: String) -> String? {
    let e = ext.lowercased()
    if ["png", "jpg", "jpeg", "gif", "heic"].contains(e) {
      let dst = uniquePath(key, ext: e == "jpeg" ? "jpg" : e)
      return FileManager.default.createFile(atPath: dst, contents: data) ? dst : nil
    }
    guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else {
      return NSImage(data: data).flatMap { saveAttachment(key, image: $0) }
    }
    let dst = uniquePath(key, ext: "png")
    return FileManager.default.createFile(atPath: dst, contents: png) ? dst : nil
  }

  /// 티켓 캐시: 파일 mtime+크기가 그대로면 .jsonl 전체를 다시 읽지 않고 재사용한다.
  private static var ticketCache: [String: (mod: Date, size: Int, ticket: Ticket)] = [:]
  static func tickets(in dir: String = CHATS_DIR) -> [Ticket] {
    let fm = FileManager.default
    guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
    return names.filter { $0.hasSuffix(".jsonl") }.compactMap { name -> Ticket? in
      let key = String(name.dropLast(6))
      guard validKey(key) else { return nil }
      let attrs = try? fm.attributesOfItem(atPath: jsonl(key, in: dir))
      let mod = attrs?[.modificationDate] as? Date ?? .distantPast
      let size = attrs?[.size] as? Int ?? 0
      let cacheKey = dir + "/" + key
      if let c = ticketCache[cacheKey], c.mod == mod, c.size == size { return c.ticket }
      let m = meta(key, in: dir)
      let ms = read(key, in: dir)
      let lm = ms.flatMap(\.flat).last(where: { $0.from != "system" })
      let last = lm.map(preview) ?? ""
      let inTs = Array(ms.flatMap(\.flat).filter { $0.from != "owner" }.map(\.ts).sorted().suffix(10))
      let ownTs = ms.last(where: { $0.from == "owner" })?.ts ?? .distantPast
      let t = Ticket(key: key, title: m["title"] ?? "", summary: m["summary"] ?? "", url: m["url"] ?? "", updated: mod,
                    last: last.replacingOccurrences(of: "\n", with: " "), lastTs: lm?.ts ?? mod, lastFrom: lm?.from ?? "",
                    parent: m["parent"] ?? "", renamedFrom: m["renamedFrom"] ?? "", inTs: inTs, lastOwnerTs: ownTs)
      ticketCache[cacheKey] = (mod: mod, size: size, ticket: t)
      return t
    }.sorted { $0.updated > $1.updated }
  }
}

func firstLine(_ s: String, max: Int = 60) -> String {
  let l = s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? s
  return l.count > max ? String(l.prefix(max)) + "…" : l
}

/// 오너가 쓴 글: 기록하고 봇에게 보낸다.
/// thread: 스레드 답글이면 (부모 id, 부모 글). 봇에게는 '[답글] 원문: …' 머리말과 부모 id 를 붙여 보낸다.
func ownerSays(_ k: String, _ text: String, images: [String] = [], thread: (id: String, text: String)? = nil) {
  let key = Chats.resolve(k)
  let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !t.isEmpty || !images.isEmpty, validKey(key) else { return }
  // 보낸 직후부터 봇이 읽는 중으로 표시(봇이 post 하면 idle).
  Chats.writeStatus(key, working: true, text: L("Reading…"), thread: thread?.id ?? "")
  if let o = ownerSaysOverride { o(key, t, images); return }
  NewChat.retitleIfNeeded(key, firstMessage: t)   // '새 채팅'의 첫 메시지면 제목을 첫 줄로
  Chats.append(key, from: "owner", text: t, images: images, thread: thread?.id)
  var body = t
  if let th = thread {
    let orig = th.text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    let short = orig.count > 80 ? String(orig.prefix(80)) + "…" : orig
    body = L("[Thread reply] Original message: \(short)\n\n") + body
  }
  ChatRunner.shared.send(key, text: body, images: images, thread: thread?.id)
}

/// 새 일감: 봇에게 설명을 부탁한다.
func askBotToExplain(_ key: String) {
  Chats.append(key, from: "system", text: L("Asked \(DISPLAY_NAME) to explain this issue."), kind: "request")
  let site = Config.shared.jira.site
  let text = L("Jira issue \(site.isEmpty ? key : "\(key) (\(site))") was just assigned to me. Read its description, comments and attachments with the Atlassian tools, then explain what needs doing and why, the scope, and anything to double-check. If the Atlassian tools aren’t connected, just tell me so.")
  ChatRunner.shared.send(key, text: text, images: [], thread: nil)
}

// ── 워커 작업 중 표시 ─────────────────────────────────────────────────────
// 지금은 수동 표시만: chat.sh workers set "<제목>" / clear → chats/.workers.json (3시간 지나면 무시).
// 2차: 앱이 직접 띄운 워커(작업 폴더 + claude)를 여기에 합친다(docs/roadmap.md).
let MANUAL_WORKER_TTL: TimeInterval = 3 * 3600

struct WorkerInfo: Identifiable, Equatable {
  let id: String
  let title: String
  let since: Date
  let source: String     // manual (2차: app)
}

enum Workers {
  static var manualPath: String { "\(CHATS_DIR)/.workers.json" }

  static func manual() -> [WorkerInfo] {
    guard let d = FileManager.default.contents(atPath: manualPath),
          let arr = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return [] }
    return arr.compactMap { e in
      guard let t = e["title"] as? String, let s = (e["since"] as? String).flatMap({ Chats.iso.date(from: $0) }) else { return nil }
      return Date().timeIntervalSince(s) < MANUAL_WORKER_TTL ? WorkerInfo(id: "manual:\(t)", title: t, since: s, source: "manual") : nil
    }
  }

  static func writeManual(_ list: [WorkerInfo]) {
    Chats.ensureDir()
    let arr = list.map { ["title": $0.title, "since": Chats.iso.string(from: $0.since)] }
    if let d = try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted]) {
      try? d.write(to: URL(fileURLWithPath: manualPath), options: .atomic)
    }
  }

  static func set(_ title: String) {
    var l = manual().filter { $0.title != title }
    l.append(WorkerInfo(id: "manual:\(title)", title: title, since: Date(), source: "manual"))
    writeManual(l)
  }

  static func clear(_ title: String?) {
    guard let title, !title.isEmpty else { try? FileManager.default.removeItem(atPath: manualPath); return }
    writeManual(manual().filter { $0.title != title })
  }

  /// 둘을 합친다(같은 제목이면 하나), 오래된 것부터.
  static func merge(_ auto: [WorkerInfo], _ man: [WorkerInfo]) -> [WorkerInfo] {
    let titles = Set(auto.map(\.title))
    return (auto + man.filter { !titles.contains($0.title) }).sorted { $0.since < $1.since }
  }
}

struct ArchiveToast: Equatable {
  static let seconds = 4.0
  let key: String
  let title: String
  let wasSelected: Bool
}

/// 채팅 폴더를 지켜보고(FSEvents) 화면을 다시 그린다.
final class Store: ObservableObject {
  @Published var tickets: [Ticket] = [] {
    // 트리는 목록이 바뀔 때만 다시 만든다(body 평가마다 만들지 않게).
    didSet { if tickets != oldValue { tree = ChatTree.build(tickets); rebuildRows() } }
  }
  @Published var selected: String? {
    didSet { UserDefaults.standard.set(selected, forKey: "selected"); loadMessages(); rebuildRows() }
  }

  // ── 여러 열 보기(2026-12-09) ──
  /// true = 여러 열 보기, false = 한 채팅 보기(예전 그대로). ⌘\ 로 오간다. 두 모드 모두 selected 는 '마지막에 보던 채팅'.
  @Published var multiColumn = false {
    didSet { if multiColumn != oldValue { UserDefaults.standard.set(multiColumn, forKey: "multiColumn"); rebuildRows(); noteWatchdog(); reloadInBackground() } }
  }
  /// 연 열(왼쪽부터). 모드를 바꿔도 기억하고 재실행 시 복원.
  @Published var columns: [String] = [] {
    didSet {
      guard columns != oldValue else { return }
      // 비율이 열 수와 안 맞으면(하네스·rename·정리로 열이 바뀐 경우) 균등으로.
      if columnFractions.count != columns.count { columnFractions = SplitLayout.equal(columns.count).map(Double.init) }
      UserDefaults.standard.set(columns, forKey: "columns"); rebuildRows(); noteWatchdog()
    }
  }
  /// 열 폭 비율(columns 와 같은 순서, 합 1). 드래그가 끝날 때만 바뀐다 — 드래그 중에는 ColumnsView 가 자기 상태로 그린다.
  @Published var columnFractions: [Double] = [] {
    didSet { if columnFractions != oldValue { UserDefaults.standard.set(columnFractions, forKey: "columnFractions") } }
  }
  /// 왼쪽 목록 폭(창 크기와 무관하게 유지).
  @Published var sidebarWidth: CGFloat = SplitLayout.sidebarDefault {
    didSet { if sidebarWidth != oldValue { UserDefaults.standard.set(Double(sidebarWidth), forKey: "sidebarWidth") } }
  }
  func setColumnFractions(_ f: [CGFloat]) {
    guard f.count == columns.count else { return }
    let s = f.reduce(0, +)
    columnFractions = f.map { Double(s > 0 ? $0 / s : 1 / CGFloat(f.count)) }
  }
  /// 구분선 더블클릭(VS Code sash 더블클릭처럼): 모든 열을 같은 폭으로.
  func equalizeColumns() { columnFractions = SplitLayout.equal(columns.count).map(Double.init) }
  var fractions: [CGFloat] {
    columnFractions.count == columns.count ? columnFractions.map { CGFloat($0) } : SplitLayout.equal(columns.count)
  }
  /// 열마다 메시지·화면 줄(선택된 채팅은 messages/chatLines 를 쓴다). 파일 읽기·줄 만들기는 백그라운드(readSnapshot).
  @Published private(set) var columnMessages: [String: [Msg]] = [:]
  private(set) var columnLines: [String: [Line]] = [:]
  static let maxColumns = 6
  /// 화면에 보이는 열(여러 열 모드일 때만).
  var visibleColumns: [String] { multiColumn ? columns : [] }

  /// 선택된 채팅: messages/chatLines 가 아직 이전 채팅 것이면(전환 직후 백그라운드 읽기 전) 빈 목록 — 이전 대화를
  /// 한 번 다 그렸다가 바로 다시 그리는 낭비를 없앤다(목록이 Lazy 가 아니게 된 뒤 전환 비용의 절반).
  func messagesFor(_ key: String) -> [Msg] { key == selected ? (messagesKey == key ? messages : []) : (columnMessages[key] ?? []) }
  func linesFor(_ key: String) -> [Line] { key == selected ? (messagesKey == key ? chatLines : []) : (columnLines[key] ?? []) }
  /// 열 하나가 '읽는 중'인지(파일을 아직 백그라운드에서 읽어 오는 중).
  func columnLoading(_ key: String) -> Bool { key != selected && columnMessages[key] == nil }

  /// 목록 ⌘클릭 · 우클릭 '옆에 열기': 열을 붙이고 여러 열 모드로. 이미 있으면 그 열로 포커스만.
  func addColumn(_ key: String) {
    var c = columns
    var f = fractions.map(Double.init)
    if !multiColumn && c.isEmpty, let s = selected, s != key { c = [s]; f = [1] }       // 처음: 보던 채팅 옆에
    if !c.contains(key) {
      if c.count >= Store.maxColumns { c.removeFirst(); f.removeFirst() }
      // VS Code 'split right' + workbench.editor.splitSizing 'auto': 포커스 열 오른쪽에 붙인다.
      // 지금 모든 열이 같은 폭이면 전부 균등, 아니면 포커스 열을 반으로 나눠 준다(다른 열 폭은 그대로).
      let at = selected.flatMap { c.firstIndex(of: $0) } ?? (c.count - 1)
      let even = f.count < 2 || (f.max()! - f.min()! < 0.01)
      c.insert(key, at: at + 1)
      if c.count == 1 { f = [1] }
      else if even { f = Array(repeating: 1 / Double(c.count), count: c.count) }
      else { let half = f[at] / 2; f[at] = half; f.insert(half, at: at + 1) }
    }
    if f.count != c.count { f = Array(repeating: 1 / Double(c.count), count: c.count) }
    columnFractions = f
    columns = c
    multiColumn = true
    selected = key
    reloadInBackground()
  }

  /// 열 머리 X. 마지막 열을 닫으면 한 채팅 보기로.
  func closeColumn(_ key: String) {
    guard let i = columns.firstIndex(of: key) else { return }
    var c = columns; c.remove(at: i)
    // 닫은 열의 폭은 남은 열들이 비율대로 나눠 갖는다.
    var f = fractions.map(Double.init); if i < f.count { f.remove(at: i) }
    let s = f.reduce(0, +)
    columnFractions = s > 0 ? f.map { $0 / s } : []
    columns = c
    if c.isEmpty { multiColumn = false; return }
    if selected == key { selected = c[min(i, c.count - 1)] }
  }

  /// 여러 열 모드에서 목록을 그냥 클릭: 이미 연 열이면 그 열로 포커스, 아니면 포커스된 열을 그 채팅으로 바꾼다.
  func pick(_ key: String) {
    guard multiColumn else { selected = key; return }
    if !columns.contains(key) {
      var c = columns
      if let s = selected, let i = c.firstIndex(of: s) { c[i] = key } else if c.count < Store.maxColumns { c.append(key) } else { c[c.count - 1] = key }
      columns = c
      reloadInBackground()
    }
    selected = key
  }

  /// ⌘\ · 툴바 버튼: 한 채팅 ↔ 여러 열. 열이 하나도 없으면 지금 채팅으로 시작. 한 채팅으로 돌아가면 selected(마지막에 보던 채팅).
  func toggleMultiColumn() {
    if !multiColumn && columns.isEmpty, let s = selected { columns = [s] }
    multiColumn.toggle()
  }

  private func noteWatchdog() {
    MainWatchdog.note(key: multiColumn ? "\(selected ?? "-") cols=\(columns.count)" : selected, messages: messages.count,
                      lines: chatLines.count + visibleColumns.reduce(0) { $0 + (columnLines[$1]?.count ?? 0) }, tickets: tickets.count)
  }
  /// 부모/자식 트리(목록이 바뀔 때만) → 사이드바 줄(접기·선택이 바뀔 때만).
  private var tree: [ChatNode] = []
  @Published private(set) var rows: [SideRow] = []
  /// 접은 부모 KEY(기본은 펼침). UserDefaults 에 기억.
  @Published var collapsed: Set<String> = [] {
    didSet { if collapsed != oldValue { UserDefaults.standard.set(Array(collapsed).sorted(), forKey: "collapsedParents"); rebuildRows() } }
  }
  func toggleCollapsed(_ key: String) {
    if collapsed.contains(key) { collapsed.remove(key) } else { collapsed.insert(key) }
  }
  private func rebuildRows() {
    let r = ChatTree.flatten(tree, collapsed: collapsed, reveal: selected)
    if r != rows { rows = r }
  }
  /// 부모 줄 집계: 자손 중 작업 중 / 안 읽음이 있는지.
  func anyWorking(_ keys: [String]) -> Bool { keys.contains { working($0) != nil } }
  func anyUnread(_ keys: [String]) -> Bool {
    keys.contains { k in tickets.first { $0.key == k }.map(unread) ?? false }
  }
  @Published var messages: [Msg] = []
  /// 메시지 → 화면 줄(날짜 구분·묶음). 메시지가 바뀔 때만 다시 만든다(매 body 평가마다 만들지 않게).
  private(set) var chatLines: [Line] = []
  /// messages/chatLines 가 어느 채팅 것인지.
  private(set) var messagesKey: String?
  /// 입력 중인 글(키 입력마다 바뀐다) — 화면 전체를 다시 그리지 않게 @Published 가 아니다(창을 열 때만 읽는다).
  var draft: [String: String] = [:]
  @Published var pending: [String: [String]] = [:]  // 보내기 전 붙인 이미지(첨부 폴더에 이미 저장됨)
  @Published var query = ""
  @Published var statuses: [String: WorkStatus] = [:]
  @Published var archived: [Ticket] = []
  /// 일감 배포 단계(KEY → dev|fin|master) — chats/deploy.json 캐시(git 은 Deploy 가 백그라운드에서).
  @Published var deploy: [String: String] = [:]
  /// 지금 일하는 워커(수동 표시, 2차에 앱 워커). 비면 카드 숨김.
  @Published var workers: [WorkerInfo] = []
  private var autoWorkers: [WorkerInfo] = []
  private var workerTimer: Timer?
  /// 방금 정리한 채팅 — 되돌리기 토스트(몇 초 뒤 사라짐).
  @Published var toast: ArchiveToast?
  /// 잠깐 뜨는 안내(예: '파일을 찾을 수 없어요').
  @Published var notice: String?
  private var noticeTimer: Timer?
  func showNotice(_ s: String) {
    notice = s
    noticeTimer?.invalidate()
    noticeTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in self?.notice = nil }
  }
  private var toastTimer: Timer?
  private var tick: Timer?
  /// 티켓별로 마지막으로 읽은 시각. 봇 글이 그 뒤에 오면 안 읽음.
  @Published var lastRead: [String: Date] = [:]
  private var stream: FSEventStreamRef?

  func unread(_ t: Ticket) -> Bool { unreadCount(t) > 0 }

  /// 안 읽은 개수 = 마지막으로 본 뒤(읽음 표시와 내가 마지막으로 쓴 때 중 늦은 쪽) bot/system 이 올린 메시지 수.
  /// 보고 있는 채팅(선택된 채팅 · 여러 열 보기에 떠 있는 열)은 0. 최대 10(배지는 9+).
  func unreadCount(_ t: Ticket) -> Int {
    if t.key == selected || (multiColumn && columns.contains(t.key)) { return 0 }
    let since = max(lastRead[t.key] ?? .distantPast, t.lastOwnerTs)
    return t.inTs.reduce(0) { $0 + ($1 > since ? 1 : 0) }
  }

  /// 반응 토글 중 재진입 방지(빠른 더블클릭이 같은 판정으로 add 를 두 번 덧붙이던 문제).
  private var togglingReactions: Set<String> = []
  /// 오너 반응 켜고 끄기 — 낙관적 업데이트: 현재 Msg 상태 기준으로 메모리에 즉시 반영하고,
  /// 파일에는 줄만 덧붙인다. 동기 전체 다시 읽기는 하지 않고 백그라운드 재읽기로 확정한다.
  func toggleReaction(_ key: String, _ uid: String, _ emoji: String) {
    let guardKey = key + "|" + uid + "|" + emoji
    guard !togglingReactions.contains(guardKey) else { return }
    togglingReactions.insert(guardKey)
    // 0.5초간 같은 토글 재진입 무시(빠른 더블클릭이 add 를 두 번 덧붙이던 문제).
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.togglingReactions.remove(guardKey) }
    let m = messagesFor(key).flatMap(\.flat).first { $0.uid == uid }
    let mine = m?.reactions.first { $0.emoji == emoji }?.mine ?? false
    let add = !mine
    Chats.react(key, target: uid, emoji: emoji, by: "owner", add: add)
    // 메모리에 즉시 반영(낙관적): FSEvent/백그라운드 재읽기가 올 때까지 기다리지 않는다.
    func applyReaction(_ msgs: inout [Msg]) {
      for i in msgs.indices {
        if msgs[i].uid == uid {
          var rs = msgs[i].reactions
          if let j = rs.firstIndex(where: { $0.emoji == emoji }) {
            var who = rs[j].by.filter { $0 != "owner" }
            if add { who.append("owner") }
            if who.isEmpty { rs.remove(at: j) } else { rs[j] = Reaction(emoji: emoji, by: who) }
          } else if add { rs.append(Reaction(emoji: emoji, by: ["owner"])) }
          msgs[i].reactions = rs
          return
        }
        if !msgs[i].replies.isEmpty { applyReaction(&msgs[i].replies) }
      }
    }
    if key == selected && messagesKey == key {
      var ms = messages
      applyReaction(&ms)
      setMessages(ms, key: key)
    }
    reloadInBackground()
  }

  func markRead(_ key: String) {
    guard let t = tickets.first(where: { $0.key == key }) else { return }
    let mark = max(t.lastTs, t.inTs.last ?? .distantPast, t.lastOwnerTs)
    guard mark > (lastRead[key] ?? .distantPast) else { return }
    lastRead[key] = mark
    UserDefaults.standard.set(lastRead.mapValues { $0.timeIntervalSince1970 }, forKey: "lastRead")
  }

  var filtered: [Ticket] {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !q.isEmpty else { return tickets }
    return tickets.filter { "\($0.key) \($0.title) \($0.last)".lowercased().contains(q) }
  }

  init() {
    Chats.ensureDir()
    collapsed = Set(UserDefaults.standard.stringArray(forKey: "collapsedParents") ?? [])
    lastRead = (UserDefaults.standard.dictionary(forKey: "lastRead") as? [String: Double] ?? [:]).mapValues { Date(timeIntervalSince1970: $0) }
    selected = UserDefaults.standard.string(forKey: "selected")
    columnFractions = (UserDefaults.standard.array(forKey: "columnFractions") as? [Double]) ?? []
    // 목록 기본 폭 260 — 한 번만 예전 저장값을 260 으로 바꾼다(그 뒤 드래그한 폭은 그대로 기억).
    if !UserDefaults.standard.bool(forKey: "sidebarWidth260") {
      UserDefaults.standard.set(true, forKey: "sidebarWidth260")
      UserDefaults.standard.set(Double(SplitLayout.sidebarDefault), forKey: "sidebarWidth")
    }
    if let sw = UserDefaults.standard.object(forKey: "sidebarWidth") as? Double {
      sidebarWidth = min(SplitLayout.sidebarMax, max(SplitLayout.sidebarMin, CGFloat(sw)))
    }
    columns = UserDefaults.standard.stringArray(forKey: "columns") ?? []
    multiColumn = UserDefaults.standard.bool(forKey: "multiColumn") && !columns.isEmpty
    reload()
    reloadInBackground()   // 열 대화는 백그라운드에서
    watch()
    // 30분 지난 working 표시를 내리기 위해 가끔 다시 그린다.
    // 일하는 표시가 하나도 없으면 다시 그릴 필요가 없다.
    tick = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      guard let self, self.statuses.values.contains(where: { $0.working }) else { return }
      self.objectWillChange.send()
    }
  }

  var current: Ticket? { tickets.first { $0.key == selected } }

  /// 그 티켓에서 봇이 일하는 중이면 상태(문구·시작 시각).
  func working(_ key: String?) -> WorkStatus? {
    guard let key, let s = statuses[key], s.active else { return nil }
    return s
  }
  var thinking: Bool { working(selected) != nil }

  /// 채팅 전체 작업을 관련 없는 스레드의 답장처럼 표시하지 않는다.
  func typingInThread(_ key: String, root: String) -> Bool {
    guard let context = working(key)?.thread else { return false }
    return context == root || messagesFor(key).first(where: { $0.uid == root })?.replies.contains(where: { $0.uid == context }) == true
  }

  /// 채팅 폴더에서 읽은 것 한 벌(파일 읽기·JSON 파싱 — 백그라운드에서 만들 수 있다).
  struct Snapshot {
    var tickets: [Ticket]
    var archived: [Ticket]
    var statuses: [String: WorkStatus]
    var manualWorkers: [WorkerInfo]
    var forKey: String?
    var messages: [Msg]
    var deploy: [String: String] = [:]
    /// 열 대화 — nil 이면 이번엔 읽지 않음(메인에서 바로 읽는 reload 는 열을 건드리지 않는다).
    var columns: [String: [Msg]]? = nil
    var columnLines: [String: [Line]] = [:]
  }

  static func readSnapshot(selected: String?, columns: [String]? = nil) -> Snapshot {
    let t = Chats.tickets().sorted { $0.lastTs > $1.lastTs }
    let ar = Chats.tickets(in: Chats.archiveDir).filter { Chats.isArchived($0.key) }.sorted { $0.lastTs > $1.lastTs }
    var st: [String: WorkStatus] = [:]
    for k in t.map(\.key) { if let s = Chats.readStatus(k) { st[k] = s } }
    return Snapshot(tickets: t, archived: ar, statuses: st, manualWorkers: Workers.manual(),
                    forKey: selected, messages: selected.map { Chats.read($0) } ?? [],
                    deploy: Deploy.read()?.stages ?? [:],
                    columns: columns.map { cs in
                      var m: [String: [Msg]] = [:]
                      for k in cs { m[k] = Chats.read(k) }   // 선택된 열도 — 포커스를 옮겨도 바로 그릴 수 있게
                      return m
                    },
                    columnLines: [:])
  }

  /// 백그라운드용: 열 메시지에서 화면 줄까지 만든다(메인에서는 대입만).
  static func readSnapshotWithLines(selected: String?, columns: [String]) -> Snapshot {
    var s = readSnapshot(selected: selected, columns: columns)
    for (k, m) in s.columns ?? [:] { s.columnLines[k] = lines(m) }
    return s
  }

  /// 같은 값이면 대입하지 않는다(@Published 는 같은 값을 넣어도 화면 전체를 다시 계산한다).
  private func apply(_ s: Snapshot) {
    if s.tickets != tickets { tickets = s.tickets }
    if s.archived != archived { archived = s.archived }
    manualWorkers = s.manualWorkers
    mergeWorkers()
    if s.statuses != statuses { statuses = s.statuses }
    if s.deploy != deploy { deploy = s.deploy }
    migrateRenamed(s.tickets)
    if selected == nil || !s.tickets.contains(where: { $0.key == selected }) { selected = s.tickets.first?.key }
    if s.forKey == selected { setMessages(s.messages, key: s.forKey) } else { loadMessages() }
    if let cm = s.columns {
      var newMsgs = columnMessages, newLines = columnLines
      for k in Array(newMsgs.keys) where !columns.contains(k) { newMsgs[k] = nil; newLines[k] = nil }
      for (k, m) in cm where columns.contains(k) && newMsgs[k] != m {
        newMsgs[k] = m; newLines[k] = s.columnLines[k] ?? lines(m)
      }
      if newMsgs != columnMessages { columnLines = newLines; columnMessages = newMsgs }
      // 열에서 쓴 KEY 가 사라졌으면(삭제·정리) 열에서도 뺀다. rename 은 migrateRenamed 가 바꿔 둔다.
      let alive = Set(s.tickets.map(\.key))
      let kept = columns.filter { alive.contains($0) }
      if kept != columns { columns = kept; if kept.isEmpty { multiColumn = false } }
    }
    noteWatchdog()
  }

  /// 다시 읽는다 — 백그라운드 스냅샷으로(메인에서 동기 전체 읽기는 프리징 원인이라 제거).
  /// 정리·되돌리기·URL 처리 뒤에도 목록은 백그라운드에서 곧바로 갱신된다.
  func reload() { reloadInBackground() }

  private let io = DispatchQueue(label: "store.io", qos: .userInitiated)
  private var bgReloading = false
  private var bgAgain = false
  /// 파일 감시(FSEvents)용: 읽기·파싱은 백그라운드, 메인에서는 바뀐 값만 대입. 읽는 중에 또 바뀌면 끝나고 한 번 더.
  func reloadInBackground() {
    if bgReloading { bgAgain = true; return }
    bgReloading = true
    let sel = selected
    let cols = visibleColumns
    io.async { [weak self] in
      let snap = Store.readSnapshotWithLines(selected: sel, columns: cols)
      DispatchQueue.main.async {
        guard let self else { return }
        self.bgReloading = false
        self.apply(snap)
        if self.bgAgain { self.bgAgain = false; self.reloadInBackground() }
      }
    }
  }

  /// chat.sh rename: 옛 KEY 에 붙어 있던 선택·입력 중인 글·첨부 대기·읽음·접힘을 새 KEY 로.
  private func migrateRenamed(_ t: [Ticket]) {
    let keys = Set(t.map(\.key))
    for n in t where !n.renamedFrom.isEmpty && !keys.contains(n.renamedFrom) {
      let o = n.renamedFrom
      if let d = draft.removeValue(forKey: o), (draft[n.key] ?? "").isEmpty { draft[n.key] = d }
      if let p = pending.removeValue(forKey: o) { pending[n.key, default: []] += p }
      if let r = lastRead.removeValue(forKey: o) {
        lastRead[n.key] = r
        UserDefaults.standard.set(lastRead.mapValues { $0.timeIntervalSince1970 }, forKey: "lastRead")
      }
      if collapsed.contains(o) { collapsed.remove(o); collapsed.insert(n.key) }
      if selected == o { selected = n.key }
      if let i = columns.firstIndex(of: o) { var c = columns; c[i] = n.key; columns = c }
    }
  }

  var filteredArchived: [Ticket] {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    guard !q.isEmpty else { return archived }
    return archived.filter { "\($0.key) \($0.title) \($0.last)".lowercased().contains(q) }
  }

  /// 채팅 정리: 확인 없이 바로 보관하고 되돌리기 토스트를 띄운다. 열려 있던 채팅이면 다음 채팅으로.
  func archive(_ key: String, reason: String = L("removed from the list")) {
    let q = query.trimmingCharacters(in: .whitespaces)
    let list = q.isEmpty ? rows.map(\.ticket) : (filtered.isEmpty ? tickets : filtered)
    let i = list.firstIndex { $0.key == key }
    guard Chats.archive(key, reason: reason) else { return }
    if selected == key {
      if let i, i + 1 < list.count { selected = list[i + 1].key }
      else if let i, i > 0 { selected = list[i - 1].key }
      else { selected = nil }
    }
    toast = ArchiveToast(key: key, title: list.first { $0.key == key }?.title ?? "", wasSelected: i != nil && selected != key)
    toastTimer?.invalidate()
    toastTimer = Timer.scheduledTimer(withTimeInterval: ArchiveToast.seconds, repeats: false) { [weak self] _ in self?.toast = nil }
    reload()
  }

  /// 채팅 삭제(우클릭 · ⌘⌫): 오너 글이 없는 빈 채팅은 바로, 대화가 있으면 앱 안 확인창 뒤 휴지통으로.
  func requestDelete(_ key: String) {
    guard Chats.hasOwnerMessages(key) else { delete(key); return }
    let a = NSAlert()
    a.messageText = L("Delete this chat?")
    a.informativeText = L("\(key) will be moved to the trash (chats/trash).")
    a.alertStyle = .warning
    let del = a.addButton(withTitle: L("Delete")); del.hasDestructiveAction = true
    a.addButton(withTitle: L("Cancel"))
    let done = { [weak self] (r: NSApplication.ModalResponse) in if r == .alertFirstButtonReturn { self?.delete(key) } }
    if let w = App.shared.window, w.isVisible { a.beginSheetModal(for: w, completionHandler: done) } else { done(a.runModal()) }
  }

  /// 메시지 삭제 확인: 채팅 창에 붙는 시트로만 묻는다(앱 전체 모달·활성화·포커스 이동 없음).
  /// 창이 없거나 이미 시트가 떠 있으면 묻지 않고 그만둔다. done(true) = 지웠음.
  func requestDeleteMessages(_ key: String, uids: [String], done: ((Bool) -> Void)? = nil) {
    let chosen = Set(uids)
    guard !chosen.isEmpty else { done?(false); return }
    var replies = 0
    for m in messagesFor(key) where chosen.contains(m.uid) { replies += m.replies.filter { !chosen.contains($0.uid) }.count }
    guard let w = App.shared.window, w.isVisible, w.attachedSheet == nil else {
      log("msgdel confirm not shown (no window or sheet already open) key=\(key)"); done?(false); return
    }
    let a = NSAlert()
    a.messageText = L("Delete \(chosen.count) messages?")
    a.informativeText = (replies > 0 ? L("This also deletes \(replies) thread replies.\n") : "") + L("Deleted messages are kept in the trash (chats/trash).")
    a.alertStyle = .warning
    let del = a.addButton(withTitle: L("Delete")); del.hasDestructiveAction = true
    a.addButton(withTitle: L("Cancel"))
    a.beginSheetModal(for: w) { [weak self] r in
      guard r == .alertFirstButtonReturn, let self else { done?(false); return }
      self.deleteMessages(key, uids: Array(chosen), done: done)
    }
  }

  /// 파일 작업은 백그라운드에서, 끝나면 목록(미리보기·시각)과 대화를 다시 읽는다.
  func deleteMessages(_ key: String, uids: [String], done: ((Bool) -> Void)? = nil) {
    io.async { [weak self] in
      let r = Result { try Chats.deleteMessages(key, uids: uids) }
      DispatchQueue.main.async {
        guard let self else { return }
        switch r {
        case .success: done?(true)
        case .failure(let e):
          let msg = (e as? Chats.MsgDeleteError)?.msg ?? "\(e)"
          log("msgdel failed key=\(key): \(msg)")
          self.showNotice(L("Couldn’t delete: \(msg)"))
          done?(false)
        }
        self.reload()
      }
    }
  }

  /// 휴지통으로 옮기고, 열려 있던 채팅이면 목록에서 아래(없으면 위) 채팅을 고른다.
  func delete(_ key: String) {
    let q = query.trimmingCharacters(in: .whitespaces)
    let list = q.isEmpty ? rows.map(\.ticket) : (filtered.isEmpty ? tickets : filtered)
    let i = list.firstIndex { $0.key == key }
    guard Chats.delete(key) != nil else { return }
    if selected == key {
      if let i, i + 1 < list.count { selected = list[i + 1].key }
      else if let i, i > 0 { selected = list[i - 1].key }
      else { selected = nil }
    }
    draft[key] = nil; pending[key] = nil
    if lastRead.removeValue(forKey: key) != nil {
      UserDefaults.standard.set(lastRead.mapValues { $0.timeIntervalSince1970 }, forKey: "lastRead")
    }
    collapsed.remove(key)
    if toast?.key == key { toast = nil }
    reload()
  }

  /// 토스트의 '되돌리기': 정리 전 그대로(정리됨 줄도 지움).
  func undoArchive() {
    guard let t = toast else { return }
    toastTimer?.invalidate()
    toast = nil
    if Chats.unarchive(t.key, undo: true) { reload(); selected = t.key }
  }

  /// 정리된 채팅을 목록으로 되돌리기.
  func restore(_ key: String) {
    if Chats.unarchive(key) { reload(); selected = key }
  }

  /// 수동 워커 표시(파일) — reload 때 읽어 둔다(mergeWorkers 가 메인에서 파일을 읽지 않게).
  private var manualWorkers: [WorkerInfo] = []
  func mergeWorkers() {
    manualWorkers = manualWorkers.filter { Date().timeIntervalSince($0.since) < MANUAL_WORKER_TTL }
    let w = Workers.merge(autoWorkers, manualWorkers)
    if w != workers { workers = w }
  }

  /// 하네스용: 자동 감지 워커를 직접 넣는다.
  func setAutoWorkers(_ w: [WorkerInfo]) { autoWorkers = w; mergeWorkers() }

  // ── 엔진 스트리밍 글(채팅마다, 답이 끝나면 nil) ──
  @Published private(set) var streams: [String: String] = [:]
  private var streamPending: [String: String?] = [:]
  private var streamFlush: DispatchWorkItem?
  /// 글자마다 화면을 다시 그리지 않게 0.08초에 한 번 모아서 반영한다. nil 은 바로.
  func setStream(_ key: String, _ text: String?) {
    if text == nil { streamPending[key] = nil; streams[key] = nil; return }
    streamPending[key] = .some(text)
    guard streamFlush == nil else { return }
    let w = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.streamFlush = nil
      for (k, v) in self.streamPending { if let v { self.streams[k] = v } }
      self.streamPending = [:]
    }
    streamFlush = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: w)
  }

  /// 선택된 채팅만 백그라운드에서 읽어 대입한다(메인에서 동기 전체 읽기는 프리징 원인).
  func loadMessages() {
    let sel = selected
    io.async { [weak self] in
      let m = sel.map { Chats.read($0) } ?? []
      DispatchQueue.main.async { guard let self, self.selected == sel else { return }; self.setMessages(m, key: sel) }
    }
  }

  private func setMessages(_ m: [Msg], key: String?) {
    if m != messages || key != messagesKey {
      chatLines = lines(m)
      let keyChanged = key != messagesKey
      messagesKey = key
      if m != messages { messages = m } else if keyChanged { objectWillChange.send() }
    }
    noteWatchdog()
  }

  /// 파일 감시 디바운스 작업(0.4초) — 사소한 쓰기마다 전체 재스캔이 연쇄 프리징을 일으켰다.
  private var watchDebounce: DispatchWorkItem?
  private func watch() {
    var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
    let cb: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
      guard let info else { return }
      let me = Unmanaged<Store>.fromOpaque(info).takeUnretainedValue()
      // deploy.json / last.log 쓰기는 목록 재읽기를 유발하지 않는다(감시 제외).
      if numEvents > 0 {
        let arr = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
        let relevant = arr.contains { $0.hasSuffix(".jsonl") || $0.hasSuffix(".status") || $0.hasSuffix(".meta.json") }
        guard relevant else { return }
      }
      DispatchQueue.main.async {
        me.watchDebounce?.cancel()
        let w = DispatchWorkItem { me.reloadInBackground() }
        me.watchDebounce = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
      }
    }
    // The callback above reads eventPaths as CFArray. Without UseCFTypes the API
    // supplies char **, so bridging it to NSArray dereferences path bytes as an object.
    let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
    guard let s = FSEventStreamCreate(nil, cb, &ctx, [CHATS_DIR] as CFArray,
                                      FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4, flags) else { return }
    FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
    FSEventStreamStart(s)
    stream = s
  }
}
