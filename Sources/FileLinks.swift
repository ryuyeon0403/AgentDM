// 메시지 본문의 로컬 파일 경로(/Users/… + 확장자)를 링크로 — 누르면 .md 는 앱 안 뷰어, 그 밖은 기본 앱(없으면 Finder).
// 링크 감지는 메시지 글마다 한 번만(캐시) — 뷰 body 에서 매번 정규식을 돌리지 않는다(예전 레이아웃 반복 멈춤 교훈).
import SwiftUI
import AppKit
import WebKit

enum FileLinks {
  static let exts = "md|markdown|txt|sql|json|csv|tsv|png|jpg|jpeg|gif|webp|heic|pdf|log|patch|diff|html|swift|ts|tsx|js|jsx|py|sh|yml|yaml|xml|xlsx|docx|pptx"
  /// /Users/ 로 시작하고 공백 없이 이어지며 위 확장자로 끝나는 경로.
  static let re = try! NSRegularExpression(pattern: "(?<![\\w/])/Users/[^\\s\"'<>`|]+?\\.(?:\(exts))(?![A-Za-z0-9])", options: [.caseInsensitive])
  /// 웹 주소(http/https). 끝의 문장부호·닫는 괄호는 빼고.
  static let webRe = try! NSRegularExpression(pattern: "https?://[^\\s<>\"'`]+[^\\s<>\"'`.,;:!?)\\]}]", options: [.caseInsensitive])

  private static var cache: [String: AttributedString] = [:]
  private static var order: [String] = []

  /// 글 → (마크다운 인라인이면 해석 후) 파일 경로에 링크·밑줄. 같은 글은 캐시에서.
  static func attributed(_ s: String, markdown: Bool) -> AttributedString {
    let key = (markdown ? "m|" : "p|") + s
    if let a = cache[key] { return a }
    var a: AttributedString = markdown
      // '150~250 … 600~900' 처럼 범위 표시 ~ 가 짝지어 취소선이 되지 않게, 겹물결(~~)이 아닌 ~ 는 글자로.
      ? ((try? AttributedString(markdown: s.replacingOccurrences(of: "(?<!~)~(?!~)", with: "\\\\~", options: .regularExpression),
                                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s))
      : AttributedString(s)
    let plain = String(a.characters)
    if plain.contains("/Users/") {
      let ns = plain as NSString
      for m in re.matches(in: plain, range: NSRange(location: 0, length: ns.length)) {
        let path = ns.substring(with: m.range)
        guard let r = Range(m.range, in: a) else { continue }
        a[r].link = URL(fileURLWithPath: path)
        a[r].underlineStyle = .single
      }
    }
    if plain.contains("http") {
      let ns = plain as NSString
      for m in webRe.matches(in: plain, range: NSRange(location: 0, length: ns.length)) {
        guard let r = Range(m.range, in: a), a[r].link == nil, let u = URL(string: ns.substring(with: m.range)) else { continue }
        a[r].link = u
        a[r].underlineStyle = .single
      }
    }
    cache[key] = a; order.append(key)
    if order.count > 400 { cache.removeValue(forKey: order.removeFirst()) }
    return a
  }

  /// 링크 누름: 파일 URL 은 여기서, 그 밖(http 등)은 시스템에.
  static let action = OpenURLAction { url in
    guard url.isFileURL else { return .systemAction }
    open(url.path)
    return .handled
  }

  static func open(_ path: String) {
    guard FileManager.default.fileExists(atPath: path) else { App.shared.store.showNotice(L("File not found")); return }
    let url = URL(fileURLWithPath: path)
    let ext = url.pathExtension.lowercased()
    if ext == "md" || ext == "markdown" { MarkdownWindows.show(path); return }
    if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
  }
}

// ── Markdown 뷰어(WKWebView + 내장 변환, 네트워크·CDN 없음) ───────────────────
enum MarkdownWindows {
  static var open: [NSWindow] = []
  static let nav = MDNav()

  static func show(_ path: String) {
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? L("(This file can’t be read)")
    if let w = open.first(where: { $0.representedFilename == path }) {
      (w.contentView as? WKWebView)?.loadHTMLString(MD.html(text, title: (path as NSString).lastPathComponent), baseURL: URL(fileURLWithPath: (path as NSString).deletingLastPathComponent))
      w.makeKeyAndOrderFront(nil); return
    }
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 860),
                     styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    w.title = (path as NSString).lastPathComponent
    w.representedFilename = path
    w.isReleasedWhenClosed = false
    let cfg = WKWebViewConfiguration()
    cfg.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: .zero, configuration: cfg)
    web.navigationDelegate = nav
    web.setValue(false, forKey: "drawsBackground")
    w.contentView = web
    web.loadHTMLString(MD.html(text, title: w.title), baseURL: URL(fileURLWithPath: (path as NSString).deletingLastPathComponent))
    w.center()
    w.makeKeyAndOrderFront(nil)
    open.append(w)
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
      DispatchQueue.main.async { open.removeAll { $0 === w } }
    }
  }
}

