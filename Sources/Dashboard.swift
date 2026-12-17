// Jira 대시보드: 데이터 모으기(Jira 읽기 전용 + git 배포 단계) · data/jira.json · 별도 창(WKWebView)
//
// 데이터 출처(둘 중 하나):
//   ① 봇: chat.sh dashboard refresh --file <json> — 봇이 Atlassian(MCP) 으로 읽어 채운 파일을 그대로 넣는다(권장).
//   ② 선택: 사용자가 직접 만든 ~/.config/jira-dash/config.json {JIRA_BASE_URL, JIRA_EMAIL, JIRA_API_TOKEN}
//      — 앱은 이 파일을 만들거나 고치지 않는다. 토큰은 메모리에서만 쓰고 어디에도 쓰거나 남기지 않는다.
// 웹 화면(index.html 등)은 앱 번들 Resources/dashboard 에서 <데이터 폴더>/dashboard/app 으로 복사해 연다(config.js 는 설정에서 만든다).
import Foundation
import AppKit
import WebKit

let DASH_DIR = ProcessInfo.processInfo.environment["AGENTDM_DASH_DIR"] ?? (DATA_DIR + "/dashboard")   // 시험 하네스만 바꾼다
var DASH_APP_DIR: String { DASH_DIR + "/app" }
var DASH_DATA_DIR: String { DASH_DIR + "/data" }
var DASH_DATA: String { DASH_DATA_DIR + "/jira.json" }
var DEPLOY_REPOS: [String] { Deploy.repos }
let DEPLOY_STAGES: [(String, String)] = [("develop", "origin/release/develop"), ("final", "origin/release/final"), ("master", "origin/master")]

enum Dash {
  struct Config { let base: String; let email: String; let token: String }

