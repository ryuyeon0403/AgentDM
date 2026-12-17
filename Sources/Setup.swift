// 첫 실행 마법사(설정 메뉴에서 다시 열 수 있다):
//   1 캐릭터  2 엔진 연결(Claude Code · Codex CLI 중 하나 이상)  3 GitHub(선택)  4 Jira(선택)  5 그 밖의 도구 · MCP(선택)
// 연결 단계는 상태를 보여 주고 공식 설치·로그인 흐름으로 안내만 한다. 앱은 토큰·비밀번호를 받거나 저장하지 않는다.
// 엔진은 둘 중 하나만 있어도 된다. 둘 다 연결되면 기본 엔진을 고른다(채팅마다 바꿀 수 있다).
import SwiftUI
import AppKit

// ── 상태 검사 ──────────────────────────────────────────────────────────────
enum CheckState: Equatable { case unknown, checking, ok, warn, missing }

struct ToolStatus: Equatable {
  var state: CheckState = .unknown
  var headline = "확인 전"
  var detail = ""
}

struct MCPEntry: Equatable, Identifiable {
  var id: String { name }
  let name: String
  /// connected | needsAuth | failed | notChecked
  let status: String
  var connected: Bool { status == "connected" }
}

enum Checks {
  static func claude() -> ToolStatus {
    let c = Config.shared.engine.claudePath
    Shell.forget("claude")
    if let f = ProcessInfo.processInfo.environment[EngineKind.claude.forcedBinEnv], !FileManager.default.isExecutableFile(atPath: f) {
      return ToolStatus(state: .missing, headline: "Claude Code 가 설치되어 있지 않아요")
    }
    let v = Shell.tool("claude", ["--version"], configured: c, timeout: 15)
    guard v.code == 0 else {
      return ToolStatus(state: .missing, headline: "Claude Code 가 설치되어 있지 않아요", detail: v.code == 127 ? "" : v.err)
    }
    let ver = v.out.trimmingCharacters(in: .whitespacesAndNewlines)
    let a = Shell.tool("claude", ["auth", "status"], configured: c, timeout: 20)
    if let o = (try? JSONSerialization.jsonObject(with: Data(a.out.utf8))) as? [String: Any] {
      if (o["loggedIn"] as? Bool) == true {
        let plan = [o["authMethod"] as? String, (o["subscriptionType"] as? String) ?? (o["planTier"] as? String)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return ToolStatus(state: .ok, headline: "연결됨", detail: "\(ver)\(plan.isEmpty ? "" : " · \(plan)")")
      }
      return ToolStatus(state: .warn, headline: "설치됨 · 로그인이 필요해요", detail: ver)
    }
    return a.code == 0 ? ToolStatus(state: .ok, headline: "연결됨", detail: ver)
                       : ToolStatus(state: .warn, headline: "설치됨 · 로그인이 필요해요", detail: ver)
  }

  static func codex() -> ToolStatus {
    Shell.forget("codex")
    let c = Config.shared.engine.codexPath
    if let f = ProcessInfo.processInfo.environment[EngineKind.codex.forcedBinEnv], !FileManager.default.isExecutableFile(atPath: f) {
      return ToolStatus(state: .missing, headline: "Codex CLI 가 설치되어 있지 않아요")
    }
    let v = Shell.tool("codex", ["--version"], configured: c, timeout: 15)
    guard v.code == 0 else { return ToolStatus(state: .missing, headline: "Codex CLI 가 설치되어 있지 않아요") }
    let ver = v.out.trimmingCharacters(in: .whitespacesAndNewlines)
    let l = Shell.tool("codex", ["login", "status"], configured: c, timeout: 15)
    let msg = (l.out + l.err).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map(String.init) ?? ""
    return l.code == 0 ? ToolStatus(state: .ok, headline: "연결됨", detail: "\(ver) · \(msg)")
                       : ToolStatus(state: .warn, headline: "설치됨 · 로그인이 필요해요", detail: ver)
  }

  static func github() -> ToolStatus {
    Shell.forget("gh")
    let v = Shell.tool("gh", ["--version"], timeout: 15)
    guard v.code == 0 else { return ToolStatus(state: .missing, headline: "GitHub CLI(gh) 가 설치되어 있지 않아요") }
    let ver = v.out.split(separator: "\n").first.map(String.init) ?? ""
    let a = Shell.tool("gh", ["auth", "status"], timeout: 20)
    return a.code == 0 ? ToolStatus(state: .ok, headline: "연결됨", detail: ver)
                       : ToolStatus(state: .warn, headline: "설치됨 · 로그인이 필요해요", detail: ver)
  }

  /// `claude mcp list` → 서버 목록(이름 · 상태). claude 가 없으면 nil.
  static func mcpList() -> [MCPEntry]? {
    if let f = ProcessInfo.processInfo.environment[EngineKind.claude.forcedBinEnv], !FileManager.default.isExecutableFile(atPath: f) { return nil }
    let r = Shell.tool("claude", ["mcp", "list"], configured: Config.shared.engine.claudePath, timeout: 60)
    guard r.code != 127 else { return nil }
    return parseMCP(r.out + "\n" + r.err)
  }

  static func parseMCP(_ text: String) -> [MCPEntry] {
    var out: [MCPEntry] = []
    for raw in text.split(separator: "\n") {
      let line = String(raw)
      guard let colon = line.range(of: ": "), !line.hasPrefix("Checking") else { continue }
      let name = String(line[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces)
      guard !name.isEmpty, !name.contains("http") else { continue }
      let l = line.lowercased()
      let st = l.contains("connected") && !l.contains("not connected") ? "connected"
        : l.contains("needs authentication") || l.contains("auth") ? "needsAuth"
        : l.contains("not checked") ? "notChecked" : "failed"
      out.append(MCPEntry(name: name, status: st))
    }
    return out
  }
}

// ── 터미널에서 공식 명령 열기(.command 파일 → Terminal) ─────────────────────
enum TerminalLauncher {
  /// 명령들을 새 Terminal 창에서 실행한다. 끝나면 셸을 그대로 열어 둔다.
  static func run(_ title: String, _ commands: [String], cwd: String = BOT_HOME) {
    let dir = NSTemporaryDirectory() + "agentdm-terminal"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let p = "\(dir)/\(title.replacingOccurrences(of: " ", with: "-")).command"
    let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    let body = """
    #!/bin/zsh -l
    cd \(q(cwd)) 2>/dev/null || cd ~
    export PATH=\(q(Shell.searchPath))
    echo "── \(title) ──"
    \(commands.joined(separator: "\n"))
    echo
    echo "끝나면 이 창을 닫고 앱에서 [다시 확인] 을 누르세요."
    exec zsh -l

    """
    try? body.write(toFile: p, atomically: true, encoding: .utf8)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p)
    NSWorkspace.shared.open(URL(fileURLWithPath: p))
  }
}

// ── 그 밖의 MCP 서버 목록 ────────────────────────────────────────────────────
struct MCPCatalogItem: Identifiable, Hashable {
  let id: String
  let name: String
  /// claude mcp list 의 이름에 이 낱말이 들어 있으면 연결된 것으로 본다.
  let match: [String]
  let guide: String
  /// 원격 MCP 서버 주소(없으면 claude.ai 커넥터로만 안내).
  let url: String?
  var addCommand: String? { url.map { "claude mcp add --scope user --transport http \(id) \($0)" } }

