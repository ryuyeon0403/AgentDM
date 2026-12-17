// 채팅창 (Teams 채팅과 비슷한 배치): 왼쪽 채팅 목록 · 오른쪽 헤더/메시지/작성 상자.
import SwiftUI
import AppKit
import ImageIO
import CoreText
import UniformTypeIdentifiers

/// 봇 그림: 봇 홈의 avatar.png(마법사가 만든다). 없으면 기본 그림.
var avatarImage: NSImage? = loadAvatar()
func loadAvatar() -> NSImage? {
  if let i = NSImage(contentsOfFile: BotHome.avatarPath) { return i }
  guard Thread.isMainThread else { return nil }
  return MainActor.assumeIsolated { AvatarPreset.all.first.flatMap { AvatarPreset.render($0, px: 256) } }
}
/// 마법사에서 그림을 바꾼 뒤 부른다.
func reloadAvatar() {
  avatarImage = loadAvatar()
  mascotFrames = avatarImage.map { [smallImage($0)] } ?? []
}

// ── 색 (라이트/다크) ──────────────────────────────────────────────────────
func dyn(_ light: UInt32, _ dark: UInt32) -> Color { dynA(light, 1, dark, 1) }
/// 라이트/다크 색(불투명도 포함).
func dynA(_ light: UInt32, _ la: CGFloat, _ dark: UInt32, _ da: CGFloat) -> Color {
  func c(_ v: UInt32, _ a: CGFloat) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
  }
  return Color(nsColor: NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c(dark, da) : c(light, la) })
}

/// AgentDM 팔레트(대화 영역·헤더·작성 상자) — 라이트/다크. 본문 글자 대비는 WCAG AA(4.5:1) 이상.
///   라이트: 흰 바탕 · 먹색 글자 · 하늘파랑 강조     다크: 짙은 남회색 바탕 · 밝은 회색 글자 · 밝은 하늘파랑 강조
enum ChatPal {
  static let bg = dyn(0xFFFFFF, 0x1A1F27)
  static let text = dyn(0x1E232A, 0xD5D9DF)
  static let name = dyn(0x12161B, 0xECEEF1)
  static let sub = dyn(0x5A6472, 0x9AA3AF)
  static let hover = dyn(0xF5F7FA, 0x222833)
  static let divider = dynA(0x1E232A, 0.13, 0xFFFFFF, 0.13)
  static let border = dynA(0x1E232A, 0.30, 0xFFFFFF, 0.30)
  static let borderFocus = dynA(0x1E232A, 0.50, 0xFFFFFF, 0.50)
  static let link = dyn(0x1A5FC8, 0x6AA6FF)
  /// 브랜드 강조(보내기 버튼 · 선택 줄 · 강조 아이콘).
  static let brand = Color(red: 0x2B / 255.0, green: 0x64 / 255.0, blue: 0xD6 / 255.0)
  static let send = brand
  static let sendOff = dynA(0x1E232A, 0.10, 0xFFFFFF, 0.10)
  static let icon = dynA(0x1E232A, 0.70, 0xFFFFFF, 0.70)
  static let btnHover = dynA(0x1E232A, 0.06, 0xFFFFFF, 0.08)
}

/// 글자 크기·굵기 — 글꼴은 여기 한 곳. 시스템 글꼴(SF Pro)에 한글은 Apple SD Gothic Neo 같은 굵기로 이어 그린다
/// (cascade 목록을 명시 — 기본 대체는 굵기를 들쭉날쭉하게 고를 때가 있다). 따로 넣는 글꼴 파일은 없다.
enum AppFont {
  enum Face {
    case regular, bold, black
    var korean: String { self == .regular ? "AppleSDGothicNeo-Regular" : self == .bold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Heavy" }
    var system: NSFont.Weight { self == .regular ? .regular : self == .bold ? .bold : .heavy }
  }

  static func ns(_ size: CGFloat, _ face: Face = .regular) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: face.system)
    let d = base.fontDescriptor.addingAttributes([
      .cascadeList: [NSFontDescriptor(fontAttributes: [.name: face.korean, .size: size])],
    ])
    return NSFont(descriptor: d, size: size) ?? base
  }
  static func make(_ size: CGFloat, _ face: Face = .regular) -> Font { Font(ns(size, face) as CTFont) }

  static let body = make(15)                 // 15 / 줄 높이 22
  static let bodyLineSpacing: CGFloat = 4
  static let small = make(13)                // 알림(system) 글
  static let name = make(15, .black)
  static let time = make(12)
  static let title = make(18, .black)
  static let subtitle = make(13)
  static let sideRow = make(15)
  static let sideRowStrong = make(15, .black)   // 안 읽은 줄·선택 줄
  static let sideSub = make(13)
  static let sideSubStrong = make(13, .bold)
  static let appTitle = make(18, .black)
  static let datePill = make(13, .bold)
  static let composer = ns(15)
  static let placeholder = make(15)
}

/// 화면 모드(시스템/라이트/다크) — UserDefaults "appearanceMode". 앱 전체(NSApp.appearance)에 건다.
enum AppearanceMode: String, CaseIterable {
  case system, light, dark
  var label: String { self == .system ? L("System") : self == .light ? L("Light") : L("Dark") }
  static var current: AppearanceMode { AppearanceMode(rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? "") ?? .system }
  static func apply(_ m: AppearanceMode = current) {
    NSApp.appearance = m == .system ? nil : NSAppearance(named: m == .light ? .aqua : .darkAqua)
    log("appearance mode=\(m.rawValue)")
  }
}
enum Pal {
  static let sidebar = dyn(0xF0F0F0, 0x1A1A1A)
  // 대화 영역·헤더는 흰 배경(다크는 짙은 남회색) 한 장.
  static let chatBg = ChatPal.bg
  static let header = ChatPal.bg
  /// 메시지에 마우스를 올렸을 때 옅은 배경.
  static let msgHover = ChatPal.hover
  static let rowSel = dyn(0xFFFFFF, 0x2E2E2E)
  static let rowHover = dyn(0xE6E6E6, 0x262626)
  static let botBubble = dyn(0xFFFFFF, 0x2B2B2B)
  static let myBubble = dyn(0xE8EBFA, 0x33355A)
  static let accent = dyn(0x2B64D6, 0x6AA6FF)
  static let line = dyn(0xE0E0E0, 0x333333)
  static let box = dyn(0xFFFFFF, 0x292929)
  static let boxBorder = dyn(0xD1D1D1, 0x3C3C3C)
  static let text = dyn(0x242424, 0xEDEDED)
  static let sub = dyn(0x616161, 0xADADAD)
  static let faint = dyn(0x8A8A8A, 0x8A8A8A)
  static let search = dyn(0xFFFFFF, 0x2A2A2A)
  /// 주의(안 읽은 개수 배지 등) — 주황.
  static let warning = dyn(0xE8890C, 0xF0A030)
}

/// 사이드바: 진한 남색 슬레이트. 라이트 #1C2633 · 다크 #12161C, 선택 #2B64D6(브랜드 하늘파랑).
/// 사이드바 안은 다크 색 체계로 고정해 Pal 글자색이 밝은 쪽으로 풀리게 하고, 배경·선택·글자는 여기 색을 쓴다.
enum SidePal {
  static let bg = dyn(0x1C2633, 0x12161C)
  static let sel = ChatPal.brand
  static let inColumn = Color.white.opacity(0.12)
  static let hover = Color.white.opacity(0.07)
  static let search = Color.white.opacity(0.10)
  static let searchLine = Color.white.opacity(0.14)
  static let selText = Color.white
  static let selSub = Color.white.opacity(0.85)
  /// 행 글자(읽음) · 섹션 머리: 흰 70%. 안 읽은 행은 흰색 굵게.
  static let text = Color.white.opacity(0.70)
  static let strong = Color.white
}

// ── 시간 표시 ──
enum When {
  static let cal = Calendar.current
  /// 로캘을 따르는 서식: 오전/오후 · 12/24시간 · 월일 순서는 시스템 설정과 화면 언어대로.
  static func fmt(_ template: String) -> DateFormatter { let d = DateFormatter(); d.locale = .current; d.setLocalizedDateFormatFromTemplate(template); return d }
  static let hm = fmt("jmm"), md = fmt("Md"), full = fmt("yMMMMdEEEE")
  /// 목록: 오늘이면 시각, 어제, 그 전은 날짜.
  static func short(_ d: Date) -> String {
    if d == .distantPast { return "" }
    if cal.isDateInToday(d) { return hm.string(from: d) }
    if cal.isDateInYesterday(d) { return L("Yesterday") }
    return md.string(from: d)
  }
  static func day(_ d: Date) -> String {
    if cal.isDateInToday(d) { return L("Today") }
    if cal.isDateInYesterday(d) { return L("Yesterday") }
    return full.string(from: d)
  }
}

/// 티켓 아바타: 프로젝트 키 앞 두 글자, 키마다 고정 색.
struct TicketAvatar: View {
  let key: String
  var size: CGFloat = 36
  static let colors: [UInt32] = [0x5B5FC7, 0x0F7B6C, 0xC4314B, 0xCA5010, 0x8764B8, 0x038387, 0x4F6BED, 0x986F0B]

  /// 아바타 글자: Jira 번호(ABC-589 → 589, 4자리 이상은 뒤 3자리), 번호가 없으면 앞 2글자.
  static func label(_ key: String) -> String {
    let num = key.split(separator: "-").last.map(String.init) ?? ""
    if !num.isEmpty, num.allSatisfy(\.isNumber), key.contains("-") { return String(num.suffix(3)) }
    let letters = key.filter { $0.isLetter || $0.isNumber }
    return String(letters.prefix(2)).uppercased()
  }

  /// 색은 키(전체)로 고정.
  static func color(_ key: String) -> UInt32 {
    let h = key.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
    return colors[h % colors.count]
  }

  var body: some View {
    let v = Self.color(key), text = Self.label(key)
    ZStack {
      RoundedRectangle(cornerRadius: size * 4 / 36).fill(Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255))
      Text(text).font(.system(size: size * (text.count >= 3 ? 0.31 : 0.36), weight: .bold, design: .rounded)).foregroundStyle(.white)
        .monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
      if let a = avatarImage {
        Image(nsImage: a).resizable().frame(width: size * 0.42, height: size * 0.42).clipShape(Circle())
          .overlay(Circle().strokeBorder(SidePal.bg, lineWidth: 1.5))
          .offset(x: size * 0.34, y: size * 0.34)
      }
    }
    .frame(width: size, height: size)
  }
}

struct BotAvatar: View {
  var size: CGFloat = 32
  /// nil = 동그라미, 값 = 둥근 네모(메시지 아바타).
  var corner: CGFloat? = nil
  var body: some View {
    if let corner {
      Group {
        if let a = avatarImage { Image(nsImage: a).resizable() } else { Pal.faint.opacity(0.3) }
      }
      .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: corner))
    } else {
      if let a = avatarImage { Image(nsImage: a).resizable().frame(width: size, height: size).clipShape(Circle()) }
      else { Circle().fill(Pal.faint.opacity(0.3)).frame(width: size, height: size) }
    }
  }
}

// ── 전체 ──────────────────────────────────────────────────────────────────
struct RootView: View {
  @ObservedObject var store: Store
  @ObservedObject private var imagePreview = ImagePreviewState.shared
  /// 목록 구분선을 끄는 중의 폭(끝나면 store.sidebarWidth 에 저장).
  @State private var liveSidebar: CGFloat?
  @State private var sidebarStart: CGFloat = 0

  var colCount: Int { store.multiColumn ? store.columns.count : 0 }
  /// 목록 폭: 저장된 값, 단 대화 영역 최소폭을 남기도록(창이 최소 크기보다 좁게 놓인 경우 대비).
  func sidebarW(_ total: CGFloat) -> CGFloat {
    let mainMin = SplitLayout.minContentWidth(sidebar: 0, columns: colCount) - SplitLayout.line
    let hi = max(SplitLayout.sidebarMin, min(SplitLayout.sidebarMax, total - SplitLayout.line - mainMin))
    return min(hi, max(SplitLayout.sidebarMin, liveSidebar ?? store.sidebarWidth))
  }

  var body: some View {
    // 사용량은 창 맨 아래 한 줄(상태 막대)로. 목록 위에 두면 화면을 가린다.
    VStack(spacing: 0) {
    GeometryReader { geo in
    let sw = sidebarW(geo.size.width)
    HStack(spacing: 0) {
      Sidebar(store: store).frame(width: sw)
      SplitHandle(onBegin: { sidebarStart = sw },
                  onDrag: { dx in liveSidebar = sidebarStart + dx },
                  onEnd: { if liveSidebar != nil { store.sidebarWidth = sidebarW(geo.size.width) }; liveSidebar = nil },
                  onDouble: { store.sidebarWidth = SplitLayout.sidebarDefault },
                  tip: L("Drag to resize the sidebar · Double-click to reset"))
      Group {
        if store.multiColumn && !store.columns.isEmpty {
          ColumnsView(store: store)
        } else if let t = store.current {
          ChatView(store: store, ticket: t).clipShape(RoundedRectangle(cornerRadius: 8)).id(t.key)
        } else {
          VStack(spacing: 10) {
            BotAvatar(size: 72)
            Text(L("No chats yet")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Pal.text)
            Text(L("Press ⌘N to start one. Jira issues assigned to you show up here as chats too.")).font(.system(size: 12.5)).foregroundStyle(Pal.sub)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity).background(Pal.chatBg)
          .clipShape(RoundedRectangle(cornerRadius: 8))
        }
      }
      // 카드 배치: 대화는 사이드바 바탕 위 둥근 카드(r8), 위·오른쪽·아래 6pt 틈.
      .frame(width: max(0, geo.size.width - sw - SplitLayout.line - SplitLayout.inset), height: max(0, geo.size.height - 2 * SplitLayout.inset))
      .padding(.vertical, SplitLayout.inset)
    }
    .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
    .background(SidePal.bg)
    }
    UsageStatusBar()
    }
    // 창 최소 크기: 목록 + 열 n개 최소폭(열 수·목록 폭이 바뀔 때만). 창이 그보다 좁으면 넓혀 준다(잘리지 않게).
    .onAppear { App.shared.applyMinContentWidth(SplitLayout.minContentWidth(sidebar: store.sidebarWidth, columns: colCount)) }
    .onChange(of: SplitLayout.minContentWidth(sidebar: store.sidebarWidth, columns: colCount)) { _, w in App.shared.applyMinContentWidth(w) }
    .overlay(alignment: .bottom) {
      if let t = store.toast {
        ArchiveToastView(toast: t) { withAnimation(.easeOut(duration: 0.2)) { store.undoArchive() } }
          .padding(.bottom, 96)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.easeOut(duration: 0.2), value: store.toast)
    .overlay(alignment: .top) {
      if let n = store.notice {
        Text(n).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
          .padding(.horizontal, 14).padding(.vertical, 8)
          .background(Capsule().fill(Color.black.opacity(0.78)))
          .padding(.top, 54)
          .transition(.opacity)
      }
    }
    .animation(.easeOut(duration: 0.2), value: store.notice)
    .overlay {
      if let path = imagePreview.path {
        ImageLightbox(path: path, close: imagePreview.close).id(path)
      }
    }
    .ignoresSafeArea()
  }
}

// ── 왼쪽: 채팅 목록 ───────────────────────────────────────────────────────
/// 앱(main.swift)이 채운다 — 사이드바 '대시보드' 버튼.
var openDashboardAction: (() -> Void)?

struct HeaderIconButton: View {
  let icon: String
  let tip: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(hover ? Pal.text : Pal.sub)
        .frame(width: 28, height: 26).background(RoundedRectangle(cornerRadius: 6).fill(hover ? Pal.text.opacity(0.10) : Color.clear))
    }
    .buttonStyle(.plain).help(tip).onHover { hover = $0 }
  }
}

/// 사이드바 머리: 화면 모드 고르기(시스템 · 라이트 · 다크). UserDefaults "appearanceMode" 에 저장.
struct AppearanceMenu: View {
  @AppStorage("appearanceMode") private var mode = AppearanceMode.system.rawValue
  var body: some View {
    Menu {
      Picker(L("Appearance"), selection: $mode) {
        ForEach(AppearanceMode.allCases, id: \.rawValue) { m in Text(m.label).tag(m.rawValue) }
      }
      .pickerStyle(.inline)
    } label: {
      Image(systemName: "circle.lefthalf.filled").font(.system(size: 13, weight: .medium))
    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    .foregroundStyle(SidePal.text)
    .frame(width: 28, height: 26)
    .help(L("Appearance: System · Light · Dark"))
    .onChange(of: mode) { _, v in AppearanceMode.apply(AppearanceMode(rawValue: v) ?? .system) }
  }
}

struct Sidebar: View {
  @ObservedObject var store: Store
  /// 실제 화면 모드(사이드바 안은 다크로 고정되므로 바깥에서 읽어 선택 줄 색에 쓴다).
  @Environment(\.colorScheme) private var scheme
  @AppStorage("showArchived") private var showArchived = false

