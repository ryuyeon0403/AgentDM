// 입력칸 "@" 자동완성: 스킬·에이전트·명령 이름을 골라 "@<이름> " 으로 넣는다(보내는 글은 평소처럼 글자 그대로).
// 목록은 팝업을 열 때 읽고 30초 동안 재사용한다. 각 파일에서는 앞머리(frontmatter)의 name·description 만 읽는다.
import AppKit

// ── 목록 ────────────────────────────────────────────────────────────────────
enum AtGroup: Int, CaseIterable {
  case bot, claudeSkill, claudeAgent, claudeCmd, codex
  var tag: String {
    switch self {
    case .bot: return L("Bot skill")
    case .claudeSkill: return L("Claude skill")
    case .claudeAgent: return L("Claude agent")
    case .claudeCmd: return L("Claude command")
    case .codex: return L("Codex skill")
    }
  }
}

struct AtEntry {
  let name: String
  let desc: String
  let group: AtGroup
}

enum AtCatalog {
  static let ttl: TimeInterval = 30
  private static var cached: [AtEntry]?
  private static var cachedAt = Date.distantPast
  private static var loading = false
  private static var waiters: [([AtEntry]) -> Void] = []
  private static let queue = DispatchQueue(label: "atcomplete.scan", qos: .userInitiated)

  /// 메인 스레드에서 부른다. 새 목록이면 바로, 아니면 (있던 목록을 먼저 주고) 백그라운드에서 다시 읽은 뒤 한 번 더 부른다.
  static func entries(_ done: @escaping ([AtEntry]) -> Void) {
    if let c = cached, Date().timeIntervalSince(cachedAt) < ttl { done(c); return }
    if let c = cached { done(c) }
    waiters.append(done)
    guard !loading else { return }
    loading = true
    queue.async {
      let t0 = Date()
      let list = scan()
      let ms = Int(Date().timeIntervalSince(t0) * 1000)
      DispatchQueue.main.async {
        cached = list; cachedAt = Date(); loading = false
        log("atcomplete scan entries=\(list.count) ms=\(ms)")
        let w = waiters; waiters = []
        w.forEach { $0(list) }
      }
    }
  }

  /// 스킬·에이전트·명령을 찾을 홈(AGENTDM_TOOLS_HOME 으로 바꿀 수 있다 — 소개 스크린샷을 예시 목록으로 찍을 때).
  static let home = ProcessInfo.processInfo.environment["AGENTDM_TOOLS_HOME"] ?? NSHomeDirectory()
  static var botDir: String { BOT_HOME }

  /// 채팅으로는 CLI 화면 명령이 실행되지 않는다. 봇이 cli-status.sh(앱 번들 scripts/) 로 같은 내용을 뽑아 답할 수 있는 것만 남긴다.
  static let claudeBuiltins: [(String, String)] = [
    ("/status", L("Version, sign-in and model (your bot checks for you)")), ("/usage", L("Usage left and reset times (your bot checks for you)")),
    ("/cost", L("Today’s token usage (your bot adds it up)")),
    ("/mcp", L("MCP connections (your bot checks for you)")), ("/doctor", L("Installation check-up (your bot runs it for you)")),
    ("/help", L("Commands you can use in a chat")),
  ]
  static let codexBuiltins: [(String, String)] = []