  static let all: [MCPCatalogItem] = [
    MCPCatalogItem(id: "slack", name: "Slack", match: ["slack"],
                   guide: "claude.ai 의 설정 → 커넥터에서 Slack 을 켜는 방법이 가장 쉬워요. 같은 Claude 계정으로 로그인했다면 이 앱의 봇도 그대로 씁니다.", url: nil),
    MCPCatalogItem(id: "notion", name: "Notion", match: ["notion"],
                   guide: "Notion 공식 원격 MCP 서버를 붙이거나, claude.ai 커넥터에서 Notion 을 켜세요. 추가한 뒤 claude 에서 /mcp 로 Notion 로그인을 마칩니다.", url: "https://mcp.notion.com/mcp"),
    MCPCatalogItem(id: "figma", name: "Figma", match: ["figma"],
                   guide: "Figma 공식 원격 MCP 서버를 붙이거나, claude.ai 커넥터에서 Figma 를 켜세요. 추가한 뒤 claude 에서 /mcp 로 로그인합니다.", url: "https://mcp.figma.com/mcp"),
    MCPCatalogItem(id: "google", name: "Google (Gmail · Calendar · Drive)", match: ["gmail", "google", "calendar", "drive"],
                   guide: "claude.ai 의 설정 → 커넥터에서 Gmail · Google Calendar · Google Drive 를 켜세요. 로그인은 Google 공식 화면에서 합니다.", url: nil),
    MCPCatalogItem(id: "linear", name: "Linear", match: ["linear"],
                   guide: "Linear 공식 원격 MCP 서버를 붙이세요. 추가한 뒤 claude 에서 /mcp 로 로그인합니다.", url: "https://mcp.linear.app/mcp"),
    MCPCatalogItem(id: "sentry", name: "Sentry", match: ["sentry"],
                   guide: "Sentry 공식 원격 MCP 서버를 붙이세요. 추가한 뒤 claude 에서 /mcp 로 로그인합니다.", url: "https://mcp.sentry.dev/mcp"),
  ]
}

// ── 마법사 상태 ─────────────────────────────────────────────────────────────
final class SetupModel: ObservableObject {
  static let steps = ["캐릭터", "엔진 연결", "GitHub 연결", "Jira 연결", "그 밖의 도구"]
  static let jiraStep = 3
  @Published var step = 0
  @Published var draft = Soul.Draft()
  @Published var avatarId: String? = AvatarPreset.all.first?.id
  @Published var customAvatar: NSImage?
  @Published var claude = ToolStatus()
  @Published var codex = ToolStatus()
  @Published var github = ToolStatus()
  @Published var mcp: [MCPEntry]? = nil
  @Published var mcpChecking = false
  /// claude 가 없어 MCP 목록을 읽지 못함.
  @Published var mcpUnavailable = false
  /// 둘 다 연결됐을 때 고르는 기본 엔진.
  @Published var defaultEngine: EngineKind = EngineKind(rawValue: Config.shared.engine.defaultEngine) ?? .claude
  @Published var jiraSite = ""
  @Published var jiraProjects = ""
  @Published var mcpPick: MCPCatalogItem? = MCPCatalogItem.all.first
  @Published var customMCPName = ""
  @Published var customMCPURL = ""
  var onFinish: (() -> Void)?

