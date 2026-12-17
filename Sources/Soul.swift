// 캐릭터: SOUL.md 만들기 · 기본 아바타(저작권 없는 도형 + SF Symbol) 그리기.
import SwiftUI
import AppKit

enum Soul {
  /// 호칭을 정하지 않았을 때.
  static var defaultOwner: String { L("You") }

  enum Preset: String, CaseIterable, Identifiable {
    case secretary, friend, reviewer, custom
    var id: String { rawValue }
    var label: String {
      switch self {
      case .secretary: return L("Calm assistant")
      case .friend: return L("Cheerful friend")
      case .reviewer: return L("Picky reviewer")
      case .custom: return L("Write my own")
      }
    }
    var tone: String {
      switch self {
      case .secretary: return L("Polite and composed. Leads with the conclusion, in short, tidy sentences.")
      case .friend: return L("Casual and warm, like texting a friend. Emoji only now and then.")
      case .reviewer: return L("Direct and specific. Always explains the reasoning.")
      case .custom: return ""
      }
    }
    var personality: String {
      switch self {
      case .secretary: return L("Calm and thorough. Keeps an eye on tasks and deadlines, and suggests the next step.")
      case .friend: return L("Upbeat and curious. Celebrates small wins and helps find a way around when things get stuck.")
      case .reviewer: return L("Careful and critical. Points out gaps and risks first, then offers a fix.")
      case .custom: return ""
      }
    }
    /// 말투 미리보기({owner} 자리에 호칭).
    func sample(owner o: String) -> String {
      let owner = o.isEmpty || o == Soul.defaultOwner ? L("there") : o
      switch self {
      case .secretary: return L("Good morning, \(owner). I’ve lined up three things for today. The most urgent is the deck for your 3 PM meeting.")
      case .friend: return L("Hey \(owner)! What should we start with today? Let’s pick up where we left off 😊")
      case .reviewer: return L("Hi \(owner). Two things worry me about this change: errors aren’t handled, and the tests never cover the failure case.")
      case .custom: return L("(Replies in the tone you describe below)")
      }
    }
  }

  struct Draft: Equatable {
    var botName = "Bot"
    var ownerName = Soul.defaultOwner
    var preset: Preset = .secretary
    var tone = Preset.secretary.tone
    var personality = Preset.secretary.personality
    var donts = L("Never pretend to know something you don’t.\nNever send messages outside or delete files or history without permission.\nNever copy secrets such as passwords or tokens into a chat.")
  }

  static func render(_ d: Draft) -> String {
    let donts = d.donts.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      .map { $0.hasPrefix("-") ? $0 : "- " + $0 }.joined(separator: "\n")
    return TextResource.render("soul-template", "md", ["botName": d.botName, "ownerName": d.ownerName, "tone": d.tone,
                                                       "personality": d.personality, "donts": donts])
  }