  static func scan() -> [AtEntry] {
    var out: [AtEntry] = []
    var seen = Set<String>()
    func add(_ name: String, _ desc: String, _ g: AtGroup) {
      let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !n.isEmpty, seen.insert("\(g.rawValue):\(n.lowercased())").inserted else { return }
      out.append(AtEntry(name: n, desc: oneLine(desc), group: g))
    }
    func addSkill(_ md: String, _ g: AtGroup) {
      let fm = frontmatter(md)
      add(fm.name ?? ((md as NSString).deletingLastPathComponent as NSString).lastPathComponent, fm.desc ?? "", g)
    }
    func addFile(_ md: String, _ g: AtGroup, prefix: String = "", useName: Bool = true) {
      let fm = frontmatter(md)
      let base = ((md as NSString).lastPathComponent as NSString).deletingPathExtension
      add(prefix + ((useName ? fm.name : nil) ?? base), fm.desc ?? "", g)
    }
    let bot = botDir
    // 봇 스킬
    for root in [bot + "/skills", bot + "/.claude/skills"] { skillFiles(root, maxDepth: 1).forEach { addSkill($0, .bot) } }
    // Claude 쪽은 claude 가 깔려 있을 때만(없으면 봇이 쓸 수 없는 이름이라 숨긴다). 확인 전이면 보인다.
    let hasClaude = EngineStatus.installedSnapshot?.contains(.claude) ?? true
    let hasCodex = EngineStatus.installedSnapshot?.contains(.codex) ?? true
    if hasClaude {
    // Claude 스킬(심볼릭 링크·synced/* 같은 한 단계 아래 묶음 포함) + 플러그인 스킬
    skillFiles(home + "/.claude/skills", maxDepth: 3).forEach { addSkill($0, .claudeSkill) }
    pluginSkillFiles(home + "/.claude/plugins").forEach { addSkill($0, .claudeSkill) }
    // Claude 에이전트
    for root in [home + "/.claude/agents", bot + "/.claude/agents"] { mdFiles(root).forEach { addFile($0, .claudeAgent) } }
    // Claude 명령: 사용자 명령(파일 이름이 곧 명령) + 기본 명령
    mdFiles(home + "/.claude/commands").forEach { addFile($0, .claudeCmd, prefix: "/", useName: false) }
    claudeBuiltins.forEach { add($0.0, $0.1, .claudeCmd) }
    }
    // Codex: 스킬 + 프롬프트(/prompts:이름) + 기본 명령
    if hasCodex {
    skillFiles(home + "/.codex/skills", maxDepth: 2).forEach { addSkill($0, .codex) }
    mdFiles(home + "/.codex/prompts").forEach { addFile($0, .codex, prefix: "/prompts:", useName: false) }
    codexBuiltins.forEach { add($0.0, $0.1, .codex) }
    }
    return out
  }

  private static func isDir(_ p: String) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue   // 심볼릭 링크는 따라간다
  }
  private static func children(_ p: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: p)) ?? []).filter { !$0.hasPrefix(".") }.sorted().map { p + "/" + $0 }
  }

  /// root 아래 SKILL.md 를 가진 폴더들(그 폴더 안으로는 더 내려가지 않는다). 숨김 폴더는 건너뛴다.
  static func skillFiles(_ root: String, maxDepth: Int) -> [String] {
    var out: [String] = [], visited = Set<String>()
    func walk(_ dir: String, _ depth: Int) {
      guard depth <= maxDepth, visited.insert((dir as NSString).resolvingSymlinksInPath).inserted else { return }
      for c in children(dir) where isDir(c) {
        let md = c + "/SKILL.md"
        if FileManager.default.fileExists(atPath: md) { out.append(md) } else { walk(c, depth + 1) }
      }
    }
    if isDir(root) { walk(root, 1) }
    return out
  }

  /// ~/.claude/plugins/**/skills/*/SKILL.md (깊이·폴더 수 제한).
  static func pluginSkillFiles(_ root: String) -> [String] {
    var out: [String] = [], visited = Set<String>(), budget = 6000
    func walk(_ dir: String, _ depth: Int) {
      guard depth <= 8, budget > 0, visited.insert((dir as NSString).resolvingSymlinksInPath).inserted else { return }
      budget -= 1
      for c in children(dir) where isDir(c) {
        let n = (c as NSString).lastPathComponent
        if n == "node_modules" { continue }
        if n == "skills" {
          for s in children(c) where FileManager.default.fileExists(atPath: s + "/SKILL.md") { out.append(s + "/SKILL.md") }
        } else { walk(c, depth + 1) }
      }
    }
    if isDir(root) { walk(root, 1) }
    return out
  }

  static func mdFiles(_ root: String) -> [String] {
    children(root).filter { $0.lowercased().hasSuffix(".md") && !isDir($0) }
  }

  /// 앞머리(--- … ---)의 name·description 만. 다른 내용은 읽지 않는다(앞 16KB 만 연다).
  static func frontmatter(_ path: String) -> (name: String?, desc: String?) {
    guard let fh = FileHandle(forReadingAtPath: path) else { return (nil, nil) }
    defer { try? fh.close() }
    let data = (try? fh.read(upToCount: 16 * 1024)) ?? Data()
    guard let text = String(data: data, encoding: .utf8) ?? String(data: data.prefix(data.count - 3), encoding: .utf8) else { return (nil, nil) }
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return (nil, nil) }
    var name: String?, desc: String?
    var i = 1
    func unquote(_ s: String) -> String {
      var v = s.trimmingCharacters(in: .whitespaces)
      if v.count >= 2, let f = v.first, let l = v.last, (f == "\"" && l == "\"") || (f == "'" && l == "'") { v = String(v.dropFirst().dropLast()) }
      return v
    }
    while i < lines.count {
      let line = lines[i]
      if line.trimmingCharacters(in: .whitespaces) == "---" { break }
      for key in ["name", "description"] where line.hasPrefix(key + ":") {
        var v = String(line.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
        // 여러 줄 값(>-, |, 또는 다음 줄부터 들여쓰기)
        if v.isEmpty || [">", ">-", ">+", "|", "|-", "|+"].contains(v) {
          var parts: [String] = []
          while i + 1 < lines.count, let f = lines[i + 1].first, f == " " || f == "\t" {
            i += 1; parts.append(lines[i].trimmingCharacters(in: .whitespaces))
          }
          v = parts.joined(separator: " ")
        } else { v = unquote(v) }
        if key == "name" { name = v.isEmpty ? nil : v } else { desc = v }
      }
      i += 1
    }
    return (name, desc)
  }

  /// 한 줄 · 약 120자.
  static func oneLine(_ s: String) -> String {
    let flat = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    return flat.count > 120 ? String(flat.prefix(119)) + "…" : flat
  }

  /// 대소문자 무시 부분 일치. 그룹 순서는 그대로, 그룹 안에서는 앞부분 일치 먼저.
  static func filter(_ all: [AtEntry], _ q: String) -> [AtEntry] {
    let q = q.lowercased()
    return AtGroup.allCases.flatMap { g -> [AtEntry] in
      let m = all.filter { $0.group == g && (q.isEmpty || $0.name.lowercased().contains(q)) }
      return m.enumerated().sorted { a, b in
        let pa = a.element.name.lowercased().hasPrefix(q) || a.element.name.lowercased().hasPrefix("/" + q)
        let pb = b.element.name.lowercased().hasPrefix(q) || b.element.name.lowercased().hasPrefix("/" + q)
        return pa != pb ? pa : a.offset < b.offset
      }.map(\.element)
    }
  }
}