  /// 목록 클릭: ⌘클릭 = 옆에 열(여러 열 보기로), 그냥 클릭 = 한 채팅이면 그 채팅 / 여러 열이면 포커스된 열을 그 채팅으로.
  static func click(_ store: Store, _ key: String) {
    if NSEvent.modifierFlags.contains(.command) { store.addColumn(key) } else { store.pick(key) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // 신호등 버튼 자리
      Color.clear.frame(height: 30)
      HStack(spacing: 6) {
        Text(L("Chats")).font(AppFont.appTitle).foregroundStyle(SidePal.strong).lineLimit(1).fixedSize()
        Spacer(minLength: 0)
        NewChatButton(action: { NewChat.create(store: store) }, pick: { NewChat.create(store: store, engine: $0) })
        AppearanceMenu()
        HeaderIconButton(icon: store.multiColumn ? "rectangle.split.3x1.fill" : "rectangle.split.3x1",
                         tip: store.multiColumn ? L("Back to a single chat (⌘\\)") : L("Show chats side by side (⌘\\) · ⌘-click a chat to add a column")) {
          withAnimation(.easeOut(duration: 0.15)) { store.toggleMultiColumn() }
        }
        HeaderIconButton(icon: "square.grid.2x2", tip: L("Jira Dashboard (⌘D)")) { openDashboardAction?() }
      }
      .padding(.leading, 16).padding(.trailing, 12).padding(.bottom, 10)
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Pal.faint)
        TextField(L("Search"), text: $store.query).textFieldStyle(.plain).font(.system(size: 13))
        if !store.query.isEmpty {
          Button { store.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Pal.faint) }.buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 10).frame(height: 30)
      .background(SidePal.search, in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SidePal.searchLine))
      .padding(.horizontal, 12).padding(.bottom, 8)
      ScrollView {
        // 일반 VStack(채팅 수십 개) — Lazy 캐시의 배치↔단계 되먹임(2026-12-11 멈춤)을 목록에서도 피한다.
        VStack(spacing: 2) {
          if store.query.trimmingCharacters(in: .whitespaces).isEmpty {
            // 트리: store.rows 는 목록·접기·선택이 바뀔 때만 다시 만들어진다(여기서는 그대로 그리기만).
            ForEach(store.rows) { r in
              let t = r.ticket
              ChatRow(t: t, selected: store.selected == t.key, unread: store.unread(t), unreadCount: store.unreadCount(t), working: store.working(t.key), deploy: store.deploy[t.key],
                      depth: r.depth,
                      group: r.childCount == 0 ? nil : ChatRow.TreeGroup(
                        count: r.childCount, expanded: r.expanded,
                        working: store.anyWorking(r.descendants), unread: store.anyUnread(r.descendants),
                        toggle: { withAnimation(.easeOut(duration: 0.15)) { store.toggleCollapsed(t.key) } }),
                      onArchive: { withAnimation(.easeOut(duration: 0.2)) { store.archive(t.key) } },
                      onDelete: { store.requestDelete(t.key) },
                      inColumn: store.multiColumn && store.columns.contains(t.key), light: scheme == .light,
                      onOpenBeside: { store.addColumn(t.key) }) { Sidebar.click(store, t.key) }
                .id("active-\(t.key)")
            }
          } else {
            // 검색 중에는 일렬로(맞는 것만).
            ForEach(store.filtered) { t in
              ChatRow(t: t, selected: store.selected == t.key, unread: store.unread(t), unreadCount: store.unreadCount(t), working: store.working(t.key), deploy: store.deploy[t.key],
                      onArchive: { withAnimation(.easeOut(duration: 0.2)) { store.archive(t.key) } },
                      onDelete: { store.requestDelete(t.key) },
                      inColumn: store.multiColumn && store.columns.contains(t.key), light: scheme == .light,
                      onOpenBeside: { store.addColumn(t.key) }) { Sidebar.click(store, t.key) }
                .id("active-\(t.key)")
            }
          }
          // 맨 아래: 정리된 채팅(흐리게) — 펼치면 '목록으로 되돌리기'
          if !store.filteredArchived.isEmpty {
            Button { withAnimation(.easeOut(duration: 0.15)) { showArchived.toggle() } } label: {
              HStack(spacing: 6) {
                Image(systemName: showArchived ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                Text(L("Archived \(store.filteredArchived.count)")).font(.system(size: 12, weight: .semibold))
                Spacer()
              }
              .foregroundStyle(SidePal.text).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showArchived {
              ForEach(store.filteredArchived) { t in
                ChatRow(t: t, selected: false, unread: false, deploy: store.deploy[t.key], archivedStyle: true,
                        onRestore: { withAnimation(.easeOut(duration: 0.2)) { store.restore(t.key) } },
                        onDelete: { store.requestDelete(t.key) }) {}
                  .id("archived-\(t.key)")
              }
            }
          }
          if store.filtered.isEmpty && !store.query.isEmpty {
            Text(L("No results for “\(store.query)”")).font(.system(size: 12)).foregroundStyle(Pal.faint).padding(.top, 20)
          }
        }
        .padding(.horizontal, 8).padding(.bottom, 8)
      }
      // 맨 아래 고정(스크롤과 무관): 워커가 일하는 중이면 카드
      if !store.workers.isEmpty {
        WorkersCard(workers: store.workers)
          .padding(.horizontal, 10).padding(.bottom, 10).padding(.top, 4)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.easeOut(duration: 0.25), value: store.workers.map(\.id))
    // 진한 사이드바: 안의 Pal 글자·아이콘 색이 밝은 쪽(다크 값)으로 풀리게 고정(시스템이 라이트 모드여도).
    .environment(\.colorScheme, .dark)
    // 배경은 고정 바깥에서 — 실제 화면 모드로 라이트 #1C2633 / 다크 #12161C 가 골라지게.
    .background(SidePal.bg)
  }
}

// ── 워커 작업 중: 노트북을 두드리는 펭귄 ─────────────────────────────────
enum Desk {
  static let card = dyn(0xFFFFFF, 0x262626)
  static let lid = dyn(0xC9CDD6, 0x5A5F6B)
  static let lidEdge = dyn(0xA7ACB8, 0x777D8A)
  static let base = dyn(0xB4B9C4, 0x6B7080)
  static let desk = dyn(0xEDE7DD, 0x34302A)
  static let drop = dyn(0x5AB4F0, 0x7CC8FF)
  static let gear = dyn(0x8A8FA0, 0xB0B6C6)
  static let key = dyn(0x5B5FC7, 0xA9ABFF)
}

struct TypingPenguin: View {
  @Environment(\.accessibilityReduceMotion) private var reduce
  var body: some View {
    // TimelineView+Canvas 대신 AppKit 뷰가 직접 그린다 — 매 프레임이 SwiftUI 그래프·대화 목록 레이아웃을 건드리지 않게.
    AnimCanvas(fps: ANIM_FPS, still: reduce || forceReduceMotion) { gc, size, t, still in Self.draw(gc, size, t: t, still: still) }
    .accessibilityLabel(L("\(DISPLAY_NAME)’s workers are busy"))
  }

  static func draw(_ gc0: Painter, _ size: CGSize, t: Double, still: Bool) {
    var gc = gc0
    let w = size.width, h = size.height
    let deskY = h * 0.86
    gc.fill(Path(CGRect(x: 0, y: deskY, width: w, height: h - deskY)), with: .color(Desk.desk))
    // 봇 그림: 노트북 뒤에서 얼굴, 타자 박자에 살짝 끄덕
    let pw = h * 0.78, cx = w * 0.5
    let nod = still ? 0 : CGFloat(abs(sin(t * .pi * 4))) * 1.2
    if let img = mascot(t, still: still) {
      gc.draw(img, in: CGRect(x: cx - pw / 2, y: deskY - pw * 1.10 + nod, width: pw, height: pw))
    }
    // 머리 위 톱니(천천히 돈다)
    var g = gc
    g.translateBy(x: cx + pw * 0.42, y: deskY - pw * 1.02)
    if !still { g.rotate(by: .radians(t * 1.6)) }
    g.drawSymbol("gearshape.fill", size: 9, color: Desk.gear, at: .zero)
    // 땀방울: 머리 옆에서 맺혀 흘러내린다(2.4초마다)
    if !still {
      let age = t.truncatingRemainder(dividingBy: 2.4)
      if age < 1.2 {
        let dy = CGFloat(age / 1.2) * 7, a = age < 0.2 ? age / 0.2 : 1 - (age - 0.2) / 1.0
        var drop = Path()
        let dx = cx - pw * 0.40, dy0 = deskY - pw * 0.88 + dy
        drop.move(to: CGPoint(x: dx, y: dy0 - 3.2))
        drop.addQuadCurve(to: CGPoint(x: dx, y: dy0 + 2), control: CGPoint(x: dx + 3.2, y: dy0 + 1.5))
        drop.addQuadCurve(to: CGPoint(x: dx, y: dy0 - 3.2), control: CGPoint(x: dx - 3.2, y: dy0 + 1.5))
        gc.opacity = max(0, a)
        gc.fill(drop, with: .color(Desk.drop))
        gc.opacity = 1
      }
    }
    // 노트북(뒤판이 보인다) — 펭귄 아랫몸을 가린다
    let lw = w * 0.62, lh = h * 0.30
    let lid = CGRect(x: cx - lw / 2, y: deskY - lh - 2, width: lw, height: lh)
    gc.fill(Path(roundedRect: lid, cornerRadius: 3), with: .color(Desk.lid))
    gc.stroke(Path(roundedRect: lid, cornerRadius: 3), with: .color(Desk.lidEdge), lineWidth: 0.8)
    gc.fill(Path(ellipseIn: CGRect(x: cx - 2.5, y: lid.midY - 2.5, width: 5, height: 5)), with: .color(Desk.lidEdge))
    gc.fill(Path(roundedRect: CGRect(x: cx - lw / 2 - 3, y: deskY - 2.5, width: lw + 6, height: 3), cornerRadius: 1.5), with: .color(Desk.base))
    // 타닥타닥: 양 손(지느러미)이 번갈아 키보드를 두드린다
    for (i, side) in [-1.0, 1.0].enumerated() {
      let up = still ? 0 : CGFloat(max(0, sin(t * 2 * .pi * 4 + Double(i) * .pi))) * 3
      let fx = cx + CGFloat(side) * lw * 0.38
      let paw = Path(ellipseIn: CGRect(x: fx - 4, y: lid.minY - 3 - up, width: 8, height: 5))
      gc.fill(paw, with: .color(.white))
      gc.stroke(paw, with: .color(Color(white: 0.15)), lineWidth: 0.9)
    }
    // 눌린 키 반짝
    if !still {
      for i in 0..<3 {
        let ph = (t * 3 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
        let x = cx + CGFloat(hash01(floor(t * 3 + Double(i) * 0.33) + Double(i)) - 0.5) * lw * 0.6
        gc.opacity = 1 - ph
        gc.drawText("·", size: 10, weight: .black, color: Desk.key, at: CGPoint(x: x, y: lid.minY - 6 - CGFloat(ph) * 6))
      }
      gc.opacity = 1
    }
  }
}

/// 사이드바 맨 아래 고정 카드: 워커 N명 작업 중 + 최근 제목. 누르면 워커별 제목·경과 시간.
/// 시험 하네스용: 워커 카드를 펼친 모습으로.
var forceWorkersOpen = false

struct WorkersCard: View {
  let workers: [WorkerInfo]
  @State private var openState = false
  var open: Bool { openState || forceWorkersOpen }
  @Environment(\.accessibilityReduceMotion) private var reduce

  var latest: WorkerInfo? { workers.max { $0.since < $1.since } }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if open {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(workers) { w in
            HStack(spacing: 6) {
              Circle().fill(w.source == "manual" ? Pal.faint : Pal.accent).frame(width: 6, height: 6)
              Text(w.title).font(.system(size: 12)).foregroundStyle(Pal.text).lineLimit(1)
              Spacer(minLength: 4)
              TimelineView(.periodic(from: .now, by: 30)) { _ in
                Text(Self.elapsed(w.since)).font(.system(size: 11)).foregroundStyle(Pal.faint)
              }
            }
            .help(w.source == "manual" ? L("Set with chat.sh workers set") : L("App worker"))
          }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
        Rectangle().fill(Pal.line).frame(height: 1).padding(.horizontal, 10)
      }
      HStack(spacing: 10) {
        TypingPenguin()
          .frame(width: 64, height: 52)
          .background(Desk.desk.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
          .clipShape(RoundedRectangle(cornerRadius: 8))
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 5) {
            if reduce || forceReduceMotion { Text("•••").font(.system(size: 11, weight: .bold)).foregroundStyle(Pal.sub) }
            Text(L("\(workers.count) workers running")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Pal.text)
          }
          if let l = latest {
            Text(l.title).font(.system(size: 11.5)).foregroundStyle(Pal.sub).lineLimit(1)
          }
        }
        Spacer(minLength: 0)
        Image(systemName: open ? "chevron.down" : "chevron.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Pal.faint)
      }
      .padding(6)
      .frame(height: 64)
    }
    .background(Desk.card, in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Pal.line))
    .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
    .contentShape(Rectangle())
    .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { openState.toggle() } }
    .help(L("See what each worker is doing"))
  }

  static func elapsed(_ d: Date) -> String {
    let m = Int(Date().timeIntervalSince(d) / 60)
    return m < 1 ? L("just now") : m < 60 ? L("\(m)m") : L("\(m / 60)h \(m % 60)m")
  }
}

/// 시험 하네스용: 이 KEY 행을 마우스가 올라간 모습으로 그린다.
var forceHoverKey: String?

struct ChatRow: View {
  let t: Ticket
  let selected: Bool
  let unread: Bool
  /// 안 읽은 개수(오른쪽 시간 아래 주황 동그라미, 9 넘으면 9+). 0이면 안 보임.
  var unreadCount = 0
  var working: WorkStatus? = nil
  /// 배포 단계(dev|fin|master) — 제목 옆 작은 배지.
  var deploy: String? = nil
  /// 트리 깊이(0 = 맨 위). 자식은 들여 쓰고 왼쪽에 가는 세로선.
  var depth = 0
  /// 자식이 있는 부모 줄: 펼치기 버튼(자식 수) + 자손 집계(작업 중·안 읽음).
  struct TreeGroup { let count: Int; let expanded: Bool; let working: Bool; let unread: Bool; let toggle: () -> Void }
  var group: TreeGroup? = nil
  static let indent: CGFloat = 28
  /// 정리된 채팅(흐리게, '목록으로 되돌리기')
  var archivedStyle = false
  var onArchive: (() -> Void)? = nil
  var onRestore: (() -> Void)? = nil
  var onDelete: (() -> Void)? = nil
  /// 여러 열 보기: 이 채팅이 열로 떠 있다(옅은 배경) · 우클릭 '옆에 열기'.
  var inColumn = false
  /// 라이트 모드: 선택 줄 = 옅은 하늘색 알약 + 진남색 글자. 다크: 흰 15% + 흰 글자.
  var light = false
  var onOpenBeside: (() -> Void)? = nil
  let action: () -> Void
  @State private var hoverState = false
  var selFill: Color { light ? Color(red: 0xDC / 255.0, green: 0xE7 / 255.0, blue: 0xF7 / 255.0) : Color.white.opacity(0.15) }
  var selText: Color { light ? Color(red: 0x14 / 255.0, green: 0x23 / 255.0, blue: 0x3A / 255.0) : .white }
  var selSub: Color { light ? selText.opacity(0.75) : Color.white.opacity(0.85) }
  var hover: Bool { hoverState || forceHoverKey == t.key }
  /// 둘째 줄(일감 제목)을 보일지: 제목이 있고 키와 다를 때만(같은 글자를 두 번 쓰지 않게).
  var titleText: String { let s = t.title.trimmingCharacters(in: .whitespaces); return s == t.key ? "" : s }
  /// 둘째 줄은 마지막 대화(없으면 일감 제목). 제목은 마우스를 올리면 툴팁으로.
  var subText: String { let s = t.last.trimmingCharacters(in: .whitespaces); return s.isEmpty ? titleText : s }
  var hasTitle: Bool { !subText.isEmpty }

  var body: some View {
    // 목록 행: 1줄 = 키, 2줄 = [배포 배지] 마지막 대화(한 줄 말줄임, 대화가 없으면 일감 제목).
    // 오른쪽 = 위에 시간(마우스 올리면 정리 버튼), 그 바로 아래 오른쪽 정렬로 안 읽은 개수 배지.
    // 크기가 내용에 따라 바뀌지 않게 고정 높이(배지 자리는 비어 있어도 같은 높이) — 레이아웃 되먹임 없음.
    HStack(spacing: 8) {
      TicketAvatar(key: t.key, size: depth > 0 ? 28 : 32)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 6) {
          Text(t.key).font(unreadCount > 0 || selected ? AppFont.sideRowStrong : AppFont.sideRow)
            .foregroundStyle(selected ? selText : unreadCount > 0 ? SidePal.strong : SidePal.text).lineLimit(1).layoutPriority(1)
          Spacer(minLength: 0)
        }
        .frame(height: 20)
        // 둘째 줄: [작업 중] [배포 배지] 일감 제목(키와 같거나 없으면 제목은 빼서 키를 두 번 쓰지 않는다) … [펼치기].
        // 배포 배지는 늘 둘째 줄 — 15pt 키가 좁은 목록에서 잘리지 않게. 둘째 줄에 아무것도 없으면 줄 자체를 뺀다.
        if hasTitle || deploy != nil || group != nil || (working != nil && !archivedStyle) {
          HStack(spacing: 6) {
            if let w = working, !archivedStyle { MiniSwim(status: w).help(w.text.isEmpty ? L("Working…") : w.text) }
            if let d = deploy { DeployBadge(stage: d) }
            if hasTitle {
              Text(subText)
                .help(titleText)
                .font(unreadCount > 0 ? AppFont.sideSubStrong : AppFont.sideSub)
                .foregroundStyle(selected ? selSub : unreadCount > 0 ? SidePal.strong : SidePal.text)
                .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if let g = group { GroupToggle(g: g) }
          }
          .frame(height: 17)
        }
      }
      VStack(alignment: .trailing, spacing: 3) {
        Group {
          // 마우스를 올리면 시각 자리에 작은 버튼: 정리(✓) / 되돌리기(↩)
          if hover, let a = archivedStyle ? onRestore : onArchive {
            RowButton(icon: archivedStyle ? "arrow.uturn.backward" : "checkmark", tip: archivedStyle ? L("Move Back to Chats") : L("Archive chat"), action: a)
          } else {
            Text(When.short(t.lastTs)).font(.system(size: 11)).foregroundStyle(selected ? selSub : unreadCount > 0 ? SidePal.strong : SidePal.text).lineLimit(1)
          }
        }
        .frame(height: 18, alignment: .trailing)
        Group {
          if unreadCount > 0 { UnreadBadge(count: unreadCount) } else { Color.clear.frame(width: 1) }
        }
        .frame(height: 16, alignment: .trailing)
      }
      .fixedSize()
    }
    .padding(.horizontal, 6).padding(.vertical, depth > 0 ? 6 : 8)
    .background(RoundedRectangle(cornerRadius: 6).fill(selected ? selFill : inColumn ? SidePal.inColumn : hover ? SidePal.hover : Color.clear))
    .padding(.leading, CGFloat(depth) * ChatRow.indent)
    .overlay(alignment: .leading) {
      // 자식 줄: 부모 아바타 가운데에서 내려오는 가는 선 + 이 줄 아바타로 가는 가지
      if depth > 0 {
        let x = CGFloat(depth - 1) * ChatRow.indent + 6 + (depth == 1 ? 16 : 14)
        ZStack(alignment: .leading) {
          Rectangle().fill(Color.white.opacity(0.22)).frame(width: 1.5).frame(maxHeight: .infinity).padding(.vertical, -1)
          Rectangle().fill(Color.white.opacity(0.22)).frame(width: CGFloat(depth) * ChatRow.indent + 6 - x, height: 1.5)
        }
        .offset(x: x)
        .allowsHitTesting(false)
      }
    }
    .opacity(archivedStyle ? 0.55 : 1)
    .contentShape(Rectangle())
    .onHover { hoverState = $0 }
    .onTapGesture(perform: action)
    .contextMenu {
      if let o = onOpenBeside, !archivedStyle { Button(L("Open Beside (⌘-click)"), action: o); Divider() }
      if archivedStyle, let r = onRestore { Button(L("Move Back to Chats"), action: r) }
      if !archivedStyle, let a = onArchive { Button(L("Archive Chat"), action: a) }
      if let d = onDelete { Divider(); Button(L("Delete Chat"), role: .destructive, action: d) }
    }
  }
}

