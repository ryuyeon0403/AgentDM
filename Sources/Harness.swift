// 시험 하네스(멈춤 재현·측정용). AGENTDM_STRESS=1 일 때만 동작한다 — 평소 앱에는 영향 없음.
//   AGENTDM_STRESS=1                 켜기(창을 거의 투명·클릭 통과로 띄우고 포커스를 뺏지 않는다)
//   AGENTDM_STRESS_EVERY=<초>        대화 전환 간격(기본 1.0)
//   AGENTDM_STRESS_KEYS=K1,K2,...    돌아가며 열 대화(없으면 이미지·줄이 많은 순 8개)
//   AGENTDM_STRESS_HB=<파일>         메인 스레드 심박(0.25초마다 시각을 쓴다 — 밖에서 멈춤 감지)
//   AGENTDM_STRESS_STALL=<초>        10초 뒤 메인 스레드를 일부러 막는다(watchdog 확인)
//   AGENTDM_STRESS_COLUMNS=<N>       여러 열 보기로 N열을 띄우고, 전환 간격마다 열 하나를 다른 대화로 바꾸며 모든 열을 스크롤
//   AGENTDM_STRESS_FRACTIONS=a,b,c   열 비율 · AGENTDM_STRESS_SIDEBAR=<pt> 목록 폭(구분선을 끈 것처럼). 부하 중엔 매번 무작위로 바꾼다.
//   AGENTDM_CAPTURE_SIZES=WxH,WxH,.. 캡처 모드에서 창 크기를 차례로 바꾸며 단계마다 <png 이름>-<i>.png 로 찍는다.
//   AGENTDM_CAPTURE=<png>            AGENTDM_CAPTURE_AFTER(기본 6)초 뒤 창 캡처를 요청(<png>.req 에 창 번호 — 바깥 셸이 screencapture -l 로 찍는다). 이때 창은 불투명하되
//                                    바탕화면 층(모든 창 뒤)에 두어 화면을 가리지도 포커스를 뺏지도 않는다. 캡처하면 부하는 멈춘다.
//   AGENTDM_DEMO_TOUR=<각본>         소개 영상 자동 재생(AGENTDM_CAPTURE · AGENTDM_DEMO_FRAMES=<폴더> 와 함께) — DemoTour.swift, scripts/demo/
//   AGENTDM_DEMO_AVATAR=<그림 id>    봇 그림을 기본 그림 중 하나로 만든다(소개 스크린샷용)
//   AGENTDM_MSGDEL_CMD=<파일>        (AGENTDM_ATC_HARNESS 와 함께) 메시지 삭제 시험 명령 파일 — msgdelStart 참고
//   AGENTDM_STRESS_SEND=<KEY>:<글>   3초 뒤 그 대화에 내가 보낸 것처럼 글을 보내 실제 엔진을 돌린다(명령 실행 권한 확인용 — ownerSays 그대로)
//   AGENTDM_MSGDEL_DELAY=<초>        메시지 삭제가 파일을 읽은 뒤 그만큼 멈춘다(그 사이 덧붙인 줄이 사라지지 않는지 확인용, Store.deleteMessages)
// 오너가 쓰는 앱과 섞이지 않게: 별도 번들 ID 사본 + AGENTDM_CHATS_DIR(별도 데이터) + AGENTDM_LOG_PATH 로 띄운다.
import AppKit

enum Harness {
  static let env = ProcessInfo.processInfo.environment
  static var on: Bool { env["AGENTDM_STRESS"] == "1" }
  /// AGENTDM_ATC_HARNESS=1: "@" 자동완성 시험(불투명 채팅 창, 다른 창들 뒤 · 활성화·포커스 없음).
  static var atc: Bool { on && env["AGENTDM_ATC_HARNESS"] == "1" }
  private static var timer: Timer?
  private static var step = 0

  /// 캡처 요청: <png>.req 에 창 번호를 적는다. 찍는 것은 바깥 셸(screencapture -l <창 번호>)이 한다.
  static func requestCapture(_ w: NSWindow, _ png: String) {
    try? "\(w.windowNumber) \(png)\n".write(toFile: png + ".req", atomically: true, encoding: .utf8)
  }

