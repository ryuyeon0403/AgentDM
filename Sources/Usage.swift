// 채팅 목록 위에 Claude·Codex 남은 사용량을 아이콘 + 막대그래프로 띄운다.
// 값은 notify/cli-status.sh usage(공급자|구간|사용%|초기화 유닉스초)에서 오고 30분마다 새로 읽는다.
// Claude 는 숨은 PTY로 claude /usage 화면을 읽고(토큰 안 씀), Codex 는 ~/.codex/sessions 최신 기록을 읽는다.
// 깔리지 않은 쪽은 '연결 안 됨'으로만 보이고(claude 가 없으면 PTY 도 띄우지 않는다) 다른 쪽은 그대로 보인다.
import SwiftUI

struct UsageWindow {
  let used: Int
  let reset: Date?
}

struct ProviderUsage {
  var session: UsageWindow?
  var week: UsageWindow?
  var extra: (String, UsageWindow)?   // Claude 의 Fable 주간
}

final class UsageMonitor: ObservableObject {
  static let shared = UsageMonitor()
  @Published var claude = ProviderUsage()
  @Published var codex = ProviderUsage()
  @Published var updated: Date?
  @Published var loading = false
  @Published var failed = false
  @Published var now = Date()
  private var timer: Timer?
  private var tick: Timer?
  static let interval: TimeInterval = 30 * 60

  private init() {
    refresh()
    timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.refresh() }
    // 남은 시간 글자만 1분마다 다시 그린다.
    tick = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.now = Date() }
  }

  /// 소개 스크린샷용 가짜 값(AGENTDM_DEMO_USAGE=1 일 때만 — 평소 앱은 읽지 않는다). 실제 계정 사용량을 찍지 않으려고.
  static var demo: Bool { ProcessInfo.processInfo.environment["AGENTDM_DEMO_USAGE"] == "1" }

  func refresh() {
    if UsageMonitor.demo {
      let now = Date(), h: TimeInterval = 3600, d: TimeInterval = 86400, margin: TimeInterval = 30
      claude = ProviderUsage(session: UsageWindow(used: 12, reset: now + 2 * h + 10 * 60 + margin), week: UsageWindow(used: 31, reset: now + 4 * d + margin))
      codex = ProviderUsage(session: UsageWindow(used: 8, reset: now + 3 * h + margin), week: UsageWindow(used: 22, reset: now + 5 * d + margin))
      updated = now; self.now = now; failed = false
      log("usage demo values")
      return
    }
    guard !loading else { return }
    loading = true
    DispatchQueue.global(qos: .utility).async {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/zsh")
      p.arguments = ["-c", "\"\(SCRIPTS_DIR)/cli-status.sh\" usage"]
      p.environment = Shell.childEnv(["AGENTDM_BOT_HOME": BOT_HOME])
      let pipe = Pipe()
      p.standardOutput = pipe
      p.standardError = FileHandle.nullDevice
      var text = ""
      do {
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        text = String(data: data, encoding: .utf8) ?? ""
      } catch {}
      var cl = ProviderUsage(), cx = ProviderUsage()
      var rows = 0
      for line in text.split(separator: "\n") {
        let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 4, let used = Int(f[2]), let ts = Double(f[3]) else { continue }
        let w = UsageWindow(used: used, reset: ts > 0 ? Date(timeIntervalSince1970: ts) : nil)
        switch (f[0], f[1]) {
        case ("claude", "session"): cl.session = w; rows += 1
        case ("claude", "week"): cl.week = w; rows += 1
        case ("claude", "fable"): cl.extra = ("Fable", w); rows += 1
        case ("codex", "session"): cx.session = w; rows += 1
        case ("codex", "week"): cx.week = w; rows += 1
        default: break
        }
      }
      DispatchQueue.main.async {
        self.loading = false
        self.now = Date()
        if rows == 0 { self.failed = true; log("usage refresh rows=0"); return }
        self.failed = false
        if cl.session != nil { self.claude = cl }
        if cx.session != nil { self.codex = cx }
        self.updated = Date()
        log("usage refresh rows=\(rows)")
      }
    }
  }
}

/// 남은 시간: 50m / 1h 18m / 1d 6h
func usageLeft(_ reset: Date?, now: Date) -> String {
  guard let r = reset else { return "" }
  let s = max(0, Int(r.timeIntervalSince(now)))
  let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
  if d > 0 { return "\(d)d \(h)h" }
  if h > 0 { return "\(h)h \(m)m" }
  return "\(m)m"
}