// ── 팝업 화면 ───────────────────────────────────────────────────────────────
final class AtPopupView: NSView {
  static let rowH: CGFloat = 26, headerH: CGFloat = 22, footerH: CGFloat = 22, maxListH: CGFloat = 286

  enum Row { case header(AtGroup), entry(Int) }
  private(set) var rows: [Row] = []
  private(set) var entries: [AtEntry] = []
  var selected = 0 { didSet { if oldValue != selected { list.needsDisplay = true; scrollSelectedIntoView() } } }
  var onPick: ((Int) -> Void)?

  private let scroll = NSScrollView()
  private let list = ListView()

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.borderWidth = 1
    layer?.masksToBounds = true
    shadow = nil
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    scroll.documentView = list
    list.owner = self
    addSubview(scroll)
    setAccessibilityElement(true)
    setAccessibilityRole(.list)
    setAccessibilityLabel(L("Mention suggestions"))
    updateColors()
  }
  required init?(coder: NSCoder) { fatalError() }

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors() }
  private func updateColors() {
    effectiveAppearance.performAsCurrentDrawingAppearance { layer?.borderColor = NSColor.separatorColor.cgColor }
    needsDisplay = true; list.needsDisplay = true
  }

  func set(_ e: [AtEntry]) {
    entries = e
    var r: [Row] = [], last: AtGroup?
    for (i, x) in e.enumerated() {
      if x.group != last { r.append(.header(x.group)); last = x.group }
      r.append(.entry(i))
    }
    rows = r
    selected = min(selected, max(0, e.count - 1))
    list.needsDisplay = true
  }

  var listHeight: CGFloat { rows.reduce(0) { $0 + rowHeight($1) } + 4 }
  var preferredHeight: CGFloat { min(listHeight, Self.maxListH) + Self.footerH }
  func rowHeight(_ r: Row) -> CGFloat { if case .header = r { return Self.headerH }; return Self.rowH }

  func rowRect(entry: Int) -> NSRect {
    var y: CGFloat = 2
    for r in rows {
      if case .entry(let i) = r, i == entry { return NSRect(x: 0, y: y, width: list.bounds.width, height: Self.rowH) }
      y += rowHeight(r)
    }
    return .zero
  }
  func entry(at p: NSPoint) -> Int? {
    var y: CGFloat = 2
    for r in rows {
      let h = rowHeight(r)
      if p.y >= y && p.y < y + h { if case .entry(let i) = r { return i }; return nil }
      y += h
    }
    return nil
  }

  override func layout() {
    super.layout()
    let listH = bounds.height - Self.footerH
    scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: listH)
    list.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: max(listHeight, listH))
    scrollSelectedIntoView()
  }

  func scrollSelectedIntoView() {
    let r = rowRect(entry: selected)
    if r != .zero { list.scrollToVisible(r.insetBy(dx: 0, dy: -2)) }
  }

  override func draw(_ dirty: NSRect) {
    NSColor.windowBackgroundColor.setFill()
    bounds.fill()
    // 아래 안내줄
    let y = bounds.height - Self.footerH
    NSColor.separatorColor.setFill()
    NSRect(x: 0, y: y, width: bounds.width, height: 1).fill()
    let hint = L("↑↓ Move · Enter/Tab Insert · Esc Close")
    let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
    (hint as NSString).draw(at: NSPoint(x: 10, y: y + 4), withAttributes: a)
  }

  final class ListView: NSView {
    weak var owner: AtPopupView?
    private var tracking: NSTrackingArea?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if let tracking { removeTrackingArea(tracking) }
      let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
      addTrackingArea(t); tracking = t
    }
    override func mouseMoved(with e: NSEvent) {
      guard let o = owner, let i = o.entry(at: convert(e.locationInWindow, from: nil)) else { return }
      o.selected = i
    }
    override func mouseDown(with e: NSEvent) {
      guard let o = owner, let i = o.entry(at: convert(e.locationInWindow, from: nil)) else { return }
      o.selected = i
      o.onPick?(i)
    }

    override func draw(_ dirty: NSRect) {
      guard let o = owner else { return }
      var y: CGFloat = 2
      let w = bounds.width
      for r in o.rows {
        let h = o.rowHeight(r)
        defer { y += h }
        guard y + h >= dirty.minY, y <= dirty.maxY else { continue }
        switch r {
        case .header(let g):
          let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor]
          (g.tag as NSString).draw(at: NSPoint(x: 10, y: y + 5), withAttributes: a)
        case .entry(let i):
          let e = o.entries[i]
          let sel = i == o.selected
          let rect = NSRect(x: 4, y: y, width: w - 8, height: h)
          if sel {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
          }
          let fg: NSColor = sel ? .white : .labelColor
          let sub: NSColor = sel ? NSColor.white.withAlphaComponent(0.82) : .secondaryLabelColor
          let nameA: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: fg]
          let name = NSAttributedString(string: e.name, attributes: nameA)
          var x: CGFloat = 14
          let maxName = sel ? min(name.size().width, (w - 28) * 0.45) : w - 28
          drawTrunc(name, NSRect(x: x, y: y + 4, width: maxName, height: 18))
          x += maxName + 10
          guard sel else { continue }
          // 고른 줄: 출처 표시 + 한 줄 설명
          let tagA: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: fg]
          let tag = NSAttributedString(string: e.group.tag, attributes: tagA)
          let tw = ceil(tag.size().width) + 12
          let tagRect = NSRect(x: w - 12 - tw, y: y + 5, width: tw, height: 16)
          NSColor.white.withAlphaComponent(0.22).setFill()
          NSBezierPath(roundedRect: tagRect, xRadius: 4, yRadius: 4).fill()
          tag.draw(at: NSPoint(x: tagRect.minX + 6, y: tagRect.minY + 1.5))
          if !e.desc.isEmpty {
            let dA: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: sub]
            drawTrunc(NSAttributedString(string: e.desc, attributes: dA), NSRect(x: x, y: y + 5, width: max(0, tagRect.minX - 8 - x), height: 17))
          }
        }
      }
    }
    private func drawTrunc(_ s: NSAttributedString, _ r: NSRect) {
      guard r.width > 4 else { return }
      let m = NSMutableAttributedString(attributedString: s)
      let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
      m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
      m.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
  }
}

