// 사용자 데이터 위치와 설정(config.json).
//
// 데이터 폴더(AGENTDM_HOME 으로 바꿀 수 있다 — 시험할 때 실제 폴더 대신 임시 폴더를 쓰려고):
//   ~/Library/Application Support/AgentDM/
//     config.json          앱 설정(이 파일의 AppConfig)
//     bot/                 봇 홈 — claude · codex 를 여기서 실행한다
//       SOUL.md            캐릭터(이름·호칭·말투·성격·하지 말 것)
//       MEMORY.md          봇이 기억할 것(봇이 스스로 고쳐 쓴다)
//       skills/            봇이 쓸 수 있는 메모·절차
//       avatar.png         봇 그림
//       bin/chat.sh        봇이 채팅에 글을 올릴 때 쓰는 도구(앱이 시작할 때마다 다시 만든다)
//     chats/               대화 기록(<KEY>.jsonl, <KEY>.meta.json, <KEY>.status)
//     dashboard/           Jira 대시보드(app/ 은 앱 번들에서 복사, data/ 는 캐시)
import Foundation

let DATA_DIR: String = {
  if let h = ProcessInfo.processInfo.environment["AGENTDM_HOME"], !h.isEmpty { return (h as NSString).expandingTildeInPath }
  return NSHomeDirectory() + "/Library/Application Support/AgentDM"
}()
let BOT_HOME = DATA_DIR + "/bot"
let CONFIG_PATH = DATA_DIR + "/config.json"

/// 설정 파일 한 벌. 모르는 키는 그대로 둔다(나중 판에서 생긴 값을 지우지 않게).
struct AppConfig: Codable, Equatable {
  /// 화면에 보이는 앱 이름(번들 이름은 build.sh 의 APP_NAME).
  var appName = "AgentDM"
  /// 봇 이름(화면·알림).
  var botName = "Bot"
  /// 봇이 나를 부르는 호칭.
  var ownerName = Soul.defaultOwner
  /// 첫 실행 마법사를 끝냈는지.
  var setupDone = false

  struct Engine: Codable, Equatable {
    /// 채팅에 엔진을 따로 고르지 않았을 때 쓰는 엔진: "claude" | "codex"(비우면 깔린 쪽, 둘 다면 claude).
    var defaultEngine = ""
    /// claude 실행 파일 경로(비우면 자동으로 찾는다).
    var claudePath = ""
    /// codex 실행 파일 경로(비우면 자동으로 찾는다).
    var codexPath = ""
    /// codex --model(비우면 codex 기본값).
    var codexModel = ""
    /// 명령 실행 권한. 설정 화면의 "명령 실행 권한". 파일에 없으면(옛 설정 포함) 기본값 .all.
    /// claude --permission-mode 와 codex sandbox_mode 는 이 값에서 정한다(CommandAccess 참고).
    var commandAccess = CommandAccess.all
    /// --allowedTools(묻지 않고 쓸 도구). 봇이 채팅에 글을 올리는 chat.sh 는 앱이 따로 더한다.
    var allowedTools: [String] = ["Read", "Grep", "Glob", "WebSearch", "WebFetch"]
    /// --model(비우면 claude 기본값).
    var model = ""
    /// 한 번 응답을 기다리는 최대 시간(초). 넘으면 멈춘다.
    var timeoutSec: Double = 1800
  }
  var engine = Engine()

  struct Jira: Codable, Equatable {
    /// 예: https://your-team.atlassian.net
    var site = ""
    /// 대시보드에서 먼저 보여 줄 프로젝트 키들(예: ["ABC"]).
    var projectKeys: [String] = []
  }
  var jira = Jira()

  struct Deploy: Codable, Equatable {
    /// 배포 단계 배지를 계산할 git 저장소(비우면 끈다).
    var repos: [String] = []
    /// 일감 브랜치 앞부분(예: "feature/"). KEY 를 뒤에 붙인 브랜치의 tip 으로도 판정한다.
    var branchPrefix = "feature/"
  }
  var deploy = Deploy()

