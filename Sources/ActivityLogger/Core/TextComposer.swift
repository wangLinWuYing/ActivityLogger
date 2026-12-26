import Foundation

/// 仅在内存中累加按键数，不接收文本、剪贴板或键码。
final class TextComposer {
  static let shared = TextComposer()
  private var app: String?
  private var start = Date()
  private var last = Date()
  private var keys = 0
  private var dayEndTS: TimeInterval = 0
  private var idleTimer: DispatchSourceTimer?

  func count(app: String) {
    let now = Date()
    let nowTS = now.timeIntervalSince1970
    if nowTS >= dayEndTS {
      if keys > 0 { flush(reason: "boundary") }
      updateDayEnd(for: now)
    } else if app != self.app && keys > 0 {
      flush(reason: "boundary")
    }
    if keys == 0 {
      self.app = app
      start = now
    }
    keys += 1
    last = now
    scheduleIdleFlush()
  }

  private func updateDayEnd(for date: Date) {
    let cal = Period.calendar
    let nextDay = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date))
      ?? date.addingTimeInterval(86_400)
    dayEndTS = nextDay.timeIntervalSince1970
  }

  private func scheduleIdleFlush() {
    let interval = min(60, max(0.5, Settings.shared.idleFlushSeconds))
    let timer: DispatchSourceTimer
    if let existing = idleTimer {
      timer = existing
    } else {
      let created = DispatchSource.makeTimerSource(queue: .main)
      created.setEventHandler { [weak self] in
        self?.flush(reason: "idle")
      }
      created.resume()
      idleTimer = created
      timer = created
    }
    timer.schedule(deadline: .now() + interval, repeating: .never, leeway: .milliseconds(50))
  }

  func flush(reason: String) {
    idleTimer?.schedule(deadline: .distantFuture, repeating: .never)
    guard let app, keys > 0 else { return }
    Recorder.record(
      LogEvent(
        time: last.iso8601MS, type: "typing", app: app, keyCount: keys,
        startedAt: start.iso8601MS, endedAt: last.iso8601MS, flushReason: reason))
    keys = 0
    self.app = nil
  }
}