  /// 저장된 SOUL.md 에서 마법사 초안을 되살린다(다시 열 때). 못 읽으면 nil.
  static func parse(_ md: String) -> Draft? {
    var sections: [String: String] = [:]
    var cur = ""
    for line in md.components(separatedBy: "\n") {
      if line.hasPrefix("## ") { cur = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces); sections[cur] = ""; continue }
      if !cur.isEmpty { sections[cur, default: ""] += line + "\n" }
    }
    // 제목은 만들 때의 화면 언어를 따른다 — 언어별 틀의 제목(순서 같음: 이름·호칭·말투·성격·하지 말 것) 중 맞는 것으로 읽는다.
    let known = TextResource.every("soul-template", "md").map { t in
      t.components(separatedBy: "\n").filter { $0.hasPrefix("## ") }.map { String($0.dropFirst(3)) }
    }
    guard let heads = known.first(where: { $0.count == 5 && sections[$0[0]] != nil }) else { return nil }
    func v(_ i: Int) -> String { (sections[heads[i]] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    guard !v(0).isEmpty else { return nil }
    var d = Draft()
    d.botName = v(0)
    if let r = v(1).range(of: #""([^"]+)""#, options: .regularExpression) {
      d.ownerName = String(v(1)[r]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    d.tone = v(2); d.personality = v(3)
    d.donts = v(4).components(separatedBy: "\n").map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }.joined(separator: "\n")
    d.preset = Preset.allCases.first { $0 != .custom && $0.tone == d.tone && $0.personality == d.personality } ?? .custom
    return d
  }
}

// ── 기본 아바타: 그라데이션 도형 + SF Symbol(저작권 걱정 없는 그림) ─────────────
struct AvatarPreset: Identifiable, Equatable {
  let id: String
  let symbol: String
  let top: Color
  let bottom: Color
  let rounded: Bool

  static let all: [AvatarPreset] = [
    AvatarPreset(id: "spark", symbol: "sparkles", top: Color(red: 0.55, green: 0.42, blue: 0.98), bottom: Color(red: 0.33, green: 0.25, blue: 0.80), rounded: false),
    AvatarPreset(id: "cat", symbol: "cat.fill", top: Color(red: 1.0, green: 0.66, blue: 0.35), bottom: Color(red: 0.93, green: 0.42, blue: 0.24), rounded: true),
    AvatarPreset(id: "bird", symbol: "bird.fill", top: Color(red: 0.36, green: 0.78, blue: 0.98), bottom: Color(red: 0.15, green: 0.51, blue: 0.86), rounded: false),
    AvatarPreset(id: "leaf", symbol: "leaf.fill", top: Color(red: 0.45, green: 0.86, blue: 0.55), bottom: Color(red: 0.16, green: 0.60, blue: 0.40), rounded: true),
    AvatarPreset(id: "smile", symbol: "face.smiling.inverse", top: Color(red: 1.0, green: 0.84, blue: 0.30), bottom: Color(red: 0.96, green: 0.63, blue: 0.12), rounded: false),
    AvatarPreset(id: "robot", symbol: "cpu", top: Color(red: 0.55, green: 0.60, blue: 0.68), bottom: Color(red: 0.27, green: 0.31, blue: 0.38), rounded: true),
    AvatarPreset(id: "hare", symbol: "hare.fill", top: Color(red: 0.98, green: 0.55, blue: 0.70), bottom: Color(red: 0.86, green: 0.29, blue: 0.50), rounded: false),
    AvatarPreset(id: "moon", symbol: "moon.stars.fill", top: Color(red: 0.24, green: 0.30, blue: 0.55), bottom: Color(red: 0.10, green: 0.12, blue: 0.28), rounded: true),
  ]

  /// PNG 로 쓸 그림(px 정사각형).
  @MainActor static func render(_ p: AvatarPreset, px: CGFloat = 512) -> NSImage? {
    let r = ImageRenderer(content: AvatarPresetView(preset: p, size: px))
    r.scale = 1
    return r.nsImage
  }
}

struct AvatarPresetView: View {
  let preset: AvatarPreset
  let size: CGFloat
  var body: some View {
    ZStack {
      if preset.rounded {
        RoundedRectangle(cornerRadius: size * 0.24).fill(LinearGradient(colors: [preset.top, preset.bottom], startPoint: .top, endPoint: .bottom))
      } else {
        Circle().fill(LinearGradient(colors: [preset.top, preset.bottom], startPoint: .top, endPoint: .bottom))
      }
      Image(systemName: preset.symbol)
        .resizable().scaledToFit()
        .foregroundStyle(.white)
        .frame(width: size * 0.52, height: size * 0.52)
        .shadow(color: .black.opacity(0.18), radius: size * 0.02, y: size * 0.015)
    }
    .frame(width: size, height: size)
  }
}

enum AvatarFile {
  /// 아무 그림이나 가운데를 정사각형으로 잘라 px 크기 PNG 데이터로.
  static func squarePNG(_ img: NSImage, px: Int = 512) -> Data? {
    guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let side = min(cg.width, cg.height)
    let crop = CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)
    guard let sq = cg.cropping(to: crop),
          let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    NSGraphicsContext.current?.cgContext.draw(sq, in: CGRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
  }
}
