// 메인 스레드 감시(2026-12-09). 메인 스레드가 2초 넘게 응답하지 않으면 last.log 에 그때 상태를 남긴다:
//   watchdog: main stalled 2.0s key=<열린 대화> messages=<메시지 수> lines=<화면 줄 수> tickets=<채팅 수> mem=<MB>
// 계속 멈춰 있으면 30초마다 한 줄 더(메모리가 늘어나는지 보려고), 풀리면 'recovered after Ns'.
// 처음 멈춘 순간에는 sample 로 메인 스레드 콜스택을 notify/hang-samples/(last.log 옆) 에 저장한다(30분에 한 번, 최근 5개만).
// 2026-12-11: 15초 넘게 멈추면(풀릴 가망 없음 — 무한 레이아웃은 메모리만 늘린다) 샘플을 남긴 뒤 앱을 스스로 다시 띄운다
// (open -g + BOTCHAT_QUIET_LAUNCH: 포커스를 뺏지 않음, 마지막 대화는 UserDefaults 'selected' 로 그대로 복귀).
// 10분 안에 2번 넘게 다시 띄우게 되면 30분 동안 안전 모드(한 채팅 보기 · 반응·스레드 그리지 않음)로 띄운다.
import Foundation
import Darwin

/// 안전 모드: 멈춤 뒤 자동 재시작이 잦을 때(10분에 2번 초과) 30분 동안 반응·스레드·동작 막대를 그리지 않는다.
/// 값은 실행 동안 고정(처음 읽을 때 정해짐) — 화면 도중에 바뀌어 레이아웃을 흔들지 않게.
enum SafeMode {
  static let untilKey = "safeModeUntil"
  static let on: Bool = ProcessInfo.processInfo.environment["BOTCHAT_SAFE_MODE"] == "1"
    || UserDefaults.standard.double(forKey: untilKey) > Date().timeIntervalSince1970
}

enum MainWatchdog {
  private static let lock = NSLock()
  private static var key = "-"
  private static var messages = 0
  private static var lines = 0
  private static var tickets = 0
  private static var started = false
  /// 시험용: 이 시간(초) 넘게 멈추면 기록(기본 2초).
  static var threshold: TimeInterval = Double(ProcessInfo.processInfo.environment["BOTCHAT_WATCHDOG_SEC"] ?? "") ?? 2
  /// 이 시간(초) 넘게 멈추면 샘플 저장 뒤 스스로 재시작(기본 15초).
  static var restartAfter: TimeInterval = Double(ProcessInfo.processInfo.environment["BOTCHAT_WATCHDOG_RESTART_SEC"] ?? "") ?? 15
  /// last.log 옆 hang-samples/ (하네스는 BOTCHAT_LOG_PATH 옆).
  static let sampleDir = (LOG_PATH as NSString).deletingLastPathComponent + "/hang-samples"

  /// 메인 스레드에서 상태가 바뀔 때 부른다(값만 복사 — 감시 스레드가 메인을 기다리지 않고 읽는다).
  static func note(key k: String?, messages m: Int, lines l: Int, tickets t: Int) {
    lock.lock(); key = k ?? "-"; messages = m; lines = l; tickets = t; lock.unlock()
  }

  static func state() -> String {
    lock.lock(); defer { lock.unlock() }
    return "key=\(key) messages=\(messages) lines=\(lines) tickets=\(tickets) mem=\(footprintMB())MB"
  }

