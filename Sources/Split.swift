// 영역 나누기(2026-12-09, VS Code 에디터 그룹 분할 방식):
//   - 열들은 창 너비를 항상 꽉 채운다(가로 스크롤·빈 공간 없음). 폭은 비율로 저장 → 창 크기가 바뀌면 비율대로 늘고 준다.
//   - 왼쪽 목록은 창 크기가 바뀌어도 폭을 유지(VS Code 사이드바처럼), 바뀐 만큼은 열들이 비율대로 나눠 갖는다.
//   - 열마다 최소폭. 창이 그보다 좁아지지 않게 창 최소 크기로 막는다(스크롤 대신).
//   - 모든 구분선: 마우스를 올리면 좌우 화살표 커서(resizeLeftRight)·강조, 드래그로 폭 조절, 더블클릭 = 열 균등 분배
//     (왼쪽 목록 구분선 더블클릭 = 목록 기본 폭). 조절한 폭은 UserDefaults 에 저장(드래그가 끝날 때 한 번).
import SwiftUI
import AppKit

/// 스레드 폭은 선호값으로 저장하고, 작은 창에서는 표시 폭만 보정한다.
enum ThreadSplitLayout {
  static let mainMin: CGFloat = 360
  static let threadMin: CGFloat = 320
  static let preferred: CGFloat = 400
  static let threshold: CGFloat = 720
  static func width(total: CGFloat, preferred: CGFloat) -> CGFloat {
    let available = max(0, total - SplitLayout.line)
    let high = max(0, available - mainMin)
    let low = min(threadMin, high)
    return min(high, max(low, preferred.isFinite ? preferred : Self.preferred))
  }
  static func dragged(total: CGFloat, start: CGFloat, dx: CGFloat) -> CGFloat {
    width(total: total, preferred: start - dx)
  }
}

enum SplitLayout {
  static let sidebarDefault: CGFloat = 260
  static let sidebarMin: CGFloat = 220
  static let sidebarMax: CGFloat = 520
  /// 여러 열 보기에서 열 하나의 최소폭.
  static let colMin: CGFloat = 300
  /// 한 채팅 보기에서 대화 영역 최소폭(예전 창 최소 760 - 목록 300).
  static let singleMin: CGFloat = 460
  /// 영역 사이 틈(카드 배치: 사이드바 바탕이 카드 사이로 보인다). 구분선 핸들이 이 틈을 잡는다.
  static let line: CGFloat = 6
  /// 카드 바깥 여백(위·오른쪽·아래).
  static let inset: CGFloat = 6
  static let minHeight: CGFloat = 480

  /// 비율 → 정확히 total 을 채우는 정수 폭들. 최소폭을 지킬 수 있으면 지키고(모자란 열을 최소로 올리고 나머지를
  /// 비율대로 다시 나눔), 창이 그보다 좁으면(시험 등으로 창 최소 크기를 넘긴 경우) 비율 그대로 줄인다 — 어떤 경우에도 잘리지 않는다.
  static func widths(total: CGFloat, fractions f: [CGFloat], min m: CGFloat = colMin) -> [CGFloat] {
    let n = f.count
    guard n > 0 else { return [] }
    let avail = max(0, total - CGFloat(n - 1) * line)
    var fr = f.map { $0.isFinite && $0 > 0 ? $0 : 0 }
    var s = fr.reduce(0, +)
    if s <= 0 { fr = Array(repeating: 1, count: n); s = CGFloat(n) }
    var w = fr.map { $0 / s * avail }
    if avail >= CGFloat(n) * m {
      var fixed = Set<Int>()
      for _ in 0..<n {
        let low = (0..<n).filter { !fixed.contains($0) && w[$0] < m }
        if low.isEmpty { break }
        for i in low { fixed.insert(i); w[i] = m }
        let free = (0..<n).filter { !fixed.contains($0) }
        let rest = avail - CGFloat(fixed.count) * m
        let fs = free.reduce(CGFloat(0)) { $0 + fr[$1] }
        for i in free { w[i] = fs > 0 ? fr[i] / fs * rest : rest / CGFloat(free.count) }
      }
    }
    // 정수 픽셀로, 끝 열이 나머지를 받는다.
    var out = w.map { $0.rounded(.down) }
    out[n - 1] = max(0, avail - out.dropLast().reduce(0, +))
    return out
  }

