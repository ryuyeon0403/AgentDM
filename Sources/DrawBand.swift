// 작업 중 표시 '그리기'(anim = draw): 스케치북 캔버스에 간단한 선화가 한 획씩 그려지고,
// 잠깐 보여 준 뒤 지우개로 지워지고 다음 그림. 옆에서 봇이 연필을 들고 통통 튄다.
// 그리기는 AnimCanvas(AppKit 뷰)가 직접 한다 — 매 프레임 SwiftUI 레이아웃을 건드리지 않는다(고정 크기 띠).
import SwiftUI
import AppKit

/// 선화 하나: 0…100 좌표의 획(폴리라인)들. fill 이 있으면 첫 획(닫힌 모양)을 가끔 색연필로 칠한다.
struct Sketch {
  let name: String
  let strokes: [[CGPoint]]
  let fill: Color?
  /// 다 그린 뒤 은은하게 칠할 닫힌 획(획 인덱스 → 색). 내장 그림은 fill 이 있으면 첫 획.
  var fills: [Int: Color] = [:]
  let lengths: [CGFloat]   // 획별 길이
  let total: CGFloat

  /// SVG path 비슷한 문자열(절대 좌표 M L Q C Z, 원은 'O cx cy r')을 획 목록으로. 문자열 하나 = 펜을 떼지 않는 획(M 이 오면 새 획).
  init(_ name: String, fill: Color? = nil, _ paths: [String]) {
    self.name = name
    self.fill = fill
    if let fill { fills = [0: fill] }
    var out: [[CGPoint]] = []
    for (si, d) in paths.enumerated() {
      let toks = Sketch.tokens(d)
      var i = 0, cur = CGPoint.zero, start = CGPoint.zero, line: [CGPoint] = [], cmd = "M"
      func num() -> CGFloat { defer { i += 1 }; return i < toks.count ? CGFloat(Double(toks[i]) ?? 0) : 0 }
      func flush() { if line.count > 1 { out.append(line) }; line = [] }
      while i < toks.count {
        if let c = toks[i].first, c.isLetter { cmd = toks[i]; i += 1 }
        switch cmd {
        case "M":
          flush(); cur = CGPoint(x: num(), y: num()); start = cur; line = [cur]; cmd = "L"
        case "L":
          cur = CGPoint(x: num(), y: num()); line.append(cur)
        case "Q":
          let c1 = CGPoint(x: num(), y: num()), p = CGPoint(x: num(), y: num())
          for k in 1...12 { let t = CGFloat(k) / 12, u = 1 - t
            line.append(CGPoint(x: u * u * cur.x + 2 * u * t * c1.x + t * t * p.x, y: u * u * cur.y + 2 * u * t * c1.y + t * t * p.y)) }
          cur = p
        case "C":
          let c1 = CGPoint(x: num(), y: num()), c2 = CGPoint(x: num(), y: num()), p = CGPoint(x: num(), y: num())
          for k in 1...16 { let t = CGFloat(k) / 16, u = 1 - t
            let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, e = t * t * t
            line.append(CGPoint(x: a * cur.x + b * c1.x + c * c2.x + e * p.x, y: a * cur.y + b * c1.y + c * c2.y + e * p.y)) }
          cur = p
        case "Z", "z":
          line.append(start); cur = start; cmd = "M"
          if i < toks.count, let c = toks[i].first, !c.isLetter { cmd = "L" }
        case "O":
          flush()
          let cx = num(), cy = num(), r = num()
          line = (0...28).map { k in let a = -Double.pi / 2 + Double(k) / 28 * 2 * .pi; return CGPoint(x: cx + r * CGFloat(cos(a)), y: cy + r * CGFloat(sin(a))) }
          flush()
        default: i += 1
        }
      }
      flush()
      _ = si
    }
    // 손그림 느낌: 획마다 다른 위상으로 아주 살짝 흔들린다(그릴 때마다 같은 모양 — 미리 한 번만 계산).
    strokes = out.enumerated().map { (si, l) in
      l.enumerated().map { (k, p) in
        let s = Double(si) * 1.7 + Double(name.count)
        return CGPoint(x: p.x + CGFloat(sin(Double(k) * 0.45 + s)) * 0.7, y: p.y + CGFloat(cos(Double(k) * 0.38 + s * 1.3)) * 0.7)
      }
    }
    lengths = strokes.map { l in zip(l, l.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
    total = max(1, lengths.reduce(0, +))
  }

  /// 생성기(JSON)에서 온 획 목록(0…100 좌표).
  init(_ name: String, points: [[CGPoint]], fills: [Int: Color] = [:]) {
    self.name = name
    self.fill = nil
    self.fills = fills
    // 획 인덱스를 지킨다(fill 이 인덱스로 가리킴): 점 1개짜리 획도 버리지 않고 같은 점 둘로.
    strokes = points.enumerated().map { (si, l0) in
      let l = l0.count == 1 ? [l0[0], l0[0]] : l0
      // 손떨림은 아주 조금, 그다음 Catmull-Rom 으로 부드럽게(미리 한 번만 계산)
      let j = l.enumerated().map { (k, p) -> CGPoint in
        let s = Double(si) * 1.7 + Double(name.count)
        return CGPoint(x: p.x + CGFloat(sin(Double(k) * 0.45 + s)) * 0.25, y: p.y + CGFloat(cos(Double(k) * 0.38 + s * 1.3)) * 0.25)
      }
      return Sketch.smooth(j)
    }
    lengths = strokes.map { l in zip(l, l.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
    total = max(1, lengths.reduce(0, +))
  }

  /// Catmull-Rom: 점 사이를 곡선으로 채운다(긴 구간만 잘게 — 점 수가 너무 늘지 않게).
  static func smooth(_ p: [CGPoint]) -> [CGPoint] {
    guard p.count >= 3 else { return p }
    var out: [CGPoint] = [p[0]]
    for i in 0..<(p.count - 1) {
      let p0 = p[max(0, i - 1)], p1 = p[i], p2 = p[i + 1], p3 = p[min(p.count - 1, i + 2)]
      let n = max(1, min(8, Int(hypot(p2.x - p1.x, p2.y - p1.y) / 1.5)))
      for k in 1...n {
        let t = CGFloat(k) / CGFloat(n), t2 = t * t, t3 = t2 * t
        func f(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
          0.5 * ((2 * b) + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
        }
        out.append(CGPoint(x: f(p0.x, p1.x, p2.x, p3.x), y: f(p0.y, p1.y, p2.y, p3.y)))
      }
    }
    return out
  }

  static func tokens(_ d: String) -> [String] {
    var out: [String] = [], cur = ""
    for ch in d {
      if ch.isLetter { if !cur.isEmpty { out.append(cur); cur = "" }; out.append(String(ch)) }
      else if ch == "," || ch == " " { if !cur.isEmpty { out.append(cur); cur = "" } }
      else if ch == "-" && !cur.isEmpty { out.append(cur); cur = "-" }
      else { cur.append(ch) }
    }
    if !cur.isEmpty { out.append(cur) }
    return out
  }
}

enum Sketches {
  static let yellow = Color(red: 1.0, green: 0.82, blue: 0.25)
  static let red = Color(red: 0.94, green: 0.36, blue: 0.36)
  static let green = Color(red: 0.42, green: 0.75, blue: 0.40)
  static let blue = Color(red: 0.42, green: 0.66, blue: 0.92)
  static let pink = Color(red: 0.97, green: 0.62, blue: 0.74)
  static let purple = Color(red: 0.66, green: 0.52, blue: 0.90)
  static let brown = Color(red: 0.72, green: 0.52, blue: 0.34)
  static let orange = Color(red: 1.0, green: 0.62, blue: 0.28)

  static let all: [Sketch] = [
    Sketch(L("House"), fill: orange, ["M20,50 L50,22 L80,50 Z", "M28,48 L28,82 L72,82 L72,48", "M44,82 L44,62 L56,62 L56,82", "M60,54 L68,54 L68,62 L60,62 Z"]),
    Sketch(L("Star"), fill: yellow, ["M50,12 L60,40 L90,40 L66,58 L75,88 L50,70 L25,88 L34,58 L10,40 L40,40 Z"]),
    Sketch(L("Cat"), fill: nil, ["M24,40 L22,14 L42,30", "M58,30 L78,14 L76,40",
                                "M24,40 C16,62 30,84 50,84 C70,84 84,62 76,40 C70,30 60,28 50,28 C40,28 30,30 24,40 Z",
                                "O38,52,3", "O62,52,3", "M46,62 L50,66 L54,62", "M50,66 Q44,74 38,70", "M50,66 Q56,74 62,70",
                                "M30,62 L12,58", "M30,67 L12,69", "M70,62 L88,58", "M70,67 L88,69"]),
    Sketch(L("Tree"), fill: green, ["M50,60 C26,62 18,44 30,34 C26,18 46,10 54,18 C66,10 84,22 76,36 C86,48 74,62 50,60 Z", "M44,88 L45,61", "M56,88 L55,61", "M38,88 L62,88"]),
    Sketch(L("Flower"), fill: yellow, ["O50,40,8", "O50,22,9", "O68,40,9", "O50,58,9", "O32,40,9", "M50,67 Q47,78 50,92", "M50,80 Q62,70 70,76 Q61,84 50,80"]),
    Sketch(L("Sun"), fill: orange, ["O50,50,16", "M50,26 L50,12", "M50,74 L50,88", "M26,50 L12,50", "M74,50 L88,50",
                              "M33,33 L23,23", "M67,33 L77,23", "M33,67 L23,77", "M67,67 L77,77"]),
    Sketch(L("Cloud"), fill: blue, ["M24,64 C10,64 10,46 24,46 C24,30 46,26 52,38 C58,26 80,30 78,46 C92,46 92,64 78,64 Z", "M30,74 L27,82", "M50,74 L47,82", "M70,74 L67,82"]),
    Sketch(L("Heart"), fill: red, ["M50,84 C20,62 12,46 20,32 C28,18 46,22 50,36 C54,22 72,18 80,32 C88,46 80,62 50,84 Z"]),
    Sketch(L("Fish"), fill: blue, ["M20,50 C34,30 62,30 74,50 C62,70 34,70 20,50 Z", "M74,50 L90,36 L88,64 Z", "O32,46,3", "M42,40 Q48,50 42,60"]),
    Sketch(L("Cup"), fill: pink, ["M26,32 L32,84 L68,84 L74,32 Z", "M73,44 C90,44 90,68 70,68", "M40,24 Q36,16 42,10", "M52,24 Q48,16 54,10", "M62,24 Q58,16 64,10"]),
    Sketch(L("Pencil"), fill: yellow, ["M24,76 L68,32 L78,42 L34,86 Z", "M24,76 L16,94 L34,86", "M68,32 L74,26 L84,36 L78,42", "M18,90 L21,87"]),
    Sketch(L("Rocket"), fill: red, ["M50,10 C66,24 66,56 60,72 L40,72 C34,56 34,24 50,10 Z", "O50,38,7", "M40,56 L28,76 L40,72", "M60,56 L72,76 L60,72", "M44,74 Q50,92 56,74"]),
    Sketch(L("Umbrella"), fill: purple, ["M14,50 Q50,8 86,50 Q77,42 68,50 Q59,42 50,50 Q41,42 32,50 Q23,42 14,50 Z", "M50,50 L50,82 Q50,90 42,88 Q38,86 40,80"]),
    Sketch(L("Apple"), fill: red, ["M50,30 C30,18 12,36 18,56 C24,80 40,90 50,82 C60,90 76,80 82,56 C88,36 70,18 50,30 Z", "M50,30 Q50,20 54,12", "M54,20 Q66,10 72,18 Q62,26 54,20"]),
    Sketch(L("Mountain"), fill: green, ["M8,84 L36,36 L52,60 L66,42 L92,84 Z", "M28,50 L36,46 L44,50", "O78,20,7"]),
    Sketch(L("Car"), fill: red, ["M12,68 L12,54 L26,52 L36,38 L64,38 L76,52 L88,54 L88,68 Z", "M38,42 L48,42 L48,52 L31,52 Z", "M52,42 L62,42 L70,52 L52,52 Z", "O30,70,8", "O70,70,8"]),
    Sketch(L("Acorn"), fill: brown, ["M24,44 C24,26 76,26 76,44 Z", "M50,30 L52,18", "M28,44 C28,66 40,82 50,88 C60,82 72,66 72,44", "M34,38 L44,31", "M46,39 L58,31", "M58,39 L68,33"]),
    Sketch(L("Leaf"), fill: green, ["M18,82 C18,40 50,16 86,14 C84,52 60,82 18,82 Z", "M18,82 L74,26", "M36,64 L34,48", "M50,50 L48,36", "M42,58 L58,58", "M56,44 L70,44"]),
    Sketch(L("Moon"), fill: yellow, ["M62,14 C36,16 22,40 30,64 C38,86 64,92 80,78 C58,80 42,64 44,44 C46,28 54,18 62,14 Z", "M78,26 L80,32 L86,34 L80,36 L78,42 L76,36 L70,34 L76,32 Z"]),
    Sketch(L("Cat"), fill: nil, ["M22,52 C22,32 36,26 50,26 C64,26 78,32 78,52 C78,72 64,80 50,80 C36,80 22,72 22,52 Z",
                                "M28,34 L30,16 L42,28", "M58,28 L70,16 L72,34", "O38,50,4", "O62,50,4", "O50,58,3",
                                "M46,64 Q50,68 54,64", "M78,46 L90,42", "M78,54 L90,56", "M22,46 L10,42", "M22,54 L10,56"]),
  ]
}

/// '그리기' 띠 여백: 오른쪽 봇 자리 · 위 고리 + 아래 문구 줄.
let DRAW_PAD_W: CGFloat = 70
let DRAW_PAD_H: CGFloat = 50

enum Paper {
  static let desk = dyn(0xF3EBDD, 0x332D27)
  static let deskEdge = dyn(0xE6DAC6, 0x2A251F)
  static let sheet = dyn(0xFFFFFF, 0xECECEC)
  static let border = dyn(0xC9C2B6, 0x8A8379)
  static let ring = dyn(0x9A948A, 0x6E685F)
  static let ink = dyn(0x2A2A2A, 0x222222)
  static let eraser = dyn(0xF4A3B4, 0xE48FA2)
  static let pencil = dyn(0xF5C542, 0xE8B931)
  static let text = dyn(0x3A3229, 0xF1EADF)
  static let sub = dyn(0x7A6E60, 0xBDB2A3)
}

/// 한 판: (가끔) 그리다 마는 첫 그림 → 지우고 → 최종 그림 → '맞춰봐!' → 정답 공개 → 지우기.
struct DrawRound {
  let answer: String
  let hint: String
  let final: Sketch
  let first: Sketch?          // 생각이 바뀌기 전 그림
  let firstAnswer: String
  let firstLen: CGFloat       // 첫 그림에서 그릴 길이(after_stroke 획까지)
  let generated: Bool
  // 시간표(판 시작부터 초)
  let a1: Double, b0: Double, b1: Double
  /// '맞춰봐!' 2초 → 힌트 2.8초(있을 때) → 정답 공개 3초 → 지우기 0.8초 → 빈 종이 0.3초.
  var guessEnd: Double { b1 + 2.0 }
  var hintEnd: Double { guessEnd + (hint.isEmpty ? 0 : 2.8) }
  var revealEnd: Double { hintEnd + 3.0 }
  var eraseEnd: Double { revealEnd + 0.8 }
  var duration: Double { eraseEnd + 0.3 }

  static func dur(_ len: CGFloat) -> Double { min(5.5, max(2.2, Double(len) / 70)) }

  init(answer: String, hint: String, final: Sketch, first: Sketch? = nil, firstAnswer: String = "", after: Int = 0, generated: Bool) {
    self.answer = answer; self.hint = hint; self.final = final; self.first = first; self.firstAnswer = firstAnswer; self.generated = generated
    let fl = first.map { f in f.lengths.prefix(max(1, after)).reduce(0, +) } ?? 0
    firstLen = fl
    if first != nil {
      a1 = min(3.0, Self.dur(fl) * 0.8)
      b0 = a1 + 1.9            // 멈칫 0.9 · 지우기 0.7 · 빈 종이 0.3
    } else { a1 = 0; b0 = 0 }
    // 획이 많은(생성) 그림은 획 수에 맞춰 8~14초(생각 바꾸기 판은 최대 12초) — 한 판 15~25초 안에.
    let n = Double(final.strokes.count)
    b1 = b0 + (n >= 12 ? min(first == nil ? 14 : 12, max(8, 4.5 + n * 0.16 + Double(final.total) / 600)) : Self.dur(final.total))
  }

  /// gen.py 출력(JSON) → 판.
  init?(json d: Data) {
    guard let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
          let ans = o["answer"] as? String, let st = Self.points(o["strokes"]) else { return nil }
    var first: Sketch? = nil, fa = "", after = 0
    if let cm = o["change_mind"] as? [String: Any], let cst = Self.points(cm["strokes"]), let ca = cm["answer"] as? String {
      first = Sketch(ca, points: cst); fa = ca; after = (cm["after_stroke"] as? Int) ?? 3
    }
    var fills: [Int: Color] = [:]
    for (k, v) in (o["fill"] as? [String: String]) ?? [:] {
      if let i = Int(k), v.count == 7, v.hasPrefix("#"), let h = UInt32(v.dropFirst(), radix: 16) {
        fills[i] = Color(red: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255)
      }
    }
    self.init(answer: ans, hint: o["hint"] as? String ?? "", final: Sketch(ans, points: st, fills: fills), first: first, firstAnswer: fa, after: after, generated: true)
  }

  static func points(_ v: Any?) -> [[CGPoint]]? {
    guard let a = v as? [[[Double]]], a.count >= 2 else { return nil }
    let r = a.map { $0.compactMap { $0.count == 2 ? CGPoint(x: $0[0], y: $0[1]) : nil } }   // 인덱스 유지(fill 이 가리킴)
    return r.filter { !$0.isEmpty }.count >= 2 ? r.map { $0.isEmpty ? [CGPoint(x: -1, y: -1), CGPoint(x: -1, y: -1)] : $0 } : nil
  }
}

/// 그림 순서: draw/library/ 모음에서 랜덤(최근 절반 제외). 모음이 비면 내장 그림.
enum DrawPlayer {
  static var round: DrawRound?
  static var start: Double = 0
  static var ready: [DrawRound] = []
  /// 이번 판을 오너가 맞혔는지(정답 공개 때 표시).
  static var guessed = false
  private static var lastAnswer = ""
  /// 폴백 모음: draw/library/*.json(예전에 생성한 그림) — 처음 한 번만 읽는다.
  /// 그림 모음(draw/library/*.json). 폴더 파일 목록이 바뀌면(build_library.sh 로 추가) 다음 판에서 다시 읽는다.
  static var library: [DrawRound] = []
  private static var libraryKey = ""
  /// 최근에 그린 정답(모음 크기의 절반만큼은 다시 안 나오게).
  private static var recentAnswers: [String] = []

  static func reloadLibraryIfNeeded() {
    let dir = DATA_DIR + "/draw/library"   // 선택: 직접 모은 그림(JSON). 없으면 내장 그림
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
    let key = names.joined(separator: "|")
    guard key != libraryKey else { return }
    libraryKey = key
    library = names.compactMap { FileManager.default.contents(atPath: "\(dir)/\($0)").flatMap { DrawRound(json: $0) } }
  }

  /// 라이브러리를 백그라운드에서 1회만 미리 읽는다(판 교체 때 메인에서 전량 읽으면 멈춤).
  private static var libraryLoading = false
  static func preloadLibraryInBackground() {
    guard !libraryLoading, library.isEmpty else { return }
    libraryLoading = true
    DispatchQueue.global(qos: .utility).async {
      reloadLibraryIfNeeded()
      DispatchQueue.main.async { libraryLoading = false }
    }
  }

  static func current(_ t: Double) -> (DrawRound, Double) {
    if let r = round, t >= start, t - start < r.duration { return (r, t - start) }
    advance(t)
    return (round!, 0)
  }

  static func advance(_ t: Double) {
    let next = ready.isEmpty ? fallback() : ready.removeFirst()
    round = next; start = t; guessed = false; lastAnswer = next.answer
    recentAnswers.append(next.answer)
    let keep = max(1, library.count / 2)
    if recentAnswers.count > keep { recentAnswers.removeFirst(recentAnswers.count - keep) }
  }

  static func fallback() -> DrawRound {
    let builtin = Sketches.all.map { DrawRound(answer: $0.name, hint: "", final: $0, generated: false) }
    // 모음에서 랜덤(최근 절반은 피함). 모음이 비었을 때만 내장 그림.
    // 라이브러리 읽기는 여기서 동기 호출하지 않는다 — preloadLibraryInBackground()가 백그라운드에서 채운다.
    let lib = library.filter { !recentAnswers.contains($0.answer) }
    let pool = !lib.isEmpty ? lib : !library.isEmpty ? library.filter { $0.answer != lastAnswer } : builtin.filter { $0.answer != lastAnswer }
    return pool.randomElement() ?? builtin[0]
  }

  /// 오너의 답: 공백·대소문자 무시, 포함 관계면 맞음. (맞음, 처음 생각했던 그림을 맞힌 것인지)
  static func check(_ guess: String) -> (ok: Bool, firstIdea: Bool) {
    func norm(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }
    let g = norm(guess)
    guard !g.isEmpty, let r = round else { return (false, false) }
    let a = norm(r.answer)
    if g == a || a.contains(g) || g.contains(a) { guessed = true; return (true, false) }
    let f = norm(r.firstAnswer)
    return (false, !f.isEmpty && (g == f || f.contains(g) || g.contains(f)))
  }
}

/// 다음 그림을 미리 2개까지 생성(draw/gen.py → claude -p --model sonnet). '그리기'가 화면에 보이는 동안만 부른다.
/// 동시에 최대 1개 · 시작 간격 최소 20초 · 메인 스레드는 막지 않는다(백그라운드 프로세스). 실패하면 그냥 내장/보관 그림.
enum DrawGen {
  static var running = false
  static var lastStart = Date.distantPast
  static let script = DATA_DIR + "/draw/gen.py"
  static var disabled: Bool { ProcessInfo.processInfo.environment["AGENTDM_NO_DRAWGEN"] == "1" }

  static func visibleTick() {
    guard !running, !disabled, DrawPlayer.ready.count < 2, Date().timeIntervalSince(lastStart) >= 20,
          FileManager.default.fileExists(atPath: script) else { return }
    running = true; lastStart = Date()
    DispatchQueue.global(qos: .utility).async {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      p.arguments = [script]
      let cur = ProcessInfo.processInfo.environment
      var env: [String: String] = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"]
      for k in ["HOME", "USER", "LOGNAME", "LANG", "TMPDIR", "SHELL", "DRAW_CHANGE"] { if let v = cur[k] { env[k] = v } }
      p.environment = env
      let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
      var data = Data()
      do { try p.run(); data = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit() } catch { log("drawgen \(error)") }
      let r = p.terminationStatus == 0 ? DrawRound(json: data) : nil
      DispatchQueue.main.async {
        if let r { DrawPlayer.ready.append(r); DrawPlayer.library.append(r) }
        running = false
      }
    }
  }
}

/// '그리기' 띠.
enum DrawBand {
  /// 획별 전체 경로 캐시(0…100 원좌표, 스케치 이름+획 번호별 1회만) — 매 프레임 다 그린 획을 다시 만들지 않는다.
  private static var strokePathCache: [String: Path] = [:]
  private static func strokePath(_ sk: Sketch, _ si: Int) -> Path {
    let len = sk.lengths[si]
    let count = sk.strokes[si].count
    let key = "\(sk.name)#\(si)#\(len)#\(count)"
    if let p = strokePathCache[key] { return p }
    var p = Path()
    p.addLines(sk.strokes[si])
    if strokePathCache.count > 512 { strokePathCache.removeAll() }
    strokePathCache[key] = p
    return p
  }
  /// 그림의 앞부분(length 만큼, 획 순서대로)을 그리고 펜 끝 위치를 돌려준다.
  /// 다 그린 획은 캐시된 경로에 map 의 affine 변환을 적용한다(증분). 진행 중인 획만 그 프레임에 계산한다.
  static func strokes(_ gc: Painter, _ sk: Sketch, upTo length: CGFloat, map: (CGPoint) -> CGPoint, lw: CGFloat) -> CGPoint? {
    var left = length, tip: CGPoint? = nil
    // 획마다 굵기를 조금씩 다르게(필압 느낌) — 굵기 3단계로 묶어 획 경로를 몇 번만 그린다.
    var paths = [Path(), Path(), Path()]
    // map 은 이동+균일 확대(affine)다.
    let probe = map(.zero), probeX = map(CGPoint(x: 1, y: 0))
    let k = probeX.x - probe.x
    let xf = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: probe.x, ty: probe.y)
    for (si, l) in sk.strokes.enumerated() where left > 0 {
      let len = sk.lengths[si]
      let b = Int(hash01(Double(si) * 2.3 + 0.7) * 3) % 3
      if left >= len {
        paths[b].addPath(strokePath(sk, si).applying(xf)); left -= len; tip = l.last.map(map)
      } else {
        var acc: CGFloat = 0, pts: [CGPoint] = [map(l[0])]
        for (a, c) in zip(l, l.dropFirst()) {
          let d = hypot(c.x - a.x, c.y - a.y)
          if acc + d >= left { let r = (left - acc) / max(d, 0.001); pts.append(map(CGPoint(x: a.x + (c.x - a.x) * r, y: a.y + (c.y - a.y) * r))); break }
          acc += d; pts.append(map(c))
        }
        paths[b].addLines(pts); tip = pts.last; left = 0
      }
    }
    for (b, p) in paths.enumerated() where !p.isEmpty {
      gc.stroke(p, with: .color(Paper.ink), lineWidth: lw * [0.8, 1.0, 1.25][b])
    }
    return tip
  }

  static func pencil(_ gc: Painter, at tp: CGPoint) {
    var pen = Path(); pen.move(to: tp); pen.addLine(to: CGPoint(x: tp.x + 7, y: tp.y - 9))
    gc.stroke(pen, with: .color(Paper.pencil), lineWidth: 2.6)
    var nib = Path(); nib.move(to: tp); nib.addLine(to: CGPoint(x: tp.x + 1.6, y: tp.y - 2))
    gc.stroke(nib, with: .color(Paper.ink), lineWidth: 1.6)
  }

  /// 지우개: e(0…1) 만큼 왼쪽부터 쓸어 지운다.
  static func erase(_ gc: Painter, _ cv: CGRect, _ e: CGFloat) {
    let ex = cv.minX + 1 + (cv.width - 2) * e
    gc.fill(Path(CGRect(x: cv.minX + 1, y: cv.minY + 1, width: ex - cv.minX - 1, height: cv.height - 2)), with: .color(Paper.sheet))
    let ey = cv.midY + CGFloat(sin(Double(e) * 18)) * cv.height * 0.25
    let r = CGRect(x: ex - 5, y: ey - 7, width: 10, height: 14)
    gc.fill(Path(roundedRect: r, cornerRadius: 2.5), with: .color(Paper.eraser))
    gc.stroke(Path(roundedRect: r, cornerRadius: 2.5), with: .color(Paper.border), lineWidth: 0.8)
  }

  static func draw(_ gc0: Painter, _ size: CGSize, t: Double, still: Bool) {
    // 라이브러리 미리 읽기(백그라운드, 1회) — 판 교체 때 메인에서 전량 읽으면 멈춘다.
    DrawPlayer.preloadLibraryInBackground()
    let gc = gc0
    let w = size.width, h = size.height
    gc.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Paper.desk, Paper.deskEdge]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
    // 스케치북(정사각형, 왼쪽 위) — 위에 스프링 고리. 띠 크기는 WorkingRow 가 단계 상수로 정한다:
    // 폭 = 한 변 + DRAW_PAD_W(오른쪽 봇 자리), 높이 = 한 변 + DRAW_PAD_H(위 고리 + 아래 문구 줄). 봇·글은 종이 밖.
    let side = min(w - DRAW_PAD_W, h - DRAW_PAD_H)
    let cv = CGRect(x: 8, y: 10, width: side, height: side)
    var sh = gc; sh.opacity = 0.18
    sh.fill(Path(roundedRect: cv.offsetBy(dx: 1.5, dy: 2), cornerRadius: 3), with: .color(.black))
    gc.fill(Path(roundedRect: cv, cornerRadius: 3), with: .color(Paper.sheet))
    gc.stroke(Path(roundedRect: cv, cornerRadius: 3), with: .color(Paper.border), lineWidth: 1)
    for i in 0..<6 {
      let x = cv.minX + side * (0.12 + 0.152 * CGFloat(i))
      gc.stroke(Path(ellipseIn: CGRect(x: x - 2, y: cv.minY - 4, width: 4, height: 7)), with: .color(Paper.ring), lineWidth: 1)
    }
    let inset: CGFloat = 5, k = (side - inset * 2) / 100
    func map(_ p: CGPoint) -> CGPoint { CGPoint(x: cv.minX + inset + p.x * k, y: cv.minY + inset + p.y * k) }
    let lw: CGFloat = min(3, max(1.6, side / 110))

    if still {
      _ = strokes(gc, Sketches.all[19], upTo: .greatestFiniteMagnitude, map: map, lw: lw)
    } else {
      // 실시간 생성은 끔(2026-12-04 오너 결정) — draw/library/ 모음에서만 랜덤 재생. 새 그림은 draw/build_library.sh 로.
      let (r, ph) = DrawPlayer.current(t)
      var line1 = "", sub: [String] = []
      if let f = r.first, ph < r.b0 {
        // 생각이 바뀌기 전: 그리다 멈칫 → 지운다
        let tip = strokes(gc, f, upTo: r.firstLen * CGFloat(min(1, ph / r.a1)), map: map, lw: lw)
        if ph < r.a1, let tp = tip { pencil(gc, at: tp) }
        if ph >= r.a1 && ph < r.a1 + 0.9 { line1 = L("Hmm…?") }
        if ph >= r.a1 + 0.9 { line1 = L("Wait, no!"); sub = [L("Let me redraw it")]; erase(gc, cv, CGFloat(min(1, (ph - r.a1 - 0.9) / 0.7))) }
      } else if ph < r.eraseEnd {
        // 색칠: 선을 다 그린 뒤 닫힌 획을 은은하게(생성 그림은 늘, 내장 그림은 가끔)
        if ph > r.b1, !r.final.fills.isEmpty, r.generated || hash01(start01(r) + 0.5) < 0.55 {
          var g = gc; g.opacity = min(1, (ph - r.b1) / 0.8) * 0.55
          for (i, c) in r.final.fills where i < r.final.strokes.count {
            var p = Path(); p.addLines(r.final.strokes[i].map(map)); p.closeSubpath()
            g.fill(p, with: .color(c))
          }
        }
        let prog = min(1, max(0, (ph - r.b0) / (r.b1 - r.b0)))
        let tip = strokes(gc, r.final, upTo: r.final.total * CGFloat(prog), map: map, lw: lw)
        if ph < r.b1, let tp = tip { pencil(gc, at: tp); sub = [L("Click to guess")] }
        if ph >= r.b1 && ph < r.guessEnd { line1 = L("Guess what!"); sub = [L("Click to guess")] }
        if ph >= r.guessEnd && ph < r.hintEnd { line1 = L("Hint"); sub = [r.hint] }
        if ph >= r.hintEnd {
          line1 = DrawPlayer.guessed ? L("\(OWNER_NAME) got it!") : L("It was…")
          sub = [r.answer]
          if r.first != nil { sub.append(L("(I started with \(r.firstAnswer)…)")) }
        }
        if ph >= r.revealEnd { erase(gc, cv, CGFloat(min(1, (ph - r.revealEnd) / (r.eraseEnd - r.revealEnd)))) }
      }
      // 문구: 종이 아래 줄(제목 굵게 · 아래 한 줄)
      let sl = sub.joined(separator: " ")
      if !line1.isEmpty { gc.drawText(line1, size: 12.5, weight: .bold, color: Paper.text, at: CGPoint(x: cv.midX, y: cv.maxY + 13)) }
      if !sl.isEmpty { gc.drawText(sl, size: 11, weight: ph >= r.hintEnd ? .semibold : .medium, color: ph >= r.hintEnd ? Paper.text : Paper.sub,
                                   at: CGPoint(x: cv.midX, y: line1.isEmpty ? cv.maxY + 13 : cv.maxY + 29)) }
    }

    // 봇: 오른쪽 아래에서 연필을 들고 통통
    if let img = mascot(t, still: still) {
      // 종이 밖 오른쪽 아래(종이와 겹치지 않는 자리)
      let mw: CGFloat = 44
      let hop = still ? 0 : CGFloat(abs(sin(t * .pi * 2.4))) * 3
      let mx = cv.maxX + 6 + mw / 2 + 4, my = cv.maxY - mw / 2 - hop
      var g = gc
      g.translateBy(x: mx, y: my)
      g.rotate(by: .radians(still ? 0 : sin(t * 2 * .pi * 0.8) * 0.08))
      g.draw(img, in: CGRect(x: -mw / 2, y: -mw / 2, width: mw, height: mw))
      var pen = Path(); pen.move(to: CGPoint(x: -mw * 0.38, y: mw * 0.18)); pen.addLine(to: CGPoint(x: -mw * 0.62, y: -mw * 0.12))
      g.stroke(pen, with: .color(Paper.pencil), lineWidth: 3)
      var nib = Path(); nib.move(to: CGPoint(x: -mw * 0.62, y: -mw * 0.12)); nib.addLine(to: CGPoint(x: -mw * 0.67, y: -mw * 0.19))
      g.stroke(nib, with: .color(Paper.ink), lineWidth: 2)
    }
  }

  static func start01(_ r: DrawRound) -> Double { DrawPlayer.start }

  /// 글 영역(약 120pt)에 맞게 두 줄까지 나눈다(띄어쓰기 우선, 넘치면 …).
  static func wrap(_ s: String, max n: Int = 10) -> [String] {
    guard s.count > n else { return [s] }
    var lines: [String] = [], cur = ""
    for w in s.split(separator: " ").map(String.init) {
      if cur.isEmpty { cur = w } else if cur.count + 1 + w.count <= n { cur += " " + w } else { lines.append(cur); cur = w }
    }
    if !cur.isEmpty { lines.append(cur) }
    lines = lines.flatMap { l in stride(from: 0, to: l.count, by: n).map { i in String(Array(l)[i..<min(l.count, i + n)]) } }
    if lines.count > 2 { lines = [lines[0], String(lines[1].prefix(n - 1)) + "…"] }
    return lines
  }
}
