import Foundation

/// 仅在内存中累加按键数，不接收文本、剪贴板或键码。
final class TextComposer {
  static let shared = TextComposer()
  private var app: String?
  private var start = Date()
  private var last = Date()
  private var keys = 0
  private var pending: DispatchWorkItem?

  func count(app: String) {
    let now = Date()
    if app != self.app || last.dayKey != now.dayKey { flush(reason: "boundary") }
    if keys == 0 {
      self.app = app
      start = now
    }
    keys += 1
    last = now
    pending?.cancel()
    let job = DispatchWorkItem { [weak self] in self?.flush(reason: "idle") }
    pending = job
    let interval = min(60, max(0.5, Settings.shared.idleFlushSeconds))
    DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: job)
  }

  func flush(reason: String) {
    pending?.cancel()
    pending = nil
    guard let app, keys > 0 else { return }
    Recorder.record(
      LogEvent(
        time: last.iso8601MS, type: "typing", app: app, keyCount: keys,
        startedAt: start.iso8601MS, endedAt: last.iso8601MS, flushReason: reason))
    keys = 0
    self.app = nil
  }
}
