// 소개 영상(docs/images/demo.gif)용 자동 재생. 시험 하네스(AGENTDM_STRESS=1)에서 AGENTDM_DEMO_TOUR=<각본 파일> 을 줄 때만 동작한다.
//   각본은 한 줄에 "<초> <명령> …" (scripts/demo/tour.txt 참고). 앱이 가상 시계를 한 장면씩 넘기며 <폴더>/frame.req 에
//   "<창 번호> <png>" 를 쓰고, 바깥 셸이 찍고 지우면 다음 장면으로 간다. 앱은 화면을 직접 찍지 않고 실제 마우스·키보드도 쓰지 않는다
//   — 마우스 화살표는 창 안에 그린 그림이다.
import SwiftUI
import Combine

enum DemoTour {
  static let script = Harness.on ? Harness.env["AGENTDM_DEMO_TOUR"] : nil
  static var on: Bool { script != nil }
  enum Event { case thread(key: String, uid: String?), hover(uid: String?) }
  static let events = PassthroughSubject<Event, Never>()
  private static var player: DemoPlayer?

  static func start(_ w: NSWindow) {
    guard let script, let out = Harness.env["AGENTDM_DEMO_FRAMES"] else { return }
    player = DemoPlayer(window: w, script: script, out: out, fps: Double(Harness.env["AGENTDM_DEMO_FPS"] ?? "") ?? 20)
    player?.run()
  }
}

/// 평소에는 아무것도 붙이지 않는다(메시지 줄마다 구독이 생기지 않게).
struct DemoHook: ViewModifier {
  let handle: (DemoTour.Event) -> Void
  func body(content: Content) -> some View {
    if DemoTour.on { content.onReceive(DemoTour.events, perform: handle) } else { content }
  }
}

private final class DemoPlayer {
  struct Step { let at: Double; let cmd: String; let args: [String] }
  let window: NSWindow, out: String, fps: Double
  var steps: [Step] = []
  var next = 0, frame = 0
  var wait = Date()
  var requested = false
  var end = 0.0
  var move: (from: NSPoint, to: NSPoint, start: Double, dur: Double)?
  let cursor = DemoCursor()
  var timer: Timer?

  init(window: NSWindow, script: String, out: String, fps: Double) {
    self.window = window; self.out = out; self.fps = fps
    for line in ((try? String(contentsOfFile: script, encoding: .utf8)) ?? "").split(separator: "\n") where !line.hasPrefix("#") {
      let p = line.split(separator: " ").map(String.init)
      guard p.count >= 2, let at = Double(p[0]) else { continue }
      steps.append(Step(at: at, cmd: p[1], args: Array(p.dropFirst(2))))
    }
    end = steps.last?.at ?? 0
  }

  func run() {
    guard let root = window.contentView else { return }
    cursor.frame = root.bounds; cursor.autoresizingMask = [.width, .height]
    root.addSubview(cursor)
    wait = Date().addingTimeInterval(2)
    let t = Timer(timeInterval: 0.01, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common); timer = t
  }

  private var req: String { out + "/frame.req" }

  private func tick() {
    if requested {
      guard !FileManager.default.fileExists(atPath: req) else { return }
      requested = false; frame += 1
      let t = Double(frame) / fps
      if t > end { timer?.invalidate(); try? "done".write(toFile: out + "/done", atomically: true, encoding: .utf8); return }
      var settle = 0.03
      while next < steps.count, steps[next].at <= t { settle = max(settle, perform(steps[next], t)); next += 1 }
      if let m = move {
        let k = min(1, (t - m.start) / m.dur), e = k * k * (3 - 2 * k)   // 천천히 떠나 천천히 멈춘다
        cursor.point = NSPoint(x: m.from.x + (m.to.x - m.from.x) * e, y: m.from.y + (m.to.y - m.from.y) * e)
        if k >= 1 { move = nil }
      }
      cursor.now = t
      cursor.needsDisplay = true
      wait = Date().addingTimeInterval(settle)
      return
    }
    guard Date() >= wait else { return }
    requested = true
    window.displayIfNeeded()
    try? "\(window.windowNumber) \(out)/\(String(format: "%04d", frame)).png\n".write(toFile: req, atomically: true, encoding: .utf8)
  }

  /// 명령을 실행하고, 화면이 자리 잡도록 실제로 기다릴 시간을 돌려준다.
  private func perform(_ s: Step, _ t: Double) -> Double {
    let a = s.args, store = App.shared.store
    switch s.cmd {
    case "at" where a.count == 2: cursor.point = NSPoint(x: Double(a[0]) ?? 0, y: Double(a[1]) ?? 0)
    case "move" where a.count == 3:
      move = (cursor.point, NSPoint(x: Double(a[0]) ?? 0, y: Double(a[1]) ?? 0), t, Double(a[2]) ?? 0.5)
    case "click": cursor.clicked = t
    case "key": cursor.key = a.first                          // 화살표 옆 키 표시(인자 없으면 지움)
    case "open" where a.count == 1: store.pick(a[0]); return 1
    case "thread" where !a.isEmpty: DemoTour.events.send(.thread(key: a[0], uid: a.count > 1 ? a[1] : nil)); return 0.8
    case "hover": DemoTour.events.send(.hover(uid: a.first)); return 0.3
    case "react" where a.count == 3: store.toggleReaction(a[0], a[1], a[2]); return 0.5
    case "column" where a.count == 1: store.addColumn(a[0]); return 1.2
    case "type" where a.count == 2:                           // type <왼쪽부터 몇 번째 입력칸> <글>
      let boxes = Harness.atcTextViews().sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
      guard let i = Int(a[0]), boxes.indices.contains(i) else { log("demo no input \(a)"); return 0 }
      if window.firstResponder !== boxes[i] { window.makeFirstResponder(boxes[i]) }
      boxes[i].insertText(a[1], replacementRange: boxes[i].selectedRange()); return 0.4
    case "end": break
    default: log("demo unknown step: \(s.cmd) \(a)")
    }
    return 0
  }
}

/// 창 위에 그리는 가짜 마우스 화살표 · 누름 동그라미 · 키 표시.
private final class DemoCursor: NSView {
  var point = NSPoint.zero, now = 0.0, clicked = -10.0
  var key: String?
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func draw(_ dirtyRect: NSRect) {
    let k = (now - clicked) / 0.4
    if k >= 0, k < 1 {
      let r = 8 + 16 * k
      NSColor.white.withAlphaComponent(0.45 * (1 - k)).setFill()
      NSBezierPath(ovalIn: NSRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)).fill()
    }
    if let key {
      let s = NSAttributedString(string: key, attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .semibold), .foregroundColor: NSColor.black])
      let sz = s.size(), box = NSRect(x: point.x + 20, y: point.y + 14, width: max(28, sz.width + 14), height: 28)
      NSColor.white.withAlphaComponent(0.95).setFill()
      NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
      s.draw(at: NSPoint(x: box.midX - sz.width / 2, y: box.midY - sz.height / 2))
    }
    let c = NSCursor.arrow, size = c.image.size, scale = 1.3
    c.image.draw(in: NSRect(x: point.x - c.hotSpot.x * scale, y: point.y - c.hotSpot.y * scale, width: size.width * scale, height: size.height * scale),
                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
  }
}