/// 일감 배포 단계 배지: dev 회색 · fin 파랑 · master 초록.
struct DeployBadge: View {
  let stage: String
  var color: Color {
    switch stage {
    case "master": return dyn(0x2E9E52, 0x4CC777)
    case "fin": return dyn(0x2F7BDE, 0x5C9EF0)
    default: return dyn(0x8A8A8A, 0x9A9A9A)
    }
  }
  var body: some View {
    Text(stage).font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white)
      .padding(.horizontal, 5).frame(height: 15)
      .background(Capsule().fill(color))
      .fixedSize()
      .help(stage == "dev" ? L("Deployed to release/develop") : stage == "fin" ? L("Deployed to release/final") : L("Deployed to master"))
  }
}

/// 안 읽은 개수: 주황 동그라미 안 흰 숫자(9 넘으면 9+). 한 자리는 동그라미, 9+ 는 알약 모양.
struct UnreadBadge: View {
  let count: Int
  var body: some View {
    let s = count > 9 ? "9+" : "\(count)"
    Text(s).font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.white)
      .padding(.horizontal, s.count > 1 ? 4 : 0)
      .frame(minWidth: 16, minHeight: 16, maxHeight: 16)
      .background(Capsule().fill(Pal.warning))
      .fixedSize()
      .help(count > 9 ? L("More than 9 unread messages") : L("\(count) unread messages"))
  }
}

/// 부모 줄 오른쪽 아래: [⌄ 3] 펼치기/접기. 자식 중 작업 중이면 바람 아이콘, 안 읽음이 있으면 점(정지 그림 — 매 프레임 일 없음).
struct GroupToggle: View {
  let g: ChatRow.TreeGroup
  @State private var hover = false
  var body: some View {
    Button(action: g.toggle) {
      HStack(spacing: 3) {
        Image(systemName: g.expanded ? "chevron.down" : "chevron.right").font(.system(size: 8.5, weight: .bold))
        Text("\(g.count)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
        if g.working { Image(systemName: "wind").font(.system(size: 9, weight: .semibold)).foregroundStyle(Pal.accent) }
      }
      .foregroundStyle(hover ? Pal.text : Pal.sub)
      .padding(.horizontal, 6).frame(height: 17)
      .background(Capsule().fill(Color.white.opacity(hover ? 0.18 : 0.10)))
      .overlay(Capsule().strokeBorder(Pal.line))
      .overlay(alignment: .topTrailing) {
        if g.unread { Circle().fill(Pal.warning).frame(width: 6, height: 6).offset(x: 2, y: -2) }
      }
    }
    .buttonStyle(.plain).onHover { hover = $0 }
    .help(g.expanded ? L("Hide \(g.count) nested chats") : L("Show \(g.count) nested chats"))
  }
}

struct RowButton: View {
  let icon: String
  let tip: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 10.5, weight: .bold)).foregroundStyle(hover ? Pal.accent : Pal.sub)
        .frame(width: 22, height: 18)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(hover ? 0.18 : 0.10)))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Pal.line))
    }
    .buttonStyle(.plain).help(tip).onHover { hover = $0 }
  }
}

/// 정리 직후 몇 초: '되돌리기'.
struct ArchiveToastView: View {
  let toast: ArchiveToast
  let undo: () -> Void
  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green.opacity(0.9))
      Text(L("\(toast.key) archived")).font(.system(size: 12.5)).foregroundStyle(.white)
      Button(action: undo) {
        Text(L("Restore")).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Color(red: 0x9C / 255.0, green: 0xC3 / 255.0, blue: 1))
      }
      .buttonStyle(.plain).keyboardShortcut("z", modifiers: .command)
    }
    .padding(.horizontal, 14).padding(.vertical, 9)
    .background(Color.black.opacity(0.82), in: Capsule())
    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
  }
}

// ── 오른쪽: 대화 ──────────────────────────────────────────────────────────
/// 화면에 그릴 줄: 날짜 구분선 또는 메시지(앞 메시지와 묶이면 아바타·이름 생략).
/// id 는 만들 때 한 번만 정한다(예전엔 계산 속성이라 ForEach 가 id 를 물을 때마다 문자열을 새로 만들었다 —
/// 2026-12-08 멈춤 샘플에서 Line.id getter·Line 복사가 레이아웃 반복마다 수천 번 불렸다).
struct Line: Identifiable, Equatable {
  enum Kind: Equatable { case day(String), msg(Msg, grouped: Bool) }
  let id: String
  let kind: Kind
}

func lines(_ ms: [Msg]) -> [Line] {
  var out: [Line] = []
  var prev: Msg?
  for m in ms {
    if prev == nil || !When.cal.isDate(prev!.ts, inSameDayAs: m.ts) {
      let s = When.day(m.ts)
      out.append(Line(id: "d-\(s)-\(m.id)", kind: .day(s))); prev = nil
    }
    let grouped = prev.map { $0.from == m.from && m.from != "system" && m.ts.timeIntervalSince($0.ts) < 5 * 60 } ?? false
    out.append(Line(id: "m-\(m.id)", kind: .msg(m, grouped: grouped)))
    prev = m
  }
  return out
}

/// 여러 열 보기(2026-12-09): 연 채팅을 열로 나란히. 열 너비는 창 너비를 나눠 갖고, 최소 폭보다 좁아지면 가로 스크롤.
/// 열마다 ChatView 그대로(80줄 창 · '이전 대화 더 보기' · Lazy) — 메시지 파일은 Store 가 백그라운드에서 읽어 둔다.
struct ColumnsView: View {
  @ObservedObject var store: Store
  /// 구분선을 끄는 중의 비율(끝나면 store 에 저장 — 드래그 중에는 UserDefaults·다른 화면을 건드리지 않는다).
  @State private var live: [CGFloat]?
  @State private var dragStart: [CGFloat] = []

  var body: some View {
    GeometryReader { geo in
      let cols: [Ticket] = store.columns.compactMap { k in store.tickets.first { $0.key == k } }
      let all = live ?? store.fractions
      // 목록에 없는 KEY 열(정리·삭제 직후 잠깐)은 빼고 그 비율로 나눈다.
      let fr: [CGFloat] = cols.map { t in store.columns.firstIndex(of: t.key).flatMap { $0 < all.count ? all[$0] : nil } ?? 1 / CGFloat(max(1, cols.count)) }
      let ws = SplitLayout.widths(total: geo.size.width, fractions: fr)
      HStack(spacing: 0) {
        ForEach(Array(cols.enumerated()), id: \.element.key) { i, t in
          if i > 0 {
            SplitHandle(onBegin: { dragStart = ws },
                        onDrag: { dx in if cols.count == store.columns.count { live = SplitLayout.dragged(dragStart, at: i, dx: dx) } },
                        onEnd: { if let l = live { store.setColumnFractions(l) }; live = nil },
                        onDouble: { withAnimation(.easeOut(duration: 0.15)) { store.equalizeColumns() } })
          }
          ChatView(store: store, ticket: t, column: true, focused: cols.count > 1 && store.selected == t.key,
                   onClose: { withAnimation(.easeOut(duration: 0.15)) { store.closeColumn(t.key) } })
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .frame(width: i < ws.count ? ws[i] : 0)
            .id(t.key)
        }
      }
      // 열 폭 합 = 창 폭(가로 스크롤 없음). 열 수가 많아 최소폭을 못 지키는 창이면 비율대로 줄어든다(잘리지 않음).
      .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
    }
  }
}

/// 대화창에 한 번에 그리는 줄 수(그보다 오래된 것은 '이전 대화 더 보기'로). 목록이 Lazy 가 아니어서 상한을 둔다.
/// 2026-12-11: 목록이 Lazy 가 아니게 된 뒤(멈춤 수정) 대화 전환·창 크기 변경 때 모든 줄을 재므로 40줄로 줄였다(하네스 측정).
let CHAT_TAIL_LINES = Int(ProcessInfo.processInfo.environment["AGENTDM_TAIL_LINES"] ?? "") ?? 40

struct ChatView: View {
  @ObservedObject var store: Store
  let ticket: Ticket
  /// 여러 열 보기의 한 열: 머리에 배포 배지·X, 좁으면 머리 버튼은 아이콘만. 메시지는 store.linesFor(key).
  var column = false
  var focused = false
  var onClose: (() -> Void)? = nil
  @State private var text = ""
  /// 작성 상자 높이가 바뀌면(줄이 늘면) 마지막 메시지가 가려지지 않게 아래로 붙인다.
  @State private var composerH: CGFloat = 0
  /// 그릴 줄 수(뒤에서부터). '이전 대화 더 보기'로 늘린다. 대화를 바꾸면(.id(key)) 처음 값으로.
  @State private var tail = CHAT_TAIL_LINES
  /// 크기 변경 뒤 맨 아래 붙이기를 모으는 작업(연속 크기 변경 중엔 마지막 한 번만).
  @State private var resizePin: DispatchWorkItem?
  /// 스크롤 붙이기를 모으는 작업 — 3중 스크롤이 Lazy 배치를 다시 일으키는 되먹임을 막으려고 1회로 합친다.
  @State private var settleWork: DispatchWorkItem?
  /// 열린 스레드(부모 메시지 uid). 대화를 바꾸면(.id(key)) 닫힌다.
  @State private var thread: String?
  /// 2026-12-15 여러 개 선택(메시지 삭제): 선택 중인지 · 고른 메시지 uid.
  @State private var selecting = false
  @State private var picked: Set<String> = []
  @AppStorage("threadPaneWidth") private var threadWidth: Double = Double(ThreadSplitLayout.preferred)
  @State private var liveThreadWidth: CGFloat?
  @State private var threadDragStart: CGFloat = 0

  init(store: Store, ticket: Ticket, column: Bool = false, focused: Bool = false, onClose: (() -> Void)? = nil) {
    self.store = store; self.ticket = ticket; self.column = column; self.focused = focused; self.onClose = onClose
    _thread = State(initialValue: forceThread?.key == ticket.key ? forceThread?.uid : nil)
  }

  /// 애니메이션 없이 맨 아래로: 1회만, 디바운스(0.05초). 예전 3중 스크롤(즉시 + 0.25초 + 0.8초)은
  /// 스크롤이 LazyVStack 배치를, 배치가 다시 스크롤을 유발하는 되먹임으로 메인 스레드를 가뒀다.
  /// (2026-12-09 여러 열 멈춤 뒤) 화면 갱신 도중(onChange·onAppear 안)에는 스크롤하지 않는다 —
  /// 갱신 중 스크롤이 LazyVStack 배치를 다시 일으키는 되먹임을 막으려고 늘 다음 턴으로 미룬다.
  func settle(_ proxy: ScrollViewProxy) {
    settleWork?.cancel()
    let w = DispatchWorkItem { proxy.scrollTo("bottom", anchor: .bottom) }
    settleWork = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
  }
  func pinAfterResize(_ proxy: ScrollViewProxy) {
    resizePin?.cancel()
    let w = DispatchWorkItem { settle(proxy) }
    resizePin = w
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
  }
  /// 읽음 표시(@Published)는 화면 갱신 도중이 아니라 다음 턴에.
  func markReadLater() { DispatchQueue.main.async { [store, key = ticket.key] in store.markRead(key) } }

  var pending: [String] { store.pending[ticket.key] ?? [] }

  /// 스레드 창: 카드가 넓으면(≥ 720) 대화 옆에(대화가 줄어든다), 좁으면 카드 위에 겹쳐서.
  var body: some View {
    GeometryReader { g in
      let wide = g.size.width >= ThreadSplitLayout.threshold
      let paneW = ThreadSplitLayout.width(total: g.size.width, preferred: liveThreadWidth ?? CGFloat(threadWidth))
      HStack(spacing: 0) {
        main.frame(width: thread != nil && wide && !SafeMode.on ? g.size.width - paneW - SplitLayout.line : g.size.width)
        if let th = thread, wide, !SafeMode.on {
          SplitHandle(onBegin: { threadDragStart = paneW },
                      onDrag: { dx in liveThreadWidth = ThreadSplitLayout.dragged(total: g.size.width, start: threadDragStart, dx: dx) },
                      onEnd: {
                        if let width = liveThreadWidth { threadWidth = Double(ThreadSplitLayout.width(total: g.size.width, preferred: width)) }
                        liveThreadWidth = nil
                      },
                      onDouble: { threadWidth = Double(ThreadSplitLayout.preferred); liveThreadWidth = nil },
                      tip: L("Drag to resize the thread · Double-click to reset"))
            .background { Rectangle().fill(ChatPal.divider).frame(width: 1) }
          ThreadPane(store: store, key: ticket.key, uid: th, close: { thread = nil }).frame(width: paneW).id(th)
        }
      }
      .overlay {
        if let th = thread, !wide, !SafeMode.on {
          ThreadPane(store: store, key: ticket.key, uid: th, close: { thread = nil }).id(th)
        }
      }
      .onChange(of: wide) { _, _ in liveThreadWidth = nil }
    }
    .modifier(DemoHook { if case .thread(let k, let uid) = $0, k == ticket.key { thread = uid } })
  }

  var main: some View {
    VStack(spacing: 0) {
      header
      Rectangle().fill(ChatPal.divider).frame(height: 1)
      Group {
      if column && store.columnLoading(ticket.key) {
        // 여러 열: 메시지를 백그라운드에서 받기 전엔 스크롤 영역을 만들지 않는다 — 빈 Lazy 목록에 나중에 줄이 한꺼번에
        // 들어오면 맨 아래에 있어도 줄이 그려지지 않는 경우가 있었다(하네스 캡처 측정). 받은 뒤 새로 만들면 한 채팅 보기와 같다.
        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        GeometryReader { geo in
          // 폭은 8pt 단위로 — 창 크기를 조금 바꿀 때마다 모든 말풍선을 다시 재지 않게.
          let areaW = (geo.size.width / 8).rounded(.down) * 8
          // 본문 폭 = 대화 폭 − 좌우 여백(20+20) − 아바타 칸(36+10). 메시지 행이 자기 여백을 가진다(hover 배경이 끝까지).
          let maxW = max(200, areaW - 84)
          let wideW = maxW
          let all = store.linesFor(ticket.key)
          let shown = all.suffix(tail)
          ScrollViewReader { proxy in
            ScrollView {
              // 2026-12-11 멈춤(hang-samples 12/09·12/11 다섯 건 모두 같은 모양): LazyVStack 내부에서 줄 배치
              // (LazySubviewPlacements.commitPlacedSubviews)가 항목 단계 변경(LazyLayoutCacheItem.AllItemsPhaseMutation)을 다시 걸고,
              // 그 변경이 또 배치를 일으켜 GraphHost.flushTransactions() 한 번 안에서 끝없이 돌았다(메인 100%, 메모리 ~20MB/s 증가).
              // 우리 코드가 아니라 Lazy 캐시의 미리 가져오기·단계 계산이 수렴하지 않는 것이라 줄 모양을 고쳐도 다시 생길 수 있다 →
              // 대화 목록은 Lazy 를 쓰지 않는다(일반 VStack: 단계·미리 가져오기 캐시 자체가 없다). 대신 한 번에 그리는 줄은
              // CHAT_TAIL_LINES 로 묶고, 줄은 Equatable·높이는 내용으로만 정해진다(상태·측정값으로 바뀌지 않음).
              VStack(spacing: 0) {
                if all.count > shown.count {
                  Button { tail += CHAT_TAIL_LINES } label: {
                    Label(L("Show earlier messages (\(all.count - shown.count))"), systemImage: "arrow.up.circle").font(.system(size: 12))
                  }
                  .buttonStyle(.link).padding(.vertical, 10)
                }
                // chatLines 는 메시지가 바뀔 때만 만들어진다. 행은 Equatable — 타이머·폴링·입력으로 ChatView 가
                // 다시 평가돼도 바뀌지 않은 말풍선(특히 diff)은 다시 그리거나 재측정하지 않는다.
                ForEach(shown) { l in
                  switch l.kind {
                  case .day(let s): DaySeparator(label: s)
                  case .msg(let m, let g):
                    MessageRow(msg: m, grouped: g, maxW: maxW, wideW: wideW,
                               onReact: { [store, key = ticket.key] e in store.toggleReaction(key, m.uid, e) },
                               onThread: { thread = m.uid },
                               onDelete: { deleteMessages([m.uid]) },
                               onSelectMode: { picked = [m.uid]; selecting = true },
                               checked: selecting ? picked.contains(m.uid) : nil,
                               onToggle: { if picked.contains(m.uid) { picked.remove(m.uid) } else { picked.insert(m.uid) } }).equatable()
                  }
                }
                // (onAppear/onDisappear 로 상태를 바꾸지 않는다 — 배치 도중 상태 변경 → 다시 배치 되먹임 위험)
                Color.clear.frame(height: 6).id("bottom")
              }
              .padding(.top, 8)
            }
            .onAppear { settle(proxy); markReadLater() }
            // 이 대화의 마지막 메시지가 바뀔 때만(다른 열·선택 변경에는 반응하지 않게 — id 하나만 비교).
            // 늘 애니메이션 없이 다음 턴에 한 번(애니메이션 스크롤은 줄이 들어오는 중의 배치를 여러 번 다시 돌린다).
            .onChange(of: store.messagesFor(ticket.key).last?.id) { _, _ in
              settle(proxy)
              markReadLater()
            }
            // 폭(8pt 단위)·높이가 바뀌면 크기 변경이 멈춘 뒤(0.15초) 한 번 맨 아래로 — 말풍선 높이가 달라져 최신 대화가 밀려나지 않게.
            .onChange(of: areaW) { _, _ in pinAfterResize(proxy) }
            .onChange(of: (geo.size.height / 8).rounded()) { _, _ in pinAfterResize(proxy) }
            .onChange(of: composerH) { _, _ in settle(proxy) }
          }
        }
      }
      }
      .background(Pal.chatBg)
      if let live = store.streams[ticket.key], !live.isEmpty {
        StreamingBubble(text: live, onStop: { ChatRunner.shared.cancel(ticket.key) })
          .background(Pal.chatBg)
      }
      TypingIndicator(active: store.working(ticket.key) != nil)
        .background(Pal.chatBg)
      if selecting {
        SelectionBar(count: picked.count, delete: { deleteMessages(Array(picked)) }, cancel: endSelecting)
          .background(Pal.chatBg)
      } else {
        Composer(text: $text, placeholder: L("Message #\(ticket.key)"), pending: pending, send: send, addImages: addImages,
                 remove: { p in store.pending[ticket.key] = pending.filter { $0 != p } })
          .background(Pal.chatBg)
          .background(GeometryReader { g in Color.clear.onChange(of: g.size.height) { _, h in composerH = h } })
      }
    }
    .onAppear { text = store.draft[ticket.key] ?? "" }
    .onChange(of: text) { _, v in store.draft[ticket.key] = v }
  }

