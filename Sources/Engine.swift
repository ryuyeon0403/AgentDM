// 엔진: 오너 글을 받아 봇의 답을 만드는 계층.
//   Engine         — 프로토콜(다른 CLI·API 를 붙일 수 있게)
//   ClaudeEngine   — `claude -p --output-format stream-json` 을 봇 홈에서 실행
//   ChatRunner     — 채팅마다 작업 하나: 대기열 · 스트리밍 글 · 진행 표시 · 결과 기록
//
// 채팅마다 claude 세션을 따로 둔다: 첫 메시지의 session_id 를 그 채팅 meta(claudeSession)에 저장하고,
// 다음부터 --resume <id>. 봇은 답 외에도 chat.sh post 로 진행 상황을 올릴 수 있다.
import Foundation
import AppKit

// ── 엔진 계층 ──────────────────────────────────────────────────────────────
enum EngineFailureKind: String { case notInstalled, notLoggedIn, sessionLost, timeout, cancelled, other }

struct EngineFailure: Error {
  let kind: EngineFailureKind
  let detail: String
  /// 채팅에 보여 줄 사람 말.
  var message: String {
    switch kind {
    case .notInstalled: return "Claude Code(claude 명령)를 찾지 못했어요. 설정에서 설치 안내를 확인해 주세요."
    case .notLoggedIn: return "Claude 에 로그인되어 있지 않아요. 설정의 'Claude 연결'에서 로그인해 주세요."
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
  let sessionId: String?
  let images: [String]
}

protocol EngineJob: AnyObject { func cancel() }

protocol Engine {
  var name: String { get }
  /// 이벤트는 메인 큐에서 부른다. .done 이나 .failed 가 마지막.
  func start(_ r: EngineRequest, on: @escaping (EngineEvent) -> Void) -> EngineJob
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
    env["BOTCHAT_HOME"] = DATA_DIR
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

// ── Claude Code ──────────────────────────────────────────────────────────
final class ClaudeEngine: Engine {
  let name = "claude"

  final class Job: EngineJob {
    let process = Process()
    var cancelled = false
    var timedOut = false
    func cancel() { cancelled = true; if process.isRunning { process.terminate() } }
  }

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
    let job = Job()
    let c = Config.shared
    DispatchQueue.global(qos: .userInitiated).async {
      let emit = { (e: EngineEvent) in DispatchQueue.main.async { on(e) } }
      // 시험용: BOTCHAT_CLAUDE_BIN 이 있으면 그 경로만 쓴다(없는 경로면 '설치 안 됨' 안내 확인).
      let forced = ProcessInfo.processInfo.environment["BOTCHAT_CLAUDE_BIN"]
      let found = forced.map { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil } ?? Shell.which("claude", configured: c.engine.claudePath)
      guard let exe = found else {
        emit(.failed(EngineFailure(kind: .notInstalled, detail: "claude not found"))); return
      }
      try? FileManager.default.createDirectory(atPath: CHATS_DIR + "/attachments", withIntermediateDirectories: true)
      let p = job.process
      p.executableURL = URL(fileURLWithPath: exe)
      p.arguments = ClaudeEngine.arguments(r, config: c)
      p.currentDirectoryURL = URL(fileURLWithPath: BOT_HOME)
      p.environment = Shell.childEnv(["BOTCHAT_CHAT_KEY": r.key])
      let inp = Pipe(), out = Pipe(), err = Pipe()
      p.standardInput = inp; p.standardOutput = out; p.standardError = err
      do { try p.run() } catch {
        emit(.failed(EngineFailure(kind: .notInstalled, detail: "\(error)"))); return
      }
      log("engine start key=\(r.key) resume=\(r.sessionId ?? "-") pid=\(p.processIdentifier)")
      // 프롬프트는 표준 입력으로(글이 '-' 로 시작해도 옵션으로 읽히지 않게).
      inp.fileHandleForWriting.write(Data(r.prompt.utf8))
      try? inp.fileHandleForWriting.close()
      let killer = DispatchWorkItem { if p.isRunning { job.timedOut = true; p.terminate() } }
      DispatchQueue.global().asyncAfter(deadline: .now() + max(30, c.engine.timeoutSec), execute: killer)
      var errText = ""
      let g = DispatchGroup(); g.enter()
      DispatchQueue.global().async {
        errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); g.leave()
      }

      var session: String? = nil
      var result: (text: String, isError: Bool)? = nil
      var assistantText = ""
      var sawDelta = false
      var buf = Data()
      let h = out.fileHandleForReading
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
      while true {
        let d = h.availableData
        if d.isEmpty { break }
        buf.append(d)
        while let i = buf.firstIndex(of: 0x0a) {
          let line = buf.subdata(in: buf.startIndex..<i)
          buf.removeSubrange(buf.startIndex...i)
          if !line.isEmpty { handle(line) }
        }
      }
      if !buf.isEmpty { handle(buf) }
      g.wait(); p.waitUntilExit(); killer.cancel()
      let code = p.terminationStatus
      log("engine end key=\(r.key) exit=\(code) result=\(result.map { "\($0.isError ? "error" : "ok") \($0.text.count)ch" } ?? "-") err=\(errText.prefix(200).replacingOccurrences(of: "\n", with: " "))")

      if job.cancelled { emit(.failed(EngineFailure(kind: .cancelled, detail: ""))); return }
      if job.timedOut { emit(.failed(EngineFailure(kind: .timeout, detail: ""))); return }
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
      return EngineFailure(kind: .sessionLost, detail: detail)
    }
    let auth = ["not logged in", "please run /login", "/login", "invalid api key", "authentication", "unauthorized", "oauth token", "login required", "credit balance"]
    if auth.contains(where: { l.contains($0) }) { return EngineFailure(kind: .notLoggedIn, detail: detail) }
    return EngineFailure(kind: .other, detail: detail.isEmpty ? "exit \(exit)" : detail)
  }
}

// ── 채팅마다 작업 하나 ──────────────────────────────────────────────────────
final class ChatRunner {
  static let shared = ChatRunner()
  var engine: Engine = ClaudeEngine()
  /// 시험용: 엔진 이벤트가 끝날 때 부른다.
  var onFinish: ((String) -> Void)?

  struct Pending { var text: String; var images: [String]; var thread: String? }
  private var jobs: [String: EngineJob] = [:]
  private var queue: [String: [Pending]] = [:]

  func isRunning(_ key: String) -> Bool { jobs[key] != nil }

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
    - 사용자가 보낸 그림은 글 끝 '첨부 이미지' 경로에 있다. Read 도구로 볼 수 있다.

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
    let session = retry ? nil : Chats.meta(key)["claudeSession"]
    let req = EngineRequest(key: key, prompt: ChatRunner.prompt(items), systemPrompt: ChatRunner.systemPrompt(key: key),
                            sessionId: session?.isEmpty == false ? session : nil, images: items.flatMap(\.images))
    Chats.writeStatus(key, working: true, text: "생각하는 중…", thread: thread ?? "")
    App.shared.busy += 1
    let store = App.shared.store
    store.setStream(key, "")
    var text = ""
    var lastStatus = Date.distantPast
    jobs[key] = engine.start(req) { [weak self] ev in
      guard let self else { return }
      switch ev {
      case .session(let s):
        if Chats.meta(key)["claudeSession"] != s { Chats.setMetaValue(key, "claudeSession", s) }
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
          Chats.setMetaValue(key, "claudeSession", "")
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