// ── 입력칸과 잇기 ────────────────────────────────────────────────────────────
/// 입력칸 하나에 하나. 글자가 바뀔 때·커서가 움직일 때 refresh(), 명령 키는 handle().
/// 한글 조합 중(marked text)에는 열지도·넣지도 않는다.
final class AtComplete {
  weak var tv: NSTextView?
  private var view: AtPopupView?
  private var shown: [AtEntry] = []
  private var anchor: Int?
  private var dismissedAnchor: Int?

  var isOpen: Bool { view?.superview != nil }

  /// 커서 바로 앞의 "@토큰": @ 는 맨 앞이거나 공백 뒤, @ 와 커서 사이에 공백이 없다.
  func token() -> (Int, String)? {
    guard let tv else { return nil }
    let sel = tv.selectedRange()
    guard sel.length == 0 else { return nil }
    let s = tv.string as NSString
    guard sel.location <= s.length else { return nil }
    let ws = CharacterSet.whitespacesAndNewlines
    func isWS(_ c: unichar) -> Bool { UnicodeScalar(c).map { ws.contains($0) } ?? false }
    var i = sel.location
    var n = 0
    while i > 0 && n < 80 {
      let c = s.character(at: i - 1)
      if c == 64 /* @ */ {
        let ok = i - 1 == 0 || isWS(s.character(at: i - 2))
        return ok ? (i - 1, s.substring(with: NSRange(location: i, length: sel.location - i))) : nil
      }
      if isWS(c) { return nil }
      i -= 1; n += 1
    }
    return nil
  }