  var header: some View {
    // 채팅 머리: 왼쪽 = 키(굵게) + 같은 줄 회색 부제(일감 제목, 좁으면 말줄임), 오른쪽 = 기존 버튼.
    HStack(spacing: column ? 8 : 10) {
      // 머리 글자: 제목 18 heavy · 12pt 띄고 부제 13 회색.
      HStack(alignment: .center, spacing: 0) {
        Text(ticket.key).font(AppFont.title).foregroundStyle(ChatPal.name).lineLimit(1).fixedSize()
        if let d = store.deploy[ticket.key] { DeployBadge(stage: d).padding(.leading, 8) }
        if !ticket.title.isEmpty && ticket.title != ticket.key {
          Text(ticket.title).font(AppFont.subtitle).foregroundStyle(ChatPal.sub).lineLimit(1).truncationMode(.tail).padding(.leading, 12)
        }
        if SafeMode.on {
          Text(L("Safe Mode")).font(AppFont.make(11, .bold)).foregroundStyle(.orange).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).frame(height: 18)
            .overlay(Capsule().strokeBorder(Color.orange.opacity(0.6)))
            .padding(.leading, 10)
            .help(L("The app froze and restarted several times, so reactions and threads are hidden for 30 minutes"))
        }
      }
      Spacer(minLength: 4)
      ChatEngineMenu(key: ticket.key)
      HeaderButton(icon: "link", label: "", disabled: ticket.url.isEmpty) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ticket.url, forType: .string)
      }
      .help(L("Copy link"))
      HeaderButton(icon: "arrow.up.right", label: "", disabled: URL(string: ticket.url) == nil || ticket.url.isEmpty) {
        if let u = URL(string: ticket.url) { NSWorkspace.shared.open(u) }
      }
      .help(L("Open in Jira"))
      if let onClose { HeaderIconButton(icon: "xmark", tip: L("Close column"), action: onClose) }
    }
    .padding(.leading, 20).padding(.trailing, column ? 8 : 14)
    .frame(height: 49)
    .background(Pal.header)
    .overlay(alignment: .bottom) {
      // 여러 열: 포커스된 열(목록 클릭이 바꾸는 열) 머리 아래 강조선
      if column && focused { Rectangle().fill(Pal.accent).frame(height: 2) }
    }
    .contentShape(Rectangle())
    .onTapGesture { if column && store.selected != ticket.key { store.selected = ticket.key } }
  }

  func endSelecting() { selecting = false; picked = [] }

  /// 확인 시트 뒤 삭제. 지운 메시지의 스레드가 열려 있으면 닫고, 선택 모드는 끝낸다.
  func deleteMessages(_ uids: [String]) {
    let alive = Set(store.messagesFor(ticket.key).flatMap(\.flat).map(\.uid))
    let list = uids.filter { alive.contains($0) }
    guard !list.isEmpty else { return }
    store.requestDeleteMessages(ticket.key, uids: list) { ok in
      guard ok else { return }
      if let th = thread, list.contains(th) { thread = nil }
      endSelecting()
    }
  }

  /// 붙여넣기·끌어놓기·첨부 버튼: 파일이면 복사, 그림 데이터면 PNG 로 첨부 폴더에 저장.
  func addImages(_ items: [ImageSource]) {
    let saved = items.compactMap { item -> String? in
      switch item {
      case .file(let u): return Chats.saveAttachment(ticket.key, file: u)
      case .image(let i): return Chats.saveAttachment(ticket.key, image: i)
      case .data(let d, let ext): return Chats.saveAttachment(ticket.key, data: d, ext: ext)
      }
    }
    if !saved.isEmpty { store.pending[ticket.key] = pending + saved }
  }

  func send() {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let imgs = pending
    guard !t.isEmpty || !imgs.isEmpty else { return }
    text = ""
    store.draft[ticket.key] = ""
    store.pending[ticket.key] = []
    ownerSays(ticket.key, t, images: imgs)
    if ticket.key == store.selected { store.loadMessages() } else { store.reloadInBackground() }
  }
}

/// 여러 개 선택 막대(작성 상자 자리): "N개 선택 · 삭제 · 취소". Esc 로도 취소(확인 시트가 떠 있을 땐 시트가 Esc 를 받는다).
struct SelectionBar: View {
  let count: Int
  let delete: () -> Void
  let cancel: () -> Void
  @State private var esc = EscMonitor()
  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(ChatPal.divider).frame(height: 1)
      HStack(spacing: 10) {
        Text(L("\(count) selected")).font(AppFont.make(14, .bold)).foregroundStyle(ChatPal.name)
        Spacer(minLength: 8)
        Button(role: .destructive, action: delete) { Text(L("Delete")).foregroundStyle(count == 0 ? ChatPal.sub : Color.red) }
          .controlSize(.large).disabled(count == 0)
        Button(L("Cancel"), action: cancel).controlSize(.large)
      }
      .padding(.horizontal, 20).frame(height: 56)
    }
    .onAppear { esc.start(cancel) }
    .onDisappear { esc.stop() }
  }
}

/// 이 앱 채팅 창으로 오는 Esc 를 가로챈다(로컬 이벤트 감시 — 포커스·활성화와 무관, 다른 앱 입력은 안 본다).
final class EscMonitor {
  private var token: Any?
  func start(_ action: @escaping () -> Void) {
    stop()
    token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
      guard e.keyCode == 53, let w = App.shared.window, e.window === w, w.attachedSheet == nil else { return e }
      action()
      return nil
    }
  }
  func stop() { if let t = token { NSEvent.removeMonitor(t); token = nil } }
  deinit { stop() }
}

struct HeaderButton: View {
  let icon: String
  let label: String
  var disabled = false
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      // 카드 머리 버튼: 테두리 있는 둥근 네모(아이콘만이면 28×28).
      HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 13, weight: .medium)); if !label.isEmpty { Text(label).font(.system(size: 13, weight: .medium)) } }
        .padding(.horizontal, label.isEmpty ? 0 : 10).frame(minWidth: 28).frame(height: 28)
        .foregroundStyle(ChatPal.text)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover ? ChatPal.btnHover : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ChatPal.divider))
    }
    .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.45 : 1)
    .onHover { hover = $0 }
  }
}

struct DaySeparator: View {
  let label: String
  var body: some View {
    // 날짜 구분: 끝까지 가는 1pt 선 + 가운데 알약(높이 28, 흰 바탕, 1pt 테두리, 13 bold).
    ZStack {
      Rectangle().fill(ChatPal.divider).frame(height: 1)
      Text(label).font(AppFont.datePill).foregroundStyle(ChatPal.name).fixedSize()
        .padding(.horizontal, 16).frame(height: 28)
        .background(Capsule().fill(ChatPal.bg))
        .overlay(Capsule().strokeBorder(ChatPal.divider))
    }
    .padding(.vertical, 8)
  }
}

/// 말풍선 글: (봇이면 인라인 마크다운) + 로컬 파일 경로 링크. 해석 결과는 FileLinks 가 글마다 한 번만 만들어 캐시한다.
func rich(_ s: String, markdown: Bool = true) -> Text { Text(FileLinks.attributed(s, markdown: markdown)) }

/// 시험 하네스용: 이 uid 메시지를 마우스가 올라간 모습(동작 막대)으로 · 이 "KEY:uid" 스레드를 연 채로.
var forceHoverMsg: String?
var forceThread: (key: String, uid: String)?

/// 빠른 반응 기본 4개 · 고르기 판.
let QUICK_REACTIONS = ["👍", "✅", "👀", "❤️"]
let EMOJI_GRID = ["👍", "👎", "✅", "👀", "❤️", "🙏", "🎉", "😂", "😅", "🤔", "🔥", "💯",
                  "👏", "🙌", "😢", "😮", "🚀", "⭐️", "☕️", "🐛", "✍️", "📌", "⏳", "🆗"]

struct MessageRow: View, Equatable {
  let msg: Msg
  let grouped: Bool
  /// 본문 폭(대화 영역 − 좌우 여백 − 아바타 칸). 이미지 카드 크기에 쓴다.
  let maxW: CGFloat
  /// 코드 변경 카드 폭.
  var wideW: CGFloat = 0
  /// 스레드 창 안의 줄(답글 요약 줄·스레드 버튼 없음).
  var inThread = false
  /// 이모지 반응 켜고 끄기(nil 이면 동작 막대 없음).
  var onReact: ((String) -> Void)? = nil
  /// 스레드 열기.
  var onThread: (() -> Void)? = nil
  /// 2026-12-15 우클릭 '메시지 삭제'(nil 이면 메뉴 없음) · '여러 개 선택'(nil 이면 그 항목 없음).
  var onDelete: (() -> Void)? = nil
  var onSelectMode: (() -> Void)? = nil
  /// 여러 개 선택 중이면 체크 여부(nil = 선택 모드 아님). 선택 중엔 줄을 누르면 onToggle.
  var checked: Bool? = nil
  var onToggle: (() -> Void)? = nil
  @State private var hover = false
  @State private var barHover = false
  @State private var picker = false

  static func == (a: MessageRow, b: MessageRow) -> Bool {
    a.msg == b.msg && a.grouped == b.grouped && a.maxW == b.maxW && a.wideW == b.wideW && a.inThread == b.inThread
      && a.checked == b.checked && (a.onDelete == nil) == (b.onDelete == nil)
  }

  var name: String { Self.name(msg.from) }
  static func name(_ from: String) -> String { from == "owner" ? OWNER_NAME : from == "bot" ? DISPLAY_NAME : L("Notice") }
  /// 막대 쪽으로 마우스를 옮겨도 막대가 사라지지 않게 막대 hover 도 유지 조건에 넣는다.
  var showBar: Bool { onReact != nil && checked == nil && !SafeMode.on && (hover || barHover || picker || forceHoverMsg == msg.uid) }

  // 한 줄 모양: 말풍선 없이 모두 왼쪽 정렬. [아바타] 굵은 이름 · 회색 시간 / 본문 / 첨부 카드.
  // 같은 사람이 5분 안에 이어 쓰면(grouped) 아바타·이름 없이 본문만 — 왼쪽 칸에는 마우스를 올릴 때만 시간.
  // 높이는 내용으로만 정해진다(hover 는 배경·겹쳐 그리는 동작 막대만 바꾼다 — 레이아웃 되먹임 없음).
  var body: some View {
    // 치수: 아바타 36(둥근 네모 r5) · 글과 8 · 행 여백 세로 8 가로 20(이어 쓴 줄은 2) · 이름 15 heavy + 4 + 시간 12.
    HStack(alignment: .top, spacing: 8) {
      if let on = checked {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
          .font(.system(size: 17)).foregroundStyle(on ? Pal.accent : ChatPal.sub)
          .frame(width: 20).padding(.top, grouped ? 1 : 9)
      }
      ZStack(alignment: .top) {
        if grouped {
          Text(When.hm.string(from: msg.ts)).font(.system(size: 10)).foregroundStyle(ChatPal.sub)
            .lineLimit(1).fixedSize().padding(.top, 5).opacity(hover || forceHoverMsg == msg.uid ? 1 : 0)
        } else {
          MsgAvatar(from: msg.from, size: 36)
        }
      }
      .frame(width: 36, alignment: .top)
      VStack(alignment: .leading, spacing: 2) {
        if !grouped {
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(name).font(AppFont.name).foregroundStyle(ChatPal.name)
            Text(When.hm.string(from: msg.ts)).font(AppFont.time).foregroundStyle(ChatPal.sub)
          }
          .lineLimit(1)
        }
        if !msg.text.isEmpty {
          rich(msg.text, markdown: msg.from == "bot")
            .environment(\.openURL, FileLinks.action)
            .font(msg.from == "system" ? AppFont.small : AppFont.body)
            .foregroundStyle(msg.kind == "error" || msg.kind == "engine-setup" ? Color.red : msg.from == "system" ? ChatPal.sub : ChatPal.text)
            .tint(ChatPal.link)
            .lineSpacing(AppFont.bodyLineSpacing)   // 15pt 글자 · 줄 높이 약 22
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // 엔진 실패(설치·로그인 문제): 설정 화면으로 가는 버튼.
        if msg.kind == "engine-setup" {
          Button(L("Open Settings")) { App.shared.showSetup(step: 1) }
            .controlSize(.small).padding(.top, 4)
        }
        // 첨부: 본문 아래 카드(이미지는 파일 머리로 크기를 미리 정한 Thumb, diff 는 폭을 넘겨받는다 — 재측정 없음).
        ForEach(msg.images, id: \.self) { Thumb(path: $0, maxSide: min(360, max(120, maxW)), corner: 8).padding(.top, 4) }
        if let d = msg.diff { DiffBlock(diff: d, openKey: "\(msg.id)-\(d.patch.hashValue)", fixedWidth: max(240, wideW)).padding(.top, 4) }
        // 반응: 이모지 + 수 알약(내가 단 것은 파란 테두리). 누르면 켜고 끄기.
        // 고정 높이 알약을 줄바꿈 배치(ReactionFlow — 내용·제안 폭만으로 크기가 정해지는 순수 Layout, 상태·측정값 없음).
        // 안전 모드(멈춤 뒤 자동 재시작이 잦을 때)에는 그리지 않는다.
        if !msg.reactions.isEmpty && !SafeMode.on {
          ReactionFlow(spacing: 4) {
            ForEach(msg.reactions, id: \.emoji) { r in ReactionPill(r: r) { onReact?(r.emoji) } }
          }
          .padding(.top, 4)
        }
        // 스레드 답글 요약: 작은 아바타 · 답글 N개 · 마지막 답글 시각. 누르면 스레드 창.
        if !inThread, !SafeMode.on, !msg.replies.isEmpty, let open = onThread {
          RepliesLine(replies: msg.replies, action: open).padding(.top, 2)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, grouped ? 2 : 8)
    .background(checked == true ? Pal.accent.opacity(0.10) : hover || forceHoverMsg == msg.uid ? ChatPal.hover : Color.clear)
    .contentShape(Rectangle())
    .onHover { hover = $0 }
    .modifier(DemoHook { if case .hover(let uid) = $0, !inThread { hover = uid == msg.uid } })
    // 선택 중: 줄 전체를 덮는 투명 판이 누름을 받는다(링크·글 선택·첨부는 눌리지 않게).
    .overlay {
      if checked != nil, let t = onToggle {
        Rectangle().fill(Color.clear).contentShape(Rectangle()).onTapGesture(perform: t)
          .accessibilityElement()
          .accessibilityLabel("\(checked == true ? L("Deselect") : L("Select")): \(firstLine(msg.text, max: 40))")
          .accessibilityAddTraits(.isButton)
          .accessibilityAction(.default, t)
      }
    }
    .contextMenu {
      if checked == nil, let del = onDelete {
        Button(L("Delete Message"), role: .destructive, action: del)
        if let sel = onSelectMode { Button(L("Select Messages"), action: sel) }
      }
    }
    // 동작 막대: 줄 오른쪽 위에 떠 있다(겹쳐 그려 줄 높이는 그대로).
    .overlay(alignment: .topTrailing) {
      if showBar, let react = onReact {
        MessageActionBar(react: react, picker: $picker, thread: inThread ? nil : onThread)
          .offset(y: -14).padding(.trailing, 16)
          .onHover { barHover = $0 }
      }
    }
    // (zIndex 를 hover 로 바꾸지 않는다 — 목록 배치를 다시 일으킨다. 일반 VStack 에선 뒤 줄이 위에 그려져 막대가 앞 줄을 덮는다.)
  }
}

/// 반응 알약 줄바꿈 배치. 크기는 자식 크기(고정 높이 알약)와 제안 폭으로만 정해진다 — 측정값을 상태로 되돌리지 않는다.
struct ReactionFlow: Layout {
  var spacing: CGFloat = 4
  func rows(_ maxW: CGFloat, _ subviews: Subviews) -> [(range: Range<Int>, h: CGFloat)] {
    var out: [(Range<Int>, CGFloat)] = [], start = 0, x: CGFloat = 0, h: CGFloat = 0
    for (i, v) in subviews.enumerated() {
      let s = v.sizeThatFits(.unspecified)
      if i > start && x + s.width > maxW { out.append((start..<i, h)); start = i; x = 0; h = 0 }
      x += s.width + spacing; h = max(h, s.height)
    }
    if start < subviews.count { out.append((start..<subviews.count, h)) }
    return out
  }
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let maxW = proposal.width ?? .infinity
    let r = rows(maxW, subviews)
    let w = r.map { row in row.range.reduce(CGFloat(0)) { $0 + subviews[$1].sizeThatFits(.unspecified).width } + spacing * CGFloat(max(0, row.range.count - 1)) }.max() ?? 0
    let h = r.reduce(CGFloat(0)) { $0 + $1.h } + spacing * CGFloat(max(0, r.count - 1))
    return CGSize(width: min(w, maxW), height: h)
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var y = bounds.minY
    for row in rows(bounds.width, subviews) {
      var x = bounds.minX
      for i in row.range {
        let s = subviews[i].sizeThatFits(.unspecified)
        subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
        x += s.width + spacing
      }
      y += row.h + spacing
    }
  }
}

/// 메시지 아바타(둥근 네모): 봇 = 봇 그림, 오너 = 호칭 첫 글자, 알림 = 톱니.
struct MsgAvatar: View {
  let from: String
  var size: CGFloat = 36
  var body: some View {
    let r = size * 5 / 36
    switch from {
    case "bot": BotAvatar(size: size, corner: r)
    case "owner":
      RoundedRectangle(cornerRadius: r).fill(Pal.accent).frame(width: size, height: size)
        .overlay(Text(String(OWNER_NAME.prefix(1))).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white))
    default:
      RoundedRectangle(cornerRadius: r).fill(ChatPal.sub.opacity(0.18)).frame(width: size, height: size)
        .overlay(Image(systemName: "gearshape").font(.system(size: size * 0.42)).foregroundStyle(ChatPal.sub))
    }
  }
}

