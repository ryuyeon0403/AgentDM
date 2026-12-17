// 새 채팅(⌘N · 사이드바 '+ 새 채팅'): 팝업 없이 바로 빈 채팅을 만들고 고른 뒤 입력칸에 포커스.
// 만들기는 chat.sh new 와 같은 Chats.create. 봇에게는 아무것도 보내지 않는다 —
// 오너가 첫 메시지를 쓰면 입력칸의 기존 경로(ownerSays)로 가고, 그때 제목이 첫 줄로 바뀐다.
import SwiftUI
import AppKit

enum NewChat {
  static let defaultTitle = "새 채팅"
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
  @discardableResult
  static func create(store: Store) -> String {
    let key = nextKey()
    Chats.create(key, title: defaultTitle, headline: defaultTitle)
    log("newchat key=\(key)")
    store.reload()
    store.selected = key
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { App.shared.focusInput() }
    return key
  }

  /// 첫 메시지: 아직 기본 제목인 새 채팅이면 제목을 그 첫 줄(앞 30자)로.
  static func retitleIfNeeded(_ key: String, firstMessage text: String) {
    guard key.hasPrefix(keyPrefix) else { return }
    let m = Chats.meta(key)
    guard (m["title"] ?? "") == defaultTitle,
          !Chats.read(key).contains(where: { $0.from == "owner" }) else { return }
    let line = text.split(separator: "\n", omittingEmptySubsequences: true).first
      .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
    guard !line.isEmpty else { return }
    Chats.writeMeta(key, title: String(line.prefix(30)), summary: m["summary"] ?? "", url: m["url"] ?? "")
  }
}

/// 사이드바 위 '새 채팅' 버튼.
struct NewChatButton: View {
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: "plus").font(.system(size: 11, weight: .bold))
        Text("새 채팅").font(.system(size: 12, weight: .semibold))
      }
      .foregroundStyle(Pal.accent)
      .padding(.horizontal, 8).frame(height: 26)
      .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Pal.text.opacity(0.10) : Color.clear))
    }
    .buttonStyle(.plain).help("새 채팅 (⌘N)").onHover { hover = $0 }
  }
}