  init(step: Int = 0) {
    self.step = step
    let c = Config.shared
    if let md = try? String(contentsOfFile: BotHome.soulPath, encoding: .utf8), let d = Soul.parse(md), c.setupDone {
      draft = d
    }
    if c.setupDone, FileManager.default.fileExists(atPath: BotHome.avatarPath) {
      avatarId = nil; customAvatar = NSImage(contentsOfFile: BotHome.avatarPath)
    }
    jiraSite = c.jira.site
    jiraProjects = c.jira.projectKeys.joined(separator: ", ")
  }

  func applyPreset(_ p: Soul.Preset) {
    draft.preset = p
    if p != .custom { draft.tone = p.tone; draft.personality = p.personality }
  }

  /// 1단계 결과: SOUL.md · avatar.png · 이름들.
  @MainActor func saveCharacter() {
    var d = draft
    d.botName = d.botName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Bot" : d.botName.trimmingCharacters(in: .whitespacesAndNewlines)
    d.ownerName = d.ownerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "나" : d.ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
    draft = d
    try? FileManager.default.createDirectory(atPath: BOT_HOME, withIntermediateDirectories: true)
    try? Soul.render(d).write(toFile: BotHome.soulPath, atomically: true, encoding: .utf8)
    let img: NSImage? = customAvatar ?? AvatarPreset.all.first { $0.id == avatarId }.flatMap { AvatarPreset.render($0) }
    if let img, let png = AvatarFile.squarePNG(img) { try? png.write(to: URL(fileURLWithPath: BotHome.avatarPath), options: .atomic) }
    Config.update { $0.botName = d.botName; $0.ownerName = d.ownerName }
    reloadAvatar()
  }

  func saveJira() {
    let keys = jiraProjects.split(whereSeparator: { $0 == "," || $0 == " " }).map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
    var site = jiraSite.trimmingCharacters(in: .whitespacesAndNewlines)
    if !site.isEmpty && !site.hasPrefix("http") { site = "https://" + site }
    while site.hasSuffix("/") { site.removeLast() }
    jiraSite = site
    Config.update { $0.jira.site = site; $0.jira.projectKeys = keys }
  }

  func check(_ which: Int) {
    switch which {
    case 1:
      claude = ToolStatus(state: .checking, headline: "확인 중…")
      codex = ToolStatus(state: .checking, headline: "확인 중…")
      DispatchQueue.global(qos: .userInitiated).async { let r = Checks.claude(); DispatchQueue.main.async { self.claude = r; self.engineChecked() } }
      DispatchQueue.global(qos: .userInitiated).async { let r = Checks.codex(); DispatchQueue.main.async { self.codex = r; self.engineChecked() } }
    case 2:
      github = ToolStatus(state: .checking, headline: "확인 중…")
      DispatchQueue.global(qos: .userInitiated).async { let r = Checks.github(); DispatchQueue.main.async { self.github = r } }
    case 3, 4:
      guard !mcpChecking else { return }
      mcpChecking = true
      DispatchQueue.global(qos: .userInitiated).async {
        let r = Checks.mcpList()
        DispatchQueue.main.async { self.mcp = r; self.mcpUnavailable = r == nil; self.mcpChecking = false }
      }
    default: break
    }
  }

