// 화면 글자: 코드에는 영어 원문을 쓰고(= 키), 번역은 Resources/<언어>.lproj/Localizable.strings 에 둔다.
//   L("New Chat")  ·  L("\(n) replies")  — 값이 들어가면 키는 "%lld replies" · "%@ …" 꼴
//   영어 단·복수는 en.lproj/Localizable.stringsdict, 긴 글(명령 사용법·봇 규칙·SOUL/MEMORY 틀)은 <언어>.lproj 의 글 파일.
//   빠진 번역·안 쓰는 번역·코드에 남은 한국어는 scripts/check-l10n.sh 가 찾는다.
// 언어는 시스템 설정을 따르고(한국어면 한국어, 번역이 없는 언어면 영어), 메뉴 '언어'에서 이 앱만 바꿀 수 있다.
import AppKit

func L(_ key: String.LocalizationValue) -> String { String(localized: key) }

enum AppLanguage {
  /// 번들에 든 언어 코드(예: en, ko).
  static let available: [String] = Bundle.main.localizations.filter { $0 != "Base" }.sorted()
  /// 지금 화면에 쓰는 언어.
  static var current: String { Bundle.main.preferredLocalizations.first ?? "en" }

  /// 이 앱에만 따로 고른 언어(없으면 nil = 시스템 언어).
  static var override: String? {
    let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String]
    return own?.first
  }

  /// 그 언어로 쓴 언어 이름(English · 한국어 …).
  static func name(_ code: String) -> String {
    let l = Locale(identifier: code)
    return (l.localizedString(forIdentifier: code) ?? code).capitalized(with: l)
  }

  /// 모든 언어의 번역(만들 때와 지금의 화면 언어가 다를 수 있는 저장값을 비교할 때).
  static func every(_ key: String) -> [String] {
    [key] + bundles.map { $0.localizedString(forKey: key, value: key, table: nil) }
  }
  static var bundles: [Bundle] {
    available.compactMap { Bundle.main.path(forResource: $0, ofType: "lproj").flatMap { Bundle(path: $0) } }
  }

  /// 언어를 저장하고 다시 켤지 묻는다(메뉴·날짜까지 한꺼번에 바뀌도록 다시 켜서 적용한다).
  static func choose(_ code: String?) {
    guard code != override else { return }
    if let code { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
    else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
    log("language \(code ?? "system")")
    let a = NSAlert()
    a.messageText = L("Restart \(APP_NAME) to change the language?")
    a.informativeText = L("Your chats stay as they are, but a reply in progress will stop.")
    a.addButton(withTitle: L("Restart Now")); a.addButton(withTitle: L("Later"))
    if a.runModal() == .alertFirstButtonReturn { relaunch() }
  }

  private static func relaunch() {
    let c = NSWorkspace.OpenConfiguration()
    c.createsNewApplicationInstance = true
    c.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("AGENTDM_") }   // 데이터 폴더 등은 그대로
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, e in
      if let e { log("relaunch \(e.localizedDescription)"); return }
      DispatchQueue.main.async { NSApp.terminate(nil) }
    }
  }

  /// 앱 메뉴의 '언어' 항목.
  static func menuItem() -> NSMenuItem {
    let item = NSMenuItem(title: L("Language"), action: nil, keyEquivalent: "")
    let menu = NSMenu(title: L("Language"))
    for code in [nil] + available.map(Optional.some) {
      let i = NSMenuItem(title: code.map(name) ?? L("System Default"), action: #selector(App.chooseLanguage(_:)), keyEquivalent: "")
      i.target = App.shared; i.representedObject = code; i.state = code == override ? .on : .off
      menu.addItem(i)
      if code == nil { menu.addItem(.separator()) }
    }
    item.submenu = menu
    return item
  }
}

/// <언어>.lproj 안의 글 파일. {이름} 자리에 값을 넣는다(한 번만 훑으므로 값 안의 {…} 는 건드리지 않는다).
enum TextResource {
  static func text(_ name: String, _ ext: String) -> String {
    guard let p = Bundle.main.path(forResource: name, ofType: ext), let s = try? String(contentsOfFile: p, encoding: .utf8) else {
      log("missing text resource \(name).\(ext)"); return ""
    }
    return s
  }
  static func every(_ name: String, _ ext: String) -> [String] {
    AppLanguage.bundles.compactMap { $0.path(forResource: name, ofType: ext).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } }
  }
  static func render(_ name: String, _ ext: String, _ values: [String: String]) -> String {
    var out = "", rest = Substring(text(name, ext))
    while let open = rest.firstIndex(of: "{") {
      out += rest[..<open]
      let after = rest.index(after: open)
      if let close = rest[after...].firstIndex(of: "}"), let v = values[String(rest[after..<close])] {
        out += v; rest = rest[rest.index(after: close)...]
      } else { out += "{"; rest = rest[after...] }
    }
    return out + rest
  }
}
