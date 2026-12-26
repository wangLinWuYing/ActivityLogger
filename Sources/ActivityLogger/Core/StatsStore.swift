import Foundation

final class StatsStore: ObservableObject {
  static let shared = StatsStore()
  private static let recentProjectsKey = "activitylogger.recentProjects.v1"

  @Published private(set) var today = Totals()
  @Published private(set) var recentProjects: [String] =
    UserDefaults.standard.stringArray(forKey: recentProjectsKey) ?? []
  @Published private(set) var warning: String?
  @Published private(set) var lastError: String?
  private var day = ""
  private var path = ""
  private var lastSnapshotWrite = Date.distantPast
  private var recentProjectsLoaded = false

  func restore(force: Bool = false) {
    let now = Date()
    let directory = Settings.shared.logDirectory
    let todayKey = now.dayKey
    guard force || day != todayKey || path != directory else { return }
    let pathChanged = path != directory
    day = todayKey
    path = directory
    if !force { today = Totals() }
    LogWriter.shared.readTodayTotals(for: now) { totals, warning in
      guard self.day == todayKey, self.path == directory else { return }
      self.today = totals
      self.warning = warning
    }
    if !recentProjectsLoaded || pathChanged || recentProjects.isEmpty {
      recentProjectsLoaded = true
      refreshRecentProjects(now: now, directory: directory)
    }
    if Settings.shared.exportWidgetSnapshot {
      refreshWidgetSnapshot(now: now, force: force || pathChanged)
    }
  }

  private static let snapshotWriteQueue = DispatchQueue(
    label: "com.local.activitylogger.widgetSnapshot", qos: .utility)

  func refreshWidgetSnapshot(now: Date = Date(), force: Bool = false) {
    guard Settings.shared.exportWidgetSnapshot else { return }
    if !force && now.timeIntervalSince(lastSnapshotWrite) < 30 { return }
    lastSnapshotWrite = now
    let rules = Settings.shared.categoryRulesText
    LogWriter.shared.buildWidgetSnapshot(now: now, rulesText: rules) { snapshot in
      guard Settings.shared.exportWidgetSnapshot else { return }
      Self.snapshotWriteQueue.async {
        try? WidgetSnapshot.write(snapshot)
      }
    }
  }

  private func refreshRecentProjects(now: Date, directory: String) {
    let interval = Period.last30Days.range(now)
    LogWriter.shared.read(interval) { history in
      guard self.path == directory else { return }
      let extracted = Self.extractRecentProjects(from: history.rows)
      self.recentProjects = extracted
      UserDefaults.standard.set(extracted, forKey: Self.recentProjectsKey)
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
      UserDefaults.standard.set(recentProjects, forKey: Self.recentProjectsKey)
    }
    if day != Date().dayKey || path != Settings.shared.logDirectory {
      restore()
      return
    }
    guard let row = Activity(event: event), row.date.dayKey == day else {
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