/// 마우스를 올리면 뜨는 막대: 빠른 반응 4개 · 이모지 고르기 · 스레드 답글.
struct MessageActionBar: View {
  let react: (String) -> Void
  @Binding var picker: Bool
  var thread: (() -> Void)?
  var body: some View {
    HStack(spacing: 0) {
      ForEach(QUICK_REACTIONS, id: \.self) { e in
        BarButton(tip: L("React with \(e)")) { react(e) } label: { Text(e).font(.system(size: 15)) }
      }
      Rectangle().fill(ChatPal.divider).frame(width: 1, height: 18).padding(.horizontal, 2)
      BarButton(tip: L("Add reaction")) { picker.toggle() } label: {
        Image(systemName: "face.smiling").font(.system(size: 14, weight: .medium)).foregroundStyle(ChatPal.icon)
      }
      .popover(isPresented: $picker, arrowEdge: .bottom) {
        EmojiGrid { e in picker = false; react(e) }
      }
      if let thread {
        BarButton(tip: L("Reply in thread")) { thread() } label: {
          Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 13, weight: .medium)).foregroundStyle(ChatPal.icon)
        }
      }
    }
    .padding(2)
    .background(ChatPal.bg, in: RoundedRectangle(cornerRadius: 6))
    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ChatPal.divider))
    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
  }
}

struct BarButton<L: View>: View {
  let tip: String
  let action: () -> Void
  @ViewBuilder let label: () -> L
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      label().frame(width: 30, height: 28)
        .background(RoundedRectangle(cornerRadius: 4).fill(hover ? ChatPal.btnHover : Color.clear))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain).help(tip).onHover { hover = $0 }
  }
}

/// 작은 이모지 판(6×4).
struct EmojiGrid: View {
  let pick: (String) -> Void
  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 2), count: 6), spacing: 2) {
      ForEach(EMOJI_GRID, id: \.self) { e in
        BarButton(tip: e) { pick(e) } label: { Text(e).font(.system(size: 18)) }
      }
    }
    .padding(8)
  }
}

/// 반응 알약: 이모지 + 수. 내가 단 것 = 옅은 파랑 바탕 + 파란 테두리.
struct ReactionPill: View {
  let r: Reaction
  let toggle: () -> Void
  @State private var hover = false
  static let mineFill = dynA(0x2B64D6, 0.10, 0x6AA6FF, 0.18)
  static let otherFill = dynA(0x1E232A, 0.06, 0xFFFFFF, 0.08)
  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 4) {
        Text(r.emoji).font(.system(size: 13))
        Text("\(r.count)").font(AppFont.make(12, .bold)).foregroundStyle(r.mine ? ChatPal.link : ChatPal.sub)
      }
      .padding(.horizontal, 7).frame(height: 24)
      .background(Capsule().fill(r.mine ? Self.mineFill : Self.otherFill))
      .overlay(Capsule().strokeBorder(r.mine ? ChatPal.link : (hover ? ChatPal.border : Color.clear), lineWidth: 1))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain).onHover { hover = $0 }
    .help(r.by.map { MessageRow.name($0) }.joined(separator: ", ") + (r.mine ? L(" · Click to remove your reaction") : L(" · Click to react too")))
  }
}

/// 본문의 '답글 N개' 줄.
struct RepliesLine: View {
  let replies: [Msg]
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    let who = replies.reduce(into: [String]()) { if !$0.contains($1.from) { $0.append($1.from) } }
    Button(action: action) {
      HStack(spacing: 6) {
        HStack(spacing: 3) { ForEach(who.prefix(3), id: \.self) { MsgAvatar(from: $0, size: 22) } }
        Text(L("\(replies.count) replies")).font(AppFont.make(13, .bold)).foregroundStyle(ChatPal.link)
        if let l = replies.last {
          Text(hover ? L("View thread") : L("Last reply \(When.short(l.ts))")).font(AppFont.make(12)).foregroundStyle(ChatPal.sub)
        }
        if hover { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(ChatPal.sub) }
      }
      .lineLimit(1)   // hover 로 글이 바뀌어도 줄 높이는 그대로
      .frame(height: 22)
      .padding(4).padding(.trailing, 4)
      .background(RoundedRectangle(cornerRadius: 6).fill(hover ? ChatPal.bg : Color.clear))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(hover ? ChatPal.divider : Color.clear))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).onHover { hover = $0 }
  }
}

/// 스레드 창(대화 카드 오른쪽): 머리 '스레드' + X · 원문 · 답글 · 자기 작성 상자.
struct ThreadPane: View {
  @ObservedObject var store: Store
  let key: String
  let uid: String
  let close: () -> Void
  @State private var text = ""
  @State private var pending: [String] = []

  /// 부모 찾기: 답글 uid로 열렸으면 그 답글이 속한 최상위 부모를 연다(답글도 flat 으로 찾는다).
  var parent: Msg? {
    let all = store.messagesFor(key)
    if let m = all.first(where: { $0.uid == uid }) { return m }
    return all.first { $0.replies.contains { $0.uid == uid } }
  }
  var replyCount: Int { parent?.replies.count ?? 0 }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Text(L("Thread")).font(AppFont.title).foregroundStyle(ChatPal.name)
        Text(L("\(replyCount) replies")).font(AppFont.make(12)).foregroundStyle(ChatPal.sub).fixedSize()
        Text("#\(key)").font(AppFont.subtitle).foregroundStyle(ChatPal.sub).lineLimit(1)
        Spacer(minLength: 4)
        HeaderButton(icon: "xmark", label: "", action: close).help(L("Close thread"))
      }
      .padding(.leading, 20).padding(.trailing, 12)
      .frame(height: 49)
      Rectangle().fill(ChatPal.divider).frame(height: 1)
      if let p = parent {
        GeometryReader { geo in
          let maxW = max(160, (geo.size.width / 8).rounded(.down) * 8 - 84)
          ScrollViewReader { proxy in
            ScrollView {
              VStack(alignment: .leading, spacing: 0) {
                MessageRow(msg: p, grouped: false, maxW: maxW, wideW: maxW, inThread: true,
                           onReact: { e in store.toggleReaction(key, p.uid, e) },
                           onDelete: { store.requestDeleteMessages(key, uids: [p.uid]) { ok in if ok { close() } } })
                HStack(spacing: 8) {
                  Text(p.replies.isEmpty ? L("No replies yet") : L("\(p.replies.count) replies")).font(AppFont.make(13)).foregroundStyle(ChatPal.sub).fixedSize()
                  Rectangle().fill(ChatPal.divider).frame(height: 1)
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
                ForEach(Array(p.replies.enumerated()), id: \.element.uid) { i, r in
                  let g = i > 0 && p.replies[i - 1].from == r.from && r.ts.timeIntervalSince(p.replies[i - 1].ts) < 300
                  MessageRow(msg: r, grouped: g, maxW: maxW, wideW: maxW, inThread: true,
                             onReact: { e in store.toggleReaction(key, r.uid, e) },
                             onDelete: { store.requestDeleteMessages(key, uids: [r.uid]) })
                }
                Color.clear.frame(height: 6).id("threadBottom")
              }
              .padding(.top, 8)
            }
            .onAppear { DispatchQueue.main.async { proxy.scrollTo("threadBottom", anchor: .bottom) } }
            .onChange(of: p.replies.count) { _, _ in
              DispatchQueue.main.async { proxy.scrollTo("threadBottom", anchor: .bottom) }
            }
          }
        }
      } else {
        Text(L("Original message not found")).font(AppFont.small).foregroundStyle(ChatPal.sub).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      if let p = parent {
        TypingIndicator(active: store.typingInThread(key, root: p.uid))
        Composer(text: $text, placeholder: L("Reply…"), pending: pending, send: send,
                 addImages: addImages, remove: { p in pending.removeAll { $0 == p } })
      }
    }
    .background(ChatPal.bg)
    .onAppear { DispatchQueue.main.async { store.markRead(key) } }
    .onChange(of: parent?.replies.count) { _, _ in DispatchQueue.main.async { store.markRead(key) } }
  }

  func addImages(_ items: [ImageSource]) {
    pending += items.compactMap { item -> String? in
      switch item {
      case .file(let u): return Chats.saveAttachment(key, file: u)
      case .image(let i): return Chats.saveAttachment(key, image: i)
      case .data(let d, let ext): return Chats.saveAttachment(key, data: d, ext: ext)
      }
    }
  }

  func send() {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty || !pending.isEmpty else { return }
    guard let p = parent else {
      // 원문을 못 찾으면 입력 내용을 복원하고 안내한다(조용히 사라지지 않게).
      store.showNotice(L("Original message not found — your reply wasn’t sent"))
      return
    }
    let imgs = pending
    text = ""; pending = []
    ownerSays(key, t, images: imgs, thread: (p.uid, p.text))
    store.reloadInBackground()
  }
}

// ── 봇 캐릭터: 봇 홈의 avatar.png 한 장 ───────────────────────────────────
/// 작은 그림으로 한 번만 줄여 둔다(원본 ~900px 을 매 프레임 줄여 그리지 않게).
func smallImage(_ src: NSImage, px: Int = 96) -> NSImage {
  guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return src }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  NSGraphicsContext.current?.imageInterpolation = .high
  src.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1)
  NSGraphicsContext.restoreGraphicsState()
  let img = NSImage(size: NSSize(width: px / 2, height: px / 2)); img.addRepresentation(rep)
  return img
}

/// 움직임용 작은 그림(여러 장이면 0.5초마다 번갈아). 지금은 아바타 한 장.
var mascotFrames: [NSImage] = avatarImage.map { [smallImage($0)] } ?? []

/// 시각 t 의 봇 그림. 멈춘 그림이면 첫 장.
func mascot(_ t: Double, still: Bool = false) -> NSImage? {
  guard !mascotFrames.isEmpty else { return avatarImage }
  if still { return mascotFrames[0] }
  let i = Int(floor(t / 0.5)) % mascotFrames.count
  return mascotFrames[(i + mascotFrames.count) % mascotFrames.count]
}

/// SwiftUI GraphicsContext 와 같은 꼴의 CoreGraphics 그리기(값 복사 = 상태 복사: 변환·불투명도는 복사본에만).
/// 그리기 코드를 거의 그대로 두고 Canvas 대신 AppKit 뷰(AnimCanvas)에서 그리려고 쓴다.
struct Painter {
  enum Shading {
    case color(Color)
    case linearGradient(Gradient, startPoint: CGPoint, endPoint: CGPoint)
  }
  let cg: CGContext
  var transform: CGAffineTransform = .identity
  var opacity: Double = 1

  mutating func translateBy(x: CGFloat, y: CGFloat) { transform = transform.translatedBy(x: x, y: y) }
  mutating func rotate(by a: Angle) { transform = transform.rotated(by: CGFloat(a.radians)) }
  mutating func scaleBy(x: CGFloat, y: CGFloat) { transform = transform.scaledBy(x: x, y: y) }

  /// Color → CGColor 는 매번 SwiftUI 색 해석을 거쳐 비싸다 — 밝은/어두운 모드별로 기억.
  private static var colors: [Color: CGColor] = [:]
  private static var colorsDark: Bool?
  static func cgColor(_ c: Color) -> CGColor {
    let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    if colorsDark != dark || colors.count > 256 { colors.removeAll(); colorsDark = dark }
    if let v = colors[c] { return v }
    let v = NSColor(c).cgColor
    colors[c] = v
    return v
  }

  private func scoped(_ body: () -> Void) {
    cg.saveGState(); cg.concatenate(transform); cg.setAlpha(CGFloat(opacity)); body(); cg.restoreGState()
  }

  func fill(_ p: Path, with s: Shading) {
    scoped {
      switch s {
      case .color(let c):
        cg.setFillColor(Self.cgColor(c)); cg.addPath(p.cgPath); cg.fillPath()
      case .linearGradient(let g, let a, let b):
        guard let gr = Self.gradient(g) else { return }
        cg.addPath(p.cgPath); cg.clip()
        cg.drawLinearGradient(gr, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
      }
    }
  }

  private static var gradients: [Gradient: CGGradient] = [:]
  private static var gradientsDark: Bool?
  static func gradient(_ g: Gradient) -> CGGradient? {
    let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    if gradientsDark != dark || gradients.count > 32 { gradients.removeAll(); gradientsDark = dark }
    if let v = gradients[g] { return v }
    let cols = g.stops.map { cgColor($0.color) } as CFArray
    var locs = g.stops.map { CGFloat($0.location) }
    let v = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cols, locations: &locs)
    if let v { gradients[g] = v }
    return v
  }

  func stroke(_ p: Path, with s: Shading, lineWidth: CGFloat) {
    guard case .color(let c) = s else { return }
    scoped { cg.setStrokeColor(Self.cgColor(c)); cg.setLineWidth(lineWidth); cg.setLineCap(.round); cg.setLineJoin(.round); cg.addPath(p.cgPath); cg.strokePath() }
  }

  /// NSImage → CGImage 는 한 번만(매 프레임 NSImage 대표 이미지 고르기·변환을 피한다).
  fileprivate static var cgImages: [ObjectIdentifier: CGImage] = [:]
  func draw(_ img: NSImage, in r: CGRect) {
    let key = ObjectIdentifier(img)
    let cgi = Self.cgImages[key] ?? {
      let i = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
      if let i { Self.cgImages[key] = i }
      return i
    }()
    guard let cgi else { scoped { img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }; return }
    scoped {
      cg.translateBy(x: r.minX, y: r.maxY); cg.scaleBy(x: 1, y: -1)   // 위아래 뒤집힌 좌표계에서 그림을 바로 세운다
      cg.interpolationQuality = .medium
      cg.draw(cgi, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
    }
  }

  /// 글자 하나를 점 p 가운데에(GraphicsContext.draw(Text, at:) 와 같은 기준).
  /// 매 프레임 조판(CoreText)하면 비싸서 글자·크기·색(밝은/어두운 모드)별로 한 번 비트맵으로 만들어 둔다.
  func drawText(_ str: String, size: CGFloat, weight: NSFont.Weight = .regular, color: Color, at p: CGPoint) {
    let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    let k = "\(str)|\(size)|\(weight.rawValue)|\(dark)|\(color.hashValue)"
    let img = Self.glyphs[k] ?? {
      let a = NSAttributedString(string: str, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(color)])
      let sz = a.size()
      let scale: CGFloat = 2
      let i = NSImage(size: sz)
      if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(sz.width * scale)), pixelsHigh: Int(ceil(sz.height * scale)),
                                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                    bytesPerRow: 0, bitsPerPixel: 0) {
        rep.size = sz
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        a.draw(at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        i.addRepresentation(rep)
      }
      if Self.glyphs.count > 64 { Self.glyphs.removeAll(); Self.cgImages.removeAll() }   // 같은 주소 재사용으로 엉뚱한 그림이 나오지 않게 함께 비운다
      Self.glyphs[k] = i
      return i
    }()
    draw(img, in: CGRect(x: p.x - img.size.width / 2, y: p.y - img.size.height / 2, width: img.size.width, height: img.size.height))
  }
  private static var glyphs: [String: NSImage] = [:]

  private static var symbols: [String: NSImage] = [:]
  func drawSymbol(_ name: String, size: CGFloat, color: Color, at p: CGPoint) {
    let k = "\(name)|\(size)"
    let img = Self.symbols[k] ?? {
      let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .regular).applying(.init(paletteColors: [NSColor(color)])))
      if let i { Self.symbols[k] = i }
      return i
    }()
    guard let img else { return }
    draw(img, in: CGRect(x: p.x - img.size.width / 2, y: p.y - img.size.height / 2, width: img.size.width, height: img.size.height))
  }

  /// 안쪽을 한 장으로 그린 뒤 지금 불투명도로 얹는다(GraphicsContext.drawLayer).
  func drawLayer(_ body: (inout Painter) -> Void) {
    cg.saveGState(); cg.setAlpha(CGFloat(opacity)); cg.beginTransparencyLayer(auxiliaryInfo: nil)
    var inner = self; inner.opacity = 1
    body(&inner)
    cg.endTransparencyLayer(); cg.restoreGState()
  }
}

/// 계속 움직이는 그림을 그리는 AppKit 뷰. 예전엔 TimelineView(.animation)+Canvas 였는데, 그러면 매 프레임
/// 창 전체 SwiftUI 그래프가 갱신되고(NSHostingView 레이아웃 → 대화 LazyVStack 재측정·배치) diff 가 큰 대화에서
/// 2026-11-26 72초 멈춤·대기 중 CPU 30~40% 의 원인이 됐다. 여기선 타이머가 작은 비트맵에 직접 그려
/// layer.contents 만 바꾼다(SwiftUI 갱신·AppKit 레이아웃·display 사이클 없음). 창이 가려지거나 화면 밖이면 쉰다.
/// 시험 하네스용: 가려져 있어도 그린다(CPU 측정).
var animIgnoreOcclusion = false

