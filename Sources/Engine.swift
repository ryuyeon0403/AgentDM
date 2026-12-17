// 엔진: 오너 글을 받아 봇의 답을 만드는 계층. Claude Code 또는 Codex CLI 중 깔린 것을 쓴다.
//   Engine         — 프로토콜(보내기 · 스트리밍 이벤트 · 세션 이어가기 · 중단)
//   ClaudeEngine   — `claude -p --output-format stream-json` 을 봇 홈에서 실행
//   CodexEngine    — `codex exec --json` 을 봇 홈에서 실행
//   EngineStatus   — 어떤 엔진이 깔려 있는지 · 기본 엔진
//   ChatRunner     — 채팅마다 작업 하나: 대기열 · 스트리밍 글 · 진행 표시 · 결과 기록
//
// 채팅마다 세션을 따로 둔다: 첫 답의 세션 id 를 그 채팅 meta(claudeSession · codexSession)에 저장하고,
// 다음부터 그 세션으로 이어 간다(claude --resume <id> · codex exec resume <id>). 채팅의 엔진은 meta "engine".
// 봇은 답 외에도 chat.sh post 로 진행 상황을 올릴 수 있다.
import Foundation
import AppKit

// ── 엔진 계층 ──────────────────────────────────────────────────────────────
/// 봇의 답을 만드는 CLI. 채팅마다 고를 수 있고(meta "engine"), 고르지 않은 채팅은 기본 엔진(config engine.defaultEngine).
enum EngineKind: String, CaseIterable, Identifiable {
  case claude, codex
  var id: String { rawValue }
  var label: String { self == .claude ? "Claude" : "Codex" }
  /// 설치·로그인 안내에 쓰는 제품 이름.
  var product: String { self == .claude ? "Claude Code" : "Codex CLI" }
  var command: String { rawValue }
  /// 채팅 meta 에서 이 엔진의 세션 id 를 두는 키(엔진을 바꿔도 각자 이어 간다).
  var sessionMetaKey: String { self == .claude ? "claudeSession" : "codexSession" }
  /// 시험용 실행 파일 덮어쓰기(없는 경로면 '설치 안 됨' 안내 확인).
  var forcedBinEnv: String { self == .claude ? "AGENTDM_CLAUDE_BIN" : "AGENTDM_CODEX_BIN" }
}

enum EngineFailureKind: String { case notInstalled, notLoggedIn, sessionLost, timeout, cancelled, other }

struct EngineFailure: Error {
  let kind: EngineFailureKind
  let detail: String
  var engine: EngineKind = .claude
  /// 채팅에 보여 줄 사람 말.
  var message: String {
    switch kind {
    case .notInstalled: return "\(engine.product)(\(engine.command) 명령)를 찾지 못했어요. 설정에서 설치 안내를 확인하거나 이 채팅의 엔진을 바꿔 주세요."
    case .notLoggedIn: return "\(engine.label) 에 로그인되어 있지 않아요. 설정의 '엔진 연결'에서 로그인해 주세요."
    case .sessionLost: return "이전 대화 세션을 찾지 못해 새로 시작했어요."
    case .timeout: return "답이 너무 오래 걸려서 멈췄어요. 다시 보내 주세요."
    case .cancelled: return "응답을 멈췄어요."
    case .other: return "봇이 답하지 못했어요: \(detail.prefix(300))"
    }
  }
  /// 설정 화면으로 가는 버튼을 보일지.
  var needsSetup: Bool { kind == .notInstalled || kind == .notLoggedIn }
}

enum EngineEvent {
  case session(String)
  /// 스트리밍 글 조각.
  case textDelta(String)
  /// 새 assistant 메시지가 시작됨(앞 글과 줄을 띄운다).
  case messageStart
  /// 도구를 쓰기 시작함(이름).
  case tool(String)
  case done(text: String, sessionId: String?)
  case failed(EngineFailure)
}

struct EngineRequest {
  let key: String
  let prompt: String
  let systemPrompt: String
  /// 이어 갈 세션(없으면 새 세션). 엔진마다 따로 저장한다.
  let sessionId: String?
  let images: [String]
}

protocol EngineJob: AnyObject { func cancel() }