  static func start() {
    guard on else { return }
    // AGENTDM_DEMO_AVATAR=<기본 그림 id>: 소개 스크린샷용 봇 그림을 데이터 폴더에 만든다.
    if let id = env["AGENTDM_DEMO_AVATAR"], let a = AvatarPreset.all.first(where: { $0.id == id }) {
      MainActor.assumeIsolated {
        if let img = AvatarPreset.render(a), let png = AvatarFile.squarePNG(img) { try? png.write(to: URL(fileURLWithPath: BotHome.avatarPath)) }
        reloadAvatar()
      }
    }
    if let t = env["AGENTDM_STRESS_SEND"], let c = t.firstIndex(of: ":") {
      let key = String(t[..<c]), text = String(t[t.index(after: c)...])
      DispatchQueue.main.asyncAfter(deadline: .now() + 3) { log("harness send key=\(key)"); ownerSays(key, text) }
    }
    if env["AGENTDM_DASH_HARNESS"] == "1" { dashStart(); return }
    if atc { atcStart(); return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
      // AGENTDM_APPEARANCE=light|dark: 이 프로세스만 라이트/다크로(캡처 확인용, 시스템 설정은 그대로).
      if let ap = env["AGENTDM_APPEARANCE"] { NSApp.appearance = NSAppearance(named: ap == "light" ? .aqua : .darkAqua) }
      // AGENTDM_HOVER_MSG=<uid>: 그 메시지를 마우스 올린 모습(동작 막대)으로 · AGENTDM_OPEN_THREAD=<KEY>:<uid>: 스레드를 연 채로.
      forceHoverMsg = env["AGENTDM_HOVER_MSG"]
      if let t = env["AGENTDM_OPEN_THREAD"], let c = t.firstIndex(of: ":") { forceThread = (String(t[..<c]), String(t[t.index(after: c)...])) }
      App.shared.showWindow(nil)
      NSApp.setActivationPolicy(.accessory)   // Dock 에도 나오지 않게
      let capture = env["AGENTDM_CAPTURE"]
      if let w = App.shared.window {
        // AGENTDM_CAPTURE_GHOST=1: 캡처도 거의 투명·클릭 통과 창으로(가려지지 않아 화면 갱신이 줄지 않는다).
        let ghost = capture == nil || env["AGENTDM_CAPTURE_GHOST"] == "1"
        w.alphaValue = ghost ? 0.02 : 1   // 화면 밖 좌표 + 거의 투명(레이아웃은 그대로 돈다)
        w.ignoresMouseEvents = true
        if !ghost { w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow))) }  // 모든 창 뒤
        let cw = Double(env["AGENTDM_CAPTURE_W"] ?? "") ?? 1040, ch = Double(env["AGENTDM_CAPTURE_H"] ?? "") ?? 700
        w.setFrame(NSRect(x: capture == nil ? offX : 0, y: 0, width: capture == nil ? 1040 : cw, height: capture == nil ? 700 : ch), display: true)
      }
      let s = App.shared.store
      let keys: [String] = {
        if let k = env["AGENTDM_STRESS_KEYS"], !k.isEmpty { return k.split(separator: ",").map(String.init) }
        func weight(_ k: String) -> Int {
          var w = 0
          for m in Chats.read(k) { w += 1 + m.images.count * 5 + (m.diff == nil ? 0 : 10) }
          return w
        }
        let scored: [(String, Int)] = s.tickets.map { ($0.key, weight($0.key)) }
        return scored.sorted { $0.1 > $1.1 }.prefix(8).map { $0.0 }
      }()
      log("harness keys=\(keys) frame=\(App.shared.window.map { NSStringFromRect($0.frame) } ?? "-")")
      let ncol = Int(env["AGENTDM_STRESS_COLUMNS"] ?? "") ?? 0
      // 한 채팅 캡처: 지정한 첫 대화를 고른다(지난 실행의 열 보기·선택이 남아 있어도).
      if ncol == 0, capture != nil, let k = keys.first, env["AGENTDM_STRESS_KEYS"] != nil { s.multiColumn = false; s.selected = k }
      if ncol > 0 {
        s.columns = Array(keys.prefix(ncol)); s.selected = s.columns.first; s.multiColumn = true
        if let f = env["AGENTDM_STRESS_FRACTIONS"] {
          let v = f.split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) }
          if v.count == s.columns.count { s.setColumnFractions(v) }
        }
        log("harness columns=\(s.columns) fractions=\(s.columnFractions.map { String(format: "%.2f", $0) })")
      }
      if let sb = Double(env["AGENTDM_STRESS_SIDEBAR"] ?? "") { s.sidebarWidth = CGFloat(sb) }
      // AGENTDM_STRESS_DRAGTEST=1: 구분선 뷰에 마우스 이벤트를 직접 보내(프로세스 안 — 실제 마우스·키 입력 아님) 드래그·더블클릭 확인.
      if env["AGENTDM_STRESS_DRAGTEST"] == "1" {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { dragTest(s) }
      }
      if DemoTour.on, let w = App.shared.window { DemoTour.start(w); return }   // 소개 영상 자동 재생(DemoTour.swift)
      // 캡처 모드는 처음부터 부하(강제 스크롤·열 교체)를 돌리지 않는다 — 앱이 스스로 그린 모습만 찍는다.
      var stopped = capture != nil
      if let capture {
        let after = Double(env["AGENTDM_CAPTURE_AFTER"] ?? "") ?? 6
        DispatchQueue.main.asyncAfter(deadline: .now() + after) {
          stopped = true   // 스크롤은 앱 자체(열마다 열릴 때 맨 아래로)에 맡긴다 — 직접 밀면 Lazy 어림 높이 위치로 가 빈 화면이 찍힌다
          let sizes: [NSSize] = (env["AGENTDM_CAPTURE_SIZES"] ?? "").split(separator: ",").compactMap { t in
            let p = t.split(separator: "x").compactMap { Double($0) }
            return p.count == 2 ? NSSize(width: p[0], height: p[1]) : nil
          }
          if !sizes.isEmpty {
            // 창 크기를 차례로 바꾸며 찍는다(창 크기를 늘였다 줄인 전후 비교용).
            func shot(_ i: Int) {
              guard i < sizes.count, let w = App.shared.window else { return }
              w.setFrame(NSRect(origin: .zero, size: sizes[i]), display: true)
              DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                let base = (capture as NSString).deletingPathExtension
                let out = "\(base)-\(i).png"
                // 앱은 화면을 직접 캡처하지 않는다(화면 기록 권한 팝업 방지). 바깥 셸이 screencapture -l 로 찍게 요청만 남긴다.
                Harness.requestCapture(w, out)
                log("harness capture size=\(Int(sizes[i].width))x\(Int(sizes[i].height)) -> \(out) (requested)")
                if i + 1 < sizes.count { shot(i + 1) } else { log("harness capture -> done") }
              }
            }
            shot(0)
            return
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard let w = App.shared.window else { return }
            log("harness occlusion visible=\(w.occlusionState.contains(.visible)) alpha=\(w.alphaValue)")
            for sv in chatScrollViews() {
              log("harness col x=\(Int(sv.convert(sv.bounds, to: nil).minX)) doc=\(Int(sv.documentView?.frame.height ?? 0)) y=\(Int(sv.contentView.bounds.origin.y)) vis=\(Int(sv.contentView.bounds.height))")
            }
            Harness.requestCapture(w, capture)
            log("harness capture -> \(capture) (requested)")
          }
        }
      }
      let every = Double(env["AGENTDM_STRESS_EVERY"] ?? "") ?? 1.0
      let hb = env["AGENTDM_STRESS_HB"]
      var last = Date.distantPast
      var tickN = 0
      let t = Timer(timeInterval: 0.25, repeats: true) { _ in
        if let hb { try? String(Date().timeIntervalSince1970).write(toFile: hb, atomically: false, encoding: .utf8) }
        tickN += 1
        if stopped { return }
        // 휠 스크롤처럼: 대화 스크롤 뷰를 조금씩 위로 올렸다가 가끔 맨 아래로(입력 장치 없이 프로세스 안에서).
        for sv in (ncol > 0 ? chatScrollViews() : [chatScrollView()].compactMap { $0 }) {
          let doc = sv.documentView?.frame.height ?? 0, vis = sv.contentView.bounds.height
          var y = sv.contentView.bounds.origin.y
          y = tickN % 24 == 0 ? max(0, doc - vis) : max(0, y - 240)
          sv.contentView.scroll(to: NSPoint(x: 0, y: y)); sv.reflectScrolledClipView(sv.contentView)
          if tickN % 40 == 0 { log("harness scroll doc=\(Int(doc)) y=\(Int(y)) key=\(s.selected ?? "-")") }
        }
        guard env["AGENTDM_STRESS_OWNER"] != "1" else { return }
        guard Date().timeIntervalSince(last) >= every, !keys.isEmpty else { return }
        last = Date()
        step += 1
        if ncol > 0 {
          // 여러 열: 열 하나를 아직 안 연 다른 대화로 바꾸고(백그라운드 읽기), 가끔 포커스(selected)도 옮긴다.
          let rest = keys.filter { !s.columns.contains($0) }
          if !rest.isEmpty, !s.columns.isEmpty {
            var c = s.columns; c[step % c.count] = rest[step % rest.count]; s.columns = c; s.reloadInBackground()
          }
          if step % 3 == 0, !s.columns.isEmpty { s.selected = s.columns[step % s.columns.count] }
          // 구분선 드래그처럼: 비율·목록 폭을 무작위로(저장 경로까지 돈다).
          s.setColumnFractions(s.columns.map { _ in CGFloat.random(in: 0.5...2) })
          if step % 4 == 0 { s.sidebarWidth = CGFloat.random(in: SplitLayout.sidebarMin...400).rounded() }
        } else {
          s.selected = keys[step % keys.count]
        }
        // 가끔 창 크기를 바꾼다(오너가 창을 늘였다 줄이는 것처럼).
        if step % 7 == 0, env["AGENTDM_STRESS_SWEEP"] == nil, let w = App.shared.window {
          let wide = (step / 7) % 2 == 0
          w.setFrame(NSRect(x: offX, y: 0, width: wide ? 1280 : 900, height: wide ? 820 : 640), display: true)
        }
      }
      RunLoop.main.add(t, forMode: .common)
      timer = t
      // AGENTDM_STRESS_OWNER=1: 오너 상황 흉내 — 창 1676x1050, 처음엔 열 n-1개, 3초 뒤 마지막 KEY 를 ⌘클릭처럼 addColumn,
      // 그 뒤 바깥 가로 스크롤을 좌우로 움직이고(창 밖 열 보기) 가끔 창을 늘였다 줄인다.
      if env["AGENTDM_STRESS_OWNER"] == "1", let w = App.shared.window {
        w.setFrame(NSRect(x: offX, y: 0, width: 1676, height: 1050), display: true)
        let last = s.columns.last
        if s.columns.count > 1 { s.columns = Array(s.columns.dropLast()); s.selected = s.columns.last }
        var k = 0
        let ot = Timer(timeInterval: 0.05, repeats: true) { _ in
          k += 1
          if k == 60, let last { log("harness owner addColumn \(last)"); s.addColumn(last) }
          guard k > 60, let root = App.shared.window?.contentView else { return }
          var hs: [NSScrollView] = []
          func walk(_ v: NSView) { if let x = v as? NSScrollView, (x.documentView?.frame.width ?? 0) > x.contentView.bounds.width + 20 { hs.append(x) }; v.subviews.forEach(walk) }
          walk(root)
          for h in hs {
            let maxX = (h.documentView?.frame.width ?? 0) - h.contentView.bounds.width
            let x = maxX * (0.5 + 0.5 * sin(Double(k) / 15))
            h.contentView.scroll(to: NSPoint(x: x, y: h.contentView.bounds.origin.y)); h.reflectScrolledClipView(h.contentView)
          }
          if k % 200 == 0 { App.shared.window?.setFrame(NSRect(x: offX, y: 0, width: k % 400 == 0 ? 1676 : 2100, height: 1050), display: true) }
          if k % 100 == 0 { log("harness owner tick k=\(k) hscroll=\(hs.count)") }
        }
        RunLoop.main.add(ot, forMode: .common)
      }
      // AGENTDM_STRESS_SWEEP=lo,hi,step: 실시간 창 크기 조절처럼 30ms마다 폭을 step 씩 lo..hi 왕복(높이도 조금씩).
      if let sw = env["AGENTDM_STRESS_SWEEP"] {
        let v = sw.split(separator: ",").compactMap { Double($0) }
        if v.count == 3 {
          var x = v[0], dir = 1.0, n = 0
          let st = Timer(timeInterval: 0.03, repeats: true) { _ in
            guard let w = App.shared.window else { return }
            x += dir * v[2]; n += 1
            if x >= v[1] { x = v[1]; dir = -1 } else if x <= v[0] { x = v[0]; dir = 1 }
            w.setFrame(NSRect(x: offX, y: 0, width: x, height: 900 + Double(n % 40) * 3), display: true)
            if n % 300 == 0 { log("harness sweep w=\(Int(x))") }
          }
          RunLoop.main.add(st, forMode: .common)
        }
      }
      // AGENTDM_STRESS_CHURN=<횟수>: 멈춤 재현 — 새 메시지·스레드 답글·반응·입력 중 표시·스레드 폭·창 크기·스레드 열기를
      // 0.15초마다 섞어 바꾼다(전부 이 프로세스·별도 데이터 폴더 안에서만).
      if let n = Int(env["AGENTDM_STRESS_CHURN"] ?? ""), n > 0 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { churn(s, keys: keys, steps: n) }
      }
      // AGENTDM_STRESS_STALL=<초>: 10초 뒤 메인 스레드를 일부러 그만큼 막는다(watchdog 기록 확인용).
      if let st = Double(env["AGENTDM_STRESS_STALL"] ?? ""), st > 0 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { log("harness stall \(st)s"); Thread.sleep(forTimeInterval: st) }
      }
    }
  }

  /// 멈춤 재현용 부하(AGENTDM_STRESS_CHURN). 오너 글은 봇에게 보내지 않고 파일에만 쓴다.
  static func churn(_ s: Store, keys: [String], steps: Int) {
    ownerSaysOverride = { k, t, i in _ = Chats.append(k, from: "owner", text: t, images: i) }
    let emojis = EMOJI_GRID
    let words = ["clover", "**bold**", "`code`", "four-leaf", "I’m a bot", "got it", "dev deploy", "https://example.com/x", "~/notes/a.md", "nice"]
    func text(_ i: Int) -> String {
      let lines = 1 + i % 5
      return (0..<lines).map { l in (0..<(3 + (i * 7 + l) % 14)).map { _ in words.randomElement()! }.joined(separator: " ") }
        .joined(separator: "\n")
    }
    var i = 0, working = false
    var maxGap = 0.0, lastTick = Date(), lastAct = "-"
    var slow: [String: Int] = [:]
    let t = Timer(timeInterval: 0.15, repeats: true) { tm in
      let now = Date(); let gap = now.timeIntervalSince(lastTick); maxGap = max(maxGap, gap); lastTick = now
      if gap > 0.4 { slow[lastAct, default: 0] += 1; log(String(format: "harness churn slow %.2fs after %@", gap, lastAct)) }
      lastAct = "change"
      i += 1
      guard i <= steps, let key = s.selected else {
        tm.invalidate(); log(String(format: "harness churn done steps=%d maxTickGap=%.2fs mem=%dMB slow=%@", i - 1, maxGap, MainWatchdog.footprintMB(), slow.description))
        return
      }
      let msgs = s.messagesFor(key)
      let parent = msgs.filter { $0.from != "system" }.suffix(6).randomElement()
      switch i % 4 {
      case 0: _ = Chats.append(key, from: i % 8 == 0 ? "owner" : "bot", text: text(i))
      case 1: if let p = parent { _ = Chats.append(key, from: i % 3 == 0 ? "owner" : "bot", text: text(i), thread: p.uid) }
      case 2: if let p = parent { s.toggleReaction(key, p.uid, emojis[i % emojis.count]) }
      default:
        working.toggle()
        Chats.writeStatus(key, working: working, text: "Working…", thread: i % 3 == 0 ? parent?.uid : nil)
      }
      // 반응이 아주 많은 메시지(한 줄을 넘쳐 줄바꿈되게).
      if i % 9 == 0, let p = msgs.last(where: { $0.from == "bot" }) {
        for e in emojis.shuffled().prefix(12) { Chats.react(key, target: p.uid, emoji: e, by: "bot", add: Bool.random()) }
      }
      if i % 5 == 0 { UserDefaults.standard.set(Double.random(in: 280...640), forKey: "threadPaneWidth") }
      if i % 7 == 0, let w = App.shared.window {
        lastAct = "resize"
        w.setFrame(NSRect(x: offX, y: 0, width: Double.random(in: 900...1500).rounded(), height: Double.random(in: 620...1000).rounded()), display: true)
      }
      // 대화 전환(스레드를 연 채로 / 닫은 채로) — ChatView 가 새로 만들어지며 스레드 창이 생기고 없어진다.
      if i % 11 == 0, keys.count > 1 {
        let next = keys[(i / 11) % keys.count]
        let nm = next == key ? msgs : Chats.read(next)
        forceThread = Bool.random() ? nm.filter { !$0.replies.isEmpty || $0.from == "bot" }.last.map { (next, $0.uid) } : nil
        if next != key { lastAct = "switch" }
        s.selected = next
      }
      if i % 50 == 0 { log(String(format: "harness churn step=%d key=%@ msgs=%d maxTickGap=%.2fs mem=%dMB", i, key, msgs.count, maxGap, MainWatchdog.footprintMB())) }
    }
    RunLoop.main.add(t, forMode: .common)
  }

  /// 하네스 창 x 좌표: 모든 화면 바깥(오른쪽 4000pt) — 오너 화면에 (투명하게라도) 보이지 않게. 레이아웃은 그대로 돈다.
  static var offX: CGFloat { (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 4000 }

  static func handles() -> [SplitHandleNS.HandleView] {
    guard let root = App.shared.window?.contentView else { return [] }
    var out: [SplitHandleNS.HandleView] = []
    func walk(_ v: NSView) { if let h = v as? SplitHandleNS.HandleView { out.append(h) }; v.subviews.forEach(walk) }
    walk(root)
    return out.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
  }

  static func dragTest(_ s: Store) {
    guard let w = App.shared.window else { return }
    func ev(_ t: NSEvent.EventType, _ h: NSView, dx: CGFloat, clicks: Int = 1) -> NSEvent {
      let r = h.convert(h.bounds, to: nil)
      return NSEvent.mouseEvent(with: t, location: NSPoint(x: r.midX + dx, y: r.midY), modifierFlags: [], timestamp: 0,
                                windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    let hs = handles()
    log("dragtest handles=\(hs.count) sidebar=\(Int(s.sidebarWidth)) fr=\(s.columnFractions.map { String(format: "%.3f", $0) })")
    guard hs.count >= 2 else { return }
    // 1) 목록 구분선 +60
    hs[0].mouseDown(with: ev(.leftMouseDown, hs[0], dx: 0)); hs[0].mouseDragged(with: ev(.leftMouseDragged, hs[0], dx: 60)); hs[0].mouseUp(with: ev(.leftMouseUp, hs[0], dx: 60))
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
      log("dragtest after sidebar +60: sidebar=\(Int(s.sidebarWidth)) saved=\(UserDefaults.standard.double(forKey: "sidebarWidth"))")
      let hs = handles()
      // 2) 첫 열 구분선 +120
      hs[1].mouseDown(with: ev(.leftMouseDown, hs[1], dx: 0)); hs[1].mouseDragged(with: ev(.leftMouseDragged, hs[1], dx: 120)); hs[1].mouseUp(with: ev(.leftMouseUp, hs[1], dx: 120))
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        log("dragtest after col +120: fr=\(s.columnFractions.map { String(format: "%.3f", $0) }) saved=\((UserDefaults.standard.array(forKey: "columnFractions") as? [Double] ?? []).map { String(format: "%.3f", $0) })")
        // 3) 더블클릭 = 균등
        let hs = handles()
        hs[1].mouseDown(with: ev(.leftMouseDown, hs[1], dx: 0, clicks: 2))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
          log("dragtest after dblclick col: fr=\(s.columnFractions.map { String(format: "%.3f", $0) })")
          let hs = handles()
          hs[0].mouseDown(with: ev(.leftMouseDown, hs[0], dx: 0, clicks: 2))
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { log("dragtest after dblclick sidebar: sidebar=\(Int(s.sidebarWidth)) done") }
        }
      }
    }
  }

  /// 여러 열: 대화 영역 NSScrollView 전부(세로 스크롤 · 사이드바 오른쪽 · 문서가 보이는 높이보다 긴 것).
  static func chatScrollViews() -> [NSScrollView] {
    guard let root = App.shared.window?.contentView else { return [] }
    var out: [NSScrollView] = []
    func walk(_ v: NSView) {
      if let s = v as? NSScrollView, s.hasVerticalScroller || !s.hasHorizontalScroller, s.convert(s.bounds, to: nil).minX > 200,
         (s.documentView?.frame.height ?? 0) > s.contentView.bounds.height + 40,
         s.contentView.bounds.width > 200 { out.append(s) }
      for c in v.subviews { walk(c) }
    }
    walk(root)
    return out
  }

  /// 창 안에서 문서가 가장 긴 NSScrollView(= 대화 영역).
  static func chatScrollView() -> NSScrollView? {
    guard let root = App.shared.window?.contentView else { return nil }
    var best: NSScrollView?
    func walk(_ v: NSView) {
      if let s = v as? NSScrollView, s.convert(s.bounds, to: nil).minX > 200,
         (s.documentView?.frame.height ?? 0) > (best?.documentView?.frame.height ?? 0) { best = s }
      for c in v.subviews { walk(c) }
    }
    walk(root)
    return best
  }

  // AGENTDM_DASH_HARNESS=1: Jira 대시보드만 띄운다(채팅 창 없음). Jira 는 가짜 전송 — GET 은 고정 응답, 쓰기(POST/DELETE)는
  // 보내지 않고 로그에 'harness: 기록만' 으로 남긴다. 새로고침은 저장된 jira.json 을 읽기만(쓰지 않음), 첨부는 받지 않는다.
  // 창: 바탕화면 층(모든 창 뒤) · 활성화·포커스 없음. AGENTDM_DASH_FRAME=x,y,w,h 로 위치·크기.
  static func dashStart() {
    DashboardWindow.foreground = false
    DashboardWindow.offline = true
    JiraWrite.transport = { req in
      let m = req.httpMethod ?? "GET", path = req.url?.path ?? ""
      let ok = HTTPURLResponse(url: req.url!, statusCode: m == "GET" ? 200 : 204, httpVersion: nil, headerFields: nil)
      if m != "GET" { log("harness: logged only (not sent) \(m) \(path) \(String(data: req.httpBody ?? Data(), encoding: .utf8) ?? "")"); return (Data(), ok) }
      if path.hasSuffix("/transitions") {
        let t = [("11", "To do", "To Do", "new"), ("21", "In progress", "In Progress", "indeterminate"), ("31", "Reviewing", "In Review", "indeterminate"), ("41", "Done", "Done", "done")]
          .map { ["id": $0.0, "name": $0.1, "to": ["name": $0.2, "statusCategory": ["key": $0.3]], "hasScreen": false, "fields": [:]] as [String: Any] }
        return (try JSONSerialization.data(withJSONObject: ["transitions": t]), ok)
      }
      if path.contains("/issue/") {
        let body = "<p>Harness description</p>" + String(repeating: "<p>line</p>", count: 60)
        return (try JSONSerialization.data(withJSONObject: ["fields": ["attachment": [], "comment": ["comments": []]], "renderedFields": ["description": body, "comment": ["comments": []]]]), ok)
      }
      return (Data("[]".utf8), ok)
    }
    NSApp.setActivationPolicy(.accessory)
    DashboardWindow.shared.show()
    if let w = DashboardWindow.shared.window {
      let f = (env["AGENTDM_DASH_FRAME"] ?? "0,0,960,1050").split(separator: ",").compactMap { Double($0) }
      if f.count == 4 { w.setFrame(NSRect(x: f[0], y: f[1], width: f[2], height: f[3]), display: true) }
      // 기본: 보통 층에서 맨 뒤(orderBack — 다른 창들 뒤, 활성화 없음). AGENTDM_DASH_LEVEL=desktop 이면 바탕화면 층.
      if env["AGENTDM_DASH_LEVEL"] == "desktop" { w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow))) }
      w.orderBack(nil)
      log("harness dash window=\(w.windowNumber) frame=\(NSStringFromRect(w.frame))")
      if let png = env["AGENTDM_CAPTURE"] {
        DispatchQueue.main.asyncAfter(deadline: .now() + (Double(env["AGENTDM_CAPTURE_AFTER"] ?? "") ?? 5)) { Harness.requestCapture(w, png); log("harness dash capture -> \(png) (requested)") }
      }
    }
  }

  // AGENTDM_ATC_HARNESS=1: 채팅 창 하나를 불투명하게 띄워 "@" 자동완성을 밖(접근성 도구)에서 시험한다.
  //   창은 보통 층에서 맨 뒤(orderBack) · 앱은 활성화하지 않는다 · 보내기는 봇에게 가지 않고 하네스 데이터에만 쓴다
  //   · 입력칸 붙여넣기·복사는 별도 pasteboard. AGENTDM_ATC_KEY=<KEY>(열 대화), AGENTDM_ATC_FRAME=x,y,w,h.
  //   AGENTDM_ATC_SELFTEST=1: 프로세스 안에서 한글 조합(marked text) 흉내 시험을 돌리고 결과를 로그에 남긴다.
  static func atcStart() {
    NSApp.setActivationPolicy(.accessory)
    if let ap = env["AGENTDM_APPEARANCE"] { NSApp.appearance = NSAppearance(named: ap == "light" ? .aqua : .darkAqua) }
    ownerSaysOverride = { k, t, i in _ = Chats.append(k, from: "owner", text: t, images: i); log("harness atc send (logged only) key=\(k) text=\(t)") }
    let s = App.shared.store
    s.multiColumn = false   // 앞선 시험이 남긴 여러 열 설정에 흔들리지 않게
    let key = env["AGENTDM_ATC_KEY"] ?? s.tickets.first?.key
    App.shared.showWindow(key)
    guard let w = App.shared.window else { return }
    let f = (env["AGENTDM_ATC_FRAME"] ?? "60,60,1000,700").split(separator: ",").compactMap { Double($0) }
    if f.count == 4 { w.setFrame(NSRect(x: f[0], y: f[1], width: f[2], height: f[3]), display: true) }
    w.orderBack(nil)
    log("harness atc window=\(w.windowNumber) frame=\(NSStringFromRect(w.frame)) key=\(key ?? "-")")
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
      let tvs = atcTextViews()
      let pb = NSPasteboard(name: NSPasteboard.Name("agentdm-atc-harness"))
      tvs.forEach { $0.pasteboard = pb }
      if let tv = tvs.first { w.makeFirstResponder(tv) }
      log("harness atc textViews=\(tvs.count) firstResponder=\(String(describing: type(of: w.firstResponder as Any)))")
      if env["AGENTDM_ATC_SELFTEST"] == "1", let tv = tvs.first { atcSelfTest(tv) }
      // AGENTDM_ATC_TYPE=<글>: 입력칸에 글을 프로세스 안에서 넣는다(실제 키보드 아님) · AGENTDM_CAPTURE=<png> 면 2초 뒤 캡처 요청.
      if let t = env["AGENTDM_ATC_TYPE"], let tv = tvs.first { tv.insertText(t, replacementRange: tv.selectedRange()) }
      if let png = env["AGENTDM_CAPTURE"] {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { Harness.requestCapture(w, png); log("harness atc capture -> \(png) (requested)") }
      }
    }
    if let cmd = env["AGENTDM_MSGDEL_CMD"] { msgdelStart(cmdFile: cmd) }
  }

  // AGENTDM_MSGDEL_CMD=<파일>: 메시지 삭제 시험. 밖(접근성 도구)에서는 배경 우클릭이 막혀 있어(메뉴가 오너 화면을 덮는다)
  // 프로세스 안에서 우클릭 메뉴를 '띄우지 않고' 받아(menu(for:)) 항목을 고른다. 파일에 한 줄씩:
  //   menu <x> <y> [<항목 제목>]   창 왼쪽 위 기준 좌표(창 좌표)의 줄 우클릭 메뉴 항목을 로그에 남기고, 제목이 있으면 누른다
  //   esc                          Esc 키 이벤트를 창에 보낸다(선택 모드 취소 확인)
  static func msgdelStart(cmdFile: String) {
    let t = Timer(timeInterval: 0.3, repeats: true) { _ in
      // 시트가 뜨면 부모 창이 앞으로 나온다 — 시험 창은 늘 다른 창들 뒤에(오너 화면을 가리거나 오너 클릭을 받지 않게).
      App.shared.window?.orderBack(nil)
      guard let text = try? String(contentsOfFile: cmdFile, encoding: .utf8) else { return }
      try? FileManager.default.removeItem(atPath: cmdFile)
      for line in text.split(separator: "\n") { msgdelRun(String(line)) }
    }
    RunLoop.main.add(t, forMode: .common)
    log("harness msgdel cmd=\(cmdFile)")
  }

  static func msgdelRun(_ line: String) {
    guard let w = App.shared.window, let frameView = w.contentView?.superview else { return }
    let parts = line.split(separator: " ", maxSplits: 3).map(String.init)
    switch parts.first {
    case "menu":
      guard parts.count >= 3, let x = Double(parts[1]), let y = Double(parts[2]) else { return }
      let p = NSPoint(x: x, y: w.frame.height - y)
      guard let ev = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
      var v = frameView.hitTest(p)
      var menu: NSMenu?
      while let cur = v, menu == nil { menu = cur.menu(for: ev); v = cur.superview }
      guard let menu else { log("harness msgdel menu at \(x),\(y): no menu view=\(String(describing: frameView.hitTest(p).map { type(of: $0) }))"); return }
      menu.update()
      let titles = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
      log("harness msgdel menu at \(x),\(y) items=\(titles)")
      if parts.count == 4 {
        if let i = menu.items.firstIndex(where: { $0.title == parts[3] }) {
          menu.performActionForItem(at: i)
          log("harness msgdel menu pressed \(parts[3])")
        } else { log("harness msgdel menu item not found: \(parts[3])") }
      }
    case "esc":
      if let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                   isARepeat: false, keyCode: 53) {
        NSApp.sendEvent(ev)
        log("harness msgdel esc sent")
      }
    default: log("harness msgdel unknown command: \(line)")
    }
  }

  static func atcTextViews() -> [ChatTextView] {
    guard let root = App.shared.window?.contentView else { return [] }
    var out: [ChatTextView] = []
    func walk(_ v: NSView) { if let t = v as? ChatTextView { out.append(t) }; v.subviews.forEach(walk) }
    walk(root)
    return out
  }

  /// 입력기 없이 marked text 를 흉내 낸다(setMarkedText = 조합 중 글자). 실제 한글 입력기와 똑같지는 않다.
  static func atcSelfTest(_ tv: ChatTextView) {
    guard let co = tv.delegate as? ChatInput.Coordinator else { log("selftest: no coordinator"); return }
    let at = co.at
    var results: [String] = []
    func check(_ name: String, _ ok: Bool, _ detail: String = "") { results.append("\(ok ? "PASS" : "FAIL") \(name) \(detail)"); log("selftest \(ok ? "PASS" : "FAIL") \(name) \(detail)") }
    func clear() { tv.selectAll(nil); tv.insertText("", replacementRange: tv.selectedRange()) }
    func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
    clear()
    // 1) 조합 중인 "@" 는 팝업을 열지 않는다
    tv.setMarkedText("@", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    after(0.6) {
      check("marked-@ does not open", !at.isOpen, "marked=\(tv.hasMarkedText()) open=\(at.isOpen)")
      tv.unmarkText(); co.textDidChange(Notification(name: NSText.didChangeNotification, object: tv))
      after(0.6) {
        check("committed-@ opens", at.isOpen, "text=\(tv.string)")
        // 2) 팝업이 열린 채 한글 조합 시작: Enter(insertNewline)는 팝업이 가로채지 않는다
        tv.setMarkedText("ㅋ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let consumed = co.textView(tv, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        check("marked Enter not consumed by popup/send", !consumed, "consumed=\(consumed) text=\(tv.string)")
        // 조합 마침: "ㅋ" 대신 "코" 확정 → 글자 그대로, 이름이 들어가지 않아야
        tv.insertText("코", replacementRange: NSRange(location: NSNotFound, length: 0))
        after(0.6) {
          check("korean commit keeps text", tv.string == "@코", "text=\(tv.string) open=\(at.isOpen)")
          // 3) "@kor" → Enter 로 넣기
          clear()
          tv.insertText("@kor", replacementRange: tv.selectedRange())
          after(0.8) {
            check("@kor opens", at.isOpen)
            let c = co.textView(tv, doCommandBy: #selector(NSResponder.insertNewline(_:)))
            check("Enter inserts name", c && tv.string.hasPrefix("@") && tv.string.hasSuffix(" ") && !at.isOpen, "text=\(tv.string)")
            // 4) Esc 로 닫으면 같은 @ 에서는 다시 안 열린다 · 이메일 같은 a@b 는 안 열린다
            clear()
            tv.insertText("@co", replacementRange: tv.selectedRange())
            after(0.6) {
              _ = co.textView(tv, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
              tv.insertText("d", replacementRange: tv.selectedRange())
              after(0.6) {
                check("Esc closes and stays closed", !at.isOpen, "text=\(tv.string)")
                clear()
                tv.insertText("mail@co", replacementRange: tv.selectedRange())
                after(0.6) {
                  check("a@b does not open", !at.isOpen)
                  clear()
                  log("selftest done: " + results.joined(separator: " | "))
                }
              }
            }
          }
        }
      }
    }
  }
}