  func status(_ k: EngineKind) -> ToolStatus { k == .claude ? claude : codex }
  /// 설치·로그인까지 된 엔진들.
  var readyEngines: [EngineKind] { EngineKind.allCases.filter { status($0).state == .ok } }
  var engineChecking: Bool { claude.state == .checking || codex.state == .checking }

  /// 검사가 끝나면: 고른 기본 엔진이 준비되지 않았으면 준비된 쪽으로.
  private func engineChecked() {
    guard !engineChecking else { return }
    let ready = readyEngines
    if !ready.isEmpty && !ready.contains(defaultEngine) { defaultEngine = ready[0] }
    EngineStatus.shared.refresh()
  }

  /// 기본 엔진 저장(준비된 엔진이 있을 때만 — 둘 다 없으면 설정을 건드리지 않는다).
  func saveEngine() {
    let ready = readyEngines
    guard !ready.isEmpty else { return }
    let k = ready.contains(defaultEngine) ? defaultEngine : ready[0]
    Config.update { $0.engine.defaultEngine = k.rawValue }
  }

  func mcpStatus(_ words: [String]) -> MCPEntry? {
    mcp?.first { e in words.contains { e.name.lowercased().contains($0) } && e.connected }
      ?? mcp?.first { e in words.contains { e.name.lowercased().contains($0) } }
  }

  @MainActor func next() {
    if step == 0 { saveCharacter() }
    if step == 1 { saveEngine() }
    if step == SetupModel.jiraStep { saveJira() }
    if step < SetupModel.steps.count - 1 { step += 1; check(step) } else { finish() }
  }
  @MainActor func back() { if step == 1 { saveEngine() }; if step == SetupModel.jiraStep { saveJira() }; if step > 0 { step -= 1 } }
  @MainActor func finish() {
    if step == 1 { saveEngine() }
    if step == SetupModel.jiraStep { saveJira() }
    Config.update { $0.setupDone = true }
    onFinish?()
  }
}

// ── 화면 ────────────────────────────────────────────────────────────────────
struct SetupView: View {
  @ObservedObject var m: SetupModel

  var body: some View {
    HStack(spacing: 0) {
      // 왼쪽: 단계 목록
      VStack(alignment: .leading, spacing: 4) {
        Text("\(APP_NAME) 설정").font(.system(size: 15, weight: .bold)).padding(.bottom, 12)
        ForEach(Array(SetupModel.steps.enumerated()), id: \.offset) { i, s in
          HStack(spacing: 8) {
            ZStack {
              Circle().fill(i == m.step ? Color.accentColor : i < m.step ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.15))
                .frame(width: 22, height: 22)
              if i < m.step { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.accentColor) }
              else { Text("\(i + 1)").font(.system(size: 11, weight: .semibold)).foregroundStyle(i == m.step ? .white : .secondary) }
            }
            Text(s).font(.system(size: 13, weight: i == m.step ? .semibold : .regular))
              .foregroundStyle(i == m.step ? .primary : .secondary)
            if i >= 2 { Text("선택").font(.system(size: 10)).foregroundStyle(.tertiary) }
          }
          .padding(.vertical, 5)
        }
        Spacer()
        Text("데이터 폴더").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
        Text(DATA_DIR.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(size: 10)).foregroundStyle(.secondary)
          .lineLimit(3).textSelection(.enabled)
      }
      .padding(20)
      .frame(width: 210, alignment: .leading)
      .frame(maxHeight: .infinity, alignment: .top)
      .background(Color.secondary.opacity(0.06))

      Divider()

      // 오른쪽: 단계 내용 + 아래 버튼
      VStack(spacing: 0) {
        ScrollView {
          Group {
            switch m.step {
            case 0: CharacterStep(m: m)
            case 1: EngineStep(m: m)
            case 2: GitHubStep(m: m)
            case 3: JiraStep(m: m)
            default: MCPStep(m: m)
            }
          }
          .padding(28)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        Divider()
        HStack {
          if m.step > 0 { Button("이전") { m.back() } }
          Spacer()
          if m.step >= 2 && m.step < SetupModel.steps.count - 1 { Button("건너뛰기") { m.step += 1; m.check(m.step) } }
          if m.step == 1 && m.readyEngines.isEmpty { Button("나중에 연결") { m.step += 1; m.check(m.step) } }
          Button(m.step == SetupModel.steps.count - 1 ? "완료" : "다음") { m.next() }
            .keyboardShortcut(.defaultAction)
            .disabled(m.step == 1 && m.readyEngines.isEmpty)
        }
        .padding(16)
      }
    }
    .frame(minWidth: 820, minHeight: 600)
  }
}

struct StepHeader: View {
  let title: String
  let subtitle: String
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.system(size: 22, weight: .bold))
      Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    .padding(.bottom, 18)
  }
}

