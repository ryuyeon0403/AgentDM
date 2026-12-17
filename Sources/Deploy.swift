// 일감 배포 단계 배지(2026-12-09): 왼쪽 목록에서 Jira 키 채팅이 어디까지 배포됐는지 dev / fin / master.
//   dev = origin/release/develop · fin = origin/release/final · master = origin/master
//   저장소: config.json 의 deploy.repos (AGENTDM_DEPLOY_REPOS 로 바꿀 수 있음, ':' 구분). 비어 있으면 끈다.
// 판정(저장소마다):
//   일감 작업이 있다 = 어떤 ref(--all)에든 커밋 메시지에 KEY 가 든 커밋이 있다.
//   단계 B 에 들어갔다 = origin/B 에 KEY 커밋이 있다  또는  <deploy.branchPrefix>KEY(로컬·origin) tip 이 origin/B 의 조상.
// 일감 단계 = 작업이 있는 저장소 모두가 들어간 단계 중 가장 높은 것(한쪽만이면 그 단계 아님). 작업이 아무 데도 없으면 없음.
// git 은 절대 메인 스레드에서 부르지 않는다: 앱은 백그라운드 큐에서 시작 시 + 5분마다 계산, 10분마다 `git fetch origin`(원격 참조만).
// 결과는 chats/deploy.json 에 캐시 → Store.readSnapshot 이 읽어 그린다(chat.sh deploy-refresh 도 같은 파일을 쓴다).
import Foundation

enum Deploy {
  static let stages = ["dev", "fin", "master"]
  static let branches = ["dev": "release/develop", "fin": "release/final", "master": "master"]
  static var repos: [String] {
    if let r = ProcessInfo.processInfo.environment["AGENTDM_DEPLOY_REPOS"], !r.isEmpty { return r.split(separator: ":").map(String.init) }
    return Config.shared.deploy.repos.map { ($0 as NSString).expandingTildeInPath }
  }
  static var cachePath: String { CHATS_DIR + "/deploy.json" }