  init() {}
  // 키가 빠진 옛 파일도 읽히게: 없는 값은 기본값으로.
  init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    let z = AppConfig.empty
    appName = (try? c.decode(String.self, forKey: .appName)) ?? z.appName
    botName = (try? c.decode(String.self, forKey: .botName)) ?? z.botName
    ownerName = (try? c.decode(String.self, forKey: .ownerName)) ?? z.ownerName
    setupDone = (try? c.decode(Bool.self, forKey: .setupDone)) ?? z.setupDone
    engine = (try? c.decode(Engine.self, forKey: .engine)) ?? z.engine
    jira = (try? c.decode(Jira.self, forKey: .jira)) ?? z.jira
    deploy = (try? c.decode(Deploy.self, forKey: .deploy)) ?? z.deploy
  }
  private static let empty: AppConfig = { var x = AppConfig(); x.setupDone = false; return x }()
}

extension AppConfig.Engine {
  init(from d: Decoder) throws {
    self.init()
    let c = try d.container(keyedBy: CodingKeys.self)
    if let v = try? c.decode(String.self, forKey: .defaultEngine) { defaultEngine = v }
    if let v = try? c.decode(String.self, forKey: .claudePath) { claudePath = v }
    if let v = try? c.decode(String.self, forKey: .codexPath) { codexPath = v }
    if let v = try? c.decode(String.self, forKey: .codexModel) { codexModel = v }
    // 모르는 값(나중 판에서 생긴 값)이면 기본값으로.
    if let v = try? c.decode(String.self, forKey: .commandAccess), let a = CommandAccess(rawValue: v) { commandAccess = a }
    if let v = try? c.decode([String].self, forKey: .allowedTools) { allowedTools = v }
    if let v = try? c.decode(String.self, forKey: .model) { model = v }
    if let v = try? c.decode(Double.self, forKey: .timeoutSec) { timeoutSec = v }
  }
}
/// 봇이 터미널 명령·파일 편집을 묻지 않고 할 수 있는 정도.
/// claude · codex 는 앱이 비대화형(-p · exec)으로 띄우므로 승인 창을 띄울 수 없다 — 허용되지 않은 도구는 그대로 거절된다.
enum CommandAccess: String, Codable, CaseIterable, Identifiable {
  /// 전부 허용: 명령·편집 모두 묻지 않음(내 계정 권한으로 이 맥에서 실행). 기본값.
  case all
  /// 파일 편집만 자동 허용: claude 는 읽기·검색·편집만 되고 터미널 명령(git fetch 등)은 거절.
  /// codex 는 workspace-write 샌드박스 안에서만 명령을 돌린다(봇 홈·채팅 폴더·임시 폴더 쓰기, 네트워크 없음).
  case edits
  /// 매번 거절: 읽기·검색만. 편집·명령은 거절.
  case none
  var id: String { rawValue }

  /// claude --permission-mode
  var claudePermissionMode: String {
    switch self { case .all: return "bypassPermissions"; case .edits: return "acceptEdits"; case .none: return "default" }
  }
  /// codex -c sandbox_mode(승인 정책은 늘 never — 묻지 않고 샌드박스 안에서만).
  var codexSandbox: String {
    switch self { case .all: return "danger-full-access"; case .edits: return "workspace-write"; case .none: return "read-only" }
  }
}

extension AppConfig.Jira {
  init(from d: Decoder) throws {
    self.init()
    let c = try d.container(keyedBy: CodingKeys.self)
    if let v = try? c.decode(String.self, forKey: .site) { site = v }
    if let v = try? c.decode([String].self, forKey: .projectKeys) { projectKeys = v }
  }
}
extension AppConfig.Deploy {
  init(from d: Decoder) throws {
    self.init()
    let c = try d.container(keyedBy: CodingKeys.self)
    if let v = try? c.decode([String].self, forKey: .repos) { repos = v }
    if let v = try? c.decode(String.self, forKey: .branchPrefix) { branchPrefix = v }
  }
}

enum Config {
  private static var cached: AppConfig?
  private static let lock = NSLock()

  /// 지금 설정(파일을 한 번 읽어 둔다. save 하면 바뀐다).
  static var shared: AppConfig {
    lock.lock(); defer { lock.unlock() }
    if let c = cached { return c }
    let c = load()
    cached = c
    return c
  }

