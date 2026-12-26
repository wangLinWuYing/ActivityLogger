import AppKit

/// 仅读取变化计数。系统剪贴板没有可靠的来源标识，切换应用的采样不归因。
final class ClipboardWatcher {
  static let shared = ClipboardWatcher()
  private var timer: Timer?
  private var previous: String?
  private var last = 0

  func resetBaseline() {
    last = NSPasteboard.general.changeCount
    previous = AppInspector.frontmostName
  }

  func start() {
    timer?.invalidate()
    resetBaseline()
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
    timer.tolerance = 0.2
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  static func source(before: String?, after: String?) -> String? {
    before == after ? after : nil
  }

  private func tick() {
    let settings = Settings.shared
    let count = NSPasteboard.general.changeCount
    guard count != last else {
      previous = AppInspector.frontmostName
      return
    }
    let current = AppInspector.frontmostName
    let prev = previous
    previous = current
    last = count
    guard settings.recordCopy, !settings.isPaused,
      !settings.isIgnored(current), !settings.isIgnored(prev)
    else { return }
    Recorder.record(LogEvent(type: "copy", app: Self.source(before: prev, after: current)))
  }
}
