// 코드 변경(diff) 보기 — VS Code diff 와 비슷하게.
// 메시지의 "diff": {"title","repo","commit","patch"} 에서 patch(unified diff 원문)를 그린다.
//  · 파일별 카드(경로, +N −M, 접기) · 좌우/한 줄 보기 · 줄 번호 · 추가/삭제 배경 · 바뀐 글자 강조
//  · 고정폭 글꼴, 탭 2칸, 줄바꿈/가로 스크롤 · TS/TSX 등 간단한 문법 색
//  · 코드 영역은 NSTextView: 여러 줄 선택·⌘C(줄 번호 빼고)·⌘F 찾기·우클릭 '이 줄 복사'
//  · 변경 없는 긴 구간은 '⋯ N줄 숨김'(눌러서 펼침) · 길면 최대 높이 + 내부 스크롤 · '크게 보기' 창
import SwiftUI
import AppKit

// ── 파싱 ──────────────────────────────────────────────────────────────────
struct DLine { let kind: Character; let text: String }   // " " "+" "-"

struct DHunk {
  var oldStart = 0, oldCount = 0, newStart = 0, newCount = 0
  var ctx = ""
  var lines: [DLine] = []
}

struct DFile {
  var path = ""
  var oldPath = ""
  var status = ""          // new | deleted | renamed | ""
  var binary = false
  var hunks: [DHunk] = []
  var adds: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == "+" }.count } }
  var dels: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == "-" }.count } }
  var ext: String { (path as NSString).pathExtension.lowercased() }
}

