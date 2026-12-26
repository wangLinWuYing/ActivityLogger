import AppKit
import CoreGraphics

/// 用户单独启用的时间估算。监听系统休眠/唤醒与锁屏事件，长时间无回调不补算。
final class UsageMeter {
  static let shared = UsageMeter()
  private var last: Date?
  private var timer: Timer?
  private var isSystemSleeping = false
  private var isScreenSleeping = false
  private var isScreenLocked = false
  private var isManuallySuspended = false
  private var isSuspended: Bool {
    isSystemSleeping || isScreenSleeping || isScreenLocked || isManuallySuspended
  }
  private var observers: [NSObjectProtocol] = []

  func reset() { last = nil }

  func setSuspended(_ suspended: Bool) {
    isManuallySuspended = suspended
    if suspended { TextComposer.shared.flush(reason: "suspended") }
    reset()
  }

  func start() {
    stopObservers()
    installObservers()
    timer?.invalidate()
    let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private func installObservers() {
    let ws = NSWorkspace.shared.notificationCenter
    let dnc = DistributedNotificationCenter.default()

    observers.append(
      ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) {
        [weak self] _ in
        self?.isSystemSleeping = true
        TextComposer.shared.flush(reason: "sleep")
        self?.reset()
      })
    observers.append(
      ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
        [weak self] _ in
        self?.isSystemSleeping = false
        self?.reset()
      })
    observers.append(
      ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) {
        [weak self] _ in
        self?.isScreenSleeping = true
        TextComposer.shared.flush(reason: "screenSleep")
        self?.reset()
      })
    observers.append(
      ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) {
        [weak self] _ in
        self?.isScreenSleeping = false
        self?.reset()
      })
    observers.append(
      dnc.addObserver(
        forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main
      ) { [weak self] _ in
        self?.isScreenLocked = true
        TextComposer.shared.flush(reason: "lock")
        self?.reset()
      })
    observers.append(
      dnc.addObserver(
        forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
      ) { [weak self] _ in
        self?.isScreenLocked = false
        self?.reset()
      })
  }

  private func stopObservers() {
    let ws = NSWorkspace.shared.notificationCenter
    let dnc = DistributedNotificationCenter.default()
    for observer in observers {
      ws.removeObserver(observer)
      dnc.removeObserver(observer)
    }
    observers.removeAll()
  }

  static func sample(
    from start: Date, to end: Date, idle: TimeInterval, app: String, suspended: Bool = false
  ) -> LogEvent? {
    guard !suspended else { return nil }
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
    guard !isSuspended, settings.recordDuration, !settings.isPaused,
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
    if let row = Self.sample(from: last, to: now, idle: idle, app: name, suspended: isSuspended) {
      Recorder.record(row)
    }
  }
}