struct StatusCard: View {
  let name: String
  let status: ToolStatus
  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Group {
        switch status.state {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warn: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        case .missing: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .checking: ProgressView().controlSize(.small)
        case .unknown: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        }
      }
      .font(.system(size: 20)).frame(width: 24, height: 24)
      VStack(alignment: .leading, spacing: 3) {
        Text("\(name) — \(status.headline)").font(.system(size: 14, weight: .semibold))
        if !status.detail.isEmpty { Text(status.detail).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled) }
      }
      Spacer()
    }
    .padding(14)
    .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.08)))
  }
}

/// 명령 한 줄(고정폭, 선택 가능) + 복사 버튼.
struct CommandLine_: View {
  let cmd: String
  var body: some View {
    HStack {
      Text(cmd).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cmd, forType: .string) } label: {
        Image(systemName: "doc.on.doc")
      }
      .buttonStyle(.borderless).help("복사")
    }
    .padding(10)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
  }
}

struct Guide: View {
  let text: String
  var body: some View { Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
}

// 1) 캐릭터
struct CharacterStep: View {
  @ObservedObject var m: SetupModel
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      StepHeader(title: "봇 캐릭터 만들기", subtitle: "이름·호칭·성격을 정하면 봇 홈에 SOUL.md 와 avatar.png 를 만들어요. 나중에 SOUL.md 를 직접 고쳐도 됩니다.")
      HStack(alignment: .top, spacing: 24) {
        VStack(alignment: .leading, spacing: 12) {
          LabeledContent("봇 이름") { TextField("예: 루나", text: $m.draft.botName).frame(width: 220) }
          LabeledContent("나를 부를 호칭") { TextField("예: 팀장님", text: $m.draft.ownerName).frame(width: 220) }
          Picker("성격", selection: Binding(get: { m.draft.preset }, set: { m.applyPreset($0) })) {
            ForEach(Soul.Preset.allCases) { Text($0.label).tag($0) }
          }
          .pickerStyle(.segmented)
        }
        Spacer()
      }
      // 말투 미리보기
      HStack(alignment: .top, spacing: 10) {
        avatarPreview(size: 36)
        VStack(alignment: .leading, spacing: 3) {
          Text(m.draft.botName.isEmpty ? "Bot" : m.draft.botName).font(.system(size: 13, weight: .bold))
          Text(m.draft.preset.sample(owner: m.draft.ownerName.isEmpty ? "나" : m.draft.ownerName)).font(.system(size: 13))
        }
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))

      if m.draft.preset == .custom {
        field("말투", $m.draft.tone, "예: 존댓말, 짧게.")
        field("성격", $m.draft.personality, "예: 침착하고 꼼꼼하다.")
      }
      field("하지 말 것(한 줄에 하나)", $m.draft.donts, "")

      Text("그림").font(.system(size: 13, weight: .semibold))
      HStack(spacing: 10) {
        ForEach(AvatarPreset.all) { p in
          AvatarPresetView(preset: p, size: 44)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: m.customAvatar == nil && m.avatarId == p.id ? 3 : 0).padding(-4))
            .onTapGesture { m.avatarId = p.id; m.customAvatar = nil }
        }
        Button("이미지 파일 고르기…") { pickFile() }
        if m.customAvatar != nil { avatarPreview(size: 44) }
      }
    }
  }

  @ViewBuilder func avatarPreview(size: CGFloat) -> some View {
    if let c = m.customAvatar {
      Image(nsImage: c).resizable().scaledToFill().frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    } else if let p = AvatarPreset.all.first(where: { $0.id == m.avatarId }) {
      AvatarPresetView(preset: p, size: size)
    }
  }

  func field(_ title: String, _ text: Binding<String>, _ hint: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.system(size: 13, weight: .semibold))
      TextEditor(text: text).font(.system(size: 13)).frame(height: 64)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
      if !hint.isEmpty { Text(hint).font(.system(size: 11)).foregroundStyle(.secondary) }
    }
  }

  func pickFile() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.png, .jpeg, .heic, .gif, .tiff]
    p.allowsMultipleSelection = false
    if p.runModal() == .OK, let u = p.url, let img = NSImage(contentsOf: u) { m.customAvatar = img }
  }
}