  /// 구분선 i(열 i-1 과 i 사이)를 dx 만큼 끈 결과 비율. 옆 두 열만 바뀐다(나머지 그대로).
  static func dragged(_ start: [CGFloat], at i: Int, dx: CGFloat, min m: CGFloat = colMin) -> [CGFloat] {
    guard i > 0, i < start.count else { return start }
    var w = start
    let pair = w[i - 1] + w[i]
    let lo = Swift.min(m, w[i - 1], w[i])
    let left = Swift.max(lo, Swift.min(pair - lo, w[i - 1] + dx))
    w[i - 1] = left; w[i] = pair - left
    let s = w.reduce(0, +)
    return s > 0 ? w.map { $0 / s } : w
  }

  static func equal(_ n: Int) -> [CGFloat] { n > 0 ? Array(repeating: 1 / CGFloat(n), count: n) : [] }

  /// 창 내용 최소 너비: 목록 + 구분선 + (열 n개 최소 | 한 채팅 최소).
  static func minContentWidth(sidebar: CGFloat, columns n: Int) -> CGFloat {
    sidebar + line + inset + (n > 0 ? CGFloat(n) * colMin + CGFloat(n - 1) * line : singleMin)
  }
}

/// 구분선: 보이는 선은 1pt, 잡는 영역은 좌우 4pt씩 더(VS Code sash 4px). AppKit 뷰라서 커서가 확실하고
/// 드래그해도 창이 움직이지 않는다(창은 배경 드래그로 움직이게 되어 있다).
struct SplitHandle: View {
  var onBegin: () -> Void
  var onDrag: (CGFloat) -> Void
  var onEnd: () -> Void
  var onDouble: () -> Void
  var tip = L("Drag to resize · Double-click to even out")
  @State private var hot = false

  var body: some View {
    // 틈은 투명(보라 바탕이 보인다). 잡으면 가운데 가는 밝은 선.
    ZStack { Color.clear; if hot { Capsule().fill(Color.white.opacity(0.55)).frame(width: 2).padding(.vertical, 6) } }
      .frame(width: SplitLayout.line)
      .overlay {
        SplitHandleNS(onBegin: onBegin, onDrag: onDrag, onEnd: onEnd, onDouble: onDouble, onHot: { hot = $0 })
          .frame(width: SplitLayout.line + 4)
          .help(tip)
      }
      .zIndex(10)
  }
}

struct SplitHandleNS: NSViewRepresentable {
  var onBegin: () -> Void
  var onDrag: (CGFloat) -> Void
  var onEnd: () -> Void
  var onDouble: () -> Void
  var onHot: (Bool) -> Void

  func makeNSView(context: Context) -> HandleView { let v = HandleView(); update(v); return v }
  func updateNSView(_ v: HandleView, context: Context) { update(v) }
  private func update(_ v: HandleView) {
    v.onBegin = onBegin; v.onDrag = onDrag; v.onEnd = onEnd; v.onDouble = onDouble; v.onHot = onHot
  }

  final class HandleView: NSView {
    var onBegin: () -> Void = {}
    var onDrag: (CGFloat) -> Void = { _ in }
    var onEnd: () -> Void = {}
    var onDouble: () -> Void = {}
    var onHot: (Bool) -> Void = { _ in }
    private var startX: CGFloat = 0
    private var dragging = false
    private var inside = false
    private var hoverTimer: Timer?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      trackingAreas.forEach(removeTrackingArea)
      addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.resizeLeftRight.set() }
    // 강조는 잠깐 머문 뒤(VS Code workbench.sash.hoverDelay 처럼) — 지나가기만 할 때 번쩍이지 않게.
    override func mouseEntered(with event: NSEvent) {
      inside = true
      hoverTimer?.invalidate()
      hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
        guard let self, self.inside || self.dragging else { return }
        self.onHot(true)
      }
    }
    override func mouseExited(with event: NSEvent) {
      inside = false; hoverTimer?.invalidate()
      if !dragging { onHot(false) }
    }
    override func mouseDown(with event: NSEvent) {
      if event.clickCount == 2 { onDouble(); return }
      startX = event.locationInWindow.x
      dragging = true
      onHot(true)
      onBegin()
    }
    override func mouseDragged(with event: NSEvent) {
      guard dragging else { return }
      NSCursor.resizeLeftRight.set()
      onDrag(event.locationInWindow.x - startX)
    }
    override func mouseUp(with event: NSEvent) {
      guard dragging else { return }
      dragging = false
      if !inside { onHot(false) }
      onEnd()
    }
  }
}
