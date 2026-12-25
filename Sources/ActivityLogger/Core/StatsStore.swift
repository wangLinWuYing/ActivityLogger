import Foundation

final class StatsStore: ObservableObject {
  static let shared = StatsStore()
  @Published private(set) var today = Totals()
  @Published private(set) var warning: String?
  @Published private(set) var lastError: String?
  private var day = ""
  private var path = ""

  func restore(force: Bool = false) {
    let now = Date()
    let directory = Settings.shared.logDirectory
    guard force || day != now.dayKey || path != directory else { return }
    day = now.dayKey
    path = directory
    if !force { today = Totals() }
    LogWriter.shared.read(Period.day.range(now), forMenu: true) { snapshot in
      guard self.day == now.dayKey, self.path == directory else { return }
      self.today = Summary(snapshot.rows).totals
      self.warning = snapshot.warning
    }
  }

  func accept(_ event: LogEvent) {
    if lastError?.hasPrefix("加密保存失败") == true { lastError = nil }
    if day != Date().dayKey || path != Settings.shared.logDirectory {
      restore()
      return
    }
    guard let row = try? Activity.decode(JSONEncoder().encode(event)), row.date.dayKey == day else {
      return
    }
    today.add(row)
  }

  func reportError(_ message: String) { lastError = message }
  func clearError(ifMatching message: String) {
    if lastError == message { lastError = nil }
  }
}

enum Recorder {
  static func record(_ event: LogEvent) { LogWriter.shared.append(event) }
}
