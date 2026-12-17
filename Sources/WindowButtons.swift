import AppKit

/// 첨부 기준 비활성 회색 원. 기본 버튼·셀·액션은 바꾸지 않는다.
final class WindowButtonColors: NSView {
  private weak var host: NSWindow?
  private let buttons: [NSButton]
  private var observers: [NSObjectProtocol] = []
  private var tracking: NSTrackingArea?
  private var hovering = false
  // 20261211-135634-02277B.png: 중심 RGB 95/85/93, 위쪽 테두리 104/95/103.
  static let fillColor = NSColor(srgbRed: 95 / 255, green: 85 / 255, blue: 93 / 255, alpha: 1)
  static let borderColor = NSColor(srgbRed: 104 / 255, green: 95 / 255, blue: 103 / 255, alpha: 1)

  static func install(on window: NSWindow) -> WindowButtonColors? {
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
      .compactMap { window.standardWindowButton($0) }
    guard buttons.count == 3, let parent = buttons.first?.superview else { return nil }
    let overlay = WindowButtonColors(window: window, buttons: buttons)
    overlay.frame = parent.bounds
    overlay.autoresizingMask = [.width, .height]
    parent.addSubview(overlay, positioned: .above, relativeTo: nil)
    return overlay
  }

  init(window: NSWindow, buttons: [NSButton]) {
    host = window
    self.buttons = buttons
    super.init(frame: .zero)
    setAccessibilityElement(false)
    for name in [NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
                 NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                 NSWindow.didResizeNotification] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        self?.needsDisplay = true
      })
    }
    for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: NSApp, queue: .main) { [weak self] _ in
        self?.needsDisplay = true
      })
    }
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  deinit { observers.forEach(NotificationCenter.default.removeObserver) }

  /// Transparent to clicks, dragging, double-clicks and accessibility hit testing.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = buttons.reduce(NSRect.null) { $0.union(convert($1.bounds, from: $1)) }
    let next = NSTrackingArea(rect: area, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
    addTrackingArea(next)
    tracking = next
    if let host { hovering = area.contains(convert(host.mouseLocationOutsideOfEventStream, from: nil)) }
  }
  override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
  override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

  static func supplementsNativeColors(active: Bool, hovering: Bool) -> Bool { !active && !hovering }
  override func draw(_ dirtyRect: NSRect) {
    guard let host else { return }
    drawColors(active: NSApp.isActive && (host.isKeyWindow || host.isMainWindow), hovering: hovering)
  }
  /// Also used by the isolated bitmap check; active/hovered controls stay native.
  func drawColors(active: Bool, hovering: Bool) {
    guard Self.supplementsNativeColors(active: active, hovering: hovering) else { return }
    for button in buttons where button.isEnabled && !button.isHidden {
      let bounds = convert(button.bounds, from: button)
      let diameter = min(14, bounds.width, bounds.height)
      let circle = NSRect(x: bounds.midX - diameter / 2, y: bounds.midY - diameter / 2,
                          width: diameter, height: diameter)
      Self.fillColor.setFill()
      NSBezierPath(ovalIn: circle).fill()
      Self.borderColor.setStroke()
      let border = NSBezierPath(ovalIn: circle.insetBy(dx: 0.25, dy: 0.25))
      border.lineWidth = 0.5
      border.stroke()
    }
  }
}