// 2) 엔진: Claude Code · Codex CLI 중 하나 이상
struct EngineStep: View {
  @ObservedObject var m: SetupModel
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      StepHeader(title: "엔진 연결", subtitle: "봇은 이 Mac 의 Claude Code(claude 명령) 또는 Codex CLI(codex 명령)로 답해요. 둘 중 하나만 있으면 됩니다. 설치와 로그인은 각 CLI 의 공식 흐름을 그대로 쓰고, 앱은 토큰을 받거나 저장하지 않아요.")
      StatusCard(name: "Claude Code", status: m.claude)
      StatusCard(name: "Codex CLI", status: m.codex)
      let ready = m.readyEngines
      if ready.count == 2 {
        Text("기본 엔진").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
        Picker(selection: $m.defaultEngine) {
          ForEach(EngineKind.allCases) { Text($0.label).tag($0) }
        } label: { EmptyView() }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        Guide(text: "새 채팅은 기본 엔진으로 시작해요. 사이드바 '새 채팅' 옆 메뉴나 채팅 머리의 엔진 메뉴에서 채팅마다 바꿀 수 있어요.").foregroundStyle(.secondary)
      } else if ready.count == 1 {
        Guide(text: "\(ready[0].product) 로 답해요. 다른 하나는 나중에 연결해도 됩니다.").foregroundStyle(.secondary)
      } else if !m.engineChecking {
        Guide(text: "둘 다 아직 연결되지 않았어요. 아래 공식 안내 중 하나를 따라 설치·로그인한 뒤 [다시 확인] 을 누르세요.")
      }
      if m.claude.state == .missing && ready.isEmpty {
        Text("Claude Code 설치").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
        CommandLine_(cmd: "curl -fsSL https://claude.ai/install.sh | bash")
        HStack {
          Button("설치 안내 열기") { NSWorkspace.shared.open(URL(string: "https://docs.anthropic.com/en/docs/claude-code/setup")!) }
          Button("터미널에서 설치하기") { TerminalLauncher.run("Claude 설치", ["curl -fsSL https://claude.ai/install.sh | bash"]) }
        }
      }
      if m.claude.state == .warn {
        Guide(text: "Claude: 터미널에서 claude 를 열면 로그인 화면이 나와요. 브라우저에서 로그인을 마친 뒤 돌아와 [다시 확인] 을 누르세요.")
        Button("터미널에서 Claude 로그인 열기") { TerminalLauncher.run("Claude 로그인", ["claude"]) }
      }
      if m.codex.state == .missing && ready.isEmpty {
        Text("Codex CLI 설치(둘 중 하나)").font(.system(size: 13, weight: .semibold)).padding(.top, 4)
        CommandLine_(cmd: "npm install -g @openai/codex")
        CommandLine_(cmd: "brew install --cask codex")
        Button("설치 안내 열기") { NSWorkspace.shared.open(URL(string: "https://github.com/openai/codex")!) }
      }
      if m.codex.state == .warn {
        Guide(text: "Codex: 터미널에서 codex login 을 실행하면 브라우저에서 로그인할 수 있어요.")
        Button("터미널에서 Codex 로그인 열기") { TerminalLauncher.run("Codex 로그인", ["codex login"]) }
      }
      HStack {
        Button("다시 확인") { m.check(1) }.disabled(m.engineChecking)
        Spacer()
      }
      Divider().padding(.vertical, 4)
      Text("권한").font(.system(size: 13, weight: .semibold))
      Guide(text: "Claude: permission-mode '\(Config.shared.engine.permissionMode)', 묻지 않고 쓰는 도구는 \(ClaudeEngine.allowedTools(Config.shared).joined(separator: ", ")).  Codex: 샌드박스 '\(Config.shared.engine.codexSandbox)'(봇 홈과 채팅 폴더만 쓰기). config.json 의 engine 항목에서 바꿀 수 있어요. 모든 권한을 건너뛰는 설정은 기본으로 켜지 않습니다.")
        .foregroundStyle(.secondary)
    }
  }
}

// 4) GitHub
struct GitHubStep: View {
  @ObservedObject var m: SetupModel
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      StepHeader(title: "GitHub 연결 (선택)", subtitle: "GitHub CLI(gh) 로 로그인해 두면 봇이 이슈·PR 을 읽고 정리할 수 있어요.")
      StatusCard(name: "GitHub CLI", status: m.github)
      if m.github.state == .missing {
        Guide(text: "공식 설치 명령:")
        CommandLine_(cmd: "brew install gh")
        Button("설치 안내 열기") { NSWorkspace.shared.open(URL(string: "https://cli.github.com")!) }
      }
      if m.github.state == .warn || m.github.state == .missing {
        Guide(text: "설치한 뒤 브라우저 로그인:")
        CommandLine_(cmd: "gh auth login --web")
        Button("터미널에서 로그인 열기") { TerminalLauncher.run("GitHub 로그인", ["gh auth login --web"]) }
      }
      Button("다시 확인") { m.check(3) }.disabled(m.github.state == .checking)
    }
  }
}