let hunkRE = try! NSRegularExpression(pattern: #"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)$"#)

func parseDiff(_ patch: String) -> [DFile] {
  var files: [DFile] = []
  var cur: DFile?
  var hunk: DHunk?
  var remOld = 0, remNew = 0
  func closeHunk() { if let h = hunk { cur?.hunks.append(h) }; hunk = nil }
  func closeFile() { closeHunk(); if let f = cur { files.append(f) }; cur = nil }
  func strip(_ p: String) -> String {
    let p = p.split(separator: "\t").first.map(String.init) ?? p
    return p.hasPrefix("a/") || p.hasPrefix("b/") ? String(p.dropFirst(2)) : p
  }
  for raw in patch.components(separatedBy: "\n") {
    let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
    // hunk 안: 남은 줄 수로 끝을 안다(--- / +++ 로 시작하는 코드 줄과 헷갈리지 않게).
    if hunk != nil && (remOld > 0 || remNew > 0) {
      let k = line.first ?? " "
      if line.hasPrefix("\\") { continue }   // \ No newline at end of file
      if k == "+" { hunk!.lines.append(DLine(kind: "+", text: String(line.dropFirst()))); remNew -= 1; continue }
      if k == "-" { hunk!.lines.append(DLine(kind: "-", text: String(line.dropFirst()))); remOld -= 1; continue }
      if k == " " || line.isEmpty {
        hunk!.lines.append(DLine(kind: " ", text: line.isEmpty ? "" : String(line.dropFirst()))); remOld -= 1; remNew -= 1; continue
      }
    }
    if line.hasPrefix("diff --git ") {
      closeFile()
      var f = DFile()
      let rest = String(line.dropFirst("diff --git ".count))
      if let r = rest.range(of: " b/", options: .backwards) {
        f.path = String(rest[r.upperBound...]); f.oldPath = strip(String(rest[..<r.lowerBound]))
      } else { f.path = rest }
      cur = f
    } else if line.hasPrefix("@@ ") {
      guard let m = hunkRE.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { continue }
      closeHunk()
      if cur == nil { cur = DFile(path: "(patch)") }
      func g(_ i: Int, _ d: Int) -> Int {
        guard let r = Range(m.range(at: i), in: line) else { return d }
        return Int(line[r]) ?? d
      }
      var h = DHunk()
      h.oldStart = g(1, 0); h.oldCount = g(2, 1); h.newStart = g(3, 0); h.newCount = g(4, 1)
      if let r = Range(m.range(at: 5), in: line) { h.ctx = String(line[r]).trimmingCharacters(in: .whitespaces) }
      remOld = h.oldCount; remNew = h.newCount
      hunk = h
    } else if line.hasPrefix("--- ") {
      // diff --git 없는 patch(diff -u)면 여기서 새 파일이 시작된다.
      if cur == nil || !(cur!.hunks.isEmpty && hunk == nil) { closeFile(); cur = DFile() }
      let p = strip(String(line.dropFirst(4)))
      if p != "/dev/null" { cur!.oldPath = p } else { cur!.status = "new" }
    } else if line.hasPrefix("+++ ") {
      let p = strip(String(line.dropFirst(4)))
      if p == "/dev/null" {
        cur?.status = "deleted"
        let old = cur?.oldPath ?? ""
        if cur?.path.isEmpty ?? false { cur?.path = old }
      }
      else { cur?.path = p }
    } else if line.hasPrefix("new file mode") { cur?.status = "new" }
    else if line.hasPrefix("deleted file mode") { cur?.status = "deleted" }
    else if line.hasPrefix("rename from ") { cur?.oldPath = String(line.dropFirst(12)); cur?.status = "renamed" }
    else if line.hasPrefix("rename to ") { cur?.path = String(line.dropFirst(10)); cur?.status = "renamed" }
    else if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { cur?.binary = true }
  }
  closeFile()
  return files.filter { !$0.path.isEmpty }
}

// ── 행 구성 ───────────────────────────────────────────────────────────────
struct DCell { let num: Int; let kind: Character; let text: String; let emph: NSRange? }
enum DRow {
  case meta(String, link: String?)            // hunk 머리 · 접힌 구간
  case pair(DCell?, DCell?)                   // 좌우 보기
  case line(old: Int?, new: Int?, kind: Character, text: String, emph: NSRange?)   // 한 줄 보기
}

/// 짝지은 -/+ 줄에서 바뀐 부분(앞뒤 같은 글자를 뺀 가운데).
func wordEmph(_ a: String, _ b: String) -> (NSRange?, NSRange?) {
  let x = Array(a.utf16), y = Array(b.utf16)
  var p = 0
  while p < x.count && p < y.count && x[p] == y[p] { p += 1 }
  var s = 0
  while s < x.count - p && s < y.count - p && x[x.count - 1 - s] == y[y.count - 1 - s] { s += 1 }
  // 거의 다 다르면 줄 전체 색만으로 충분하다.
  if p + s < 3 && min(x.count, y.count) > 8 { return (nil, nil) }
  let ra = NSRange(location: p, length: x.count - p - s), rb = NSRange(location: p, length: y.count - p - s)
  return (ra.length > 0 ? ra : nil, rb.length > 0 ? rb : nil)
}

let FOLD_MIN = 8, FOLD_KEEP = 3

func buildRows(_ f: DFile, fileIndex fi: Int, side: Bool, expanded: Set<String>) -> [DRow] {
  var rows: [DRow] = []
  var prevOldEnd = 1
  for (hi, h) in f.hunks.enumerated() {
    let hidden = h.oldStart > 0 ? h.oldStart - prevOldEnd : 0
    prevOldEnd = h.oldStart + h.oldCount
    var head = ""
    if hidden > 0 { head += L("⋯ \(hidden) lines hidden") + "     " }
    head += "@@ -\(h.oldStart),\(h.oldCount) +\(h.newStart),\(h.newCount) @@"
    if !h.ctx.isEmpty { head += "  \(h.ctx)" }
    rows.append(.meta(head, link: nil))
    var o = h.oldStart, n = h.newStart, i = 0
    let ls = h.lines
    while i < ls.count {
      if ls[i].kind == " " {
        var j = i
        while j < ls.count && ls[j].kind == " " { j += 1 }
        let run = j - i, key = "f\(fi)h\(hi)r\(i)"
        let fold = run > FOLD_MIN && !expanded.contains(key)
        for k in i..<j {
          let idx = k - i
          if fold && idx == FOLD_KEEP { rows.append(.meta(L("⋯ \(run - 2 * FOLD_KEEP) lines hidden — click to expand"), link: "diffexpand:\(key)")) }
          if fold && idx >= FOLD_KEEP && idx < run - FOLD_KEEP { o += 1; n += 1; continue }
          let t = ls[k].text
          rows.append(side ? .pair(DCell(num: o, kind: " ", text: t, emph: nil), DCell(num: n, kind: " ", text: t, emph: nil))
                           : .line(old: o, new: n, kind: " ", text: t, emph: nil))
          o += 1; n += 1
        }
        i = j
        continue
      }
      var dels: [String] = [], adds: [String] = []
      while i < ls.count && ls[i].kind == "-" { dels.append(ls[i].text); i += 1 }
      while i < ls.count && ls[i].kind == "+" { adds.append(ls[i].text); i += 1 }
      var de: [NSRange?] = Array(repeating: nil, count: dels.count), ae: [NSRange?] = Array(repeating: nil, count: adds.count)
      for k in 0..<min(dels.count, adds.count) { (de[k], ae[k]) = wordEmph(dels[k], adds[k]) }
      if side {
        for k in 0..<max(dels.count, adds.count) {
          let l = k < dels.count ? DCell(num: o + k, kind: "-", text: dels[k], emph: de[k]) : nil
          let r = k < adds.count ? DCell(num: n + k, kind: "+", text: adds[k], emph: ae[k]) : nil
          rows.append(.pair(l, r))
        }
      } else {
        for k in 0..<dels.count { rows.append(.line(old: o + k, new: nil, kind: "-", text: dels[k], emph: de[k])) }
        for k in 0..<adds.count { rows.append(.line(old: nil, new: n + k, kind: "+", text: adds[k], emph: ae[k])) }
      }
      o += dels.count; n += adds.count
    }
  }
  return rows
}

// ── 색 (VS Code Dark+ / Light+) ───────────────────────────────────────────
func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
  NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
}

