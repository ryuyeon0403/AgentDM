// 확인용 캡처 모드(AGENTDM_CAPTURE_DIR=<폴더>). 사용자의 키보드·마우스·클립보드를 쓰지 않는다.
//   창은 모든 창 뒤(바탕화면 층)에 띄우고 포커스를 뺏지 않는다. 앱은 화면을 직접 캡처하지 않는다(권한 팝업 방지):
//   찍을 때 창 번호를 요청 파일로 남기면 바깥 셸(scripts/capture-run.sh)이 screencapture -l <창 번호> 로 찍는다.
//   1) 마법사 5단계: 예시 값으로 채운 뒤 단계마다 실제 상태 검사를 기다렸다가 찍는다.
//   2) 마법사 완료 → 채팅 창에서 AGENTDM_CAPTURE_ASK(짧은 질문)를 실제 엔진으로 보내고, 답 쓰는 중·끝난 뒤를 찍는다.
//      AGENTDM_CAPTURE_ENGINE=claude|codex 면 그 채팅의 엔진을 그것으로(없으면 기본 엔진).
//      AGENTDM_CAPTURE_SECOND 가 있으면 두 번째 질문(세션 이어가기 확인)도.
//   결과: <폴더>/wizard-N-*.png · chat-*.png · capture.log
import AppKit

enum Capture {
  static let env = ProcessInfo.processInfo.environment
  static var on: Bool { !(env["AGENTDM_CAPTURE_DIR"] ?? "").isEmpty }
  static var dir: String { env["AGENTDM_CAPTURE_DIR"] ?? "" }
  static var report: [String] = []

  static func note(_ s: String) {
    report.append(s); log("capture \(s)")
    try? (report.joined(separator: "\n") + "\n").write(toFile: dir + "/capture.log", atomically: true, encoding: .utf8)
  }

  /// 창을 화면 뒤쪽 층에 두고(가리지 않게) 클릭도 받지 않게.
  static func hide(_ w: NSWindow?) {
    guard let w else { return }
    w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
    w.ignoresMouseEvents = true
    w.orderFront(nil)
  }

  /// 창 캡처 요청: 앱은 화면을 직접 캡처하지 않는다(화면 기록 권한 팝업이 뜨지 않게).
  /// <폴더>/requests/<이름>.req 에 창 번호를 적고, 바깥 셸(scripts/capture-run.sh)이 screencapture -l 로 찍기를 최대 20초 기다린다.
  @MainActor static func shot(_ w: NSWindow?, _ name: String, then: @escaping () -> Void) {
    guard let w else { note("\(name): no window"); then(); return }
    let path = "\(dir)/\(name).png"
    let req = dir + "/requests"
    try? FileManager.default.createDirectory(atPath: req, withIntermediateDirectories: true)
    try? "\(w.windowNumber) \(path)\n".write(toFile: "\(req)/\(name).req", atomically: true, encoding: .utf8)
    wait(20, until: { FileManager.default.fileExists(atPath: path) }) {
      try? FileManager.default.removeItem(atPath: "\(req)/\(name).req")
      note("\(name): " + (FileManager.default.fileExists(atPath: path) ? "captured by screencapture -l \(w.windowNumber)" : "no capture (the outer shell did not take it)"))
      then()
    }
  }