final class AnimNSView: NSView {
  var fps: Double = 30
  var still = false { didSet { if still != oldValue { restart(); render() } } }
  var drawer: ((Painter, CGSize, Double, Bool) -> Void)?
  private var ctx: CGContext?

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override var isFlipped: Bool { true }
  override var isOpaque: Bool { false }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() { render() }
  override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); restart(); render() }
  override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); render() }
  override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); render() }

  private func restart() {
    if window != nil, !still, fps > 0 { AnimTicker.add(self) } else { AnimTicker.remove(self) }
  }

  /// AnimTicker 가 부른다(모든 움직이는 뷰가 한 타이머·한 CA 커밋을 함께 쓴다).
  func tick(_ n: Int) {
    let every = max(1, Int((AnimTicker.fps / fps).rounded()))
    guard n % every == 0 else { return }
    guard let w = window, w.isVisible, animIgnoreOcclusion || w.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else { return }
    render()
  }

  /// 지금 모습을 비트맵에 그려 레이어 내용으로 넣는다.
  func render() {
    guard let layer, window != nil else { return }
    let scale = window?.backingScaleFactor ?? 2
    let size = bounds.size
    let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
    guard pw > 0, ph > 0 else { return }
    // 창(화면)과 같은 색 공간으로 그려야 Core Animation 이 매 프레임 색 변환을 하지 않는다.
    let space = window?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
    if ctx == nil || ctx!.width != pw || ctx!.height != ph || ctx!.colorSpace != space {
      ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
      layer.contentsFormat = .RGBA8Uint
    }
    guard let c = ctx else { return }
    c.clear(CGRect(x: 0, y: 0, width: pw, height: ph))
    c.saveGState()
    c.translateBy(x: 0, y: CGFloat(ph)); c.scaleBy(x: scale, y: -scale)   // 왼쪽 위 원점(Canvas 와 같게)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let t = still ? 0 : Date().timeIntervalSinceReferenceDate
    effectiveAppearance.performAsCurrentDrawingAppearance { drawer?(Painter(cg: c), size, t, still) }
    NSGraphicsContext.restoreGraphicsState()
    c.restoreGState()
    CATransaction.begin(); CATransaction.setDisableActions(true)
    layer.contents = c.makeImage()
    layer.contentsScale = scale
    CATransaction.commit()
  }
}

/// 움직이는 그림의 초당 프레임. 30 → 24: 봇 그림·구름처럼 느린 움직임엔 차이가 거의 없고 그리기 비용이 20% 준다.
let ANIM_FPS: Double = 24

/// 움직이는 뷰들이 함께 쓰는 타이머(ANIM_FPS). 보이는 뷰가 없으면 멈춘다.
enum AnimTicker {
  static let fps: Double = ANIM_FPS
  private static let views = NSHashTable<AnimNSView>.weakObjects()
  private static var timer: Timer?
  private static var n = 0

  static func add(_ v: AnimNSView) {
    views.add(v)
    guard timer == nil else { return }
    let t = Timer(timeInterval: 1 / fps, repeats: true) { _ in fire() }
    t.tolerance = 0.25 / fps
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }
  static func remove(_ v: AnimNSView) {
    views.remove(v)
    if views.count == 0 { timer?.invalidate(); timer = nil }
  }
  private static func fire() {
    let all = views.allObjects
    if all.isEmpty { timer?.invalidate(); timer = nil; return }
    n &+= 1
    CATransaction.begin(); CATransaction.setDisableActions(true)
    for v in all { v.tick(n) }
    CATransaction.commit()
  }
}

struct AnimCanvas<Key: Equatable>: NSViewRepresentable {
  var fps: Double
  var still: Bool
  var key: Key
  let draw: (Painter, CGSize, Double, Bool) -> Void

  init(fps: Double, still: Bool, key: Key, draw: @escaping (Painter, CGSize, Double, Bool) -> Void) {
    self.fps = fps; self.still = still; self.key = key; self.draw = draw
  }

  final class Coordinator { var key: Key?; init() {} }
  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> AnimNSView {
    let v = AnimNSView()
    v.fps = fps; v.still = still; v.drawer = draw
    context.coordinator.key = key
    return v
  }
  func updateNSView(_ v: AnimNSView, context: Context) {
    v.drawer = draw; v.fps = fps; v.still = still
    if context.coordinator.key != key { context.coordinator.key = key; v.render() }
  }
}

extension AnimCanvas where Key == Int {
  init(fps: Double, still: Bool, draw: @escaping (Painter, CGSize, Double, Bool) -> Void) {
    self.init(fps: fps, still: still, key: 0, draw: draw)
  }
}

/// 시험 하네스용: 동작 줄이기 강제(시스템 설정은 그대로).
var forceReduceMotion = false

/// '날기' 띠 색: 하늘 그라데이션 · 구름 · 바람 줄.
enum Sky {
  static let top = dyn(0xA9D6F5, 0x2B5A86)
  static let bottom = dyn(0xEAF5FE, 0x5F8FBA)
  static let cloud = dyn(0xFFFFFF, 0xD3E3F2)
  static let cloudFar = dyn(0xF4FAFF, 0xA3BFDA)
  static let wind = dyn(0xFFFFFF, 0xFFFFFF)
}

/// 하늘 띠: 흘러가는 구름 사이를 봇이 좌우로 활강한다(살짝 오르내리는 곡선 + 기울기).
/// 동작 줄이기면 멈춘 그림. (구조체·anim 이름 'swim' 은 CLI 호환을 위해 그대로 — 화면은 '날기')
struct SwimBand: View {
  var height: CGFloat = 56
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    // TimelineView+Canvas 대신 AppKit 뷰가 직접 그린다 — 매 프레임이 SwiftUI 그래프·대화 목록 레이아웃을 건드리지 않게.
    AnimCanvas(fps: ANIM_FPS, still: reduce || forceReduceMotion) { gc, size, t, still in Self.draw(gc, size, t: t, still: still) }
    .frame(height: height)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Pal.line))
    .accessibilityLabel(L("\(DISPLAY_NAME) is working"))
  }

  static let flyPeriod = 7.0
  /// 시각 t 의 가로 위치(0…1) · 높이(-1…1) · 방향(+1 오른쪽) · 오르내리는 속도(-1…1).
  static func fly(_ t: Double) -> (u: Double, v: Double, dir: Double, climb: Double) {
    let a = t * 2 * .pi / flyPeriod
    // 끝에서 돌아설 때 살짝 올라갔다가, 가운데를 지나며 미끄러지듯 내려오는 곡선
    let v = 0.55 * sin(2 * a + 0.9) + 0.25 * sin(a * 3.1)
    let dv = 0.55 * 2 * cos(2 * a + 0.9) + 0.25 * 3.1 * cos(a * 3.1)
    return (0.5 + 0.5 * sin(a), v, cos(a) >= 0 ? 1 : -1, max(-1, min(1, dv / 1.6)))
  }

  /// 구름 한 덩이(타원 셋).
  static func cloud(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat) -> Path {
    var p = Path()
    p.addEllipse(in: CGRect(x: x, y: y, width: 26 * s, height: 10 * s))
    p.addEllipse(in: CGRect(x: x + 5 * s, y: y - 5 * s, width: 12 * s, height: 11 * s))
    p.addEllipse(in: CGRect(x: x + 12 * s, y: y - 3 * s, width: 11 * s, height: 9 * s))
    return p
  }

  static func draw(_ gc0: Painter, _ size: CGSize, t: Double, still: Bool) {
    var gc = gc0
    let w = size.width, h = size.height
    gc.fill(Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(Gradient(colors: [Sky.top, Sky.bottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
    let tt = still ? 0 : t
    // 구름: 먼 층(작고 느림) · 가까운 층(크고 빠름) — 왼쪽으로 흘러가고 끝나면 오른쪽에서 다시
    for (layer, speed, scale, color, n) in [(0, 6.0, 0.7, Sky.cloudFar, 4), (1, 13.0, 1.05, Sky.cloud, 3)] {
      for i in 0..<n {
        let span = w + 40 * scale
        let x0 = CGFloat(hash01(Double(i) * 3.7 + Double(layer) * 11)) * span
        let x = (x0 - CGFloat(tt * speed)).truncatingRemainder(dividingBy: span)
        let xx = (x < 0 ? x + span : x) - 30 * scale
        let y = h * (layer == 0 ? 0.18 : 0.55) + CGFloat(hash01(Double(i) * 5.3 + Double(layer))) * h * 0.3
        var c = gc; c.opacity = layer == 0 ? 0.75 : 0.95
        c.fill(cloud(xx, y, CGFloat(scale)), with: .color(color))
      }
    }
    // 봇: 좌우로 활강, 곡선 따라 오르내리며 기울어진다. 지나간 자리에 바람 줄.
    let pw = min(h * 0.74, 42)
    let f = still ? (u: 0.5, v: 0.0, dir: 1.0, climb: 0.0) : fly(t)
    let px = 8 + CGFloat(f.u) * (w - pw - 16) + pw / 2
    let py = h * 0.5 + CGFloat(f.v) * h * 0.16
    if !still {
      for i in 0..<3 {
        let ph = (t * 1.6 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
        let len = 8 + CGFloat(i) * 3
        let bx = px - CGFloat(f.dir) * (pw * 0.55 + CGFloat(ph) * 14)
        let by = py - 6 + CGFloat(i) * 6
        var l = Path(); l.move(to: CGPoint(x: bx, y: by)); l.addLine(to: CGPoint(x: bx - CGFloat(f.dir) * len, y: by))
        var g = gc; g.opacity = 0.8 * (1 - ph)
        g.stroke(l, with: .color(Sky.wind), lineWidth: 1.4)
      }
    }
    if let img = mascot(t, still: still) {
      // 내려갈 때 앞으로 숙이고 올라갈 때 들린다 + 활강의 흔들림
      let tilt = still ? 0 : -f.climb * 0.22 * f.dir + sin(t * 2 * .pi * 0.9) * 0.05
      var g = gc
      g.translateBy(x: px, y: py)
      g.rotate(by: .radians(tilt))
      g.scaleBy(x: CGFloat(f.dir), y: 1)
      g.draw(img, in: CGRect(x: -pw / 2, y: -pw / 2, width: pw, height: pw))
    }
  }
}

// ── 춤추는 봇: 무대 위 스텝 · 흔들기 · 통통 점프 · 가끔 한 바퀴 ───────────
enum Stage {
  static let top = dyn(0xF4F0FF, 0x241C38)
  static let bottom = dyn(0xE9E1FF, 0x1A1428)
  static let floor = dyn(0xD9CEF7, 0x30264A)
  static let floorLine = dyn(0xC4B6F0, 0x43376A)
  static let spot = dyn(0xFFFFFF, 0x8C7CFF)
  static let note = dyn(0x7B5CD6, 0xB79CFF)
  static let sparkle = dyn(0xF0A92E, 0xFFD36B)
  static let shadow = dyn(0x6B5AA8, 0x000000)
}

/// 0…1 의사 난수(입자 위치용, 매 프레임 같은 값).
func hash01(_ x: Double) -> Double { let v = sin(x * 12.9898) * 43758.5453; return v - floor(v) }

struct DanceBand: View {
  var height: CGFloat = 56
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    // TimelineView+Canvas 대신 AppKit 뷰가 직접 그린다 — 매 프레임이 SwiftUI 그래프·대화 목록 레이아웃을 건드리지 않게.
    AnimCanvas(fps: ANIM_FPS, still: reduce || forceReduceMotion) { gc, size, t, still in Self.draw(gc, size, t: t, still: still) }
    .frame(height: height)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Pal.line))
    .accessibilityLabel(L("\(DISPLAY_NAME) is working"))
  }

  static let beat = 0.5          // 120bpm
  static let spinLen = 0.7       // 한 바퀴(360°) 도는 시간
  static let danceLen = 3.5      // 그 사이 춤 — 7박자라 이음매에서 점프·기울기가 0 으로 맞물린다
  static var spinEvery: Double { danceLen + spinLen }   // 4.2초마다 한 바퀴

  static func easeInOut(_ p: Double) -> Double { p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2 }

  /// 시각 t 의 춤 자세: 가로 위치(0…1), 점프 높이, 기울기(회전 포함, 라디안), 회전 중인지.
  /// 도는 동안엔 '춤 시계'를 멈춰 스텝·흔들기가 회전과 겹치지 않고, 끝나면 멈춘 자리에서 이어 춘다.
  static func pose(_ t: Double) -> (x: Double, hop: Double, tilt: Double, spinning: Bool) {
    let n = floor(t / spinEvery), ph = t - n * spinEvery
    let spinning = ph < spinLen
    let tau = n * danceLen + max(0, ph - spinLen)                    // 회전 시간을 뺀 춤 시계
    let x = 0.5 + 0.30 * sin(tau * 2 * .pi / (beat * 4))             // 두 박자에 한쪽으로 스텝
    if spinning {
      let p = ph / spinLen
      return (x, sin(.pi * p) * 0.6, easeInOut(p) * 2 * .pi, true)   // 몸 중심으로 0→360°, 살짝 떴다 착지
    }
    let hop = abs(sin(tau * .pi / beat))                             // 박자마다 통통
    let tilt = sin(tau * 2 * .pi / (beat * 2)) * 0.22                // 몸 흔들기
    return (x, hop, tilt, false)
  }

  static func draw(_ gc0: Painter, _ size: CGSize, t: Double, still: Bool) {
    var gc = gc0
    let w = size.width, h = size.height
    let floorY = h * 0.80
    // 무대 배경 + 바닥
    gc.fill(Path(CGRect(x: 0, y: 0, width: w, height: h)),
            with: .linearGradient(Gradient(colors: [Stage.top, Stage.bottom]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
    gc.fill(Path(CGRect(x: 0, y: floorY, width: w, height: h - floorY)), with: .color(Stage.floor))
    gc.fill(Path(CGRect(x: 0, y: floorY, width: w, height: 1)), with: .color(Stage.floorLine))
    let p = still ? (x: 0.5, hop: 0.0, tilt: 0.0, spinning: false) : pose(t)
    let pw = min(h * 0.66, 38), ph = pw
    let cx = 8 + pw / 2 + CGFloat(p.x) * (w - pw - 16)
    // 조명: 펭귄을 따라가는 위쪽 원뿔
    var cone = Path()
    cone.move(to: CGPoint(x: cx - 10, y: 0)); cone.addLine(to: CGPoint(x: cx + 10, y: 0))
    cone.addLine(to: CGPoint(x: cx + pw * 0.9, y: floorY)); cone.addLine(to: CGPoint(x: cx - pw * 0.9, y: floorY)); cone.closeSubpath()
    gc.fill(cone, with: .linearGradient(Gradient(colors: [Stage.spot.opacity(0.55), Stage.spot.opacity(0.05)]),
                                        startPoint: CGPoint(x: cx, y: 0), endPoint: CGPoint(x: cx, y: floorY)))
    // 바닥 그림자: 높이 뛸수록 작고 옅게
    let jump = CGFloat(p.hop) * 6
    let sw = pw * (0.85 - 0.25 * CGFloat(p.hop))
    var sg = gc; sg.opacity = gc.opacity * (0.28 - 0.12 * p.hop)   // 색마다 불투명도를 바꾸면 색 캐시가 매 프레임 빗나간다
    sg.fill(Path(ellipseIn: CGRect(x: cx - sw / 2, y: floorY - 2.5, width: sw, height: 5)), with: .color(Stage.shadow))
    // 음표·반짝이: 펭귄 근처에서 떠올라 사라진다
    if !still {
      for i in 0..<6 {
        let life = 2.2, off = Double(i) * life / 6
        let age = (t + off).truncatingRemainder(dividingBy: life)
        let born = floor((t + off) / life)                       // 태어난 회차 — 위치를 고정한다
        let side = hash01(born * 7 + Double(i)) < 0.5 ? -1.0 : 1.0
        let bx = cx + CGFloat(side * (pw * 0.55 + 10 * hash01(born + Double(i) * 3))) + CGFloat(sin(age * 3 + Double(i))) * 3
        let by = floorY - ph * 0.6 - CGFloat(age / life) * (floorY - ph * 0.6 - 6)
        let glyph = ["♪", "♫", "✦", "♪", "✧", "♫"][i]
        let color = glyph == "✦" || glyph == "✧" ? Stage.sparkle : Stage.note
        gc.opacity = min(1, (1 - age / life) * 1.4)
        gc.drawText(glyph, size: glyph.contains("✦") || glyph.contains("✧") ? 9 : 11, weight: .bold, color: color, at: CGPoint(x: bx, y: by))
      }
      gc.opacity = 1
    }
    // 봇 그림
    if let img = mascot(t, still: still) {
      var g = gc
      g.translateBy(x: cx, y: floorY - ph / 2 - jump)
      g.rotate(by: .radians(p.tilt))
      // 도는 동안 조금 작아진다 — 대각선으로 기울어도 띠 밖으로 잘리지 않게.
      if p.spinning { let k = 1 - 0.12 * sin(.pi * (t.truncatingRemainder(dividingBy: spinEvery) / spinLen)); g.scaleBy(x: k, y: k) }
      g.draw(img, in: CGRect(x: -pw / 2, y: -ph / 2, width: pw, height: ph))
    }
  }
}

/// 날기·춤 띠 하나: 시작 동작에서 20초마다 번갈아, 바뀔 때 0.4초 크로스페이드.
struct WorkBand: View {
  let status: WorkStatus
  var height: CGFloat = 56
  @Environment(\.accessibilityReduceMotion) private var reduce

  var body: some View {
    // TimelineView+Canvas 대신 AppKit 뷰가 직접 그린다 — 매 프레임이 SwiftUI 그래프·대화 목록 레이아웃을 건드리지 않게.
    // 그리기(큰 띠)는 15fps — 선 그리기엔 충분하고 큰 비트맵을 덜 자주 만든다. 높이는 동작별 상수라 fps 도 상수.
    AnimCanvas(fps: height > 100 ? 15 : ANIM_FPS, still: reduce || forceReduceMotion, key: status) { [status] gc, size, t, still in
      Self.draw(gc, size, status: status, date: still ? (status.since ?? status.ts) : Date(timeIntervalSinceReferenceDate: t), still: still)
    }
    .frame(height: height)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Pal.line))
    .accessibilityLabel(L("\(DISPLAY_NAME) is working"))
  }

  static func band(_ kind: String, _ gc: Painter, _ size: CGSize, t: Double, still: Bool) {
    if kind == "dance" { DanceBand.draw(gc, size, t: t, still: still); return }
    if kind == "draw" { DrawBand.draw(gc, size, t: t, still: still); return }
    SwimBand.draw(gc, size, t: t, still: still)
  }

  static func draw(_ gc0: Painter, _ size: CGSize, status: WorkStatus, date: Date, still: Bool) {
    var gc = gc0
    let t = date.timeIntervalSinceReferenceDate
    if still { band(status.anim, gc, size, t: 0, still: true); return }
    let now = status.anim(at: date)
    band(now, gc, size, t: t, still: false)
    let f = status.fadeOut(at: date)
    // 이전 동작이 서서히 사라진다(그리기는 띠 크기가 달라서 겹치지 않는다)
    if f > 0, now != "draw", status.previousAnim(at: date) != "draw" {
      gc.opacity = f
      gc.drawLayer { l in band(status.previousAnim(at: date), l, size, t: t, still: false) }
    }
  }
}

/// 엔진이 답을 쓰는 동안 실시간 글(끝나면 정식 메시지로 바뀐다). 길면 마지막 부분만 보이게 아래로 붙인다.
struct StreamingBubble: View {
  let text: String
  var onStop: (() -> Void)? = nil
  /// 마지막 8줄만(긴 답이 대화를 밀어내지 않게).
  var tail: String {
    let lines = text.components(separatedBy: "\n")
    return lines.count > 8 ? "…\n" + lines.suffix(8).joined(separator: "\n") : text
  }
  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      MsgAvatar(from: "bot", size: 36)
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Text(DISPLAY_NAME).font(AppFont.name).foregroundStyle(ChatPal.name)
          Text(L("Writing a reply")).font(AppFont.time).foregroundStyle(ChatPal.sub)
          Spacer()
          if let onStop {
            Button(action: onStop) { Label(L("Stop"), systemImage: "stop.circle") }
              .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(ChatPal.sub)
          }
        }
        Text(tail).font(AppFont.body).foregroundStyle(ChatPal.text).lineSpacing(AppFont.bodyLineSpacing)
          .frame(maxWidth: .infinity, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.horizontal, 20).padding(.vertical, 8)
    .background(ChatPal.hover.opacity(0.6))
  }
}