/// 보내기(start) · 스트리밍 이벤트(on) · 세션 이어가기(EngineRequest.sessionId → .session) · 중단(EngineJob.cancel).
protocol Engine {
  var kind: EngineKind { get }
  /// 이벤트는 메인 큐에서 부른다. .done 이나 .failed 가 마지막.
  func start(_ r: EngineRequest, on: @escaping (EngineEvent) -> Void) -> EngineJob
}
extension Engine { var name: String { kind.rawValue } }

/// 어떤 엔진이 이 Mac 에 깔려 있는지(로그인 여부는 마법사에서 따로 본다). 앱이 시작할 때 · 마법사 뒤에 다시 읽는다.
final class EngineStatus: ObservableObject {
  static let shared = EngineStatus()
  @Published private(set) var installed: Set<EngineKind> = []
  @Published private(set) var checked = false
  /// 채팅의 엔진이 바뀔 때마다 올라간다(머리의 엔진 메뉴가 다시 읽게).
  @Published var chatEngineRevision = 0
  private static let lock = NSLock()
  private static var snapshot: Set<EngineKind>?

  /// 실행 파일 경로(없으면 nil). 메인 스레드에서 부르지 않는다(로그인 셸로 찾을 수 있다).
  static func find(_ k: EngineKind) -> String? {
    if let forced = ProcessInfo.processInfo.environment[k.forcedBinEnv] {
      return FileManager.default.isExecutableFile(atPath: forced) ? forced : nil
    }
    let c = Config.shared.engine
    return Shell.which(k.command, configured: k == .claude ? c.claudePath : c.codexPath)
  }

  /// 백그라운드에서 쓰는 마지막 확인 값(아직 확인 전이면 nil).
  static var installedSnapshot: Set<EngineKind>? { lock.lock(); defer { lock.unlock() }; return snapshot }

  func refresh() {
    DispatchQueue.global(qos: .utility).async {
      var s = Set<EngineKind>()
      for k in EngineKind.allCases { Shell.forget(k.command); if EngineStatus.find(k) != nil { s.insert(k) } }
      EngineStatus.lock.lock(); EngineStatus.snapshot = s; EngineStatus.lock.unlock()
      DispatchQueue.main.async { self.installed = s; self.checked = true; log("engines installed=\(s.map(\.rawValue).sorted())") }
    }
  }

  func isAvailable(_ k: EngineKind) -> Bool { !checked || installed.contains(k) }

  /// 기본 엔진: 설정 값이 깔려 있으면 그것, 아니면 깔린 쪽, 둘 다 없으면 설정 값(없으면 Claude).
  static var defaultKind: EngineKind {
    let configured = EngineKind(rawValue: Config.shared.engine.defaultEngine)
    guard let inst = installedSnapshot else { return configured ?? .claude }
    if let c = configured, inst.contains(c) { return c }
    if let first = EngineKind.allCases.first(where: { inst.contains($0) }) { return first }
    return configured ?? .claude
  }
}

// ── 명령 찾기·실행 도우미(마법사도 같이 쓴다) ───────────────────────────────
enum Shell {
  /// Finder 에서 띄운 앱은 PATH 가 짧다. CLI 들이 흔히 깔리는 곳을 앞에 붙인다.
  static var searchPath: String {
    let h = NSHomeDirectory()
    let extra = ["\(h)/.local/bin", "\(h)/.claude/local", "\(h)/.npm-global/bin", "\(h)/.bun/bin", "\(h)/.volta/bin",
                 "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    let cur = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
    var seen = Set<String>(), out: [String] = []
    for p in [BotHome.binDir] + extra + cur where !p.isEmpty && seen.insert(p).inserted { out.append(p) }
    return out.joined(separator: ":")
  }

  /// 자식 프로세스 환경: 이 앱을 띄운 쪽(다른 Claude Code·IDE 터미널)의 세션 변수는 물려주지 않는다.
  static func childEnv(_ extra: [String: String] = [:]) -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    for k in Array(env.keys) where k == "CLAUDECODE" || k.hasPrefix("CLAUDE_CODE_") || k.hasPrefix("ORCA_") { env.removeValue(forKey: k) }
    env["PATH"] = searchPath
    env["AGENTDM_HOME"] = DATA_DIR
    if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
    for (k, v) in extra { env[k] = v }
    return env
  }