/// 뷰어 안 링크: http(s) 는 브라우저, 파일 경로는 앱 규칙대로. 문서 자체 로드만 허용.
final class MDNav: NSObject, WKNavigationDelegate {
  func webView(_ webView: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard a.navigationType == .linkActivated, let u = a.request.url else { decisionHandler(.allow); return }
    decisionHandler(.cancel)
    if u.isFileURL { FileLinks.open(u.path) } else if u.scheme == "http" || u.scheme == "https" { NSWorkspace.shared.open(u) }
  }
}

/// 간단한 Markdown → HTML(제목·목록(중첩)·표·코드블록·인용·구분선·굵게·기울임·인라인 코드·링크·자동 링크).
enum MD {
  static func esc(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
  }

  static func sub(_ s: String, _ pattern: String, _ tmpl: String) -> String {
    guard let r = try? NSRegularExpression(pattern: pattern) else { return s }
    return r.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: tmpl)
  }

  static func inline(_ raw: String) -> String {
    // 인라인 코드는 먼저 빼 두었다가 마지막에 되돌린다(안의 * 등이 바뀌지 않게).
    var codes: [String] = []
    var s = ""
    var rest = Substring(raw)
    while let i = rest.firstIndex(of: "`"), let j = rest[rest.index(after: i)...].firstIndex(of: "`") {
      s += rest[..<i]
      codes.append(String(rest[rest.index(after: i)..<j]))
      s += "\u{1}\(codes.count - 1)\u{2}"
      rest = rest[rest.index(after: j)...]
    }
    s += rest
    s = esc(s)
    s = sub(s, "\\[([^\\]]+)\\]\\(([^)\\s]+)\\)", "<a href=\"$2\">$1</a>")
    s = sub(s, "(?<![\"=>])(https?://[^\\s<]+)", "<a href=\"$1\">$1</a>")
    s = sub(s, "(?<![\\w/\"=>])(/Users/[^\\s<\"'`|]+?\\.(?:\(FileLinks.exts)))(?![A-Za-z0-9])", "<a href=\"file://$1\">$1</a>")
    s = sub(s, "\\*\\*([^*]+)\\*\\*", "<strong>$1</strong>")
    s = sub(s, "(?<![*\\w])\\*([^*\\s][^*]*)\\*(?![*\\w])", "<em>$1</em>")
    s = sub(s, "~~([^~]+)~~", "<del>$1</del>")
    for (i, c) in codes.enumerated() { s = s.replacingOccurrences(of: "\u{1}\(i)\u{2}", with: "<code>\(esc(c))</code>") }
    return s
  }

  static func cells(_ line: String) -> [String] {
    var t = line.trimmingCharacters(in: .whitespaces)
    if t.hasPrefix("|") { t.removeFirst() }
    if t.hasSuffix("|") { t.removeLast() }
    return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
  }

  static func html(_ md: String, title: String) -> String {
    let lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    var out: [String] = [], para: [String] = []
    var listStack: [(tag: String, indent: Int)] = []
    func flushPara() { if !para.isEmpty { out.append("<p>" + para.map(inline).joined(separator: "<br>") + "</p>"); para = [] } }
    func closeLists(to indent: Int = -1) {
      while let l = listStack.last, l.indent > indent { out.append("</li></\(l.tag)>"); listStack.removeLast() }
    }
    var i = 0
    while i < lines.count {
      let line = lines[i]
      let t = line.trimmingCharacters(in: .whitespaces)
      // 코드 블록
      if t.hasPrefix("```") {
        flushPara(); closeLists()
        var code: [String] = []; i += 1
        while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(lines[i]); i += 1 }
        out.append("<pre><code>" + esc(code.joined(separator: "\n")) + "</code></pre>"); i += 1; continue
      }
      if t.isEmpty { flushPara(); closeLists(); i += 1; continue }
      // 표: | a | b | 다음 줄이 |---|
      if t.hasPrefix("|"), i + 1 < lines.count,
         lines[i + 1].trimmingCharacters(in: .whitespaces).range(of: "^\\|?\\s*:?-{2,}", options: .regularExpression) != nil {
        flushPara(); closeLists()
        var h = "<table><thead><tr>" + cells(t).map { "<th>\(inline($0))</th>" }.joined() + "</tr></thead><tbody>"
        i += 2
        while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
          h += "<tr>" + cells(lines[i]).map { "<td>\(inline($0))</td>" }.joined() + "</tr>"; i += 1
        }
        out.append(h + "</tbody></table>"); continue
      }
      // 제목
      if let m = t.range(of: "^#{1,6} ", options: .regularExpression) {
        flushPara(); closeLists()
        let n = t[m].filter { $0 == "#" }.count
        out.append("<h\(n)>\(inline(String(t[m.upperBound...])))</h\(n)>"); i += 1; continue
      }
      // 구분선
      if t.range(of: "^([-*_])\\1{2,}$", options: .regularExpression) != nil { flushPara(); closeLists(); out.append("<hr>"); i += 1; continue }
      // 인용
      if t.hasPrefix(">") {
        flushPara(); closeLists()
        var q: [String] = []
        while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
          q.append(inline(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))); i += 1
        }
        out.append("<blockquote>" + q.joined(separator: "<br>") + "</blockquote>"); continue
      }
      // 목록(들여쓰기로 중첩)
      if let m = line.range(of: "^(\\s*)([-*+]|\\d+[.)])\\s+", options: .regularExpression) {
        flushPara()
        let lead = line[m].prefix { $0 == " " || $0 == "\t" }.count
        let marker = line[m].trimmingCharacters(in: .whitespaces)
        let tag = marker.first?.isNumber == true ? "ol" : "ul"
        var item = String(line[m.upperBound...])
        if item.hasPrefix("[ ] ") { item = "☐ " + item.dropFirst(4) } else if item.hasPrefix("[x] ") || item.hasPrefix("[X] ") { item = "☑ " + item.dropFirst(4) }
        if let l = listStack.last, lead > l.indent {
          out.append("<\(tag)><li>"); listStack.append((tag, lead))
        } else {
          closeLists(to: lead)
          if let l = listStack.last, l.indent == lead { out.append("</li><li>") } else { out.append("<\(tag)><li>"); listStack.append((tag, lead)) }
        }
        out.append(inline(item)); i += 1; continue
      }
      // 목록 항목의 이어지는 줄
      if !listStack.isEmpty, line.hasPrefix(" ") { out.append("<br>" + inline(t)); i += 1; continue }
      closeLists()
      para.append(t); i += 1
    }
    flushPara(); closeLists()
    return """
    <!doctype html><html><head><meta charset="utf-8"><title>\(esc(title))</title><style>
    :root { color-scheme: light dark; --fg:#24292f; --sub:#57606a; --bg:#ffffff; --line:#d0d7de; --code:#f6f8fa; --link:#5b5fc7; }
    @media (prefers-color-scheme: dark) { :root { --fg:#e6edf3; --sub:#9da7b3; --bg:#1e1e1e; --line:#3d444d; --code:#2a2a2a; --link:#9a9cf0; } }
    html { background: var(--bg); }
    body { font: 14px/1.65 -apple-system, "Apple SD Gothic Neo", sans-serif; color: var(--fg); max-width: 920px; margin: 0 auto; padding: 24px 28px 48px; }
    h1,h2,h3,h4 { line-height: 1.3; margin: 1.4em 0 .6em; } h1 { font-size: 1.7em; border-bottom: 1px solid var(--line); padding-bottom: .3em; }
    h2 { font-size: 1.35em; border-bottom: 1px solid var(--line); padding-bottom: .25em; } h3 { font-size: 1.15em; }
    a { color: var(--link); } code { font: 12.5px ui-monospace, Menlo, monospace; background: var(--code); padding: .1em .35em; border-radius: 4px; }
    pre { background: var(--code); padding: 12px 14px; border-radius: 6px; overflow-x: auto; } pre code { padding: 0; background: none; }
    table { border-collapse: collapse; margin: 1em 0; display: block; overflow-x: auto; } th, td { border: 1px solid var(--line); padding: 6px 10px; text-align: left; vertical-align: top; }
    th { background: var(--code); } blockquote { margin: 1em 0; padding: 0 1em; color: var(--sub); border-left: 3px solid var(--line); }
    hr { border: 0; border-top: 1px solid var(--line); margin: 1.6em 0; } ul, ol { padding-left: 1.6em; } li { margin: .2em 0; }
    </style></head><body>
    \(out.joined(separator: "\n"))
    </body></html>
    """
  }
}