  /// 번들의 웹 화면을 데이터 폴더로 복사하고 config.js(봇 이름·호칭·Jira 사이트·프로젝트)와 avatar.png 를 쓴다.
  static func installApp() {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: DASH_APP_DIR + "/parts", withIntermediateDirectories: true)
    if let src = Bundle.main.resourcePath.map({ $0 + "/dashboard" }), fm.fileExists(atPath: src + "/index.html") {
      for f in ["index.html", "i18n.js", "dash.js", "parts/drawer.css", "parts/drawer.html", "parts/drawer.js"] {
        let dst = DASH_APP_DIR + "/" + f
        try? fm.removeItem(atPath: dst)
        try? fm.copyItem(atPath: src + "/" + f, toPath: dst)
      }
    }
    let c = AppConfig.shared
    let o: [String: Any] = ["botName": c.botName, "ownerName": c.ownerName, "jiraSite": c.jira.site, "projects": c.jira.projectKeys,
                            "lang": AppLanguage.current, "locale": Locale.current.identifier(.bcp47), "strings": dashboardStrings()]
    if let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]), let s = String(data: d, encoding: .utf8) {
      try? "window.AGENTDM = \(s);\n".write(toFile: DASH_APP_DIR + "/config.js", atomically: true, encoding: .utf8)
    }
    try? fm.removeItem(atPath: DASH_APP_DIR + "/avatar.png")
    if fm.fileExists(atPath: BotHome.avatarPath) { try? fm.copyItem(atPath: BotHome.avatarPath, toPath: DASH_APP_DIR + "/avatar.png") }
  }

  /// 웹 화면 번역(영어 원문 → 지금 언어). <언어>.lproj/Dashboard.strings — 영어면 비어 있다.
  static func dashboardStrings() -> [String: String] {
    guard let p = Bundle.main.path(forResource: "Dashboard", ofType: "strings", inDirectory: nil, forLocalization: AppLanguage.current) else { return [:] }
    return NSDictionary(contentsOfFile: p) as? [String: String] ?? [:]
  }

  /// 읽기만: 사용자가 직접 만든 파일. 값은 로그·파일에 남기지 않는다.
  static func config() -> Config? {
    let p = NSHomeDirectory() + "/.config/jira-dash/config.json"
    guard let d = FileManager.default.contents(atPath: p),
          let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
          let base = o["JIRA_BASE_URL"] as? String, let email = o["JIRA_EMAIL"] as? String, let token = o["JIRA_API_TOKEN"] as? String,
          !base.isEmpty, !email.isEmpty, !token.isEmpty else { return nil }
    return Config(base: base.hasSuffix("/") ? String(base.dropLast()) : base, email: email, token: token)
  }

  // ── 상태 매핑 ──
  static func bucket(name: String, category: String) -> String {
    let n = name.lowercased()
    if ["취소", "cancelled", "canceled", "won't do", "중복"].contains(n) { return "cancelled" }   // 목록에서 뺀다
    if n.contains("리뷰") || n.contains("review") { return "review" }
    if ["반영완료", "완료", "개발완료", "done", "closed", "resolved"].contains(n) || category == "done" { return "done" }
    if category == "new" || ["할 일", "할일", "to do", "todo", "backlog", "open"].contains(n) { return "todo" }
    return "progress"
  }

  // ── ADF(Atlassian 문서) → 글 ──
  static func adfText(_ node: Any?) -> String {
    guard let o = node as? [String: Any] else { return (node as? String) ?? "" }
    let kids = (o["content"] as? [Any] ?? []).map(adfText)
    switch o["type"] as? String ?? "" {
    case "text": return o["text"] as? String ?? ""
    case "hardBreak": return "\n"
    case "mention": return (o["attrs"] as? [String: Any])?["text"] as? String ?? "@"
    case "paragraph", "heading", "listItem", "codeBlock", "blockquote": return kids.joined() + "\n"
    case "inlineCard": return ((o["attrs"] as? [String: Any])?["url"] as? String) ?? ""
    case "media", "mediaSingle", "mediaGroup", "mediaInline": return ""
    default: return kids.joined()
    }
  }

  /// 제어 문자(Jira 이름에 섞인 U+0008 등)를 지운다 — 화면에 □ 로 보이지 않게
  static func clean(_ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.filter { !(CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t") && $0 != "\u{FFFD}" }))
  }

  static func squash(_ s: String, _ n: Int) -> String {
    let one = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    return one.count > n ? String(one.prefix(n)) + "…" : one
  }

  /// 설명에서 AS-IS / TO-BE 부분을 찾는다(없으면 앞부분 요약).
  static func asIsToBe(_ text: String) -> (String, String?) {
    let lower = text.lowercased()
    if let a = lower.range(of: "as-is") ?? lower.range(of: "as is") ?? lower.range(of: "현재"),
       let b = lower.range(of: "to-be") ?? lower.range(of: "to be") ?? lower.range(of: "개선"), a.upperBound <= b.lowerBound {
      let asTxt = String(text[text.index(text.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: a.upperBound))..<text.index(text.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: b.lowerBound))])
      let toTxt = String(text[text.index(text.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: b.upperBound))...])
      let clean = { (s: String) in squash(s.trimmingCharacters(in: CharacterSet(charactersIn: " :：-\n#*")), 100_000) }
      if !clean(asTxt).isEmpty { return (clean(asTxt), clean(toTxt).isEmpty ? nil : clean(toTxt)) }
    }
    return (squash(text, 100_000), nil)
  }

  static let isoOut: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
  static func jiraDate(_ s: String?) -> String {
    // Jira: 2026-11-23T10:12:33.123+0900
    guard let s else { return "" }
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
    return f.date(from: s).map { isoOut.string(from: $0) } ?? s
  }

  /// 내게 배정된 일감(미완료 전체 + 최근 30일 갱신). 실패하면 throw.
  static func fetchIssues() throws -> (site: String, issues: [[String: Any]]) {
    guard let c = config() else { throw NSError(domain: "dash", code: 1, userInfo: [NSLocalizedDescriptionKey: L("Jira isn’t set up (~/.config/jira-dash/config.json is missing)")]) }
    let auth = "Basic " + Data("\(c.email):\(c.token)".utf8).base64EncodedString()
    // 끝난 상태 이름이 Done 분류가 아닌 곳(완료·취소 등)이 있어, 그 이름들은 최근 90일만(반영완료 기간 보기 30/60/90)
    let closed = "\"완료\", \"반영완료\", \"개발완료\", \"취소\""
    let jqls = ["assignee = currentUser() AND ((statusCategory != Done AND status NOT IN (\(closed))) OR updated >= -90d) ORDER BY updated DESC",
                "assignee = currentUser() AND (statusCategory != Done OR updated >= -90d) ORDER BY updated DESC"]   // 상태 이름이 없으면 기본 JQL
    var lastErr: Error?
    for jql in jqls {
      do { return (c.base, try search(c, auth: auth, jql: jql)) } catch { lastErr = error; if (error as NSError).code != 400 { break } }
    }
    throw lastErr!
  }

  static func search(_ c: Config, auth: String, jql: String) throws -> [[String: Any]] {
    var out: [[String: Any]] = [], next: String? = nil
    repeat {
      guard var comp = URLComponents(string: c.base + "/rest/api/3/search/jql"), comp.url != nil else {
        throw NSError(domain: "dash", code: -2, userInfo: [NSLocalizedDescriptionKey: L("The Jira URL looks wrong (check JIRA_BASE_URL)")])
      }
      comp.queryItems = [URLQueryItem(name: "jql", value: jql),
                         URLQueryItem(name: "fields", value: "summary,status,priority,created,updated,reporter,description,comment,attachment,resolutiondate"),
                         URLQueryItem(name: "maxResults", value: "100")] + (next.map { [URLQueryItem(name: "nextPageToken", value: $0)] } ?? [])
      guard let finalURL = comp.url else {
        throw NSError(domain: "dash", code: -2, userInfo: [NSLocalizedDescriptionKey: L("The Jira URL looks wrong (check JIRA_BASE_URL)")])
      }
      var req = URLRequest(url: finalURL, timeoutInterval: 20)
      req.httpMethod = "GET"
      req.setValue(auth, forHTTPHeaderField: "Authorization"); req.setValue("application/json", forHTTPHeaderField: "Accept")
      let (data, resp) = try syncFetch(req)
      let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
      guard code == 200, let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
        throw NSError(domain: "dash", code: code, userInfo: [NSLocalizedDescriptionKey: L("Jira returned \(code)")])
      }
      for i in o["issues"] as? [[String: Any]] ?? [] {
        let f = i["fields"] as? [String: Any] ?? [:], key = i["key"] as? String ?? ""
        let st = f["status"] as? [String: Any] ?? [:], stName = st["name"] as? String ?? ""
        let cat = (st["statusCategory"] as? [String: Any])?["key"] as? String ?? ""
        if bucket(name: stName, category: cat) == "cancelled" { continue }
        let desc = adfText(f["description"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let (asTxt, toTxt) = asIsToBe(desc)
        let comments = ((f["comment"] as? [String: Any])?["comments"] as? [[String: Any]] ?? []).suffix(2).map { cm -> [String: Any] in
          ["who": clean((cm["author"] as? [String: Any])?["displayName"] as? String ?? ""), "when": String(jiraDate(cm["created"] as? String).prefix(10)),
           "text": clean(adfText(cm["body"]).trimmingCharacters(in: .whitespacesAndNewlines))]
        }
        // 첨부 썸네일은 인증이 필요해 이름만
        // 첨부: 메타만(이미지는 Drawer 를 열 때 앱이 받아 로컬 경로로 넘긴다 — 토큰은 웹뷰로 가지 않는다)
        let atts = (f["attachment"] as? [[String: Any]] ?? []).prefix(20).map { a -> [String: Any] in
          ["id": a["id"] as? String ?? "", "name": clean(a["filename"] as? String ?? ""), "mime": a["mimeType"] as? String ?? "", "size": a["size"] as? Int ?? 0] }
        var item: [String: Any] = [
          "key": key, "title": clean(f["summary"] as? String ?? ""), "status": bucket(name: stName, category: cat), "statusName": stName,
          "prio": (f["priority"] as? [String: Any])?["name"] as? String ?? "", "created": jiraDate(f["created"] as? String),
          "updated": jiraDate(f["updated"] as? String), "doneAt": jiraDate((f["resolutiondate"] as? String) ?? (f["updated"] as? String)), "reporter": clean((f["reporter"] as? [String: Any])?["displayName"] as? String ?? ""),
          "desc": clean(desc), "as": clean(asTxt), "comments": Array(comments), "attachments": Array(atts), "url": c.base + "/browse/" + key]
        if let toTxt { item["to"] = clean(toTxt) }
        out.append(item)
      }
      next = (o["isLast"] as? Bool ?? true) ? nil : o["nextPageToken"] as? String
    } while next != nil && out.count < 500
    return out
  }

  static func syncFetch(_ req: URLRequest) throws -> (Data, URLResponse?) {
    var result: (Data?, URLResponse?, Error?) = (nil, nil, nil)
    let sem = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { d, r, e in result = (d, r, e); sem.signal() }.resume()
    if sem.wait(timeout: .now() + 25) == .timedOut { throw NSError(domain: "dash", code: -1, userInfo: [NSLocalizedDescriptionKey: L("Jira took too long to respond")]) }
    if let e = result.2 { throw e }
    return (result.0 ?? Data(), result.1)
  }

  // ── 배포 단계: 커밋 메시지에 키가 있는지(읽기 전용). fetch 는 10분에 1번, 결과는 5분 캐시 ──
  static func git(_ repo: String, _ args: [String], timeout: TimeInterval = 60) -> String {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["-C", repo] + args
    p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", "HOME": NSHomeDirectory(), "GIT_TERMINAL_PROMPT": "0"]
    let o = Pipe(); p.standardOutput = o; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); killer.cancel()
    return String(data: d, encoding: .utf8) ?? ""
  }

  static func deployStages(keys: [String]) -> (perKey: [String: String], counts: [String: Int]) {
    let cacheP = DASH_DATA_DIR + "/deploy-cache.json", fetchP = DASH_DATA_DIR + "/.last-fetch"
    let now = Date().timeIntervalSince1970
    if let d = FileManager.default.contents(atPath: cacheP), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
       let at = o["at"] as? Double, now - at < 300, let pk = o["perKey"] as? [String: String], Set(keys).isSubset(of: Set(o["keys"] as? [String] ?? [])) {
      return (pk, counts(pk))
    }
    let lastFetch = (try? String(contentsOfFile: fetchP, encoding: .utf8)).flatMap(Double.init) ?? 0
    if now - lastFetch > 600 {
      for r in DEPLOY_REPOS where FileManager.default.fileExists(atPath: r + "/.git") {
        _ = git(r, ["fetch", "--quiet", "origin", "release/develop", "release/final", "master"], timeout: 60)
      }
      try? String(now).write(toFile: fetchP, atomically: true, encoding: .utf8)
    }
    // 브랜치마다 최근 커밋 제목을 한 번에 읽어 키를 찾는다(--grep 을 키마다 부르는 대신)
    var text: [String: String] = [:]
    for (stage, ref) in DEPLOY_STAGES {
      text[stage] = DEPLOY_REPOS.filter { FileManager.default.fileExists(atPath: $0 + "/.git") }
        .map { git($0, ["log", ref, "--since=120.days", "--format=%s%n%b"]) }.joined(separator: "\n")
    }
    var pk: [String: String] = [:]
    for k in keys {
      let re = try! NSRegularExpression(pattern: "(?<![A-Z0-9-])" + NSRegularExpression.escapedPattern(for: k) + "(?![0-9])")
      for (stage, _) in DEPLOY_STAGES.reversed() {   // 가장 멀리 간 단계
        let s = text[stage] ?? ""
        if re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { pk[k] = stage; break }
      }
    }
    if let d = try? JSONSerialization.data(withJSONObject: ["at": now, "keys": keys, "perKey": pk]) { try? d.write(to: URL(fileURLWithPath: cacheP), options: .atomic) }
    return (pk, counts(pk))
  }
  static func counts(_ pk: [String: String]) -> [String: Int] {
    // 숫자 = 그 단계까지 간 티켓 수(master 는 final·develop 에도 센다)
    let order = ["develop": 0, "final": 1, "master": 2]
    var c = ["develop": 0, "final": 0, "master": 0]
    for (_, st) in pk { guard let so = order[st] else { continue }; for (s, o) in order where o <= so { c[s, default: 0] += 1 } }
    return c
  }

  static func previous() -> [String: Any]? {
    guard let d = FileManager.default.contents(atPath: DASH_DATA) else { return nil }
    return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
  }

  static func write(_ o: [String: Any]) {
    try? FileManager.default.createDirectory(atPath: DASH_DATA_DIR, withIntermediateDirectories: true)
    if let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) { try? d.write(to: URL(fileURLWithPath: DASH_DATA), options: .atomic) }
  }

  // ── 첨부 이미지 캐시: data/attachments/<KEY>/<id>-thumb.<ext> · <id>.<ext> ──
  static let MAX_IMAGE = 10 * 1024 * 1024, MAX_PER_ISSUE = 10
  static var attachDir: String { DASH_DATA_DIR + "/attachments" }
  static func ext(_ mime: String, _ name: String) -> String {
    let e = (name as NSString).pathExtension.lowercased()
    if ["png", "jpg", "jpeg", "gif", "webp", "heic", "bmp"].contains(e) { return e }
    return ["image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp"][mime] ?? "png"
  }
  /// 한 장 받기(같은 인증, 메모리에서만). 실패·10MB 초과면 nil. 반환은 data/ 기준 상대 경로.
  static var imageDelay: TimeInterval = 0   // 시험 하네스용
  static func fetchImage(key: String, id: String, mime: String, name: String, full: Bool) -> String? {
    if full && imageDelay > 0 { Thread.sleep(forTimeInterval: imageDelay) }
    guard validKey(key), id.allSatisfy(\.isNumber), let c = config() else { return nil }
    let dir = attachDir + "/" + key
    let file = "\(id)\(full ? "" : "-thumb").\(full ? ext(mime, name) : "png")"
    let path = dir + "/" + file
    if FileManager.default.fileExists(atPath: path) { return "attachments/\(key)/\(file)" }
    guard let url = URL(string: c.base + "/rest/api/3/attachment/\(full ? "content" : "thumbnail")/\(id)") else { return nil }
    var req = URLRequest(url: url, timeoutInterval: 20)
    req.setValue("Basic " + Data("\(c.email):\(c.token)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
    guard let (data, resp) = try? syncFetch(req), (resp as? HTTPURLResponse)?.statusCode == 200, data.count > 0, data.count <= MAX_IMAGE,
          NSImage(data: data) != nil else { return nil }
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    guard (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil else { return nil }
    return "attachments/\(key)/\(file)"
  }
  /// 한 티켓의 이미지 첨부 썸네일(최대 10장). 썸네일이 안 되면 원본(10MB 이하)으로.
  static func thumbnails(key: String, atts: [[String: Any]]) -> [[String: Any]] {
    atts.filter { ($0["mime"] as? String ?? "").hasPrefix("image/") }.prefix(MAX_PER_ISSUE).map { a in
      let id = a["id"] as? String ?? "", mime = a["mime"] as? String ?? "", name = a["name"] as? String ?? "", size = a["size"] as? Int ?? 0
      var o: [String: Any] = ["id": id, "name": name, "mime": mime]
      if let t = fetchImage(key: key, id: id, mime: mime, name: name, full: false) ?? (size <= MAX_IMAGE ? fetchImage(key: key, id: id, mime: mime, name: name, full: true) : nil) { o["thumb"] = t }
      return o
    }
  }
  // ── Drawer 본문: Jira 화면처럼(renderedFields HTML) · 살균 · 인라인 이미지를 로컬 캐시로 ──
  static let attRE = try! NSRegularExpression(pattern: #"/(?:rest/api/\d/attachment/(?:content|thumbnail)|secure/(?:attachment|thumbnail))/(\d+)"#)
  /// 스크립트·이벤트 핸들러·iframe 등 제거, Jira 첨부 이미지는 data-att="id" 로(src 없음 — 앱이 로컬 경로를 넣는다), 그 밖의 이미지는 막는다
  static func sanitize(_ html: String) -> (html: String, ids: [String]) {
    var h = html
    let opts: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]
    func sub(_ p: String, _ t: String) { h = (try! NSRegularExpression(pattern: p, options: opts)).stringByReplacingMatches(in: h, range: NSRange(h.startIndex..., in: h), withTemplate: t) }
    sub(#"<(script|style|iframe|object|embed|form|frame|frameset|meta|link|base|svg|math)\b[^>]*>.*?</\1\s*>"#, "")
    sub(#"<(script|style|iframe|object|embed|form|frame|frameset|meta|link|base|svg|math|input|button|textarea|select)\b[^>]*/?>"#, "")
    sub(#"\s(on[a-z]+|formaction|srcset|xlink:href)\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)"#, "")
    sub(#"(href|src)\s*=\s*(["']?)\s*(javascript|vbscript|data):[^"'\s>]*\2"#, "$1=\"#\"")
    // 이미지: 첨부면 data-att, 아니면 src 제거
    var ids: [String] = []
    let imgRE = try! NSRegularExpression(pattern: #"<img\b([^>]*?)\bsrc\s*=\s*("([^"]*)"|'([^']*)')([^>]*)>"#, options: opts)
    let ns = h as NSString
    var out = "", last = 0
    for m in imgRE.matches(in: h, range: NSRange(location: 0, length: ns.length)) {
      out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
      let src = m.range(at: 3).location != NSNotFound ? ns.substring(with: m.range(at: 3)) : ns.substring(with: m.range(at: 4))
      let pre = ns.substring(with: m.range(at: 1)), post = ns.substring(with: m.range(at: 5))
      if let a = attRE.firstMatch(in: src, range: NSRange(src.startIndex..., in: src)), let r = Range(a.range(at: 1), in: src) {
        let id = String(src[r]); ids.append(id)
        out += "<img data-att=\"\(id)\"\(pre)\(post)>"
      } else { out += L("<span class=\"img-blocked\">[External image]</span>") }
      last = m.range.location + m.range.length
    }
    out += ns.substring(from: last)
    // 링크는 새 창(앱이 기본 브라우저로 연다)
    h = out
    sub(#"<a\b"#, "<a target=\"_blank\" rel=\"noopener\"")
    return (h, ids)
  }

  /// 이미지 크기(가로·세로) — 스켈레톤 비율용. 썸네일로 잰다(작아서 빠름).
  static func imageSize(_ rel: String) -> (Int, Int)? {
    guard let i = NSImage(contentsOfFile: DASH_DATA_DIR + "/" + rel), let r = i.representations.first, r.pixelsWide > 0 else { return nil }
    return (r.pixelsWide, r.pixelsHigh)
  }

  /// Drawer 열 때: 본문·댓글 HTML(살균), 이미지 첨부 목록과 비율. 읽기만.
  static func detail(key: String) throws -> [String: Any] {
    guard validKey(key) else { throw JiraWrite.Failure(message: L("Invalid issue key")) }
    let r = try JiraWrite.call("GET", "/rest/api/3/issue/\(JiraWrite.enc(key))", query: [URLQueryItem(name: "fields", value: "description,attachment,comment"), URLQueryItem(name: "expand", value: "renderedFields")]) as? [String: Any] ?? [:]
    let rf = r["renderedFields"] as? [String: Any] ?? [:], f = r["fields"] as? [String: Any] ?? [:]
    let desc = sanitize(rf["description"] as? String ?? "")
    let raw = (f["comment"] as? [String: Any])?["comments"] as? [[String: Any]] ?? []
    let rendered = (rf["comment"] as? [String: Any])?["comments"] as? [[String: Any]] ?? []
    var used = Set(desc.ids)
    let comments: [[String: Any]] = rendered.enumerated().map { i, c in
      let s = sanitize(c["body"] as? String ?? ""); used.formUnion(s.ids)
      let a = (raw.indices.contains(i) ? raw[i]["author"] : c["author"]) as? [String: Any]
      return ["id": c["id"] as? String ?? "", "who": clean(a?["displayName"] as? String ?? ""), "when": String(jiraDate(c["created"] as? String).prefix(10)), "html": s.html]
    }
    let atts = (f["attachment"] as? [[String: Any]] ?? []).map { a -> [String: Any] in
      let id = a["id"] as? String ?? "", mime = a["mimeType"] as? String ?? "", name = clean(a["filename"] as? String ?? "")
      var o: [String: Any] = ["id": id, "name": name, "mime": mime, "size": a["size"] as? Int ?? 0, "inline": used.contains(id)]
      if mime.hasPrefix("image/"), let t = fetchImage(key: key, id: id, mime: mime, name: name, full: false), let (w, h) = imageSize(t) { o["w"] = w; o["h"] = h }
      return o
    }
    return ["key": key, "desc": desc.html, "comments": comments, "attachments": atts]
  }

  /// 30일 넘은 캐시 파일 지우기
  static func pruneAttachments() {
    let fm = FileManager.default, old = Date().addingTimeInterval(-30 * 86400)
    guard let e = fm.enumerator(atPath: attachDir) else { return }
    for case let rel as String in e {
      let p = attachDir + "/" + rel
      if let a = try? fm.attributesOfItem(atPath: p), a[.type] as? FileAttributeType == .typeRegular, (a[.modificationDate] as? Date ?? .distantFuture) < old { try? fm.removeItem(atPath: p) }
    }
  }

  /// Jira + git → data/jira.json. 실패하면 이전 데이터에 error 만 붙인다. (백그라운드에서 부를 것)
  @discardableResult
  static func refresh() -> [String: Any] {
    do {
      let (site, issues) = try fetchIssues()
      let keys = issues.map { $0["key"] as? String ?? "" }
      let dep = deployStages(keys: keys)
      let withDeploy = issues.map { i -> [String: Any] in var i = i; if let st = dep.perKey[i["key"] as? String ?? ""] { i["deploy"] = st }; return i }
      // 배포 흐름 숫자는 화면에 보이는 일감(미완료 + 최근 7일 반영완료) 기준
      let weekAgo = Date().addingTimeInterval(-7 * 86400)
      let shown = Set(withDeploy.filter { i in i["status"] as? String != "done" || (isoOut.date(from: i["updated"] as? String ?? "") ?? .distantPast) > weekAgo }.map { $0["key"] as? String ?? "" })
      let o: [String: Any] = ["updatedAt": isoOut.string(from: Date()), "source": "jira", "site": site, "issues": withDeploy, "deploy": counts(dep.perKey.filter { shown.contains($0.key) })]
      write(o); log("dash refresh ok issues=\(issues.count)")
      pruneAttachments()
      return o
    } catch {
      var o = previous() ?? ["issues": [] as [Any]]
      o["error"] = error.localizedDescription
      write(o); log("dash refresh fail \(error.localizedDescription)")
      return o
    }
  }

  /// 대시보드 [채팅 열기]: 대화가 없으면 chat.sh new 처럼 만든다(봇 요청 없이), 정리된 것은 되돌린다.
  static func ensureChat(key: String, title: String, url: String) {
    guard validKey(key), !Chats.exists(Chats.jsonl(key)) else { return }
    if Chats.isArchived(key) { Chats.unarchive(key); return }
    Chats.writeMeta(key, title: title, summary: "", url: url)
    Chats.append(key, from: "system", text: [L("Jira issue \(key)"), title, url].filter { !$0.isEmpty }.joined(separator: "\n"))
  }

  /// chat.sh dashboard refresh --file <json>: 스키마 확인 후 그대로 넣는다.
  static func importFile(_ path: String) -> String? {
    guard let d = FileManager.default.contents(atPath: path), var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return L("Couldn’t read the JSON") }
    guard let issues = o["issues"] as? [[String: Any]] else { return L("There’s no issues array") }
    let ok = ["todo", "progress", "review", "done"]
    for (n, i) in issues.enumerated() {
      guard i["key"] is String, i["title"] is String, let s = i["status"] as? String, ok.contains(s), i["created"] is String, i["updated"] is String else {
        return L("issues[\(n)] needs key, title, status (todo|progress|review|done), created and updated")
      }
    }
    o["source"] = "file"; if o["updatedAt"] == nil { o["updatedAt"] = isoOut.string(from: Date()) }
    if o["deploy"] == nil { o["deploy"] = counts(Dictionary(uniqueKeysWithValues: issues.compactMap { i in (i["deploy"] as? String).map { (i["key"] as! String, $0) } })) }
    write(o)
    return nil
  }
}

// ── Jira 쓰기(오너가 Drawer 버튼을 눌렀을 때만): 상태 전환 · 댓글 달기/되돌리기 · 멘션 검색 ──
// 같은 설정(메모리)의 인증을 쓰고, 토큰은 웹뷰·로그로 넘기지 않는다. 로그엔 '상태 변경 KEY A→B' · '댓글 KEY id' 정도만.
enum JiraWrite {
  /// 시험 하네스가 바꿔 끼운다(실제 Jira 에 쓰지 않도록)
  static var transport: (URLRequest) throws -> (Data, URLResponse?) = { try Dash.syncFetch($0) }

  struct Failure: Error { let message: String }

  static func jiraError(_ d: Data) -> String? {
    guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
    let msgs = (o["errorMessages"] as? [String] ?? []) + ((o["errors"] as? [String: Any] ?? [:]).map { "\($0.key): \($0.value)" })
    return msgs.isEmpty ? nil : msgs.joined(separator: " · ")
  }

  static func call(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Any? = nil) throws -> Any? {
    guard let c = Dash.config() else { throw Failure(message: L("Jira isn’t set up (~/.config/jira-dash/config.json is missing)")) }
    guard var comp = URLComponents(string: c.base + path) else { throw Failure(message: L("The Jira URL looks wrong (check JIRA_BASE_URL)")) }
    if !query.isEmpty { comp.queryItems = query }
    guard let url = comp.url else { throw Failure(message: L("The Jira URL looks wrong (check JIRA_BASE_URL)")) }
    var r = URLRequest(url: url, timeoutInterval: 20)
    r.httpMethod = method
    r.setValue("Basic " + Data("\(c.email):\(c.token)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    if let body {
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (d, resp) = try transport(r)
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(code) else { throw Failure(message: jiraError(d) ?? L("Jira returned \(code)")) }
    return d.isEmpty ? nil : try? JSONSerialization.jsonObject(with: d)
  }

  static func enc(_ key: String) -> String { key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key }

  /// Drawer 의 요청 하나를 처리한다. 반환: 웹뷰로 보낼 결과(JSON 가능 값)
  static func handle(_ o: [String: Any]) throws -> Any {
    guard let key = o["key"] as? String, validKey(key) else { throw Failure(message: L("Invalid issue key")) }
    let digits = { (v: Any?) -> String? in (v as? String).flatMap { $0.allSatisfy(\.isNumber) && !$0.isEmpty ? $0 : nil } }
    switch o["op"] as? String {
    case "transitions":   // 지금 가능한 전환(필수 입력이 있는 전환은 '지원 안 함' 표시용으로 표시)
      let r = try call("GET", "/rest/api/3/issue/\(enc(key))/transitions", query: [URLQueryItem(name: "expand", value: "transitions.fields")]) as? [String: Any] ?? [:]
      let list = r["transitions"] as? [[String: Any]] ?? []
      log("status menu \(key) transitions=\(list.count)")
      return list.map { t -> [String: Any] in
        let to = t["to"] as? [String: Any] ?? [:], toName = to["name"] as? String ?? ""
        let cat = (to["statusCategory"] as? [String: Any])?["key"] as? String ?? ""
        let required = (t["fields"] as? [String: Any] ?? [:]).compactMap { (k, v) -> String? in
          guard let f = v as? [String: Any], f["required"] as? Bool == true, f["hasDefaultValue"] as? Bool != true else { return nil }
          return f["name"] as? String ?? k }
        return ["id": t["id"] as? String ?? "", "name": t["name"] as? String ?? "", "to": toName, "bucket": Dash.bucket(name: toName, category: cat),
                "required": required, "hasScreen": t["hasScreen"] as? Bool ?? false]
      }
    case "transition":
      guard let id = digits(o["id"]) else { throw Failure(message: L("Invalid transition")) }
      _ = try call("POST", "/rest/api/3/issue/\(enc(key))/transitions", body: ["transition": ["id": id]])
      let toName = o["to"] as? String ?? ""
      log("status change \(key) \(o["from"] as? String ?? "?")→\(toName)")
      return ["statusName": toName, "bucket": Dash.bucket(name: toName, category: o["toCat"] as? String ?? "")]
    case "comment":
      guard let adf = o["adf"] as? [String: Any], adf["type"] as? String == "doc", adf["version"] as? Int == 1, adf["content"] is [Any] else { throw Failure(message: L("The comment is malformed")) }
      let r = try call("POST", "/rest/api/3/issue/\(enc(key))/comment", body: ["body": adf]) as? [String: Any] ?? [:]
      let id = r["id"] as? String ?? ""
      log("comment \(key) \(id)")
      return ["id": id, "who": Dash.clean((r["author"] as? [String: Any])?["displayName"] as? String ?? ""), "when": String(Dash.jiraDate(r["created"] as? String).prefix(10))]
    case "deleteComment":
      guard let id = digits(o["id"]) else { throw Failure(message: L("Invalid comment")) }
      _ = try call("DELETE", "/rest/api/3/issue/\(enc(key))/comment/\(id)")
      log("comment deleted \(key) \(id)")
      return ["id": id]
    case "detail":  // 읽기만
      return try Dash.detail(key: key)
    case "image":   // 원본(10MB 넘거나 실패하면 썸네일) — 로컬 상대 경로만 돌려준다
      guard let id = digits(o["id"]) else { throw Failure(message: L("Invalid attachment")) }
      let mime = o["mime"] as? String ?? "", name = o["name"] as? String ?? "", size = o["size"] as? Int ?? 0
      let p = (size <= Dash.MAX_IMAGE ? Dash.fetchImage(key: key, id: id, mime: mime, name: name, full: true) : nil)
        ?? Dash.fetchImage(key: key, id: id, mime: mime, name: name, full: false)
      guard let p else { throw Failure(message: L("Couldn’t download the image")) }
      return ["id": id, "path": p]
    case "users":   // @멘션 자동완성
      let q = String((o["q"] as? String ?? "").prefix(40))
      let r = try call("GET", "/rest/api/3/user/assignable/search", query: [URLQueryItem(name: "issueKey", value: key), URLQueryItem(name: "query", value: q), URLQueryItem(name: "maxResults", value: "8")]) as? [[String: Any]] ?? []
      return r.compactMap { u in (u["accountId"] as? String).map { ["id": $0, "name": Dash.clean(u["displayName"] as? String ?? "")] } }
    default: throw Failure(message: L("Unknown request"))
    }
  }
}

// ── 대시보드 창 ───────────────────────────────────────────────────────────
final class DashboardWindow: NSObject, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
  static let shared = DashboardWindow()
  static var foreground = true
  static var offline = false   // 시험 하네스: Jira 에서 다시 받지 않고 저장된 jira.json 만(파일도 쓰지 않음), 첨부도 받지 않음
  var window: NSWindow?
  var web: WKWebView?
  var timer: Timer?
  var refreshing = false
  var isVisible: Bool { window?.isVisible ?? false }

  func show() {
    Dash.installApp()
    if window == nil {
      let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
      w.title = L("Jira Dashboard"); w.isReleasedWhenClosed = false; w.minSize = NSSize(width: 900, height: 600)
      w.appearance = NSAppearance(named: .darkAqua); w.backgroundColor = NSColor(srgbRed: 11 / 255, green: 13 / 255, blue: 16 / 255, alpha: 1)
      w.center(); w.setFrameAutosaveName("AgentDMDashboard"); w.delegate = self
      window = w
      NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in
        guard let self, let w = self.window else { return }
        self.web?.evaluateJavaScript("window.dashPause && window.dashPause(\(!w.occlusionState.contains(.visible)))")   // 가려지면 쉬기
      }
    }
    if web == nil {
      let cfg = WKWebViewConfiguration()
      // file:// 에서 ES 모듈(three.js)·폰트·jira.json 을 읽도록(앱 폴더 안 파일만 — allowingReadAccessTo 로 범위 제한)
      cfg.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
      cfg.setValue(true, forKey: "allowUniversalAccessFromFileURLs")
      cfg.userContentController.add(self, name: "dash")
      // 첫 그림부터 데이터가 보이게: 저장된 jira.json 을 미리 넣는다
      if let prev = Dash.previous(), let d = try? JSONSerialization.data(withJSONObject: prev), let s = String(data: d, encoding: .utf8) {
        cfg.userContentController.addUserScript(WKUserScript(source: "window.__initialData = \(s);", injectionTime: .atDocumentStart, forMainFrameOnly: true))
      }
      // 창을 닫으면 windowWillClose 가 웹뷰(=contentView)를 떼어 내 contentView 가 nil 이 된다.
      // 다시 열 때(⌘D) 강제 언랩하면 죽었다 — 창 크기에서 프레임을 잡는다.
      let frame = window?.contentView?.bounds ?? window.map { NSRect(origin: .zero, size: $0.contentLayoutRect.size) } ?? NSRect(x: 0, y: 0, width: 1280, height: 860)
      let v = WKWebView(frame: frame, configuration: cfg)
      v.autoresizingMask = [.width, .height]; v.navigationDelegate = self; v.uiDelegate = self
      v.setValue(false, forKey: "drawsBackground")
      window?.contentView = v; web = v
      let index = URL(fileURLWithPath: DASH_APP_DIR + "/index.html")
      // 어떤 파일 판으로 열렸는지 로그에(고친 JS 가 실제로 실렸는지 확인용)
      let fmt = DateFormatter(); fmt.dateFormat = "MM-dd HH:mm:ss"
      let stamp = ["index.html", "dash.js", "parts/drawer.js"].map { f -> String in
        let d = (try? FileManager.default.attributesOfItem(atPath: DASH_APP_DIR + "/" + f))?[.modificationDate] as? Date
        return "\(f)=\(d.map { fmt.string(from: $0) } ?? "?")" }.joined(separator: " ")
      log("dash load \(stamp)")
      // 웹킷 캐시(메모리·디스크)를 비우고 연다 — 같은 프로세스에서 예전 dash.js·drawer.js 가 다시 쓰이지 않게
      WKWebsiteDataStore.default().removeData(ofTypes: [WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeDiskCache], modifiedSince: .distantPast) { [weak v] in
        v?.loadFileURL(index, allowingReadAccessTo: URL(fileURLWithPath: DASH_DIR))
      }
    }
    if DashboardWindow.foreground { NSApp.setActivationPolicy(.regular); window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    else { window?.orderBack(nil) }   // 시험 하네스: 오너 창·포커스를 건드리지 않는다
    refresh()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.refresh() }   // 5분마다
  }

  func refresh() {
    if DashboardWindow.offline { push(); return }
    guard !refreshing else { return }
    refreshing = true; App.shared.busy += 1
    web?.evaluateJavaScript("window.dashRefreshing && window.dashRefreshing(true)")
    DispatchQueue.global(qos: .utility).async {
      let o = Dash.refresh()
      DispatchQueue.main.async { self.refreshing = false; App.shared.busy -= 1; self.push(o) }
    }
  }

  func push(_ o: [String: Any]? = nil) {
    guard let o = o ?? Dash.previous(), let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return }
    web?.evaluateJavaScript("window.dashLoad && window.dashLoad(\(s))")
  }

  // 창 닫으면 웹뷰를 버려 렌더를 완전히 멈춘다
  func windowWillClose(_ n: Notification) {
    timer?.invalidate(); timer = nil
    web?.configuration.userContentController.removeScriptMessageHandler(forName: "dash")
    // removeFromSuperview 대신 빈 contentView 로 바꿔 둔다(다시 열 때 contentView 가 nil 이 되지 않게).
    if web != nil { window?.contentView = NSView(frame: window?.contentView?.bounds ?? .zero) }
    web = nil
    App.shared.maybeQuit(after: 1)
  }

  func userContentController(_ uc: WKUserContentController, didReceive m: WKScriptMessage) {
    guard let o = m.body as? [String: Any] else { return }
    switch o["type"] as? String {
    case "refresh": refresh()
    case "attachments" where DashboardWindow.offline, "full" where DashboardWindow.offline: return
    case "attachments":   // Drawer 가 열리면 그 티켓 이미지 썸네일을 받아 로컬 경로로 넘긴다
      guard let key = o["key"] as? String, validKey(key), let atts = o["atts"] as? [[String: Any]] else { return }
      DispatchQueue.global(qos: .userInitiated).async {
        let list = Dash.thumbnails(key: key, atts: atts)
        DispatchQueue.main.async { self.callJS("dashAttachments", [key, list]) }
      }
    case "jira":          // Drawer 쓰기·조회(오너 클릭) — 결과는 dashJira(reqId, ok, 값|메시지)
      let req = o["req"] as? Int ?? 0
      DispatchQueue.global(qos: .userInitiated).async {
        do { let v = try JiraWrite.handle(o); DispatchQueue.main.async { self.callJS("dashJira", [req, true, v]) } }
        catch {
          let m = (error as? JiraWrite.Failure)?.message ?? error.localizedDescription
          // 실패도 '상태 변경' 줄과 같은 로그로(op·키·짧은 메시지만 — 토큰·본문은 남기지 않는다)
          let key = o["key"] as? String ?? "?"
          log("Jira failed op=\(o["op"] as? String ?? "?") key=\(validKey(key) ? key : "?") \(String(m.replacingOccurrences(of: "\n", with: " ").prefix(200)))")
          DispatchQueue.main.async { self.callJS("dashJira", [req, false, m]) }
        }
      }
    case "dashlog":       // 웹뷰 진단(상태 메뉴가 안 열린 이유, JS 오류) — 짧게만
      let key = o["key"] as? String ?? ""
      log("dashboard \(validKey(key) ? key + " " : "")\(String((o["msg"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").prefix(300)))")
    case "full":          // 라이트박스: 원본
      guard let key = o["key"] as? String, validKey(key), let id = o["id"] as? String else { return }
      let mime = o["mime"] as? String ?? "", name = o["name"] as? String ?? ""
      DispatchQueue.global(qos: .userInitiated).async {
        let p = Dash.fetchImage(key: key, id: id, mime: mime, name: name, full: true)
        DispatchQueue.main.async { self.callJS("dashFull", [key, id, p ?? NSNull()]) }
      }
    default: break
    }
  }

  func callJS(_ fn: String, _ args: [Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: args, options: [.fragmentsAllowed]), let s = String(data: d, encoding: .utf8) else { return }
    web?.evaluateJavaScript("window.\(fn) && window.\(fn)(...\(s))")
  }

  // [Jira 열기] → 기본 브라우저, [채팅 열기] → 채팅창(없으면 만든다)
  func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let u = a.request.url else { decisionHandler(.allow); return }
    if u.isFileURL || u.scheme == "about" { decisionHandler(.allow); return }
    decisionHandler(.cancel); route(u)
  }
  func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
    if let u = a.request.url { route(u) }
    return nil
  }
  func route(_ u: URL) {
    if u.scheme == SCHEME {
      let q = Dictionary(URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.map { ($0.name, $0.value ?? "") } ?? [], uniquingKeysWith: { a, _ in a })
      if let key = q["key"], validKey(key) { App.shared.openChatFromDashboard(key: key, title: q["title"] ?? "", url: q["url"] ?? "") }
    } else if ["http", "https"].contains(u.scheme ?? "") {
      NSWorkspace.shared.open(u)
    }
  }
}
