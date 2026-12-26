import Foundation

final class StatsStore: ObservableObject {
  static let shared = StatsStore()
  @Published private(set) var today = Totals()
  @Published private(set) var recentProjects: [String] = []
  @Published private(set) var warning: String?
  @Published private(set) var lastError: String?
  private var day = ""
  private var path = ""
  private var lastSnapshotWrite = Date.distantPast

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
    refreshRecentProjects(now: now, directory: directory)
    if Settings.shared.exportWidgetSnapshot {
      refreshWidgetSnapshot(now: now, force: true)
    }
  }

  private static let snapshotWriteQueue = DispatchQueue(
    label: "com.local.activitylogger.widgetSnapshot", qos: .utility)

  func refreshWidgetSnapshot(now: Date = Date(), force: Bool = false) {
    guard Settings.shared.exportWidgetSnapshot else { return }
    if !force && now.timeIntervalSince(lastSnapshotWrite) < 30 { return }
    lastSnapshotWrite = now
    let rules = Settings.shared.categoryRulesText
    let interval = Period.last7Days.range(now)
    LogWriter.shared.read(interval) { history in
      guard Settings.shared.exportWidgetSnapshot else { return }
      let summary = Summary(history.rows, rulesText: rules)
      let snapshot = WidgetSnapshot.build(from: summary, now: now)
      Self.snapshotWriteQueue.async {
        try? WidgetSnapshot.write(snapshot)
      }
    }
  }

  private func refreshRecentProjects(now: Date, directory: String) {
    let interval = Period.last30Days.range(now)
    LogWriter.shared.read(interval) { history in
      guard self.path == directory else { return }
      self.recentProjects = Self.extractRecentProjects(from: history.rows)
    }
  }

  static func extractRecentProjects(from rows: [Activity], limit: Int = 8) -> [String] {
    var seen = Set<String>()
    var list: [String] = []
    for row in rows.sorted(by: { $0.date > $1.date }) {
      guard row.kind == .journal else { continue }
      let name = row.project.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty, seen.insert(name).inserted else { continue }
      list.append(name)
      if list.count >= limit { break }
    }
    return list
  }

  func accept(_ event: LogEvent) {
    if lastError?.hasPrefix("加密保存失败") == true { lastError = nil }
    if event.type == "journal",
      let name = event.project?.trimmingCharacters(in: .whitespacesAndNewlines),
      !name.isEmpty
    {
      recentProjects.removeAll { $0 == name }
      recentProjects.insert(name, at: 0)
      if recentProjects.count > 8 { recentProjects = Array(recentProjects.prefix(8)) }
    }
    if day != Date().dayKey || path != Settings.shared.logDirectory {
      restore()
      return
    }
    guard let row = try? Activity.decode(JSONEncoder().encode(event)), row.date.dayKey == day else {
      return
    }
    today.add(row)
    if Settings.shared.exportWidgetSnapshot {
      refreshWidgetSnapshot()
    }
  }

  func reportError(_ message: String) { lastError = message }
  func clearError(ifMatching message: String) {
    if lastError == message { lastError = nil }
  }
}

enum Recorder {
  static func record(_ event: LogEvent) { LogWriter.shared.append(event) }
}