  private static var whichCache: [String: String] = [:]
  private static let lock = NSLock()

  /// 실행 파일 경로(못 찾으면 nil). 검색 경로 → 로그인 셸 순.
  static func which(_ name: String, configured: String = "") -> String? {
    let fm = FileManager.default
    if !configured.isEmpty, fm.isExecutableFile(atPath: (configured as NSString).expandingTildeInPath) {
      return (configured as NSString).expandingTildeInPath
    }
    lock.lock(); let c = whichCache[name]; lock.unlock()
    if let c, fm.isExecutableFile(atPath: c) { return c }
    for d in searchPath.split(separator: ":") {
      let p = "\(d)/\(name)"
      if fm.isExecutableFile(atPath: p) { lock.lock(); whichCache[name] = p; lock.unlock(); return p }
    }
    // nvm 등 셸 설정으로만 잡히는 경로.
    let r = run("/bin/zsh", ["-lc", "command -v \(name)"], timeout: 8)
    let p = r.out.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init) ?? ""
    if r.code == 0, p.hasPrefix("/"), fm.isExecutableFile(atPath: p) { lock.lock(); whichCache[name] = p; lock.unlock(); return p }
    return nil
  }

  static func forget(_ name: String) { lock.lock(); whichCache[name] = nil; lock.unlock() }

  /// 짧은 명령 실행(메인 스레드에서 부르지 않는다). 출력·오류를 다 읽고 끝을 기다린다.
  @discardableResult
  static func run(_ exe: String, _ args: [String], cwd: String? = nil, timeout: TimeInterval = 20) -> (code: Int32, out: String, err: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.environment = childEnv()
    p.currentDirectoryURL = URL(fileURLWithPath: cwd ?? NSTemporaryDirectory())
    p.standardInput = FileHandle.nullDevice
    let o = Pipe(), e = Pipe()
    p.standardOutput = o; p.standardError = e
    do { try p.run() } catch { return (-1, "", "\(error)") }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    var errData = Data()
    let g = DispatchGroup(); g.enter()
    DispatchQueue.global().async { errData = e.fileHandleForReading.readDataToEndOfFile(); g.leave() }
    let outData = o.fileHandleForReading.readDataToEndOfFile()
    g.wait(); p.waitUntilExit(); killer.cancel()
    return (p.terminationStatus, String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
  }

  /// CLI 를 이름으로 찾아 실행. 없으면 code = 127.
  static func tool(_ name: String, _ args: [String], configured: String = "", timeout: TimeInterval = 20) -> (code: Int32, out: String, err: String) {
    guard let exe = which(name, configured: configured) else { return (127, "", "\(name): not found") }
    return run(exe, args, cwd: BOT_HOME, timeout: timeout)
  }
}

// ── CLI 프로세스 하나를 돌리며 JSONL 줄을 읽는다(엔진 공통) ─────────────────────
final class ProcJob: EngineJob {
  let process = Process()
  var cancelled = false
  var timedOut = false
  func cancel() { cancelled = true; if process.isRunning { process.terminate() } }
}

enum StreamProcess {
  /// 봇 홈에서 exe 를 띄우고 프롬프트는 표준 입력으로(글이 '-' 로 시작해도 옵션으로 읽히지 않게).
  /// 표준 출력 줄마다 onLine(백그라운드 스레드). 시작하지 못하면 nil.
  static func run(_ job: ProcJob, exe: String, args: [String], stdin: String, key: String, tag: String,
                  onLine: (Data) -> Void) -> (code: Int32, err: String)? {
    let c = Config.shared
    try? FileManager.default.createDirectory(atPath: CHATS_DIR + "/attachments", withIntermediateDirectories: true)
    let p = job.process
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.currentDirectoryURL = URL(fileURLWithPath: BOT_HOME)
    p.environment = Shell.childEnv(["AGENTDM_CHAT_KEY": key])
    let inp = Pipe(), out = Pipe(), err = Pipe()
    p.standardInput = inp; p.standardOutput = out; p.standardError = err
    do { try p.run() } catch { return nil }
    log("engine \(tag) start key=\(key) pid=\(p.processIdentifier)")
    inp.fileHandleForWriting.write(Data(stdin.utf8))
    try? inp.fileHandleForWriting.close()
    let killer = DispatchWorkItem { if p.isRunning { job.timedOut = true; p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + max(30, c.engine.timeoutSec), execute: killer)
    var errText = ""
    let g = DispatchGroup(); g.enter()
    DispatchQueue.global().async {
      errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); g.leave()
    }
    var buf = Data()
    let h = out.fileHandleForReading
    while true {
      let d = h.availableData
      if d.isEmpty { break }
      buf.append(d)
      while let i = buf.firstIndex(of: 0x0a) {
        let line = buf.subdata(in: buf.startIndex..<i)
        buf.removeSubrange(buf.startIndex...i)
        if !line.isEmpty { onLine(line) }
      }
    }
    if !buf.isEmpty { onLine(buf) }
    g.wait(); p.waitUntilExit(); killer.cancel()
    return (p.terminationStatus, errText)
  }
}