struct DiffTheme {
  let dark: Bool
  var bg: NSColor { dark ? hex(0x1E1E1E) : hex(0xFFFFFF) }
  var text: NSColor { dark ? hex(0xD4D4D4) : hex(0x1F1F1F) }
  var num: NSColor { dark ? hex(0x858585) : hex(0x237893) }
  var metaBg: NSColor { dark ? hex(0x22303F) : hex(0xEAF1FB) }
  var metaFg: NSColor { dark ? hex(0x8AB4E8) : hex(0x3A6BB5) }
  var addLine: NSColor { hex(0x9BB955, dark ? 0.20 : 0.22) }
  var addNum: NSColor { hex(0x9BB955, dark ? 0.30 : 0.32) }
  var addWord: NSColor { hex(0x9CCC2C, dark ? 0.38 : 0.45) }
  var delLine: NSColor { hex(0xFF0000, dark ? 0.20 : 0.13) }
  var delNum: NSColor { hex(0xFF0000, dark ? 0.30 : 0.20) }
  var delWord: NSColor { hex(0xFF0000, dark ? 0.38 : 0.30) }
  var addSign: NSColor { dark ? hex(0x73C991) : hex(0x2E7D32) }
  var delSign: NSColor { dark ? hex(0xF14C4C) : hex(0xC62828) }
  var empty: NSColor { dark ? hex(0x2A2A2A) : hex(0xF4F4F4) }
  var border: NSColor { dark ? hex(0x3C3C3C) : hex(0xE3E3E3) }
  var header: NSColor { dark ? hex(0x252526) : hex(0xF3F3F3) }
  // 문법
  var comment: NSColor { dark ? hex(0x6A9955) : hex(0x008000) }
  var string: NSColor { dark ? hex(0xCE9178) : hex(0xA31515) }
  var keyword: NSColor { dark ? hex(0x569CD6) : hex(0x0000FF) }
  var control: NSColor { dark ? hex(0xC586C0) : hex(0xAF00DB) }
  var function: NSColor { dark ? hex(0xDCDCAA) : hex(0x795E26) }
  var number: NSColor { dark ? hex(0xB5CEA8) : hex(0x098658) }
  var type: NSColor { dark ? hex(0x4EC9B0) : hex(0x267F99) }
}

// ── 간단한 문법 색 (diffview.py 규칙 + 숫자·JSX 태그·타입) ────────────────
let CODE_EXTS: Set<String> = ["ts", "tsx", "js", "jsx", "mjs", "cjs", "swift", "kt", "java", "go", "rs", "c", "cc", "cpp", "h", "m",
                              "css", "scss", "json", "py", "sh", "zsh", "rb", "php", "vue", "svelte"]
let synRE = try! NSRegularExpression(pattern:
  #"(//.*$|/\*.*?\*/|/\*.*$|^\s*\*.*$|^\s*#(?!\w*\().*$)"# +                                    // 1 주석
  #"|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|`(?:\\.|[^`\\])*`)"# +                                  // 2 문자열
  #"|\b(return|if|else|try|catch|finally|await|import|export|from|default|for|while|switch|case|break|continue|throw|as)\b"# +  // 3 흐름
  #"|\b(const|let|var|function|async|new|typeof|void|true|false|null|undefined|type|interface|class|extends|implements|enum|this|func|struct|static|private|public|readonly|in|of|keyof|def|self|None|True|False)\b"# +  // 4 키워드
  #"|(?<=</?)([A-Z][\w.]*)|\b([A-Z][A-Za-z0-9]*)\b(?=[<\s.,;:)\]>|&=]|$)"# +                     // 5 JSX 컴포넌트 · 6 타입
  #"|(\b[A-Za-z_$][\w$]*)(?=\s*\()"# +                                                             // 7 함수
  #"|\b(\d[\d_]*(?:\.\d+)?)\b"#,                                                                  // 8 숫자
  options: [.anchorsMatchLines])

func highlight(_ s: NSMutableAttributedString, range: NSRange, theme t: DiffTheme) {
  let str = s.string as NSString
  let sub = str.substring(with: range)
  for m in synRE.matches(in: sub, range: NSRange(location: 0, length: (sub as NSString).length)) {
    let c: NSColor? = {
      if m.range(at: 1).location != NSNotFound { return t.comment }
      if m.range(at: 2).location != NSNotFound { return t.string }
      if m.range(at: 3).location != NSNotFound { return t.control }
      if m.range(at: 4).location != NSNotFound { return t.keyword }
      if m.range(at: 5).location != NSNotFound || m.range(at: 6).location != NSNotFound { return t.type }
      if m.range(at: 7).location != NSNotFound { return t.function }
      if m.range(at: 8).location != NSNotFound { return t.number }
      return nil
    }()
    if let c { s.addAttribute(.foregroundColor, value: c, range: NSRange(location: range.location + m.range.location, length: m.range.length)) }
  }
}

// ── 텍스트 만들기 (NSTextTable: 칸마다 배경, 줄바꿈해도 좌우 행이 맞는다) ──
extension NSAttributedString.Key {
  static let diffGutter = NSAttributedString.Key("diffGutter")   // 줄 번호·부호 — 복사에서 뺀다
  static let diffMeta = NSAttributedString.Key("diffMeta")       // hunk 머리·접힘 — 복사에서 뺀다
  static let diffLine = NSAttributedString.Key("diffLine")       // 그 줄 코드 원문 — '이 줄 복사'
}

/// 복사 대상(시험 하네스는 별도 pasteboard 를 쓴다 — 오너 클립보드를 건드리지 않게).
var diffPasteboard: NSPasteboard = .general

let DIFF_FONT = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
let DIFF_NUM_FONT = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
let DIFF_CHAR_W: CGFloat = ("M" as NSString).size(withAttributes: [.font: DIFF_FONT]).width
let NUM_W: CGFloat = 46

