import AppKit
import CoreGraphics

/// 用户单独启用的时间估算。长时间无回调（休眠等）不补算。
final class UsageMeter {
  static let shared = UsageMeter()
  private var last: Date?
  private var timer: Timer?

  func reset() { last = nil }

  func start() {
    timer?.invalidate()
    let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  static func sample(from start: Date, to end: Date, idle: TimeInterval, app: String) -> LogEvent? {
    let delta = end.timeIntervalSince(start)
    guard delta >= 1, delta <= 25, start.dayKey == end.dayKey else { return nil }
    let resting = idle >= 300
    return LogEvent(
      time: end.iso8601MS, type: resting ? "idle" : "active",
      app: resting ? nil : app, seconds: Int(delta.rounded()))
  }

  private func tick() {
    StatsStore.shared.restore()
    let settings = Settings.shared
    guard settings.recordDuration, !settings.isPaused,
      let name = AppInspector.frontmostName, !settings.isIgnored(name)
    else {
      reset()
      return
    }
    let now = Date()
    defer { last = now }
    guard let last else { return }
    let idle =
      [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]
      .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min()
      ?? 0
    if let row = Self.sample(from: last, to: now, idle: idle, app: name) {
      Recorder.record(row)
    }
  }
}