// ── Claude Code ──────────────────────────────────────────────────────────
//   `claude -p --output-format stream-json --include-partial-messages` · 이어가기 --resume <session_id>
final class ClaudeEngine: Engine {
  let kind = EngineKind.claude

  /// 봇이 묻지 않고 쓸 수 있는 도구: 설정 + 채팅 도구(chat.sh).
  static func allowedTools(_ c: AppConfig) -> [String] {
    var t = c.engine.allowedTools
    if !t.contains("Bash(chat.sh:*)") { t.append("Bash(chat.sh:*)") }
    return t
  }

  static func arguments(_ r: EngineRequest, config c: AppConfig) -> [String] {
    var a = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
             "--permission-mode", c.engine.permissionMode.isEmpty ? "acceptEdits" : c.engine.permissionMode,
             "--allowedTools", allowedTools(c).joined(separator: ","),
             "--add-dir", CHATS_DIR + "/attachments",
             "--append-system-prompt", r.systemPrompt]
    if let s = r.sessionId, !s.isEmpty { a += ["--resume", s] }
    if !c.engine.model.isEmpty { a += ["--model", c.engine.model] }
    return a
  }

  func start(_ r: EngineRequest, on: @escaping (EngineEvent) -> Void) -> EngineJob {
    let job = ProcJob()
    let c = Config.shared
    DispatchQueue.global(qos: .userInitiated).async {
      let emit = { (e: EngineEvent) in DispatchQueue.main.async { on(e) } }
      guard let exe = EngineStatus.find(.claude) else {
        emit(.failed(EngineFailure(kind: .notInstalled, detail: "claude not found", engine: .claude))); return
      }
      var session: String? = nil
      var result: (text: String, isError: Bool)? = nil
      var assistantText = ""
      var sawDelta = false
      func handle(_ line: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        if let s = o["session_id"] as? String, !s.isEmpty, s != session { session = s; emit(.session(s)) }
        switch o["type"] as? String ?? "" {
        case "stream_event":
          guard let ev = o["event"] as? [String: Any] else { return }
          switch ev["type"] as? String ?? "" {
          case "message_start": emit(.messageStart)
          case "content_block_start":
            if let b = ev["content_block"] as? [String: Any], (b["type"] as? String) == "tool_use", let n = b["name"] as? String { emit(.tool(n)) }
          case "content_block_delta":
            if let d = ev["delta"] as? [String: Any], (d["type"] as? String) == "text_delta", let t = d["text"] as? String {
              sawDelta = true; emit(.textDelta(t))
            }
          default: break
          }
        case "assistant":
          // 부분 스트림이 없는 판(옛 claude)을 위해: 통째로 온 글도 받아 둔다.
          let blocks = ((o["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
          let t = blocks.filter { ($0["type"] as? String) == "text" }.compactMap { $0["text"] as? String }.joined()
          if !t.isEmpty {
            assistantText = t
            if !sawDelta { emit(.messageStart); emit(.textDelta(t)) }
          }
          if !sawDelta { for b in blocks where (b["type"] as? String) == "tool_use" { if let n = b["name"] as? String { emit(.tool(n)) } } }
        case "result":
          let isErr = (o["is_error"] as? Bool) ?? ((o["subtype"] as? String) != "success")
          result = ((o["result"] as? String) ?? "", isErr)
        default: break
        }
      }
      log("engine claude key=\(r.key) resume=\(r.sessionId ?? "-")")
      guard let (code, errText) = StreamProcess.run(job, exe: exe, args: ClaudeEngine.arguments(r, config: c), stdin: r.prompt,
                                                    key: r.key, tag: "claude", onLine: handle) else {
        emit(.failed(EngineFailure(kind: .notInstalled, detail: "launch failed", engine: .claude))); return
      }
      log("engine end key=\(r.key) exit=\(code) result=\(result.map { "\($0.isError ? "error" : "ok") \($0.text.count)ch" } ?? "-") err=\(errText.prefix(200).replacingOccurrences(of: "\n", with: " "))")

      if job.cancelled { emit(.failed(EngineFailure(kind: .cancelled, detail: "", engine: .claude))); return }
      if job.timedOut { emit(.failed(EngineFailure(kind: .timeout, detail: "", engine: .claude))); return }
      if let res = result, !res.isError {
        emit(.done(text: res.text.isEmpty ? assistantText : res.text, sessionId: session)); return
      }
      let detail = [result?.text ?? "", errText].filter { !$0.isEmpty }.joined(separator: "\n")
      emit(.failed(ClaudeEngine.classify(detail, exit: code)))
    }
    return job
  }

  /// 실패 문구 → 종류. 로그인 안 됨 · 세션 없음은 따로(채팅에 알맞은 안내를 보이려고).
  static func classify(_ detail: String, exit: Int32) -> EngineFailure {
    let l = detail.lowercased()
    if l.contains("no conversation found") || l.contains("session") && l.contains("not found") {
      return EngineFailure(kind: .sessionLost, detail: detail, engine: .claude)
    }
    let auth = ["not logged in", "please run /login", "/login", "invalid api key", "authentication", "unauthorized", "oauth token", "login required", "credit balance"]
    if auth.contains(where: { l.contains($0) }) { return EngineFailure(kind: .notLoggedIn, detail: detail, engine: .claude) }
    return EngineFailure(kind: .other, detail: detail.isEmpty ? "exit \(exit)" : detail, engine: .claude)
  }
}

// ── Codex CLI ────────────────────────────────────────────────────────────
//   `codex exec --json -` · 이어가기 `codex exec resume --json … -- <thread_id> -`
//   이벤트(JSONL): thread.started{thread_id} · item.started/updated/completed{item} · turn.completed · turn.failed · error.
//   codex exec 는 글을 조각으로 흘려보내지 않는다 — agent_message 가 통째로 오면 그 메시지를 한 번에 스트리밍 글로 낸다.
//   앱 규칙(시스템 프롬프트)은 -c developer_instructions 로, 샌드박스는 workspace-write(봇 홈) + 채팅 폴더 쓰기.
final class CodexEngine: Engine {
  let kind = EngineKind.codex

  /// TOML 기본 문자열("…")로 감싼다(-c key=value 의 value).
  static func toml(_ s: String) -> String {
    var o = "\""
    for u in s.unicodeScalars {
      switch u {
      case "\"": o += "\\\""
      case "\\": o += "\\\\"
      case "\n": o += "\\n"
      case "\r": o += "\\r"
      case "\t": o += "\\t"
      default:
        if u.value < 0x20 || u.value == 0x7f { o += String(format: "\\u%04X", u.value) } else { o.unicodeScalars.append(u) }
      }
    }
    return o + "\""
  }

  static func arguments(_ r: EngineRequest, config c: AppConfig) -> [String] {
    let resume = r.sessionId.map { !$0.isEmpty } ?? false
    var a = resume ? ["exec", "resume"] : ["exec"]
    a += ["--json", "--skip-git-repo-check",
          "-c", "approval_policy=\"never\"",
          "-c", "sandbox_mode=\"\(c.engine.codexSandbox.isEmpty ? "workspace-write" : c.engine.codexSandbox)\"",
          "-c", "sandbox_workspace_write.writable_roots=[\(toml(CHATS_DIR))]",
          "-c", "developer_instructions=\(toml(r.systemPrompt))"]
    if !c.engine.codexModel.isEmpty { a += ["-m", c.engine.codexModel] }
    for img in r.images { a.append("--image=\(img)") }
    a.append("--")
    if resume, let s = r.sessionId { a.append(s) }
    a.append("-")
    return a
  }

  static func toolName(_ item: [String: Any]) -> String? {
    switch item["type"] as? String ?? "" {
    case "command_execution": return "Bash"
    case "file_change": return "Edit"
    case "web_search": return "WebSearch"
    case "todo_list": return "TodoWrite"
    case "mcp_tool_call": return "mcp__\(item["server"] as? String ?? "mcp")__\(item["tool"] as? String ?? "")"
    default: return nil
    }
  }

  func start(_ r: EngineRequest, on: @escaping (EngineEvent) -> Void) -> EngineJob {
    let job = ProcJob()
    let c = Config.shared
    DispatchQueue.global(qos: .userInitiated).async {
      let emit = { (e: EngineEvent) in DispatchQueue.main.async { on(e) } }
      guard let exe = EngineStatus.find(.codex) else {
        emit(.failed(EngineFailure(kind: .notInstalled, detail: "codex not found", engine: .codex))); return
      }
      var session: String? = nil
      var completed = false
      var failure: String? = nil
      var lastMessage = ""
      var shown: [String: String] = [:]   // item id → 이미 낸 글
      var toolsSeen = Set<String>()
      func message(_ id: String, _ text: String) {
        let before = shown[id]
        if before == nil { emit(.messageStart) }
        let prev = before ?? ""
        if text.hasPrefix(prev), text.count > prev.count { emit(.textDelta(String(text.dropFirst(prev.count)))) }
        shown[id] = text
        lastMessage = text
      }
      func handle(_ line: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        switch o["type"] as? String ?? "" {
        case "thread.started":
          if let s = o["thread_id"] as? String, !s.isEmpty, s != session { session = s; emit(.session(s)) }
        case "item.started", "item.updated", "item.completed":
          guard let it = o["item"] as? [String: Any] else { return }
          let id = it["id"] as? String ?? UUID().uuidString
          if (it["type"] as? String) == "agent_message", let t = it["text"] as? String { message(id, t); return }
          if let n = CodexEngine.toolName(it), toolsSeen.insert(id).inserted { emit(.tool(n)) }
          // type "error" 항목은 설정 경고(무시해도 되는 것)라서 답을 막지 않는다.
        case "turn.completed": completed = true
        case "turn.failed":
          failure = ((o["error"] as? [String: Any])?["message"] as? String) ?? "turn failed"
        case "error":
          failure = (o["message"] as? String) ?? "error"
        default: break
        }
      }
      log("engine codex key=\(r.key) resume=\(r.sessionId ?? "-")")
      guard let (code, errText) = StreamProcess.run(job, exe: exe, args: CodexEngine.arguments(r, config: c), stdin: r.prompt,
                                                    key: r.key, tag: "codex", onLine: handle) else {
        emit(.failed(EngineFailure(kind: .notInstalled, detail: "launch failed", engine: .codex))); return
      }
      // stderr 에는 MCP 연결 로그 같은 잡음이 많다 — 실패 판정에는 마지막 몇 줄만 쓴다.
      let errTail = errText.split(separator: "\n").suffix(6).joined(separator: "\n")
      log("engine end key=\(r.key) exit=\(code) codex completed=\(completed) msg=\(lastMessage.count)ch fail=\((failure ?? "-").prefix(160)) err=\(errTail.prefix(200).replacingOccurrences(of: "\n", with: " "))")

      if job.cancelled { emit(.failed(EngineFailure(kind: .cancelled, detail: "", engine: .codex))); return }
      if job.timedOut { emit(.failed(EngineFailure(kind: .timeout, detail: "", engine: .codex))); return }
      if completed && failure == nil { emit(.done(text: lastMessage, sessionId: session)); return }
      let detail = [failure ?? "", errTail].filter { !$0.isEmpty }.joined(separator: "\n")
      emit(.failed(CodexEngine.classify(detail, exit: code)))
    }
    return job
  }

  static func classify(_ detail: String, exit: Int32) -> EngineFailure {
    let l = detail.lowercased()
    if l.contains("no rollout found") || l.contains("thread/resume failed") || (l.contains("session") || l.contains("thread")) && l.contains("not found") {
      return EngineFailure(kind: .sessionLost, detail: detail, engine: .codex)
    }
    let auth = ["not logged in", "codex login", "401", "unauthorized", "authentication", "login required", "refresh token", "api key"]
    if auth.contains(where: { l.contains($0) }) { return EngineFailure(kind: .notLoggedIn, detail: detail, engine: .codex) }
    return EngineFailure(kind: .other, detail: detail.isEmpty ? "exit \(exit)" : detail, engine: .codex)
  }
}

// ── 채팅마다 작업 하나 ──────────────────────────────────────────────────────
final class ChatRunner {
  static let shared = ChatRunner()
  var engines: [EngineKind: Engine] = [.claude: ClaudeEngine(), .codex: CodexEngine()]
  /// 시험용: 엔진 이벤트가 끝날 때 부른다.
  var onFinish: ((String) -> Void)?

  struct Pending { var text: String; var images: [String]; var thread: String? }
  private var jobs: [String: EngineJob] = [:]
  private var queue: [String: [Pending]] = [:]

  func isRunning(_ key: String) -> Bool { jobs[key] != nil }

  /// 이 채팅의 엔진: 채팅 meta "engine"(새 채팅을 만들 때·머리의 엔진 메뉴에서 고름) → 없으면 기본 엔진.
  static func engineKind(_ key: String) -> EngineKind {
    EngineKind(rawValue: Chats.meta(key)["engine"] ?? "") ?? EngineStatus.defaultKind
  }
  static func setEngine(_ key: String, _ k: EngineKind) {
    Chats.setMetaValue(key, "engine", k.rawValue)
    EngineStatus.shared.chatEngineRevision += 1
    log("chat engine key=\(key) engine=\(k.rawValue)")
  }

  /// 오너 글 하나를 봇에게. 이미 답하는 중이면 끝난 뒤 모아서 보낸다.
  func send(_ key: String, text: String, images: [String], thread: String?) {
    if jobs[key] != nil { queue[key, default: []].append(Pending(text: text, images: images, thread: thread)); return }
    start(key, Pending(text: text, images: images, thread: thread))
  }

  func cancel(_ key: String) {
    queue[key] = nil
    jobs[key]?.cancel()
  }

  static func systemPrompt(key: String) -> String {
    let c = Config.shared
    let m = Chats.meta(key)
    let soul = (try? String(contentsOfFile: BotHome.soulPath, encoding: .utf8)) ?? ""
    let memory = (try? String(contentsOfFile: BotHome.memoryPath, encoding: .utf8)) ?? ""
    let title = m["title"].map { " · 제목: \($0)" } ?? ""
    return """
    # \(c.appName) 앱 규칙
    너는 macOS 채팅 앱 \(c.appName) 안에서 사용자와 대화하는 봇 '\(c.botName)'이다. 사용자를 '\(c.ownerName)'(이)라고 부른다.
    지금 대화: 채팅 KEY \(key)\(title)
    - 너의 마지막 답은 앱이 이 채팅에 자동으로 올린다. 답을 chat.sh 로 다시 올리지 마라.
    - 일이 길어지면 중간 진행 상황을 `chat.sh post \(key) "<짧은 소식>"` 로 올릴 수 있다. 그림은 `--image <경로>` 를 붙인다.
    - 진행 표시 문구는 `chat.sh status \(key) working "<지금 하는 일>"` 로 바꾼다.
    - 지금 폴더(봇 홈)의 MEMORY.md 는 너의 기억이다. 오래 기억할 것은 거기에 짧게 적어라. skills/ 에는 반복되는 절차 메모를 둔다.
    - 사용자가 보낸 그림은 글 끝 '첨부 이미지' 경로에 있다. 파일 읽기 도구로 볼 수 있다.

    # SOUL.md
    \(soul)

    # MEMORY.md
    \(memory)
    """
  }

  static func prompt(_ items: [Pending]) -> String {
    items.map { p in
      var s = p.text.isEmpty ? "(그림만 보냄)" : p.text
      if !p.images.isEmpty { s += "\n\n첨부 이미지:\n" + p.images.map { "- \($0)" }.joined(separator: "\n") }
      return s
    }.joined(separator: "\n\n---\n\n")
  }

  private func start(_ key: String, _ items: Pending...) { startBatch(key, items) }

  private func startBatch(_ key: String, _ items: [Pending], retry: Bool = false) {
    let thread = items.last?.thread
    let kind = ChatRunner.engineKind(key)
    let sessionKey = kind.sessionMetaKey
    let session = retry ? nil : Chats.meta(key)[sessionKey]
    let req = EngineRequest(key: key, prompt: ChatRunner.prompt(items), systemPrompt: ChatRunner.systemPrompt(key: key),
                            sessionId: session?.isEmpty == false ? session : nil, images: items.flatMap(\.images))
    Chats.writeStatus(key, working: true, text: "생각하는 중…", thread: thread ?? "")
    App.shared.busy += 1
    let store = App.shared.store
    store.setStream(key, "")
    var text = ""
    var lastStatus = Date.distantPast
    let engine = engines[kind] ?? ClaudeEngine()
    jobs[key] = engine.start(req) { [weak self] ev in
      guard let self else { return }
      switch ev {
      case .session(let s):
        if Chats.meta(key)[sessionKey] != s { Chats.setMetaValue(key, sessionKey, s) }
      case .messageStart:
        if !text.isEmpty && !text.hasSuffix("\n\n") { text += "\n\n" }
      case .textDelta(let t):
        text += t
        store.setStream(key, text)
        // 봇이 chat.sh post 를 하면 진행 표시가 꺼진다 — 아직 답하는 중이면 다시 켠다(가끔만 확인).
        if Date().timeIntervalSince(lastStatus) > 2 {
          lastStatus = Date()
          if Chats.readStatus(key)?.active != true { Chats.writeStatus(key, working: true, text: "답 쓰는 중…", thread: thread ?? "") }
        }
      case .tool(let n):
        lastStatus = Date()
        Chats.writeStatus(key, working: true, text: ChatRunner.toolLabel(n), thread: thread ?? "")
      case .done(let t, _):
        let answer = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if !answer.isEmpty { Chats.append(key, from: "bot", text: answer, thread: thread) }
        self.finish(key, notify: !answer.isEmpty)
      case .failed(let f):
        if f.kind == .sessionLost && !retry {
          // 세션이 사라졌으면(다른 기기에서 지움 등) 한 번만 새 세션으로.
          Chats.setMetaValue(key, sessionKey, "")
          self.jobs[key] = nil; App.shared.busy -= 1
          Chats.append(key, from: "system", text: f.message, kind: "notice")
          self.startBatch(key, items, retry: true)
          return
        }
        if f.kind == .cancelled {
          if !text.isEmpty { Chats.append(key, from: "bot", text: text + "\n\n(멈춤)", thread: thread) }
          Chats.append(key, from: "system", text: f.message, kind: "notice")
        } else {
          Chats.append(key, from: "system", text: "⚠︎ " + f.message, kind: f.needsSetup ? "engine-setup" : "error")
        }
        self.finish(key, notify: false)
      }
    }
  }

  private func finish(_ key: String, notify: Bool) {
    jobs[key] = nil
    App.shared.store.setStream(key, nil)
    Chats.writeStatus(key, working: false)
    App.shared.busy -= 1
    if notify { App.shared.botPosted(key) }
    App.shared.store.reload()
    onFinish?(key)
    if let next = queue.removeValue(forKey: key), !next.isEmpty { startBatch(key, next) }
    App.shared.maybeQuit(after: 2)
  }

  static func toolLabel(_ n: String) -> String {
    switch n {
    case "Read", "Grep", "Glob": return "파일 살펴보는 중…"
    case "Edit", "Write", "MultiEdit", "NotebookEdit": return "파일 고치는 중…"
    case "Bash": return "명령 실행 중…"
    case "WebSearch", "WebFetch": return "웹에서 찾는 중…"
    case "TodoWrite": return "할 일 정리 중…"
    default: return n.hasPrefix("mcp__") ? "\(n.split(separator: "__").dropFirst().first ?? "도구") 쓰는 중…" : "\(n) 쓰는 중…"
    }
  }
}