  static func footprintMB() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
  }

  static func start() {
    guard !started else { return }
    started = true
    let t = Thread {
      var pingAt: Date?          // 보낸 뒤 아직 답이 없는 핑
      var reported = false
      var lastLine = Date.distantPast
      var lastSample = Date.distantPast
      var safeSaved = false
      var sampledThisStall = false
      var restarting = false
      let answered = NSLock()
      var pong = true
      while true {
        Thread.sleep(forTimeInterval: 0.5)
        answered.lock(); let got = pong; answered.unlock()
        if got {
          if let p = pingAt, reported {
            log(String(format: "watchdog: main recovered after %.1fs %@", Date().timeIntervalSince(p), state()))
          }
          reported = false
          pingAt = Date()
          answered.lock(); pong = false; answered.unlock()
          DispatchQueue.main.async { answered.lock(); pong = true; answered.unlock() }
          continue
        }
        guard let p = pingAt else { continue }
        let stalled = Date().timeIntervalSince(p)
        guard stalled >= threshold else { continue }
        if !reported {
          reported = true; lastLine = Date()
          log(String(format: "watchdog: main stalled %.1fs %@", stalled, state()))
          sampledThisStall = false
          if Date().timeIntervalSince(lastSample) > 1800 { lastSample = Date(); sampledThisStall = true; captureSample() }
        } else if stalled >= restartAfter, !restarting {
          restarting = true
          restart(stalled: stalled, needSample: !sampledThisStall)
        } else if stalled >= 8, !safeSaved, UserDefaults.standard.bool(forKey: "multiColumn") {
          // 여러 열 보기에서 8초 넘게 멈추면: 다음 실행은 한 채팅 보기로(열 목록·비율은 그대로) — 같은 상태로 다시 멈추지 않게.
          // UserDefaults 는 스레드 안전 — 멈춘 메인 스레드를 기다리지 않는다.
          safeSaved = true
          UserDefaults.standard.set(false, forKey: "multiColumn"); UserDefaults.standard.synchronize()
          log(String(format: "watchdog: stalled %.0fs in multi-column — next launch opens single view %@", stalled, state()))
        } else if Date().timeIntervalSince(lastLine) >= 30 {
          lastLine = Date()
          log(String(format: "watchdog: still stalled %.0fs %@", stalled, state()))
        }
      }
    }
    t.name = "main-watchdog"
    t.qualityOfService = .utility
    t.start()
  }

  /// 멈춘 채로 풀리지 않을 때: 샘플을 남기고(이번 멈춤에 아직 없으면) 이 프로세스를 끝낸 뒤 같은 앱을 조용히 다시 띄운다.
  /// 감시 스레드에서만 부른다(메인 스레드를 기다리지 않는다 — UserDefaults·파일 쓰기·Process 는 스레드 안전).
  private static func restart(stalled: TimeInterval, needSample: Bool) {
    if needSample { captureSample()?.waitUntilExit() }
    let d = UserDefaults.standard
    let now = Date().timeIntervalSince1970
    var times = (d.array(forKey: "watchdogRestarts") as? [Double] ?? []).filter { now - $0 < 600 }
    times.append(now)
    d.set(times, forKey: "watchdogRestarts")
    let safe = times.count > 2
    if safe {
      d.set(now + 1800, forKey: SafeMode.untilKey)
      d.set(false, forKey: "multiColumn")
    }
    d.synchronize()
    log(String(format: "watchdog: stalled %.0fs — restarting (%d in 10min%@) %@", stalled, times.count, safe ? ", safe mode 30min" : "", state()))
    // 시험 하네스는 BOTCHAT_WATCHDOG_RESTART=1 일 때만 실제로 다시 띄운다(같은 BOTCHAT_* 환경으로).
    if Harness.on && ProcessInfo.processInfo.environment["BOTCHAT_WATCHDOG_RESTART"] != "1" {
      log("watchdog: harness — restart skipped"); return
    }
    var args = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; sleep 0.3; exec /usr/bin/open -g \"$@\"", "\(getpid())"]
    var envs = ["BOTCHAT_QUIET_LAUNCH=1", "BOTCHAT_RESTARTED=1"]
    for (k, v) in ProcessInfo.processInfo.environment where k.hasPrefix("BOTCHAT_") && !["BOTCHAT_QUIET_LAUNCH", "BOTCHAT_RESTARTED"].contains(k) {
      envs.append("\(k)=\(v)")
    }
    for e in envs { args += ["--env", e] }
    args.append(Bundle.main.bundlePath)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { log("watchdog: relaunch failed \(error)"); return }
    kill(getpid(), SIGKILL)   // 메인 스레드가 갇혀 있어 정상 종료(terminate)는 돌지 않는다
  }

  /// 메인 스레드 콜스택(다른 프로세스 /usr/bin/sample 이 읽으므로 멈춘 메인 스레드를 기다리지 않는다).
  @discardableResult
  private static func captureSample() -> Process? {
    let fm = FileManager.default
    try? fm.createDirectory(atPath: sampleDir, withIntermediateDirectories: true)
    let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
    let path = "\(sampleDir)/hang-\(f.string(from: Date())).txt"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    p.arguments = ["\(getpid())", "3", "-mayDie", "-file", path]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run(); log("watchdog: sample -> \(path)") } catch { log("watchdog: sample failed \(error)"); return nil }
    // 오래된 것은 지운다(최근 5개).
    let old = ((try? fm.contentsOfDirectory(atPath: sampleDir)) ?? []).filter { $0.hasPrefix("hang-") }.sorted().dropLast(5)
    for n in old { try? fm.removeItem(atPath: "\(sampleDir)/\(n)") }
    return p
  }
}