func renderDiff(_ f: DFile, rows: [DRow], side: Bool, width: CGFloat, wrap: Bool, theme t: DiffTheme) -> (NSAttributedString, CGFloat) {
  let hl = CODE_EXTS.contains(f.ext)
  let cols = side ? 4 : 3
  let gutter = side ? NUM_W * 2 : NUM_W * 2
  // 줄바꿈 끔: 가장 긴 줄에 맞춰 넓힌다(가로 스크롤).
  var contentW = max(width, 280)
  if !wrap {
    let longest = rows.reduce(0) { m, r -> Int in
      switch r {
      case .pair(let l, let rr): return max(m, l?.text.count ?? 0, rr?.text.count ?? 0)
      case .line(_, _, _, let tx, _): return max(m, tx.count)
      case .meta(let tx, _): return max(m, tx.count / (side ? 2 : 1))
      }
    }
    let codeW = CGFloat(longest + 4) * DIFF_CHAR_W + 24
    contentW = max(contentW, gutter + (side ? codeW * 2 : codeW))
  }
  let codeW = side ? (contentW - gutter) / 2 : contentW - gutter
  let widths: [CGFloat] = side ? [NUM_W, codeW, NUM_W, codeW] : [NUM_W, NUM_W, codeW]

  let table = NSTextTable()
  table.numberOfColumns = cols
  table.layoutAlgorithm = .automaticLayoutAlgorithm
  table.collapsesBorders = true
  table.hidesEmptyCells = false
  table.setValue(contentW, type: .absoluteValueType, for: .width)

  let out = NSMutableAttributedString()
  let lineH = ceil(DIFF_FONT.ascender - DIFF_FONT.descender + DIFF_FONT.leading) + 5

  func cell(row: Int, col: Int, span: Int = 1, _ content: NSAttributedString, bg: NSColor?, align: NSTextAlignment = .left,
            padL: CGFloat = 6, padR: CGFloat = 6, padV: CGFloat = 0) {
    let b = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: col, columnSpan: span)
    let w = widths[col..<(col + span)].reduce(0, +)
    b.setValue(max(10, w - padL - padR), type: .absoluteValueType, for: .width)
    b.setWidth(padL, type: .absoluteValueType, for: .padding, edge: .minX)
    b.setWidth(padR, type: .absoluteValueType, for: .padding, edge: .maxX)
    b.setWidth(padV, type: .absoluteValueType, for: .padding, edge: .minY)
    b.setWidth(padV, type: .absoluteValueType, for: .padding, edge: .maxY)
    if let bg { b.backgroundColor = bg }
    let ps = NSMutableParagraphStyle()
    ps.textBlocks = [b]
    ps.alignment = align
    ps.minimumLineHeight = lineH
    ps.lineBreakMode = wrap ? .byWordWrapping : .byClipping
    ps.defaultTabInterval = DIFF_CHAR_W * 2    // 탭 2칸
    ps.tabStops = []
    let s = NSMutableAttributedString(attributedString: content)
    let nl = NSMutableAttributedString(string: "\n", attributes: [.font: DIFF_FONT])
    if content.length > 0, let g = content.attribute(.diffGutter, at: content.length - 1, effectiveRange: nil) { nl.addAttribute(.diffGutter, value: g, range: NSRange(location: 0, length: 1)) }
    if content.length > 0, let g = content.attribute(.diffMeta, at: content.length - 1, effectiveRange: nil) { nl.addAttribute(.diffMeta, value: g, range: NSRange(location: 0, length: 1)) }
    s.append(nl)
    s.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: s.length))
    out.append(s)
  }
  func numText(_ n: Int?) -> NSAttributedString {
    NSAttributedString(string: n.map(String.init) ?? "", attributes: [.font: DIFF_NUM_FONT, .foregroundColor: t.num, .diffGutter: true])
  }
  func codeText(_ kind: Character, _ text: String, _ emph: NSRange?) -> NSAttributedString {
    let s = NSMutableAttributedString()
    let sign = kind == "+" ? "+ " : kind == "-" ? "− " : "  "
    s.append(NSAttributedString(string: sign, attributes: [.font: DIFF_FONT, .diffGutter: true,
                                                            .foregroundColor: kind == "+" ? t.addSign : kind == "-" ? t.delSign : t.num]))
    let code = NSMutableAttributedString(string: text, attributes: [.font: DIFF_FONT, .foregroundColor: t.text, .diffLine: text])
    if hl { highlight(code, range: NSRange(location: 0, length: code.length), theme: t) }
    if let e = emph, e.location + e.length <= code.length {
      code.addAttribute(.backgroundColor, value: kind == "+" ? t.addWord : t.delWord, range: e)
    }
    s.append(code)
    return s
  }
  func lineBg(_ k: Character) -> NSColor? { k == "+" ? t.addLine : k == "-" ? t.delLine : nil }
  func numBg(_ k: Character) -> NSColor? { k == "+" ? t.addNum : k == "-" ? t.delNum : nil }

  for (r, row) in rows.enumerated() {
    switch row {
    case .meta(let text, let link):
      var a: [NSAttributedString.Key: Any] = [.font: DIFF_NUM_FONT, .foregroundColor: t.metaFg, .diffMeta: true]
      if let link { a[.link] = link }
      cell(row: r, col: 0, span: cols, NSAttributedString(string: text, attributes: a), bg: t.metaBg, padL: 10, padV: 3)
    case .pair(let l, let rr):
      for (c, x) in [(0, l), (2, rr)] {
        if let x {
          cell(row: r, col: c, numText(x.num), bg: numBg(x.kind), align: .right)
          cell(row: r, col: c + 1, codeText(x.kind, x.text, x.emph), bg: lineBg(x.kind))
        } else {
          cell(row: r, col: c, numText(nil), bg: t.empty, align: .right)
          cell(row: r, col: c + 1, NSAttributedString(string: "", attributes: [.font: DIFF_FONT, .diffGutter: true]), bg: t.empty)
        }
      }
    case .line(let o, let n, let k, let text, let emph):
      cell(row: r, col: 0, numText(o), bg: numBg(k), align: .right)
      cell(row: r, col: 1, numText(n), bg: numBg(k), align: .right)
      cell(row: r, col: 2, codeText(k, text, emph), bg: lineBg(k))
    }
  }
  return (out, contentW)
}