// 5) Jira
struct JiraStep: View {
  @ObservedObject var m: SetupModel
  let addCmd = "claude mcp add --scope user --transport http atlassian https://mcp.atlassian.com/v1/mcp"
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      StepHeader(title: "Jira 연결 (선택)", subtitle: "봇은 Claude 의 Atlassian 연결로 Jira 를 읽고 써요. 앱은 Jira 토큰을 받거나 저장하지 않습니다.")
      MCPStatusRow(title: "Atlassian (Jira · Confluence)", entry: m.mcpStatus(["atlassian", "jira"]), checking: m.mcpChecking, loaded: m.mcp != nil, unavailable: m.mcpUnavailable)
      if m.mcpUnavailable { CodexMCPNote(name: "atlassian", url: "https://mcp.atlassian.com/v1/mcp") }
      Text("방법 1 — claude.ai 커넥터").font(.system(size: 13, weight: .semibold))
      Guide(text: "claude.ai → 설정 → 커넥터에서 Atlassian 을 켜고 로그인하세요. 같은 Claude 계정으로 로그인한 Claude Code 에서도 'claude.ai Atlassian' 으로 보입니다.")
      Button("claude.ai 커넥터 설정 열기") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!) }
      Text("방법 2 — Atlassian 원격 MCP 서버 추가").font(.system(size: 13, weight: .semibold)).padding(.top, 6)
      Guide(text: "터미널에서 아래 명령으로 추가한 뒤, claude 를 열어 /mcp 에서 atlassian 을 골라 로그인하세요.")
      CommandLine_(cmd: addCmd)
      Button("터미널에서 추가하기") { TerminalLauncher.run("Atlassian MCP 추가", [addCmd, "echo", "echo '이제 claude 안에서 /mcp 를 입력해 atlassian 로그인을 마치세요.'", "claude"]) }
      Divider().padding(.vertical, 4)
      Text("대시보드 설정").font(.system(size: 13, weight: .semibold))
      LabeledContent("사이트 주소") { TextField("https://your-team.atlassian.net", text: $m.jiraSite).frame(width: 320) }
      LabeledContent("프로젝트 키") { TextField("예: ABC, OPS", text: $m.jiraProjects).frame(width: 320) }
      Button("다시 확인") { m.check(SetupModel.jiraStep) }.disabled(m.mcpChecking)
    }
  }
}

struct MCPStatusRow: View {
  let title: String
  let entry: MCPEntry?
  let checking: Bool
  let loaded: Bool
  var unavailable = false
  var body: some View {
    let st: ToolStatus = unavailable && !checking ? ToolStatus(state: .unknown, headline: "확인 안 됨", detail: "Claude Code 가 없어 claude mcp list 로 확인할 수 없어요")
      : checking && !loaded ? ToolStatus(state: .checking, headline: "확인 중… (claude mcp list)")
      : !loaded ? ToolStatus(state: .unknown, headline: "확인 전")
      : entry == nil ? ToolStatus(state: .missing, headline: "연결된 서버가 없어요")
      : entry!.connected ? ToolStatus(state: .ok, headline: "연결됨", detail: entry!.name)
      : ToolStatus(state: .warn, headline: entry!.status == "needsAuth" ? "로그인이 필요해요" : "연결 확인 필요", detail: entry!.name)
    StatusCard(name: title, status: st)
  }
}

/// Claude Code 없이 Codex 로 쓸 때: MCP 서버는 codex mcp add 로 붙인다.
struct CodexMCPNote: View {
  let name: String
  let url: String
  var body: some View {
    let cmd = "codex mcp add \(name) --url \(url)"
    VStack(alignment: .leading, spacing: 8) {
      Guide(text: "Codex 로 쓰면 아래 명령으로 같은 원격 MCP 서버를 붙인 뒤, 안내에 따라 로그인하세요(codex mcp login \(name)).").foregroundStyle(.secondary)
      CommandLine_(cmd: cmd)
      Button("터미널에서 추가하기") { TerminalLauncher.run("\(name) MCP 추가(Codex)", [cmd, "codex mcp login \(name)"]) }
    }
  }
}