  func refresh() {
    guard let tv else { close(); return }
    if tv.hasMarkedText() { return }   // 조합 중: 그대로 둔다(조합이 끝나면 다시 불린다)
    guard let (a, q) = token() else { dismissedAnchor = nil; close(); return }
    if dismissedAnchor == a { close(); return }
    anchor = a
    AtCatalog.entries { [weak self] all in
      guard let self, let tv = self.tv, !tv.hasMarkedText() else { return }
      guard let (a2, q2) = self.token(), a2 == a, q2 == q, self.dismissedAnchor != a2 else { return }
      self.show(AtCatalog.filter(all, q2))
    }
  }

  private func show(_ list: [AtEntry]) {
    shown = list
    // SwiftUI 호스팅 뷰(contentView)는 따로 붙인 하위 뷰를 그리지 않는다 — 그 위(창 프레임 뷰)에 얹는다.
    guard !list.isEmpty, let tv, let content = tv.window?.contentView, let host = content.superview ?? Optional(content) else { close(); return }
    let v = view ?? {
      let v = AtPopupView(frame: .zero)
      v.onPick = { [weak self] i in self?.commit(i) }
      view = v
      return v
    }()
    let wasOpen = isOpen
    if !wasOpen { v.selected = 0 }
    v.set(list)
    if v.superview !== host { v.removeFromSuperview(); host.addSubview(v, positioned: .above, relativeTo: nil) }
    position()
    v.needsLayout = true; v.needsDisplay = true
    if !wasOpen { log("atcomplete open entries=\(list.count)") }
  }

  func position() {
    guard let v = view, let host = v.superview, let tv, let a = anchor, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
    let len = (tv.string as NSString).length
    guard a < len else { return }
    let g = lm.glyphRange(forCharacterRange: NSRange(location: a, length: 1), actualCharacterRange: nil)
    var r = lm.boundingRect(forGlyphRange: g, in: tc)
    r.origin.x += tv.textContainerOrigin.x; r.origin.y += tv.textContainerOrigin.y
    let caret = tv.convert(r, to: host)
    let w = min(480, max(260, host.bounds.width - 16))
    let h = v.preferredHeight
    let x = max(8, min(caret.minX - 12, host.bounds.width - w - 8))
    let y: CGFloat
    if host.isFlipped {
      let above = caret.minY - 16 - h
      y = above >= 8 ? above : caret.maxY + 16
    } else {
      let above = caret.maxY + 16
      y = above + h <= host.bounds.height - 8 ? above : caret.minY - 16 - h
    }
    v.frame = NSRect(x: x, y: y, width: w, height: h).integral
  }

  func close() {
    if isOpen { log("atcomplete close") }
    view?.removeFromSuperview()
    shown = []
  }

  /// 입력칸 명령 키(↑↓ Enter Tab Esc). 처리했으면 true.
  func handle(_ sel: Selector) -> Bool {
    guard isOpen, let v = view, let tv, !tv.hasMarkedText(), !shown.isEmpty else { return false }
    switch sel {
    case #selector(NSResponder.moveUp(_:)):
      v.selected = (v.selected - 1 + shown.count) % shown.count; return true
    case #selector(NSResponder.moveDown(_:)):
      v.selected = (v.selected + 1) % shown.count; return true
    case #selector(NSResponder.insertNewline(_:)):
      let f = NSApp.currentEvent?.modifierFlags ?? []
      if f.contains(.shift) || f.contains(.option) { return false }   // Shift+Enter: 줄바꿈 그대로
      commit(v.selected); return true
    case #selector(NSResponder.insertTab(_:)):
      commit(v.selected); return true
    case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.complete(_:)):
      dismissedAnchor = anchor; close(); return true
    default:
      return false
    }
  }

  func commit(_ i: Int) {
    guard let tv, i >= 0, i < shown.count, !tv.hasMarkedText(), let (a, _) = token() else { close(); return }
    let name = shown[i].name, tag = shown[i].group.tag
    let caret = tv.selectedRange().location
    close()
    tv.window?.makeFirstResponder(tv)
    tv.insertText("@\(name) ", replacementRange: NSRange(location: a, length: caret - a))
    log("atcomplete insert group=\(tag) name=\(name)")
  }
}
