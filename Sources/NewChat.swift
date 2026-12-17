// 새 채팅(⌘N · 사이드바 '+ 새 채팅'): 팝업 없이 바로 빈 채팅을 만들고 고른 뒤 입력칸에 포커스.
// 만들기는 chat.sh new 와 같은 Chats.create. 봇에게는 아무것도 보내지 않는다 —
// 오너가 첫 메시지를 쓰면 입력칸의 기존 경로(ownerSays)로 가고, 그때 제목이 첫 줄로 바뀐다.
import SwiftUI
import AppKit

enum NewChat {
  static let defaultTitle = L("New Chat")
  static let keyPrefix = "CHAT-"

  /// 있는 채팅(활성·정리됨)이거나 파일이 남아 있으면 true.
  static func taken(_ key: String) -> Bool {
    Chats.exists(Chats.jsonl(key)) || Chats.exists(Chats.metaPath(key)) || Chats.isArchived(key)
  }

  /// CHAT-yyMMdd-HHmm, 겹치면 -2, -3 …
  static func nextKey(now: Date = Date(), taken: (String) -> Bool = taken) -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyMMdd-HHmm"
    let base = keyPrefix + f.string(from: now)
    var k = base, n = 2
    while taken(k) { k = "\(base)-\(n)"; n += 1 }
    return k
  }

  /// 빈 채팅을 만들고 고른 뒤 입력칸에 포커스. 만든 KEY 를 돌려준다.
  /// engine: 이 채팅이 쓸 엔진(nil 이면 지금 기본 엔진). 만들 때 meta "engine" 에 적어 둔다 — 나중에 기본 엔진이 바뀌어도 이 채팅은 그대로.
  @discardableResult
  static func create(store: Store, engine: EngineKind? = nil) -> String {
    let key = nextKey()
    Chats.create(key, title: defaultTitle, headline: defaultTitle)
    let k = engine ?? EngineStatus.defaultKind
    Chats.setMetaValue(key, "engine", k.rawValue)
    log("newchat key=\(key) engine=\(k.rawValue)")
    store.reload()
    store.selected = key
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { App.shared.focusInput() }
    return key
  }

  /// 첫 메시지: 아직 기본 제목인 새 채팅이면 제목을 그 첫 줄(앞 30자)로.
  static func retitleIfNeeded(_ key: String, firstMessage text: String) {
    guard key.hasPrefix(keyPrefix) else { return }
    let m = Chats.meta(key)
    guard AppLanguage.every("New Chat").contains(m["title"] ?? ""),   // 만든 뒤 화면 언어를 바꿨어도
          !Chats.read(key).contains(where: { $0.from == "owner" }) else { return }
    let line = text.split(separator: "\n", omittingEmptySubsequences: true).first
      .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
    guard !line.isEmpty else { return }
    Chats.writeMeta(key, title: String(line.prefix(30)), summary: m["summary"] ?? "", url: m["url"] ?? "")
  }
}

/// 사이드바 위 '새 채팅' 버튼. 엔진이 둘 다 깔려 있으면 옆 작은 메뉴로 엔진을 골라 만든다.
struct NewChatButton: View {
  let action: () -> Void
  var pick: ((EngineKind) -> Void)? = nil
  @ObservedObject private var engines = EngineStatus.shared
  @State private var hover = false
  var body: some View {
    HStack(spacing: 0) {
      button
      if let pick, engines.installed.count > 1 {
        Menu {
          ForEach(EngineKind.allCases) { k in
            Button(k == EngineStatus.defaultKind ? L("New Chat with \(k.label) (default)") : L("New Chat with \(k.label)")) { pick(k) }
          }
        } label: {
          Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 16)
        .foregroundStyle(Pal.accent).help(L("New chat with a specific engine"))
      }
    }
  }
  // 사이드바가 좁거나 문구가 긴 언어에서는 글자를 빼고 + 만 남긴다.
  private var button: some View {
    ViewThatFits(in: .horizontal) {
      labeled(true)
      labeled(false)
    }
  }
  private func labeled(_ showText: Bool) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: "plus").font(.system(size: showText ? 11 : 13, weight: .bold))
        if showText { Text(L("New Chat")).font(.system(size: 12, weight: .semibold)) }
      }
      .foregroundStyle(Pal.accent)
      .padding(.horizontal, 8).frame(height: 26)
      .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Pal.text.opacity(0.10) : Color.clear))
    }
    .buttonStyle(.plain).fixedSize().help(L("New Chat (⌘N)")).onHover { hover = $0 }
  }
}
