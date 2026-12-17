// 앱 아이콘 만들기(저작권 없는 기본 도형): 말풍선 + 반짝이. 사용법: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data? {
  guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let s = CGFloat(px)
  let inset = s * 0.1
  let bg = NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset), xRadius: s * 0.18, yRadius: s * 0.18)
  NSGradient(starting: NSColor(srgbRed: 0.55, green: 0.42, blue: 0.98, alpha: 1), ending: NSColor(srgbRed: 0.30, green: 0.22, blue: 0.78, alpha: 1))!
    .draw(in: bg, angle: -90)
  // 말풍선
  let b = NSBezierPath(roundedRect: NSRect(x: s * 0.24, y: s * 0.34, width: s * 0.52, height: s * 0.38), xRadius: s * 0.12, yRadius: s * 0.12)
  b.move(to: NSPoint(x: s * 0.34, y: s * 0.36)); b.line(to: NSPoint(x: s * 0.30, y: s * 0.24)); b.line(to: NSPoint(x: s * 0.46, y: s * 0.35))
  NSColor.white.setFill(); b.fill()
  // 점 세 개
  NSColor(srgbRed: 0.42, green: 0.32, blue: 0.88, alpha: 1).setFill()
  for i in 0..<3 {
    let r = s * 0.035
    NSBezierPath(ovalIn: NSRect(x: s * (0.38 + 0.12 * CGFloat(i)) - r, y: s * 0.53 - r, width: 2 * r, height: 2 * r)).fill()
  }
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
  try? draw(px)?.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