  /// Jira 키 모양(ABC-660). CHAT-261207-1614 · GH-WEEKLY 같은 건 아니다.
  static func isJiraKey(_ k: String) -> Bool { k.range(of: #"^[A-Z][A-Z0-9]+-[0-9]+$"#, options: .regularExpression) != nil }

  // ── git (타임아웃 있음, 출력은 먼저 다 읽어 파이프가 막히지 않게) ──
  static func run(_ repo: String, _ args: [String], timeout: TimeInterval = 30) -> (Int32, String) {
    precondition(!Thread.isMainThread, "Deploy git must not run on the main thread")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["-C", repo] + args
    var env = ProcessInfo.processInfo.environment
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes -o ConnectTimeout=15"
    env["GIT_OPTIONAL_LOCKS"] = "0"
    p.environment = env
    let o = Pipe()
    p.standardOutput = o; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "") }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: killer)
    let data = o.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit(); killer.cancel()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
  }

  /// 커밋 메시지들에서 Jira 키 집합.
  static func keys(in text: String) -> Set<String> {
    let re = try! NSRegularExpression(pattern: #"\b([A-Z][A-Z0-9]+-[0-9]+)\b"#)
    var s = Set<String>()
    re.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { m, _, _ in
      if let m, let r = Range(m.range(at: 1), in: text) { s.insert(String(text[r])) }
    }
    return s
  }

  /// 저장소 하나: KEY → 그 저장소에서 들어간 단계들. 작업이 없는 KEY 는 빠진다.
  static func repoStages(_ repo: String, keys want: [String]) -> [String: Set<String>]? {
    guard FileManager.default.fileExists(atPath: repo + "/.git") else { return nil }
    let (c, all) = run(repo, ["log", "--all", "--format=%s%n%b"])
    guard c == 0 else { return nil }
    let worked = keys(in: all).intersection(want)
    if worked.isEmpty { return [:] }
    var inBranch: [String: Set<String>] = [:]
    for (st, b) in branches {
      let (c2, t) = run(repo, ["log", "origin/\(b)", "--format=%s%n%b"])
      inBranch[st] = c2 == 0 ? keys(in: t) : []
    }
    var out: [String: Set<String>] = [:]
    for k in worked {
      var got = Set<String>()
      let bp = Config.shared.deploy.branchPrefix
      let tips = ["refs/heads/\(bp)\(k)", "refs/remotes/origin/\(bp)\(k)"].filter { run(repo, ["rev-parse", "-q", "--verify", $0]).0 == 0 }
      for st in stages {
        if inBranch[st]?.contains(k) == true { got.insert(st); continue }
        if tips.contains(where: { run(repo, ["merge-base", "--is-ancestor", $0, "origin/\(branches[st]!)"]).0 == 0 }) { got.insert(st) }
      }
      out[k] = got
    }
    return out
  }

  struct Result: Codable, Equatable {
    var updated: String
    var stages: [String: String]                 // KEY → dev|fin|master (없으면 빠짐)
    var detail: [String: [String: [String]]]     // KEY → 저장소 이름 → 들어간 단계들
  }

  static func compute(keys: [String]) -> Result {
    let want = keys.filter(isJiraKey)
    var per: [String: [String: Set<String>]] = [:]   // KEY → repo → stages
    for r in repos {
      guard let m = repoStages(r, keys: want) else { continue }
      let name = (r as NSString).lastPathComponent
      for (k, s) in m { per[k, default: [:]][name] = s }
    }
    var stagesOut: [String: String] = [:], detail: [String: [String: [String]]] = [:]
    for (k, rs) in per {
      detail[k] = rs.mapValues { s in stages.filter { s.contains($0) } }
      if let top = stages.last(where: { st in rs.values.allSatisfy { $0.contains(st) } }) { stagesOut[k] = top }
    }
    let f = ISO8601DateFormatter(); f.timeZone = .current
    return Result(updated: f.string(from: Date()), stages: stagesOut, detail: detail)
  }

  /// 원격 참조만 갱신(작업 트리·로컬 브랜치는 건드리지 않음). 실패해도 조용히 넘어간다.
  static func fetch() {
    for r in repos {
      let (c, _) = run(r, ["fetch", "--quiet", "--no-write-fetch-head", "origin"], timeout: 90)
      if c != 0 { log("deploy: fetch fail \(r) code=\(c)") }
    }
  }

  static func chatKeys() -> [String] {
    (Chats.tickets().map(\.key) + Chats.tickets(in: Chats.archiveDir).map(\.key)).filter(isJiraKey)
  }

  static func read() -> Result? {
    guard let d = FileManager.default.contents(atPath: cachePath) else { return nil }
    return try? JSONDecoder().decode(Result.self, from: d)
  }

  /// 결과가 바뀌었을 때만(또는 force) 쓴다 — 쓰면 FSEvents 가 목록을 다시 읽는다.
  @discardableResult
  static func write(_ r: Result, force: Bool = false) -> Bool {
    if !force, let o = read(), o.stages == r.stages, o.detail == r.detail { return false }
    let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let d = try? e.encode(r) else { return false }
    return (try? d.write(to: URL(fileURLWithPath: cachePath), options: .atomic)) != nil
  }

  // ── 앱: 백그라운드 주기 계산 ──
  private static let q = DispatchQueue(label: "deploy.git", qos: .utility)
  private static var timer: Timer?
  private static var lastFetch = Date.distantPast
  static var computeEvery: TimeInterval = 300
  static var fetchEvery: TimeInterval = 600

  static func startMonitor() {
    guard timer == nil else { return }
    refreshInBackground()
    timer = Timer.scheduledTimer(withTimeInterval: computeEvery, repeats: true) { _ in refreshInBackground() }
  }

  private static var running = false
  static func refreshInBackground() {
    guard !running else { return }
    running = true
    q.async {
      if Date().timeIntervalSince(lastFetch) >= fetchEvery { lastFetch = Date(); fetch() }
      let r = compute(keys: chatKeys())
      if write(r) { log("deploy: \(r.stages.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))") }
      DispatchQueue.main.async { running = false }
    }
  }
}