// ── NSTextView: 선택·복사·찾기·우클릭 ────────────────────────────────────
final class DiffTextView: NSTextView {
  /// ⌘C: 줄 번호·부호·hunk 머리는 빼고 코드만.
  override func copy(_ sender: Any?) {
    guard let ts = textStorage else { return }
    let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
    guard !ranges.isEmpty else { return }
    var out = ""
    for r in ranges {
      ts.enumerateAttributes(in: r) { a, range, _ in
        if a[.diffGutter] != nil || a[.diffMeta] != nil { return }
        out += (ts.string as NSString).substring(with: range)
      }
    }
    while out.hasSuffix("\n") { out.removeLast() }
    diffPasteboard.clearContents()
    diffPasteboard.setString(out, forType: .string)
  }

  var clickedLine: String?

  override func menu(for event: NSEvent) -> NSMenu? {
    let p = convert(event.locationInWindow, from: nil)
    let i = characterIndexForInsertion(at: p)
    clickedLine = nil
    if let ts = textStorage, ts.length > 0 {
      let idx = min(max(0, i), ts.length - 1)
      clickedLine = ts.attribute(.diffLine, at: idx, effectiveRange: nil) as? String
      if clickedLine == nil, idx > 0 { clickedLine = ts.attribute(.diffLine, at: idx - 1, effectiveRange: nil) as? String }
    }
    let m = NSMenu()
    let copy = NSMenuItem(title: L("Copy"), action: #selector(copy(_:)), keyEquivalent: "c")
    copy.isEnabled = selectedRange().length > 0
    m.addItem(copy)
    let line = NSMenuItem(title: L("Copy Line"), action: #selector(copyClickedLine), keyEquivalent: "")
    line.target = self
    line.isEnabled = clickedLine != nil
    m.addItem(line)
    m.addItem(.separator())
    m.addItem(NSMenuItem(title: L("Find…"), action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f"))
    m.items.last?.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
    m.addItem(NSMenuItem(title: L("Select All"), action: #selector(selectAll(_:)), keyEquivalent: "a"))
    return m
  }

  @objc func copyClickedLine() {
    guard let l = clickedLine else { return }
    diffPasteboard.clearContents()
    diffPasteboard.setString(l, forType: .string)
  }
}

/// 세로 스크롤은 바깥(대화 목록)으로 넘기고 가로만 직접 처리.
final class HScrollView: NSScrollView {
  override func scrollWheel(with e: NSEvent) {
    if abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) || documentView.map({ $0.frame.width <= contentSize.width + 1 }) ?? true {
      nextResponder?.scrollWheel(with: e)
    } else { super.scrollWheel(with: e) }
  }
}

struct DiffCodeView: NSViewRepresentable {
  let file: DFile
  let fileIndex: Int
  let side: Bool
  let wrap: Bool
  let dark: Bool
  @Binding var expanded: Set<String>

  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: DiffCodeView
    var builtKey = ""
    var width: CGFloat = 0
    var contentW: CGFloat = 0
    init(_ p: DiffCodeView) { parent = p }

    func textView(_ tv: NSTextView, clickedOnLink link: Any, at i: Int) -> Bool {
      let s = (link as? String) ?? (link as? URL)?.absoluteString ?? ""
      if s.hasPrefix("diffexpand:") { parent.expanded.insert(String(s.dropFirst("diffexpand:".count))); return true }
      return false
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> HScrollView {
    let sv = HScrollView()
    sv.hasVerticalScroller = false
    sv.hasHorizontalScroller = !wrap
    sv.autohidesScrollers = true
    sv.drawsBackground = false
    sv.borderType = .noBorder
    let tv = DiffTextView(frame: .zero)
    tv.isEditable = false
    tv.isSelectable = true
    tv.isRichText = true
    tv.usesFindBar = true
    tv.isIncrementalSearchingEnabled = true
    tv.textContainerInset = .zero
    tv.textContainer?.lineFragmentPadding = 0
    tv.textContainer?.widthTracksTextView = false
    tv.isVerticallyResizable = false
    tv.isHorizontallyResizable = false
    tv.delegate = context.coordinator
    tv.linkTextAttributes = [.cursor: NSCursor.pointingHand, .underlineStyle: 0]
    sv.documentView = tv
    return sv
  }

  func updateNSView(_ sv: HScrollView, context: Context) {
    context.coordinator.parent = self
    sv.hasHorizontalScroller = !wrap
    if context.coordinator.width > 0 { rebuild(sv, context.coordinator, width: context.coordinator.width) }
  }

  func key(_ w: CGFloat) -> String { "\(Int(w))|\(side)|\(wrap)|\(dark)|\(expanded.sorted().joined(separator: ","))" }

  @discardableResult
  func rebuild(_ sv: HScrollView, _ c: Coordinator, width: CGFloat) -> CGFloat {
    guard let tv = sv.documentView as? DiffTextView, let lm = tv.layoutManager, let tc = tv.textContainer else { return 0 }
    let k = key(width)
    if k != c.builtKey {
      let theme = DiffTheme(dark: dark)
      let rows = buildRows(file, fileIndex: fileIndex, side: side, expanded: expanded)
      let (s, cw) = renderDiff(file, rows: rows, side: side, width: width, wrap: wrap, theme: theme)
      tv.backgroundColor = theme.bg
      tv.drawsBackground = true
      tv.selectedTextAttributes = [.backgroundColor: dark ? hex(0x264F78) : hex(0xADD6FF)]
      tc.containerSize = NSSize(width: cw, height: .greatestFiniteMagnitude)
      tv.textStorage?.setAttributedString(s)
      c.builtKey = k
      c.contentW = cw
    }
    lm.ensureLayout(for: tc)
    let h = ceil(lm.usedRect(for: tc).height)
    tv.frame = NSRect(x: 0, y: 0, width: c.contentW, height: h)
    return h
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView sv: HScrollView, context: Context) -> CGSize? {
    // 폭 없이 묻는 호출(이상적 크기 탐색)에는 다시 그리지 않는다 — 마지막 호출이 그것이면 표가 640pt 로 굳는다.
    guard let pw = proposal.width, pw.isFinite, pw > 0 else {
      let w = context.coordinator.width > 0 ? context.coordinator.width : 640
      return CGSize(width: w, height: rebuild(sv, context.coordinator, width: w))
    }
    let w = max(pw, 280)
    context.coordinator.width = w
    let h = rebuild(sv, context.coordinator, width: w)
    let scroller: CGFloat = (!wrap && context.coordinator.contentW > w + 1) ? 14 : 0
    return CGSize(width: w, height: h + scroller)
  }
}

// ── SwiftUI: 묶음 · 파일 카드 · 크게 보기 ─────────────────────────────────

enum DiffWindows {
  static var open: [NSWindow] = []
  /// 시험 하네스: 창을 앞으로 가져오지 않는다.
  static var activate = true
  static func show(_ d: DiffPayload) {
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 860),
                     styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.title = d.title.isEmpty ? L("Code changes") : d.title
    w.isReleasedWhenClosed = false
    w.contentView = NSHostingView(rootView: ScrollView { DiffBlock(diff: d, big: true).padding(16) }.background(Pal.chatBg))
    w.center()
    if activate { w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) } else { w.orderBack(nil) }
    open.append(w)
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
      DispatchQueue.main.async { open.removeAll { $0 === w } }
    }
  }
}

/// parseDiff 결과 캐시(patch → 파일들). DiffBlock 은 부모가 다시 그려질 때마다 init 되므로 매번 파싱하지 않게.
enum DiffParseCache {
  private static var cache: [String: [DFile]] = [:]
  static func files(_ patch: String) -> [DFile] {
    if let f = cache[patch] { return f }
    let f = parseDiff(patch)
    if cache.count > 64 { cache.removeAll() }
    cache[patch] = f
    return f
  }
}

/// 대화 말풍선 속 diff 를 펼쳤는지(LazyVStack 이 행을 버렸다 다시 만들어도 유지).
var openedDiffs: Set<String> = []

/// 접힌 미리보기 줄 수.
let DIFF_PREVIEW_LINES = 15

struct DiffBlock: View {
  let diff: DiffPayload
  var big = false
  /// 대화 말풍선에서 펼침 상태를 기억할 키(메시지 id). nil 이면 기억하지 않는다.
  var openKey: String? = nil
  let files: [DFile]
  @AppStorage("diffMode") private var modePref = "auto"     // auto | side | inline
  @AppStorage("diffWrap") private var wrap = true
  @State private var collapsed: Set<Int>
  @State private var expanded: Set<String> = []
  @State private var width: CGFloat = 0
  /// 대화 말풍선에선 기본으로 접는다(파일 목록 + 앞 15줄). 큰 창은 늘 펼친다.
  @State private var open: Bool
  @Environment(\.colorScheme) private var scheme

  /// 대화 말풍선: 바깥에서 정해 준 폭. 있으면 GeometryReader 로 재지 않는다(재서 @State 에 넣으면 그 값이 다시
  /// 레이아웃을 바꾸는 되먹임이 생긴다 — 2026-12-09 멈춤 수정). 큰 diff 창(big)은 nil — 그 창 안에서만 잰다.
  var fixedWidth: CGFloat? = nil

  init(diff: DiffPayload, big: Bool = false, openKey: String? = nil, fixedWidth: CGFloat? = nil) {
    self.diff = diff
    self.big = big
    self.openKey = openKey
    self.fixedWidth = fixedWidth
    _width = State(initialValue: fixedWidth ?? 0)
    let f = DiffParseCache.files(diff.patch)
    files = f
    _collapsed = State(initialValue: !big && f.count >= 4 ? Set(f.indices) : [])
    _open = State(initialValue: big || openKey.map { openedDiffs.contains($0) } ?? false)
  }

  /// 좌우: 사용자가 고른 것, 아니면 고정 폭이 넓을 때(≥ 820pt). 예전엔 측정된 width 를 써서
  /// 폭→모드→높이→레이아웃→폭 되먹임이 가능했다. 말풍선에선 바깥에서 준 fixedWidth 로만 정하고,
  /// 큰 창(big, fixedWidth 없음)에서만 측정 폭을 쓴다.
  var side: Bool { modePref == "side" || (modePref == "auto" && w0 >= 820) }
  /// 쓰는 폭: 말풍선은 바깥에서 준 fixedWidth 를 그대로(상태로 옮겨 담지 않는다 — onChange 로 @State 를 바꾸면 줄 높이가
  /// 한 번 더 바뀌는 갱신이 생긴다). 큰 창만 잰 width.
  var w0: CGFloat { fixedWidth ?? width }
  /// 말풍선 안 최대 높이. 예전엔 keyWindow 높이로 잡아 앱이 뒤에 있으면(keyWindow 없음) 엉뚱한 창 높이가 되어
  /// 카드/스크롤 전환이 흔들렸다 — 화면 높이로 고정.
  var maxH: CGFloat { max(320, (NSScreen.main?.visibleFrame.height ?? 900) * 0.6) }

  /// 펼친 카드 높이 어림(줄 수 × 줄 높이, 줄바꿈 포함). 카드 ↔ 안쪽 스크롤을 이것으로 정한다.
  /// 재지 않는 이유(2026-12-01 멈춤): 예전엔 GeometryReader 로 잰 높이를 preference 로 받았는데, 대화 목록(LazyVStack)이
  /// 새 메시지로 다시 잴 때 이 칸의 높이가 패스마다 달라져(이상적 크기 탐색 ↔ 실제 폭) preference 가 끝없이 바뀌고
  /// 그때마다 화면 갱신이 다시 걸려 메인 스레드가 100% 로 멈췄다(메모리도 계속 늘어남). 데이터만으로 계산하면 되먹임이 없다.
  /// estimatedH 캐시: body 평가마다 buildRows()를 다시 돌지 않게(폭·모드·접힘 상태가 바뀔 때만 계산).
  private static var estimatedCache: [String: CGFloat] = [:]
  var estimatedH: CGFloat {
    let cacheKey = "\(diff.patch.hashValue)|\(Int(max(280, w0 > 0 ? w0 : 640)))|\(side)|\(wrap)|\(collapsed.sorted())|\(expanded.sorted())"
    if let h = Self.estimatedCache[cacheKey] { return h }
    let h = estimatedHUncached
    if Self.estimatedCache.count > 32 { Self.estimatedCache.removeAll() }
    Self.estimatedCache[cacheKey] = h
    return h
  }
  private var estimatedHUncached: CGFloat {
    let lineH = ceil(DIFF_FONT.ascender - DIFF_FONT.descender + DIFF_FONT.leading) + 5
    let w = max(280, w0 > 0 ? w0 : 640)
    let codeW = max(60, side ? (w - NUM_W * 2) / 2 : w - NUM_W * 2)
    let perLine = max(1, Int((codeW - 12) / DIFF_CHAR_W))
    var h: CGFloat = 0
    for (i, f) in files.enumerated() {
      h += 33 + 10                                  // 파일 머리 + 카드 간격
      guard !collapsed.contains(i) else { continue }
      if f.binary { h += 40; continue }
      for r in buildRows(f, fileIndex: i, side: side, expanded: expanded) {
        let n: Int
        switch r {
        case .pair(let l, let rr): n = max(l?.text.count ?? 0, rr?.text.count ?? 0)
        case .line(_, _, _, let tx, _): n = tx.count
        case .meta(let tx, _): n = side ? tx.count / 2 : tx.count
        }
        h += lineH * CGFloat(wrap ? max(1, (n + perLine - 1) / perLine) : 1)
        if h > maxH { return h }                   // 넘는 것만 알면 된다
      }
    }
    return h
  }

  func setOpen(_ v: Bool) {
    open = v
    if let k = openKey { if v { openedDiffs.insert(k) } else { openedDiffs.remove(k) } }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      toolbar
      if !open {
        preview
      } else if big || estimatedH <= maxH {
        cards
      } else {
        ScrollView(.vertical) { cards }.frame(height: maxH)
      }
      if !big && open {
        Button { setOpen(false) } label: {
          Label(L("Collapse"), systemImage: "chevron.up").font(.system(size: 12))
        }
        .buttonStyle(.link)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background {
      if fixedWidth == nil {
        GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in if abs(w - width) >= 1 { width = w } } }
      }
    }
  }

  /// 앞쪽 변경 줄(파일 머리·index 줄 빼고) 최대 15줄 + 전체 줄 수.
  var previewLines: (lines: [Substring], total: Int) {
    var out: [Substring] = [], total = 0, inHunk = false
    for l in diff.patch.split(separator: "\n", omittingEmptySubsequences: false) {
      if l.hasPrefix("diff --git ") { inHunk = false; continue }
      if l.hasPrefix("@@") { inHunk = true }
      guard inHunk else { continue }
      total += 1
      if out.count < DIFF_PREVIEW_LINES { out.append(l) }
    }
    if out.isEmpty { out = Array(diff.patch.split(separator: "\n", omittingEmptySubsequences: false).prefix(DIFF_PREVIEW_LINES)) }
    return (out, total)
  }

  /// 접힌 모습: 파일 목록 + 앞 15줄(가벼운 Text — NSTextView·재측정 없음) + 펼치기.
  var preview: some View {
    let t = DiffTheme(dark: scheme == .dark)
    let (pl, total) = previewLines
    let shownFiles = files.prefix(12)
    return VStack(alignment: .leading, spacing: 8) {
      if !files.isEmpty {
        VStack(alignment: .leading, spacing: 3) {
          ForEach(Array(shownFiles.enumerated()), id: \.offset) { _, f in
            HStack(spacing: 6) {
              Image(systemName: "doc.text").font(.system(size: 10)).foregroundStyle(Color(nsColor: t.num))
              Text(f.path).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Color(nsColor: t.text))
                .lineLimit(1).truncationMode(.head)
              Spacer(minLength: 6)
              Text("+\(f.adds)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Color(nsColor: t.addSign))
              Text("−\(f.dels)").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Color(nsColor: t.delSign))
            }
          }
          if files.count > shownFiles.count {
            Text(L("+ \(files.count - shownFiles.count) more files")).font(.system(size: 11)).foregroundStyle(Pal.sub)
          }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: t.header), in: RoundedRectangle(cornerRadius: 6))
      }
      VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(pl.enumerated()), id: \.offset) { _, l in
          let k = l.first
          Text(l.isEmpty ? " " : String(l))
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(Color(nsColor: k == "@" ? t.metaFg : t.text))
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 8).padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: k == "+" ? t.addLine : k == "-" ? t.delLine : k == "@" ? t.metaBg : .clear))
        }
      }
      .padding(.vertical, 4)
      .background(Color(nsColor: t.bg), in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: t.border)))
      .textSelection(.enabled)
      Button { setOpen(true) } label: {
        Label(total > pl.count ? L("Expand (all \(total) lines)") : L("Expand"), systemImage: "chevron.down").font(.system(size: 12))
      }
      .buttonStyle(.link)
    }
  }

  var cards: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(files.enumerated()), id: \.offset) { i, f in
        DiffFileCard(file: f, index: i, side: side, wrap: wrap, dark: scheme == .dark,
                     collapsed: Binding(get: { collapsed.contains(i) }, set: { v in if v { collapsed.insert(i) } else { collapsed.remove(i) } }),
                     expanded: $expanded)
      }
      if files.isEmpty {
        Text(diff.patch).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
      }
    }
  }

  var toolbar: some View {
    let adds = files.reduce(0) { $0 + $1.adds }, dels = files.reduce(0) { $0 + $1.dels }
    return HStack(spacing: 8) {
      Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Pal.accent)
      VStack(alignment: .leading, spacing: 1) {
        Text(diff.title.isEmpty ? L("Code changes") : diff.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Pal.text).lineLimit(1)
        HStack(spacing: 6) {
          if !diff.repo.isEmpty { Text((diff.repo as NSString).lastPathComponent) }
          if !diff.commit.isEmpty { Text(diff.commit).font(.system(size: 11, design: .monospaced)) }
          Text(L("\(files.count) files"))
          Text("+\(adds)").foregroundStyle(Color(nsColor: DiffTheme(dark: scheme == .dark).addSign))
          Text("−\(dels)").foregroundStyle(Color(nsColor: DiffTheme(dark: scheme == .dark).delSign))
        }
        .font(.system(size: 11)).foregroundStyle(Pal.sub)
      }
      Spacer(minLength: 8)
      Picker("", selection: Binding(get: { side ? "side" : "inline" }, set: { modePref = $0 })) {
        Text(L("Split")).tag("side")
        Text(L("Unified")).tag("inline")
      }
      .pickerStyle(.segmented).labelsHidden().frame(width: 110).help(L("Change the view (remembered)"))
      DiffToolButton(icon: wrap ? "text.alignleft" : "arrow.left.and.right", tip: wrap ? L("Wrapping lines — click to scroll sideways instead") : L("Scrolling sideways — click to wrap lines")) { wrap.toggle() }
      if !big { DiffToolButton(icon: "arrow.up.left.and.arrow.down.right", tip: L("View Larger")) { DiffWindows.show(diff) } }
    }
  }
}