/// 공급자 아이콘: 설치된 Claude.app / ChatGPT.app 아이콘을 쓴다(없으면 기호).
struct ProviderIcon: View {
  let appPath: String
  let fallback: String
  private var image: NSImage? {
    FileManager.default.fileExists(atPath: appPath) ? NSWorkspace.shared.icon(forFile: appPath) : nil
  }
  var body: some View {
    if let img = image {
      Image(nsImage: img).resizable().interpolation(.high).frame(width: 15, height: 15)
    } else {
      Image(systemName: fallback).font(.system(size: 11)).frame(width: 15, height: 15)
    }
  }
}

struct UsageBar: View {
  let used: Int
  var body: some View {
    let frac = CGFloat(min(max(used, 0), 100)) / 100
    let fill: Color = used >= 90 ? Color(red: 0.93, green: 0.36, blue: 0.36)
      : used >= 75 ? Color(red: 0.95, green: 0.7, blue: 0.3) : Color.white.opacity(0.85)
    GeometryReader { g in
      ZStack(alignment: .leading) {
        Capsule().fill(Color.white.opacity(0.14))
        Capsule().fill(fill).frame(width: max(g.size.width * frac, used > 0 ? 5 : 0))
      }
    }
    .frame(width: 44, height: 6)
  }
}

struct ProviderUsageRow: View {
  let name: String
  let appPath: String
  let fallback: String
  let u: ProviderUsage
  let now: Date

  private func seg(_ w: UsageWindow?) -> String? {
    guard let w else { return nil }
    let left = usageLeft(w.reset, now: now)
    return left.isEmpty ? "\(w.used)%" : "\(w.used)% \(left)"
  }

  var body: some View {
    HStack(spacing: 5) {
      ProviderIcon(appPath: appPath, fallback: fallback)
      if let s = u.session {
        UsageBar(used: s.used)
        let parts = [seg(u.session), seg(u.week), u.extra.map { "\($0.1.used)% \($0.0)" }].compactMap { $0 }
        Text(parts.joined(separator: " · "))
          .foregroundStyle(SidePal.text).lineLimit(1).truncationMode(.tail)
      } else {
        Text(L("No \(name) usage data")).foregroundStyle(Pal.faint)
      }
    }
    .fixedSize()
    .help(tip)
  }

  private var tip: String {
    var l: [String] = []
    if let s = u.session { l.append(L("\(name) 5-hour limit: \(s.used)% used, \(100 - s.used)% left") + (s.reset.map { L(" · resets in \(usageLeft($0, now: now))") } ?? "")) }
    if let w = u.week { l.append(L("\(name) weekly limit: \(w.used)% used, \(100 - w.used)% left") + (w.reset.map { L(" · resets in \(usageLeft($0, now: now))") } ?? "")) }
    if let e = u.extra { l.append(L("\(name) \(e.0) weekly limit: \(e.1.used)% used")) }
    return l.joined(separator: "\n")
  }
}

/// 창 맨 아래 한 줄 상태 막대: 사용 · Claude · Codex · 새로 읽기.
struct UsageStatusBar: View {
  @ObservedObject var m = UsageMonitor.shared
  @ObservedObject var engines = EngineStatus.shared

  var body: some View {
    HStack(alignment: .center, spacing: 14) {
      Text(L("Usage")).foregroundStyle(Pal.faint)
      if engines.checked && engines.installed.isEmpty {
        Text(L("No engine connected · Connect Claude Code or Codex CLI in Settings")).foregroundStyle(Pal.faint)
      } else if m.claude.session == nil && m.codex.session == nil {
        Text(m.failed ? L("Couldn’t read usage · Use the button on the right to retry") : L("Reading usage…")).foregroundStyle(Pal.faint)
      } else {
        row(.claude, ProviderUsageRow(name: "Claude", appPath: "/Applications/Claude.app", fallback: "asterisk", u: m.claude, now: m.now))
        row(.codex, ProviderUsageRow(name: "Codex", appPath: "/Applications/ChatGPT.app", fallback: "circle.hexagongrid", u: m.codex, now: m.now))
      }
      Button { m.refresh() } label: {
        Group {
          if m.loading { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium)) }
        }
        .frame(width: 18, height: 18).foregroundStyle(Pal.faint).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(updatedTip)
      Spacer(minLength: 0)
    }
    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
    .lineLimit(1)
    .padding(.horizontal, 12)
    .frame(height: 26)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(SidePal.bg)
    .overlay(alignment: .top) { Rectangle().fill(SidePal.searchLine).frame(height: 1) }
  }

  /// 깔리지 않은 엔진은 막대 대신 '연결 안 됨'.
  @ViewBuilder private func row(_ k: EngineKind, _ r: ProviderUsageRow) -> some View {
    if engines.isAvailable(k) { r } else {
      Text(L("\(k.label) not connected")).foregroundStyle(Pal.faint).fixedSize()
    }
  }

  private var updatedTip: String {
    guard let u = m.updated else { return L("Refresh now") }
    return L("As of \(When.hm.string(from: u)) · Updates every 30 minutes · Click to refresh now")
  }
}