/// 입력창 위 고정 높이: working 전환에도 대화와 입력창 위치를 유지한다.
struct TypingIndicator: View {
  let active: Bool
  var body: some View {
    HStack(spacing: 6) {
      if let image = mascot(0, still: true) {
        Image(nsImage: image).resizable().scaledToFit().frame(width: 16, height: 16)
          .accessibilityHidden(true)
      }
      Text(L("\(DISPLAY_NAME) is typing…"))
        .font(AppFont.make(12)).foregroundStyle(ChatPal.sub).lineLimit(1)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 20)
    .frame(height: 24)
    .opacity(active ? 1 : 0)
    .accessibilityHidden(!active)
    .allowsHitTesting(false)
    .animation(nil, value: active)
  }
}

/// '그리기' 맞히기 입력칸(작은 팝오버). 공백·대소문자 무시, 포함 관계면 맞음.
struct GuessView: View {
  @State private var text = ""
  @State private var result = ""
  @FocusState private var focused: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(L("What am I drawing?")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Pal.text)
      HStack(spacing: 6) {
        TextField(L("Your guess"), text: $text).textFieldStyle(.roundedBorder).frame(width: 140).focused($focused).onSubmit(check)
        Button(L("Guess"), action: check).keyboardShortcut(.defaultAction)
      }
      if !result.isEmpty { Text(result).font(.system(size: 12)).foregroundStyle(Pal.sub) }
    }
    .padding(12)
    .onAppear { focused = true }
  }
  func check() {
    let r = DrawPlayer.check(text)
    result = r.ok ? L("You got it! 🎉 \(DrawPlayer.round?.answer ?? "")") : r.firstIdea ? L("That was my first idea… it’s something else now!") : L("Nope! Try again")
    if !r.ok { text = "" }
  }
}

/// 사이드바 행의 작은 진행 표시: 까딱이는 봇 그림(춤이면 좌우 스텝 + 통통 + 360°). 큰 띠와 같은 때 바뀐다.
struct MiniSwim: View {
  var status: WorkStatus? = nil
  var dance = false
  @Environment(\.accessibilityReduceMotion) private var reduce

  /// 봇 그림 한 장: 춤이면 좌우 스텝 + 통통 + 회전, 날기면 활강(예전 rotationEffect → offset 과 같은 모양).
  static func pose(_ gc: Painter, _ img: NSImage, size: CGSize, dance: Bool, t: Double) {
    var g = gc
    let cx = size.width / 2, cy = size.height / 2
    if dance {
      let p = DanceBand.pose(t)
      g.translateBy(x: cx + CGFloat(p.x - 0.5) * 6, y: cy - CGFloat(p.hop) * 2)
      g.rotate(by: .radians(p.tilt))
    } else {
      // 날기: 좌우로 살짝 미끄러지며 오르내리고, 가는 쪽으로 기운다
      let f = SwimBand.fly(t)
      g.translateBy(x: cx + CGFloat(f.u - 0.5) * 4, y: cy + CGFloat(f.v) * 1.6)
      g.rotate(by: .radians(-f.climb * 0.25 * f.dir))
      g.scaleBy(x: CGFloat(f.dir), y: 1)
    }
    g.draw(img, in: CGRect(x: -7.5, y: -7.5, width: 15, height: 15))
  }

  static func draw(_ gc: Painter, _ size: CGSize, status: WorkStatus?, dance: Bool, t: Double, still: Bool) {
    guard let img = mascot(t, still: still) else { return }
    if still { var g = gc; g.translateBy(x: size.width / 2, y: size.height / 2); g.draw(img, in: CGRect(x: -7.5, y: -7.5, width: 15, height: 15)); return }
    let d = Date(timeIntervalSinceReferenceDate: t)
    let now = status.map { $0.anim(at: d) } ?? (dance ? "dance" : "swim")
    let f = status?.fadeOut(at: d) ?? 0
    var a = gc; a.opacity = 1 - f
    pose(a, img, size: size, dance: now == "dance", t: t)
    if f > 0, let s = status { var b = gc; b.opacity = f; pose(b, img, size: size, dance: s.previousAnim(at: d) == "dance", t: t) }
  }

  var body: some View {
    AnimCanvas(fps: ANIM_FPS / 2, still: reduce || forceReduceMotion, key: status) { [status, dance] gc, size, t, still in
      Self.draw(gc, size, status: status, dance: dance, t: t, still: still)
    }
    .frame(width: 16, height: 16)
  }
}

// ── 작성 상자 ─────────────────────────────────────────────────────────────
let COMPOSER_FONT = AppFont.composer
/// 입력칸 한 줄 높이(줄 간격 넉넉하게). 글자는 줄 가운데에 오도록 baselineOffset 으로 올린다.
let COMPOSER_LINE_H: CGFloat = 22
let COMPOSER_PARA: NSParagraphStyle = {
  let p = NSMutableParagraphStyle(); p.minimumLineHeight = COMPOSER_LINE_H; p.maximumLineHeight = COMPOSER_LINE_H; return p
}()
let COMPOSER_BASELINE: CGFloat = (COMPOSER_LINE_H - (COMPOSER_FONT.ascender - COMPOSER_FONT.descender + COMPOSER_FONT.leading)) / 2
var composerAttrs: [NSAttributedString.Key: Any] {
  [.font: COMPOSER_FONT, .paragraphStyle: COMPOSER_PARA, .baselineOffset: COMPOSER_BASELINE, .foregroundColor: NSColor.labelColor]
}
let COMPOSER_MAX_LINES = 10

/// 작성 상자의 입력칸(NSTextView)에 서식 기호를 넣는 손잡이 — 서식 버튼이 쓴다.
final class ComposerHandle {
  weak var tv: NSTextView?
  private func focus() -> NSTextView? { guard let tv else { return nil }; tv.window?.makeFirstResponder(tv); return tv }
  /// 선택을 l…r 로 감싼다(선택이 없으면 l r 사이에 커서).
  func wrap(_ l: String, _ r: String) {
    guard let tv = focus() else { return }
    let sel = tv.selectedRange()
    let inner = sel.length > 0 ? (tv.string as NSString).substring(with: sel) : ""
    tv.insertText(l + inner + r, replacementRange: sel)
    if inner.isEmpty { tv.setSelectedRange(NSRange(location: sel.location + (l as NSString).length, length: 0)) }
  }
  /// 지금 줄 맨 앞에 붙인다(목록·인용).
  func linePrefix(_ p: String) {
    guard let tv = focus() else { return }
    let sel = tv.selectedRange()
    let line = (tv.string as NSString).lineRange(for: NSRange(location: min(sel.location, (tv.string as NSString).length), length: 0))
    tv.insertText(p, replacementRange: NSRange(location: line.location, length: 0))
  }
  func insert(_ s: String) { guard let tv = focus() else { return }; tv.insertText(s, replacementRange: tv.selectedRange()) }
  func emoji() { guard focus() != nil else { return }; NSApp.orderFrontCharacterPalette(nil) }
}

struct Composer: View {
  @Binding var text: String
  /// 빈 입력창 안내(예: "메시지 보내기 #ABC-423").
  var placeholder = L("Write a message")
  let pending: [String]
  let send: () -> Void
  let addImages: ([ImageSource]) -> Void
  let remove: (String) -> Void
  @State private var height: CGFloat = COMPOSER_LINE_H
  @State private var focused = false
  @State private var handle = ComposerHandle()
  /// Aa: 서식 막대(굵게·기울임 …)를 입력줄 위에 펼친다. 기억해 둔다.
  @AppStorage("composerFormatBar") private var showFormat = false

  var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pending.isEmpty }

  // 작성 상자: 테두리 1pt(30%, 포커스 50%) r8 한 상자 = 위 입력줄(여백 10/12, 15pt) + 1pt 선 + 36pt 도구줄.
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if showFormat {
        HStack(spacing: 2) {
          // 좁은 열에서는 서식 버튼을 줄인다(들어가는 것 중 첫 번째).
          ViewThatFits(in: .horizontal) {
            formatButtons(full: true)
            formatButtons(full: false)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).frame(height: 36)
        Rectangle().fill(ChatPal.divider).frame(height: 1)
      }
      if !pending.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(pending, id: \.self) { path in
              ZStack(alignment: .topTrailing) {
                Thumb(path: path, maxSide: 64, corner: 6)
                Button { remove(path) } label: {
                  Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.white, .black.opacity(0.6))
                }
                .buttonStyle(.plain).padding(3).help(L("Remove"))
              }
            }
          }
          .padding(.horizontal, 12).padding(.top, 10)
        }
      }
      ZStack(alignment: .topLeading) {
        ChatInput(text: $text, height: $height, focused: $focused, onSubmit: send, onImages: addImages, handle: handle)
          .frame(height: height)
        if text.isEmpty {
          Text(placeholder).lineLimit(1)
            .font(AppFont.placeholder).foregroundStyle(ChatPal.sub)
            .frame(height: COMPOSER_LINE_H).padding(.leading, 5).allowsHitTesting(false)
        }
      }
      .padding(.leading, 7).padding(.trailing, 12).padding(.vertical, 10)   // 입력칸 안쪽 5 + 7 = 12
      // 아래 도구줄: + · Aa · 이모지 · @ … 오른쪽 보내기.
      HStack(spacing: 2) {
        ComposerTool(icon: "plus", tip: L("Attach images")) { pickImages() }
        ComposerTool(icon: "", text: "Aa", tip: showFormat ? L("Hide formatting") : L("Show formatting"), on: showFormat) { showFormat.toggle() }
        ComposerTool(icon: "face.smiling", tip: L("Emoji")) { handle.emoji() }
        ComposerTool(icon: "at", tip: L("Mention (@)")) { handle.insert("@") }
        Spacer(minLength: 4)
        Button(action: send) {
          Image(systemName: "paperplane.fill").font(.system(size: 13, weight: .semibold))
            .foregroundStyle(canSend ? Color.white : ChatPal.sub)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: 4).fill(canSend ? ChatPal.send : ChatPal.sendOff))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canSend).help(L("Send (Enter) · New line Shift+Enter"))
        .padding(.leading, 4)
      }
      .padding(.horizontal, 6)
      .frame(height: 36)
    }
    .background(ChatPal.bg, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? ChatPal.borderFocus : ChatPal.border, lineWidth: 1))
    .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 4)
  }

  @ViewBuilder func formatButtons(full: Bool) -> some View {
    HStack(spacing: 2) {
      ComposerTool(icon: "bold", tip: L("Bold (**text**)")) { handle.wrap("**", "**") }
      ComposerTool(icon: "italic", tip: L("Italic (_text_)")) { handle.wrap("_", "_") }
      if full { ComposerTool(icon: "strikethrough", tip: L("Strikethrough (~~text~~)")) { handle.wrap("~~", "~~") } }
      ComposerTool(icon: "chevron.left.forwardslash.chevron.right", tip: L("Code (`text`)")) { handle.wrap("`", "`") }
      if full {
        ComposerTool(icon: "link", tip: L("Link ([text](url))")) { handle.wrap("[", "]()") }
        ComposerTool(icon: "list.bullet", tip: L("Bulleted list")) { handle.linePrefix("- ") }
        ComposerTool(icon: "list.number", tip: L("Numbered list")) { handle.linePrefix("1. ") }
        ComposerTool(icon: "text.quote", tip: L("Quote")) { handle.linePrefix("> ") }
      }
    }
    .fixedSize()
  }

  /// 이미지 파일 고르기(사용자가 누를 때만 — 패널은 모달).
  func pickImages() {
    let p = NSOpenPanel()
    p.allowsMultipleSelection = true
    p.canChooseDirectories = false
    p.allowedContentTypes = [.image]
    if p.runModal() == .OK, !p.urls.isEmpty { addImages(p.urls.map { .file($0) }) }
  }
}

/// 작성 상자 도구줄 버튼: 28×28, 마우스를 올리면 옅은 배경.
struct ComposerTool: View {
  let icon: String
  /// 아이콘 대신 글자(예: "Aa" — SF 기호 textformat 은 한국어 환경에서 '가가'로 그려진다).
  var text: String? = nil
  let tip: String
  var on = false
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Group {
        if let text { Text(text).font(.system(size: 14, weight: .medium)) } else { Image(systemName: icon).font(.system(size: 13, weight: .medium)) }
      }
      .foregroundStyle(hover || on ? ChatPal.name : ChatPal.icon)
        .frame(width: 28, height: 28)
        .background(RoundedRectangle(cornerRadius: 4).fill(hover || on ? ChatPal.btnHover : Color.clear))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain).help(tip).onHover { hover = $0 }
  }
}

struct ToolButton: View {
  let icon: String
  let tip: String
  let action: () -> Void
  @State private var hover = false
  var body: some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 14)).foregroundStyle(Pal.sub)
        .frame(width: 30, height: 28)
        .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Pal.rowHover : Color.clear))
    }
    .buttonStyle(.plain).help(tip).onHover { hover = $0 }
  }
}

/// 썸네일(비율 유지, 긴 변 maxSide). 누르면 기본 앱(미리보기)으로 연다.
struct Thumb: View {
  let path: String
  var maxSide: CGFloat = 360
  var corner: CGFloat = 12
  /// 축소본(백그라운드에서 만든 것). 오기 전엔 같은 크기의 빈 칸 — 자리 크기는 파일 머리(픽셀 크기)로 미리 정해
  /// 그림이 도착해도 레이아웃이 바뀌지 않는다.
  @State private var img: NSImage?

  var body: some View {
    if let sz = ThumbCache.pointSize(path) {
      let k = min(1, maxSide / max(sz.width, sz.height, 1))
      let w = max(24, (sz.width * k).rounded()), h = max(24, (sz.height * k).rounded())
      // 128px 단위로 올림 — 창·열 폭이 조금씩 바뀔 때마다 새 축소본을 만들지 않고 같은 것을 다시 쓴다.
      let px = (Int((max(w, h) * (NSScreen.main?.backingScaleFactor ?? 2)).rounded(.up)) + 127) / 128 * 128
      ZStack {
        if let i = ThumbCache.cached(path, px: px) ?? img {
          Image(nsImage: i).resizable().interpolation(.high)
        } else {
          Pal.faint.opacity(0.10)
        }
      }
        .frame(width: w, height: h)
        .task(id: "\(path)|\(px)") {
          if let c = ThumbCache.cached(path, px: px) { img = c } else { img = await ThumbCache.load(path, px: px) }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Pal.line))
        .contentShape(Rectangle())
        .onTapGesture { ImagePreviewState.shared.open(path) }
        .help(L("View larger — \((path as NSString).lastPathComponent)"))
        .contextMenu {
          Button(L("Copy Image")) { Self.copyImage(path) }
          Button(L("Save As…")) { Self.saveAs(path) }
          Divider()
          Button(L("View Larger")) { ImagePreviewState.shared.open(path) }
          Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        }
    } else {
      Label((path as NSString).lastPathComponent, systemImage: "photo")
        .font(.system(size: 11.5)).foregroundStyle(Pal.sub)
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(Pal.faint.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .onTapGesture { ImagePreviewState.shared.open(path) }
    }
  }

  /// 클립보드에 PNG(+ 파일 위치)로.
  @discardableResult
  static func copyImage(_ path: String, to pb: NSPasteboard = diffPasteboard) -> Bool {
    guard let d = FileManager.default.contents(atPath: path) else { return false }
    let png: Data? = (path as NSString).pathExtension.lowercased() == "png" ? d
      : NSBitmapImageRep(data: d)?.representation(using: .png, properties: [:])
    guard let png else { return false }
    pb.clearContents()
    let item = NSPasteboardItem()
    item.setData(png, forType: .png)
    item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
    return pb.writeObjects([item])
  }

  static func saveAs(_ path: String) {
    let p = NSSavePanel()
    p.nameFieldStringValue = (path as NSString).lastPathComponent
    p.canCreateDirectories = true
    if p.runModal() == .OK, let u = p.url {
      try? FileManager.default.removeItem(at: u)
      try? FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: u)
    }
  }

}

/// 본문·스레드의 Thumb가 같은 창 안 라이트박스를 연다. 외부 앱으로 넘기지 않는다.
final class ImagePreviewState: ObservableObject {
  static let shared = ImagePreviewState()
  @Published private(set) var path: String?
  func open(_ path: String) { self.path = path }
  func close() { path = nil }
}

struct ImageLightbox: View {
  let path: String
  let close: () -> Void
  @State private var image: NSImage?
  @State private var loaded = false