// 6) 그 밖의 도구
struct MCPStep: View {
  @ObservedObject var m: SetupModel
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      StepHeader(title: "그 밖의 도구 (선택)", subtitle: "Slack · Notion · Figma · Google 같은 서비스는 MCP 서버로 붙여요. 목록에서 고르면 안내와 추가 명령을 보여 줍니다. 로그인은 각 서비스의 공식 화면에서 하고, 앱은 토큰을 받지 않아요.")
      HStack(alignment: .top, spacing: 16) {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(MCPCatalogItem.all) { it in
            let e = m.mcpStatus(it.match)
            HStack {
              Text(it.name).font(.system(size: 13))
              Spacer()
              Circle().fill(e?.connected == true ? Color.green : e != nil ? Color.orange : Color.secondary.opacity(0.3)).frame(width: 8, height: 8)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(m.mcpPick == it ? Color.accentColor.opacity(0.15) : .clear))
            .contentShape(Rectangle())
            .onTapGesture { m.mcpPick = it }
          }
          HStack {
            Text("직접 추가").font(.system(size: 13))
            Spacer()
          }
          .padding(.horizontal, 10).padding(.vertical, 7)
          .background(RoundedRectangle(cornerRadius: 6).fill(m.mcpPick == nil ? Color.accentColor.opacity(0.15) : .clear))
          .contentShape(Rectangle())
          .onTapGesture { m.mcpPick = nil }
        }
        .frame(width: 230)

        VStack(alignment: .leading, spacing: 12) {
          if let it = m.mcpPick {
            MCPStatusRow(title: it.name, entry: m.mcpStatus(it.match), checking: m.mcpChecking, loaded: m.mcp != nil, unavailable: m.mcpUnavailable)
            if m.mcpUnavailable, let u = it.url { CodexMCPNote(name: it.id, url: u) }
            Guide(text: it.guide)
            if let cmd = it.addCommand {
              CommandLine_(cmd: cmd)
              Button("터미널에서 추가하기") { TerminalLauncher.run("\(it.name) MCP 추가", [cmd, "echo", "echo '이제 claude 안에서 /mcp 를 입력해 \(it.id) 로그인을 마치세요.'", "claude"]) }
              Text("주소는 바뀔 수 있어요. 서비스의 공식 MCP 문서에서 최신 주소를 확인하세요.").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
              Button("claude.ai 커넥터 설정 열기") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!) }
            }
          } else {
            Guide(text: "서비스의 공식 원격 MCP 서버 주소를 넣으면 추가 명령을 만들어 드려요.")
            LabeledContent("이름") { TextField("예: myserver", text: $m.customMCPName).frame(width: 240) }
            LabeledContent("주소") { TextField("https://…", text: $m.customMCPURL).frame(width: 240) }
            let name = m.customMCPName.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            if !name.isEmpty, m.customMCPURL.hasPrefix("https://"), !m.customMCPURL.contains(where: { $0 == "'" || $0 == " " || $0 == ";" }) {
              let cmd = "claude mcp add --scope user --transport http \(name) \(m.customMCPURL)"
              CommandLine_(cmd: cmd)
              Button("터미널에서 추가하기") { TerminalLauncher.run("MCP 추가", [cmd, "claude"]) }
            }
          }
          Divider()
          Text("지금 연결된 MCP 서버").font(.system(size: 12, weight: .semibold))
          if m.mcpChecking && m.mcp == nil { ProgressView().controlSize(.small) }
          else if let list = m.mcp, !list.isEmpty {
            ForEach(list) { e in
              HStack(spacing: 6) {
                Circle().fill(e.connected ? Color.green : Color.orange).frame(width: 7, height: 7)
                Text(e.name).font(.system(size: 12))
                Text(e.connected ? "연결됨" : e.status == "needsAuth" ? "로그인 필요" : e.status == "notChecked" ? "확인 안 됨" : "실패")
                  .font(.system(size: 11)).foregroundStyle(.secondary)
              }
            }
          } else { Text(m.mcp == nil ? "확인 전" : "없음").font(.system(size: 12)).foregroundStyle(.secondary) }
          Button("다시 확인") { m.check(SetupModel.steps.count - 1) }.disabled(m.mcpChecking)
        }
      }
    }
  }
}

// ── 창 ──────────────────────────────────────────────────────────────────────
final class SetupWindow: NSObject, NSWindowDelegate {
  static let shared = SetupWindow()
  var window: NSWindow?
  var model: SetupModel?

  var isVisible: Bool { window?.isVisible ?? false }

  @MainActor func show(step: Int = 0, activate: Bool = true) {
    let m = SetupModel(step: step)
    m.onFinish = { [weak self] in
      self?.window?.close()
      App.shared.setupFinished()
    }
    model = m
    if window == nil {
      let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 640),
                       styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
      w.title = "\(APP_NAME) 설정"
      w.isReleasedWhenClosed = false
      w.center()
      w.delegate = self
      window = w
    }
    window?.contentView = NSHostingView(rootView: SetupView(m: m))
    if step > 0 { m.check(step) }
    if activate {
      NSApp.setActivationPolicy(.regular)
      window?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    } else {
      window?.orderFront(nil)
    }
  }

  func windowWillClose(_ n: Notification) {
    App.shared.maybeQuit(after: 1)
  }
}