  @MainActor static func wait(_ secs: Double, until: @escaping () -> Bool = { false }, then: @escaping () -> Void) {
    let end = Date().addingTimeInterval(secs)
    func tick() {
      if until() || Date() >= end { then(); return }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: tick)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: tick)
  }

  static func start() {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    NSApp.setActivationPolicy(.accessory)
    App.shared.quietLaunch = true
    note("data folder: \(DATA_DIR)")
    MainActor.assumeIsolated { wizard() }
  }

  @MainActor static func wizard() {
    let sw = SetupWindow.shared
    sw.show(step: 0, activate: false)
    guard let m = sw.model else { note("no wizard model"); NSApp.terminate(nil); return }
    // 원래 완료 처리 대신 캡처 흐름으로.
    m.onFinish = { sw.window?.orderOut(nil); chat() }
    hide(sw.window)
    sw.window?.setFrame(NSRect(x: 0, y: 0, width: 900, height: 660), display: true)
    // 1) 예시 캐릭터
    m.draft.botName = env["AGENTDM_CAPTURE_BOT"] ?? "Luna"
    m.draft.ownerName = env["AGENTDM_CAPTURE_OWNER"] ?? "Tester"
    m.applyPreset(.friend)
    m.avatarId = "cat"
    m.jiraSite = "https://example.atlassian.net"
    m.jiraProjects = "DEMO"
    let names = ["character", "engine", "github", "jira", "mcp"]
    func step(_ i: Int) {
      if i >= names.count { m.finish(); return }
      if i > 0 { m.next() }   // 앞 단계 저장(캐릭터 → SOUL.md·avatar.png, Jira → config) + 다음 단계 검사 시작
      let done: () -> Bool = {
        switch i {
        case 1: return !m.engineChecking && m.claude.state != .unknown && m.codex.state != .unknown
        case 2: return m.github.state != .checking && m.github.state != .unknown
        case 3, 4: return !m.mcpChecking && (m.mcp != nil || m.mcpUnavailable)
        default: return true
        }
      }
      wait(i == 0 ? 1.5 : 75, until: done) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
          if i == 1 {
            note("Claude: \(m.claude.headline) \(m.claude.detail)")
            note("Codex: \(m.codex.headline)")
            note("ready engines: \(m.readyEngines.map(\.rawValue)) → \(m.defaultEngine.rawValue)")
          }
          if i == 2 { note("GitHub: \(m.github.headline)") }
          if i == 3 { note("MCP: \(m.mcpUnavailable ? "claude missing" : (m.mcp ?? []).map { "\($0.name)=\($0.status)" }.joined(separator: ", "))") }
          shot(sw.window, "wizard-\(i + 1)-\(names[i])") { step(i + 1) }
        }
      }
    }
    step(0)
  }

  @MainActor static func chat() {
    note("wizard done: config=\(Config.shared.botName)/\(Config.shared.ownerName) setupDone=\(Config.shared.setupDone) soul=\(FileManager.default.fileExists(atPath: BotHome.soulPath)) avatar=\(FileManager.default.fileExists(atPath: BotHome.avatarPath))")
    App.shared.setupFinished()
    NSApp.setActivationPolicy(.accessory)
    let w = App.shared.window
    hide(w)
    w?.setFrame(NSRect(x: 0, y: 0, width: 1040, height: 700), display: true)
    let store = App.shared.store
    wait(3, until: { store.selected != nil && !store.tickets.isEmpty }) {
      guard let key = store.selected else { note("no chat"); NSApp.terminate(nil); return }
      if let e = env["AGENTDM_CAPTURE_ENGINE"].flatMap(EngineKind.init(rawValue:)) { ChatRunner.setEngine(key, e) }
      note("engine: \(ChatRunner.engineKind(key).rawValue) (default \(EngineStatus.defaultKind.rawValue), config \(Config.shared.engine.defaultEngine))")
      let ask = env["AGENTDM_CAPTURE_ASK"] ?? "Hi! Introduce yourself in one sentence."
      note("sent to chat \(key): \(ask)")
      var finished = false
      ChatRunner.shared.onFinish = { k in if k == key { finished = true } }
      ownerSays(key, ask)
      // 답 쓰는 중: 스트리밍 글이 조금 쌓이면 한 번 찍는다.
      wait(90, until: { (store.streams[key]?.count ?? 0) > 12 || finished }) {
        shot(w, "chat-1-working") {
          wait(240, until: { finished }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
              shot(w, "chat-2-roundtrip") {
                for m in Chats.read(key) { note("[\(m.from)\(m.kind.isEmpty ? "" : "/\(m.kind)")] \(m.text.prefix(200).replacingOccurrences(of: "\n", with: " "))") }
                let sk = ChatRunner.engineKind(key).sessionMetaKey
                note("session (\(sk)): \(Chats.meta(key)[sk] ?? "-")")
                if env["AGENTDM_CAPTURE_SECOND"] != nil { second(key, w) } else { NSApp.terminate(nil) }
              }
            }
          }
        }
      }
    }
  }

  /// 두 번째 질문(--resume 확인).
  @MainActor static func second(_ key: String, _ w: NSWindow?) {
    var finished = false
    ChatRunner.shared.onFinish = { k in if k == key { finished = true } }
    ownerSays(key, env["AGENTDM_CAPTURE_SECOND"] ?? "What did I just ask you?")
    wait(240, until: { finished }) {
      DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
        if let last = Chats.read(key).last { note("[\(last.from)] \(last.text.prefix(200).replacingOccurrences(of: "\n", with: " "))") }
        let sk = ChatRunner.engineKind(key).sessionMetaKey
        note("session (\(sk)) after the second turn: \(Chats.meta(key)[sk] ?? "-")")
        shot(w, "chat-3-resume") { NSApp.terminate(nil) }
      }
    }
  }
}