  static func load() -> AppConfig {
    guard let d = FileManager.default.contents(atPath: CONFIG_PATH),
          let c = try? JSONDecoder().decode(AppConfig.self, from: d) else { return AppConfig() }
    return c
  }

  /// 저장(원자적으로). 이전 파일에만 있던 키도 남긴다.
  static func save(_ c: AppConfig) {
    lock.lock(); cached = c; lock.unlock()
    try? FileManager.default.createDirectory(atPath: DATA_DIR, withIntermediateDirectories: true)
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let new = try? enc.encode(c), var o = (try? JSONSerialization.jsonObject(with: new)) as? [String: Any] else { return }
    if let d = FileManager.default.contents(atPath: CONFIG_PATH), let old = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
      for (k, v) in old where o[k] == nil { o[k] = v }
    }
    if let out = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
      try? out.write(to: URL(fileURLWithPath: CONFIG_PATH), options: .atomic)
    }
  }

  static func update(_ f: (inout AppConfig) -> Void) { var c = shared; f(&c); save(c) }
}

/// 화면·알림에 보이는 봇 이름 · 나를 부르는 호칭.
var DISPLAY_NAME: String { Config.shared.botName }
var OWNER_NAME: String { Config.shared.ownerName }
var APP_NAME: String { Config.shared.appName }

// ── 봇 홈 ─────────────────────────────────────────────────────────────────
enum BotHome {
  static var soulPath: String { BOT_HOME + "/SOUL.md" }
  static var memoryPath: String { BOT_HOME + "/MEMORY.md" }
  static var skillsDir: String { BOT_HOME + "/skills" }
  static var avatarPath: String { BOT_HOME + "/avatar.png" }
  static var binDir: String { BOT_HOME + "/bin" }

  static var memoryTemplate: String { TextResource.text("memory-template", "md") }

  /// 폴더·빈 템플릿을 만든다(이미 있으면 두고). 봇 도구(bin/chat.sh)는 늘 다시 쓴다(앱 위치가 바뀌어도 맞게).
  static func ensure() {
    let fm = FileManager.default
    for d in [DATA_DIR, BOT_HOME, skillsDir, binDir, CHATS_DIR] { try? fm.createDirectory(atPath: d, withIntermediateDirectories: true) }
    if !fm.fileExists(atPath: soulPath) { try? Soul.render(Soul.Draft()).write(toFile: soulPath, atomically: true, encoding: .utf8) }
    if !fm.fileExists(atPath: memoryPath) { try? memoryTemplate.write(toFile: memoryPath, atomically: true, encoding: .utf8) }
    installChatTool()
  }

  /// bot/bin/chat.sh: 이 앱 실행 파일을 --cli 로 부른다. 데이터 위치(AGENTDM_HOME)를 함께 넘긴다.
  static func installChatTool() {
    guard let exe = Bundle.main.executablePath else { return }
    let q = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    let script = """
    #!/bin/zsh
    # \(APP_NAME) chat tool — regenerated every time the app starts, so edits here are lost.
    # Run `chat.sh help` for the full usage.
    export AGENTDM_HOME=\(q(DATA_DIR))
    exec \(q(exe)) --cli "$@"

    """
    let p = binDir + "/chat.sh"
    if (try? String(contentsOfFile: p, encoding: .utf8)) != script {
      try? script.write(toFile: p, atomically: true, encoding: .utf8)
    }
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p)
  }
}

/// 앱 번들에 든 도우미 스크립트(cli-status.sh · usage-*.py). 개발 중 번들 밖에서 돌리면 저장소의 scripts/.
var SCRIPTS_DIR: String {
  if let r = Bundle.main.resourcePath, FileManager.default.fileExists(atPath: r + "/scripts/cli-status.sh") { return r + "/scripts" }
  return FileManager.default.currentDirectoryPath + "/scripts"
}

extension AppConfig {
  /// `Config` 라는 이름이 다른 곳(Dash.Config)에 가려질 때 쓰는 별칭.
  static var shared: AppConfig { Config.shared }
}
