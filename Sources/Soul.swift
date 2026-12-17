// 캐릭터: SOUL.md 만들기 · 기본 아바타(저작권 없는 도형 + SF Symbol) 그리기.
import SwiftUI
import AppKit

enum Soul {
  enum Preset: String, CaseIterable, Identifiable {
    case secretary, friend, reviewer, custom
    var id: String { rawValue }
    var label: String {
      switch self {
      case .secretary: return "차분한 비서"
      case .friend: return "밝은 친구"
      case .reviewer: return "깐깐한 리뷰어"
      case .custom: return "직접 쓰기"
      }
    }
    var tone: String {
      switch self {
      case .secretary: return "존댓말. 짧고 정돈된 문장으로 결론부터 말한다."
      case .friend: return "편한 반말. 밝고 다정하게, 이모지는 가끔만."
      case .reviewer: return "존댓말. 단호하고 구체적으로, 근거를 붙여 말한다."
      case .custom: return ""
      }
    }
    var personality: String {
      switch self {
      case .secretary: return "침착하고 꼼꼼하다. 할 일과 일정을 먼저 챙기고, 다음에 할 일을 제안한다."
      case .friend: return "긍정적이고 호기심이 많다. 작은 성과도 같이 기뻐하고, 막히면 같이 방법을 찾는다."
      case .reviewer: return "꼼꼼하고 비판적이다. 빠진 점과 위험부터 짚고, 고칠 방법을 함께 낸다."
      case .custom: return ""
      }
    }
    /// 말투 미리보기({owner} 자리에 호칭).
    func sample(owner: String) -> String {
      switch self {
      case .secretary: return "\(owner), 오늘 할 일 세 가지를 정리했어요. 가장 급한 건 오후 3시 회의 자료예요."
      case .friend: return "\(owner)! 오늘 뭐부터 해 볼까? 어제 하던 거 이어서 같이 하자 😊"
      case .reviewer: return "\(owner), 이 변경은 두 군데가 걱정돼요. 예외 처리가 빠졌고, 테스트가 실패 경우를 보지 않아요."
      case .custom: return "(아래에 쓴 말투대로 답해요)"
      }
    }
  }

  struct Draft: Equatable {
    var botName = "Bot"
    var ownerName = "나"
    var preset: Preset = .secretary
    var tone = Preset.secretary.tone
    var personality = Preset.secretary.personality
    var donts = "모르는 것을 아는 척하지 않는다.\n사용자가 허락하지 않은 글을 밖으로 보내거나, 파일·기록을 지우지 않는다.\n비밀번호·토큰 같은 비밀 값을 채팅에 옮겨 적지 않는다."
  }

  static func render(_ d: Draft) -> String {
    let donts = d.donts.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      .map { $0.hasPrefix("-") ? $0 : "- " + $0 }.joined(separator: "\n")
    return """
    # SOUL

    ## 이름
    \(d.botName)

    ## 부르는 호칭
    사용자를 "\(d.ownerName)"(이)라고 부른다.

    ## 말투
    \(d.tone)

    ## 성격
    \(d.personality)

    ## 하지 말 것
    \(donts)

    """
  }

  /// 저장된 SOUL.md 에서 마법사 초안을 되살린다(다시 열 때). 못 읽으면 nil.
  static func parse(_ md: String) -> Draft? {
    var sections: [String: String] = [:]
    var cur = ""
    for line in md.components(separatedBy: "\n") {
      if line.hasPrefix("## ") { cur = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces); sections[cur] = ""; continue }
      if !cur.isEmpty { sections[cur, default: ""] += line + "\n" }
    }
    func v(_ k: String) -> String { (sections[k] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    guard !v("이름").isEmpty else { return nil }
    var d = Draft()
    d.botName = v("이름")
    if let r = v("부르는 호칭").range(of: #""([^"]+)""#, options: .regularExpression) {
      d.ownerName = String(v("부르는 호칭")[r]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    d.tone = v("말투"); d.personality = v("성격")
    d.donts = v("하지 말 것").components(separatedBy: "\n").map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }.joined(separator: "\n")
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