struct DiffToolButton: View {
  let icon: String
  let tip: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Pal.sub)
        .frame(width: 26, height: 22)
        .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Pal.rowHover : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Pal.line))
    }
    .buttonStyle(.plain).help(tip).onHover { hover = $0 }
  }
}

struct DiffFileCard: View {
  let file: DFile
  let index: Int
  let side: Bool
  let wrap: Bool
  let dark: Bool
  @Binding var collapsed: Bool
  @Binding var expanded: Set<String>

  var body: some View {
    let t = DiffTheme(dark: dark)
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(.system(size: 10, weight: .semibold))
          .foregroundStyle(Color(nsColor: t.num)).frame(width: 12)
        Image(systemName: "doc.text").font(.system(size: 11)).foregroundStyle(Color(nsColor: t.num))
        Text(file.path).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(nsColor: t.text))
          .lineLimit(1).truncationMode(.head)
        if file.status == "renamed", !file.oldPath.isEmpty, file.oldPath != file.path {
          Text("← \(file.oldPath)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(nsColor: t.num)).lineLimit(1)
        }
        if let badge = ["new": L("New file"), "deleted": L("Deleted"), "renamed": L("Renamed")][file.status] {
          Text(badge).font(.system(size: 10, weight: .semibold)).padding(.horizontal, 5).padding(.vertical, 1)
            .background(Color(nsColor: t.metaBg), in: RoundedRectangle(cornerRadius: 3)).foregroundStyle(Color(nsColor: t.metaFg))
        }
        Spacer(minLength: 6)
        Text("+\(file.adds)").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(Color(nsColor: t.addSign))
        Text("−\(file.dels)").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(Color(nsColor: t.delSign))
        Button { copyPath() } label: { Image(systemName: "doc.on.doc").font(.system(size: 11)) }
          .buttonStyle(.plain).foregroundStyle(Color(nsColor: t.num)).help(L("Copy Path"))
      }
      .padding(.horizontal, 10).frame(height: 32)
      .background(Color(nsColor: t.header))
      .contentShape(Rectangle())
      .onTapGesture { collapsed.toggle() }
      .contextMenu { Button(L("Copy Path")) { copyPath() } }
      if !collapsed {
        Rectangle().fill(Color(nsColor: t.border)).frame(height: 1)
        if file.binary {
          Text(L("Binary file — no preview")).font(.system(size: 12)).foregroundStyle(Color(nsColor: t.num))
            .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color(nsColor: t.bg))
        } else {
          DiffCodeView(file: file, fileIndex: index, side: side, wrap: wrap, dark: dark, expanded: $expanded)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: t.border)))
  }

  func copyPath() {
    diffPasteboard.clearContents()
    diffPasteboard.setString(file.path, forType: .string)
  }
}
