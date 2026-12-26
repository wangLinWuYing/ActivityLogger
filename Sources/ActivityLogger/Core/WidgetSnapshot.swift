import Foundation

/// 供桌面小组件 / 快捷指令 / Raycast / SwiftBar 等只读消费的轻量化聚合快照。
/// 仅包含聚合统计（不含任何备注正文或原始事件），用户可在设置中显式开启。
struct WidgetSnapshot: Codable, Equatable {
  struct DayPoint: Codable, Equatable {
    let day: String
    let operations: Int
    let activeSeconds: Int
  }

  struct CategoryStat: Codable, Equatable {
    let name: String
    let operations: Int
    let activeSeconds: Int
  }

  let version: Int
  let updatedAt: String
  let today: String
  let operations: Int
  let clicks: Int
  let copies: Int
  let sessions: Int
  let keys: Int
  let activeSeconds: Int
  let idleSeconds: Int
  let focusBlockCount: Int
  let focusSeconds: Int
  let appSwitches: Int
  let topCategories: [CategoryStat]
  let last7Days: [DayPoint]
  let hourlyActiveMinutes: [Int]?

  static var defaultURL: URL {
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return base.appendingPathComponent("ActivityLogger/widget-snapshot.json")
  }

  static func build(from summary7d: Summary, now: Date = Date()) -> WidgetSnapshot {
    let cal = Period.calendar
    let todayStart = cal.startOfDay(for: now)
    let todayTotals = summary7d.days[todayStart] ?? Totals()
    let days = Period.last7Days.range(now).days.map { day in
      let t = summary7d.days[day] ?? Totals()
      return DayPoint(day: day.dayKey, operations: t.operations, activeSeconds: t.active)
    }
    let cats = summary7d.rankedCategories.prefix(3).map { name in
      let t = summary7d.categories[name] ?? Totals()
      return CategoryStat(name: name, operations: t.operations, activeSeconds: t.active)
    }
    let hourly = (0..<24).map { h in
      Int((Double(summary7d.hours[h].active) / 60.0).rounded())
    }
    return WidgetSnapshot(
      version: 1,
      updatedAt: now.iso8601MS,
      today: now.dayKey,
      operations: todayTotals.operations,
      clicks: todayTotals.clicks,
      copies: todayTotals.copies,
      sessions: todayTotals.sessions,
      keys: todayTotals.keys,
      activeSeconds: todayTotals.active,
      idleSeconds: todayTotals.idle,
      focusBlockCount: summary7d.focusBlocks.count,
      focusSeconds: summary7d.focusSeconds,
      appSwitches: summary7d.appSwitches,
      topCategories: Array(cats),
      last7Days: days,
      hourlyActiveMinutes: hourly
    )
  }

  static func write(_ snapshot: WidgetSnapshot, to url: URL = defaultURL) throws {
    let fm = FileManager.default
    try fm.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(snapshot)
    try data.write(to: url, options: .atomic)
    try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  static func remove(at url: URL = defaultURL) {
    try? FileManager.default.removeItem(at: url)
  }
}