  var body: some View {
    GeometryReader { geo in
      ZStack {
        Color.black.opacity(0.75).contentShape(Rectangle()).onTapGesture(perform: close)
        VStack(spacing: 12) {
          HStack {
            Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Button(action: close) { Image(systemName: "xmark").frame(width: 24, height: 24) }
              .buttonStyle(.plain).help(L("Close (Esc)")).accessibilityLabel(L("Close image"))
          }
          .font(AppFont.make(13)).foregroundStyle(.white)
          Group {
            if let image {
              Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else if loaded {
              Label(L("This image can’t be opened. The file is missing or the format isn’t supported."), systemImage: "exclamationmark.triangle")
                .font(AppFont.make(13)).foregroundStyle(.white).padding(20)
            } else { ProgressView().controlSize(.small) }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .frame(width: max(0, geo.size.width - 64), height: max(0, geo.size.height - 64))
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle()).onTapGesture { }
      }
      .background(LightboxEscape(close: close))
      .task(id: path) {
        loaded = false
        image = await ThumbCache.load(path, px: 2400)
        loaded = true
      }
    }
  }
}

/// 해당 창의 Escape만 소비한다. 키보드 포커스나 시스템 입력을 바꾸지 않는다.
struct LightboxEscape: NSViewRepresentable {
  let close: () -> Void
  final class EscapeView: NSView {
    var close: (() -> Void)?
    private var monitor: Any?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
        guard let self else { return event }
        return self.handle(event)
      }
    }
    func handle(_ event: NSEvent) -> NSEvent? {
      guard let window, event.window === window, event.keyCode == 53 else { return event }
      close?()
      return nil
    }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
  }
  func makeNSView(context: Context) -> EscapeView { let v = EscapeView(); v.close = close; return v }
  func updateNSView(_ view: EscapeView, context: Context) { view.close = close }
}

/// 첨부 이미지 축소본 캐시(2026-12-09 멈춤 수정). 예전엔 원본 NSImage 를 정적 딕셔너리에 영원히 들고 있었고
/// 메인 스레드에서 원본(최대 3200×2000 등)을 디코드했다 — 대화를 오갈수록 메모리가 수 GB 까지 늘었다.
/// 지금: ① 자리 크기는 파일 머리만 읽어(디코드 없음) ② 그림은 화면 크기에 맞춘 축소본을 백그라운드에서
/// CGImageSource 로 만들고 ③ NSCache(총량 제한)에 둔다.
enum ThumbCache {
  private static let images: NSCache<NSString, NSImage> = {
    let c = NSCache<NSString, NSImage>(); c.totalCostLimit = 192 * 1024 * 1024; c.countLimit = 400; return c
  }()
  private static var sizes: [String: CGSize] = [:]
  private static let queue = DispatchQueue(label: "thumb.decode", qos: .userInitiated, attributes: .concurrent)

  /// 화면에 그릴 pt 크기(픽셀 ÷ 화면 배율 — 레티나 스크린샷이 두 배로 커 보이지 않게). 파일 머리만 읽는다.
  static func pointSize(_ p: String) -> CGSize? {
    if let s = sizes[p] { return s }
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          var w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
          var h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
    // EXIF 회전(5~8)이면 가로세로가 바뀐다.
    if let o = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, o >= 5 { swap(&w, &h) }
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let s = CGSize(width: w / scale, height: h / scale)
    if sizes.count > 4000 { sizes.removeAll() }
    sizes[p] = s
    return s
  }

  static func cached(_ p: String, px: Int) -> NSImage? { images.object(forKey: "\(p)|\(px)" as NSString) }

  /// 긴 변 px 픽셀 축소본(디코드는 백그라운드).
  static func load(_ p: String, px: Int) async -> NSImage? {
    let key = "\(p)|\(px)" as NSString
    if let i = images.object(forKey: key) { return i }
    return await withCheckedContinuation { (c: CheckedContinuation<NSImage?, Never>) in
      queue.async {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(16, px),
              ] as CFDictionary) else { c.resume(returning: nil); return }
        let i = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        images.setObject(i, forKey: key, cost: cg.bytesPerRow * cg.height)
        c.resume(returning: i)
      }
    }
  }
}

enum ImageSource { case file(URL), image(NSImage), data(Data, String) }

/// 클립보드에서 그림을 찾는다 — 우선순위:
///  ① Finder 에서 복사한 이미지 파일(fileURL) ② PNG(화면 캡처 ⌘⇧⌃4·브라우저 '이미지 복사')
///  ③ JPEG·GIF·HEIC(그대로) ④ TIFF(→ PNG 로 바꿔 저장) ⑤ 그 밖에 NSImage 로 읽히는 것(PDF 등)
///  ⑥ HTML 안 <img src>(data: · file: · http(s): — 메신저·Jira·웹에서 복사한 것)
func imageSources(_ pb: NSPasteboard) -> [ImageSource] {
  if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
    let imgs = urls.filter { Chats.imageExts.contains($0.pathExtension.lowercased()) }
    return imgs.map { .file($0) }   // 그림이 아닌 파일만이면 빈 배열 → 기본 동작(경로 글자)
  }
  let typed: [(NSPasteboard.PasteboardType, String)] = [
    // TIFF 는 macOS 가 다른 그림에서 자동으로 만들어 주기도 해서 맨 뒤(원본 형식이 있으면 그것을)
    (.png, "png"), (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
    (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"), (NSPasteboard.PasteboardType("public.heic"), "heic"), (.tiff, "tiff"),
  ]
  for (t, ext) in typed { if let d = pb.data(forType: t), !d.isEmpty { return [.data(d, ext)] } }
  if pb.canReadObject(forClasses: [NSImage.self], options: nil), let i = NSImage(pasteboard: pb) { return [.image(i)] }
  if let html = pb.string(forType: .html), let img = htmlImage(html) { return [img] }
  return []
}

/// HTML 의 첫 <img src="…">.
func htmlImage(_ html: String) -> ImageSource? {
  guard let re = try? NSRegularExpression(pattern: #"<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]),
        let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
        let r = Range(m.range(at: 1), in: html) else { return nil }
  let src = String(html[r]).replacingOccurrences(of: "&amp;", with: "&")
  if src.hasPrefix("data:"), let comma = src.firstIndex(of: ",") {
    let head = src[..<comma], body = src[src.index(after: comma)...]
    guard head.contains(";base64"), let d = Data(base64Encoded: String(body), options: .ignoreUnknownCharacters) else { return nil }
    let ext = head.contains("png") ? "png" : head.contains("jpeg") || head.contains("jpg") ? "jpg" : head.contains("gif") ? "gif" : "tiff"
    return .data(d, ext)
  }
  guard let u = URL(string: src) else { return nil }
  if u.isFileURL { return Chats.imageExts.contains(u.pathExtension.lowercased()) ? .file(u) : nil }
  guard ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return nil }
  // 웹 그림: 짧게(4초) 받아 본다. 로그인 필요한 그림(Jira 첨부 등)은 실패할 수 있다.
  var got: Data?
  let sem = DispatchSemaphore(value: 0)
  var req = URLRequest(url: u); req.timeoutInterval = 4
  URLSession.shared.dataTask(with: req) { d, resp, _ in
    if let d, (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400, NSImage(data: d) != nil { got = d }
    sem.signal()
  }.resume()
  _ = sem.wait(timeout: .now() + 4.5)
  guard let d = got else { return nil }
  let ext = u.pathExtension.lowercased()
  return .data(d, ["png", "jpg", "jpeg", "gif", "heic"].contains(ext) ? ext : "tiff")
}

/// 그림과 같이 온 글(파일 복사는 파일 이름뿐이라 빼고).
func pastedText(_ pb: NSPasteboard) -> String? {
  if (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.isEmpty == false { return nil }
  guard let s = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
  return s
}

/// 붙여넣기·끌어놓기에서 그림을 가로챈다. 나머지는 NSTextView 그대로.
final class ChatTextView: NSTextView {
  var onImages: (([ImageSource]) -> Void)?
  var onFocus: ((Bool) -> Void)?

  override func becomeFirstResponder() -> Bool { let r = super.becomeFirstResponder(); if r { onFocus?(true) }; return r }
  override func resignFirstResponder() -> Bool { let r = super.resignFirstResponder(); if r { onFocus?(false) }; return r }

  /// 시험 하네스는 별도 pasteboard 를 쓴다(오너 클립보드를 건드리지 않게).
  var pasteboard: NSPasteboard = .general

  static let imageTypes: [NSPasteboard.PasteboardType] = [
    .png, .tiff, .fileURL, .html, .pdf,
    NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("com.compuserve.gif"),
    NSPasteboard.PasteboardType("public.heic"), NSPasteboard.PasteboardType("Apple PNG pasteboard type"),
  ]

  /// 그림이 있는지 빠르게(네트워크 없이) — 메뉴 '붙여넣기' 활성화 판단용.
  static func hasImage(_ pb: NSPasteboard) -> Bool {
    if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
       urls.contains(where: { Chats.imageExts.contains($0.pathExtension.lowercased()) }) { return true }
    let types = Set(pb.types ?? [])
    if !types.isDisjoint(with: [.png, .tiff, .pdf, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("com.compuserve.gif"),
                                NSPasteboard.PasteboardType("public.heic")]) { return true }
    if let h = pb.string(forType: .html), h.range(of: "<img", options: .caseInsensitive) != nil { return true }
    return pb.canReadObject(forClasses: [NSImage.self], options: nil)
  }

  // 글자 전용 NSTextView 는 클립보드에 글자가 없으면 '붙여넣기'를 비활성으로 판정해
  // ⌘V 가 paste(_:) 까지 오지 않는다(그림만 복사한 경우) — 그림도 읽을 수 있다고 알린다.
  override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
    super.readablePasteboardTypes + Self.imageTypes.filter { !super.readablePasteboardTypes.contains($0) }
  }

  override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(paste(_:)) {
      return Self.hasImage(pasteboard) || pastedText(pasteboard) != nil || super.validateUserInterfaceItem(item)
    }
    return super.validateUserInterfaceItem(item)
  }

  /// 메뉴가 없거나 가려져도 ⌘V·⌘C·⌘X·⌘A·⌘Z·⇧⌘Z 가 입력칸에서 동작하게.
  override func performKeyEquivalent(with e: NSEvent) -> Bool {
    guard window?.firstResponder === self, e.type == .keyDown else { return super.performKeyEquivalent(with: e) }
    let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
    let k = e.charactersIgnoringModifiers?.lowercased() ?? ""
    switch (mods, k) {
    case (.command, "v"): paste(nil); return true
    case (.command, "c"): copy(nil); return true
    case (.command, "x"): cut(nil); return true
    case (.command, "a"): selectAll(nil); return true
    case (.command, "z"): undoManager?.undo(); return true
    case ([.command, .shift], "z"): undoManager?.redo(); return true
    default: return super.performKeyEquivalent(with: e)
    }
  }

  override func paste(_ sender: Any?) {
    let types = (pasteboard.types ?? []).map(\.rawValue)
    let items = imageSources(pasteboard)
    if items.isEmpty {
      if let t = pastedText(pasteboard) {
        if pasteboard == .general { super.paste(sender) } else { insertText(t, replacementRange: selectedRange()) }
        log("paste types=\(types) handled=text")
      } else {
        log("paste types=\(types) handled=none")
      }
      return
    }
    onImages?(items)
    // 그림이 먼저, 같이 온 글도 입력칸에
    if let t = pastedText(pasteboard) { insertText(t, replacementRange: selectedRange()) }
    log("paste types=\(types) handled=image count=\(items.count)")
  }

  // 시험 하네스(별도 pasteboard)에서는 복사·오려두기도 그 pasteboard 로 — 오너 클립보드를 건드리지 않게.
  override func copy(_ sender: Any?) {
    guard pasteboard != .general else { super.copy(sender); return }
    let r = selectedRange()
    guard r.length > 0 else { return }
    pasteboard.clearContents()
    pasteboard.setString((string as NSString).substring(with: r), forType: .string)
  }
  override func cut(_ sender: Any?) {
    guard pasteboard != .general else { super.cut(sender); return }
    copy(sender)
    insertText("", replacementRange: selectedRange())
  }

  override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
    imageSources(s.draggingPasteboard).isEmpty ? super.draggingEntered(s) : .copy
  }
  override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
    imageSources(s.draggingPasteboard).isEmpty ? super.draggingUpdated(s) : .copy
  }
  override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
    let items = imageSources(s.draggingPasteboard)
    if items.isEmpty { return super.performDragOperation(s) }
    onImages?(items); return true
  }
}

/// 여러 줄 입력칸. Enter = 보내기, Shift+Enter = 줄바꿈. 한글 조합 중 Enter 는 조합만 끝낸다
/// (insertNewline: 은 입력기가 조합을 마친 뒤에야 온다).
/// 높이: 내용에 맞춰 1줄 ~ COMPOSER_MAX_LINES 줄, 넘으면 안에서 스크롤.
struct ChatInput: NSViewRepresentable {
  @Binding var text: String
  @Binding var height: CGFloat
  @Binding var focused: Bool
  var onSubmit: () -> Void
  var onImages: ([ImageSource]) -> Void = { _ in }
  var handle: ComposerHandle? = nil

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .noBorder
    let tv = ChatTextView(frame: .zero)
    tv.isVerticallyResizable = true
    tv.isHorizontallyResizable = false
    tv.autoresizingMask = [.width]
    tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    tv.textContainer?.widthTracksTextView = true
    tv.textContainer?.lineFragmentPadding = 5
    tv.registerForDraggedTypes([.fileURL, .png, .tiff])
    tv.onImages = onImages
    handle?.tv = tv
    context.coordinator.at.tv = tv
    tv.onFocus = { f in
      // 포커스를 잃으면 @ 자동완성 팝업을 닫는다.
      if !f { context.coordinator.at.close() }
      DispatchQueue.main.async { context.coordinator.parent.focused = f }
    }
    scroll.documentView = tv
    tv.delegate = context.coordinator
    tv.font = COMPOSER_FONT
    tv.textColor = .labelColor
    tv.insertionPointColor = .controlAccentColor
    tv.drawsBackground = false
    tv.isRichText = false
    tv.allowsUndo = true
    tv.isAutomaticQuoteSubstitutionEnabled = false
    tv.isAutomaticDashSubstitutionEnabled = false
    tv.textContainerInset = NSSize(width: 0, height: 0)
    tv.defaultParagraphStyle = COMPOSER_PARA
    tv.typingAttributes = composerAttrs
    tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: composerAttrs))
    tv.postsFrameChangedNotifications = true
    NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: tv, queue: .main) { [weak tv] _ in
      if let tv { context.coordinator.recalc(tv); context.coordinator.at.position() }
    }
    DispatchQueue.main.async { tv.window?.makeFirstResponder(tv); context.coordinator.recalc(tv) }
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    context.coordinator.parent = self
    let tv = scroll.documentView as! ChatTextView
    tv.onImages = onImages
    if handle?.tv !== tv { handle?.tv = tv }
    if tv.string != text && !tv.hasMarkedText() {
      tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: composerAttrs)); tv.typingAttributes = composerAttrs
      context.coordinator.recalc(tv)
      context.coordinator.at.refresh()   // 보낸 뒤 비우기 등 — 남은 팝업 정리
    }
  }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: ChatInput
    var lastWidth: CGFloat = 0
    /// "@" 자동완성(스킬·에이전트·명령 이름).
    let at = AtComplete()
    init(_ p: ChatInput) { parent = p }
    deinit { let a = at; DispatchQueue.main.async { a.close() } }

    static func lineHeight() -> CGFloat { COMPOSER_LINE_H }

    /// 내용 높이 → 1줄 ~ 최대 줄 수. 같으면 건드리지 않는다.
    func recalc(_ tv: NSTextView) {
      guard let lm = tv.layoutManager, let tc = tv.textContainer else { return }
      lm.ensureLayout(for: tc)
      let line = Self.lineHeight()
      let used = max(lm.usedRect(for: tc).height, line)
      let h = ceil(min(used, line * CGFloat(COMPOSER_MAX_LINES)))
      if abs(parent.height - h) > 0.5 {
        DispatchQueue.main.async {
          self.parent.height = h
          tv.scrollRangeToVisible(tv.selectedRange())
        }
      }
    }

    func textDidChange(_ n: Notification) {
      guard let tv = n.object as? NSTextView else { return }
      parent.text = tv.string
      recalc(tv)
      at.refresh()
    }

    func textViewDidChangeSelection(_ n: Notification) { at.refresh() }

    func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
      // @ 팝업이 열려 있으면 ↑↓ Enter Tab Esc 는 팝업이 먼저(조합 중이면 handle 이 false).
      if at.handle(sel) { return true }
      guard sel == #selector(NSResponder.insertNewline(_:)) else { return false }
      if tv.hasMarkedText() { return false }
      if NSApp.currentEvent?.modifierFlags.contains(.shift) == true || NSApp.currentEvent?.modifierFlags.contains(.option) == true {
        tv.insertNewlineIgnoringFieldEditor(nil)
        return true
      }
      parent.text = tv.string
      parent.onSubmit()
      return true
    }
  }
}

/// 채팅 머리의 엔진 표시 · 바꾸기(Claude ↔ Codex). 엔진마다 세션을 따로 두므로 바꿔도 각자의 대화를 이어 간다.
/// 깔리지 않은 엔진은 '연결 안 됨'으로 보이고 고를 수 없다.
struct ChatEngineMenu: View {
  let key: String
  @ObservedObject private var engines = EngineStatus.shared
  @State private var kind: EngineKind = .claude
  var body: some View {
    Menu {
      ForEach(EngineKind.allCases) { k in
        let ok = engines.isAvailable(k)
        Button { ChatRunner.setEngine(key, k); kind = k } label: {
          Text("\(k == kind ? "✓ " : "")\(k.label)\(ok ? "" : L(" — not connected"))")
        }
        .disabled(!ok || k == kind)
      }
    } label: {
      Text(kind.label + (engines.isAvailable(kind) ? "" : L(" · not connected")))
        .font(.system(size: 12, weight: .medium))
    }
    .menuStyle(.borderlessButton).fixedSize()
    .foregroundStyle(ChatPal.sub)
    .help(L("This chat’s engine · Click to change"))
    .onAppear { kind = ChatRunner.engineKind(key) }
    .onChange(of: key) { _, k in kind = ChatRunner.engineKind(k) }
    .onChange(of: engines.checked) { _, _ in kind = ChatRunner.engineKind(key) }
    .onChange(of: engines.chatEngineRevision) { _, _ in kind = ChatRunner.engineKind(key) }
  }
}
