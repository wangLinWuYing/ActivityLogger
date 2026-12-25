import Foundation

enum ActivityKind: String, CaseIterable, Codable {
  case doubleClick, copy, typing, active, idle, journal

  var label: String {
    switch self {
    case .doubleClick: return "双击"
    case .copy: return "复制"
    case .typing: return "输入"
    case .active: return "前台活跃"
    case .idle: return "空闲"
    case .journal: return "项目备注"
    }
  }

  var icon: String {
    switch self {
    case .doubleClick: return "cursorarrow.click.2"
    case .copy: return "doc.on.doc"
    case .typing: return "keyboard"
    case .active: return "macwindow"
    case .idle: return "moon"
    case .journal: return "pencil.line"
    }
  }

  var isOperation: Bool { self == .doubleClick || self == .copy || self == .typing }
}

/// 分析层仅解码允许展示的字段。旧文件中的原文和坐标不会进入搜索、导出或模型。
struct Activity: Identifiable {
  let id = UUID()
  let date: Date
  let kind: ActivityKind
  let app: String
  let keys: Int
  let seconds: Int
  let project: String
  let note: String

  private struct Fields: Decodable {
    let time, type: String
    let app, project, note: String?
    let key_count, seconds: Int?
  }

  static func decode(_ data: Data, decoder: JSONDecoder = JSONDecoder()) throws -> Activity? {
    let fields = try decoder.decode(Fields.self, from: data)
    guard let kind = ActivityKind(rawValue: fields.type) else { return nil }
    guard let date = Date.parse(fields.time) else { throw CocoaError(.fileReadCorruptFile) }
    let duration = min(86400, max(0, fields.seconds ?? 0))
    return Activity(
      date: date, kind: kind, app: fields.app ?? "",
      keys: kind == .typing ? min(10_000_000, max(0, fields.key_count ?? 0)) : 0,
      seconds: kind.isOperation ? 0 : duration,
      project: kind == .journal ? fields.project ?? "" : "",
      note: kind == .journal ? fields.note ?? "" : "")
  }

  func matches(_ query: String) -> Bool {
    query.isEmpty
      || [app, kind.label, note, project, date.dayKey].contains {
        $0.localizedCaseInsensitiveContains(query)
      }
  }

  var detail: String {
    switch kind {
    case .typing: return "\(keys) 键"
    case .active, .idle: return durationText(seconds)
    case .journal:
      return [seconds > 0 ? durationText(seconds) : "", note].filter { !$0.isEmpty }.joined(
        separator: " · ")
    case .copy: return app.isEmpty ? "来源未确认" : "前台应用推测"
    case .doubleClick: return ""
    }
  }
}

func durationText(_ seconds: Int) -> String {
  if seconds >= 3600 { return "\(seconds / 3600) 小时 \(seconds / 60 % 60) 分" }
  if seconds >= 60 { return "\(seconds / 60) 分 \(seconds % 60) 秒" }
  return "\(seconds) 秒"
}

struct Totals: Codable, Equatable {
  var clicks = 0, copies = 0, sessions = 0, keys = 0, active = 0, idle = 0, manual = 0
  var operations: Int { clicks + copies + sessions }
  var sampled: Bool { active + idle > 0 }

  mutating func add(_ row: Activity) {
    switch row.kind {
    case .doubleClick: clicks += 1
    case .copy: copies += 1
    case .typing:
      sessions += 1
      keys += row.keys
    case .active: active += row.seconds
    case .idle: idle += row.seconds
    case .journal: manual += row.seconds
    }
  }

  mutating func merge(_ other: Totals) {
    clicks += other.clicks
    copies += other.copies
    sessions += other.sessions
    keys += other.keys
    active += other.active
    idle += other.idle
    manual += other.manual
  }
}

enum Period: String, CaseIterable {
  case day = "日"
  case week = "周"
  case last7Days = "近7天"
  case month = "月"
  case last30Days = "近30天"
  case year = "本年"

  var unit: Calendar.Component {
    switch self {
    case .day: return .day
    case .week, .last7Days: return .weekOfYear
    case .month, .last30Days: return .month
    case .year: return .year
    }
  }

  static var calendar: Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.firstWeekday = 2
    return cal
  }

  func range(_ date: Date) -> DateInterval {
    let cal = Self.calendar
    switch self {
    case .day, .week, .month, .year:
      return cal.dateInterval(of: unit, for: date)!
    case .last7Days:
      let endDay = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date))!
      let startDay = cal.date(byAdding: .day, value: -7, to: endDay)!
      return DateInterval(start: startDay, end: endDay)
    case .last30Days:
      let endDay = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date))!
      let startDay = cal.date(byAdding: .day, value: -30, to: endDay)!
      return DateInterval(start: startDay, end: endDay)
    }
  }

  func previousRange(for current: DateInterval) -> DateInterval {
    let cal = Self.calendar
    switch self {
    case .day, .week, .month, .year:
      return range(current.start.addingTimeInterval(-1))
    case .last7Days:
      let start = cal.date(byAdding: .day, value: -7, to: current.start)!
      return DateInterval(start: start, end: current.start)
    case .last30Days:
      let start = cal.date(byAdding: .day, value: -30, to: current.start)!
      return DateInterval(start: start, end: current.start)
    }
  }

  func step(_ date: Date, by amount: Int) -> Date {
    let cal = Self.calendar
    switch self {
    case .last7Days:
      return cal.date(byAdding: .day, value: amount * 7, to: date) ?? date
    case .last30Days:
      return cal.date(byAdding: .day, value: amount * 30, to: date) ?? date
    case .day, .week, .month, .year:
      return cal.date(byAdding: unit, value: amount, to: date) ?? date
    }
  }
}

extension DateInterval {
  var days: [Date] {
    var day = start
    var list = [Date]()
    while day < end {
      list.append(day)
      guard let next = Period.calendar.date(byAdding: .day, value: 1, to: day) else { break }
      day = next
    }
    return list
  }
  var title: String {
    let last = end.addingTimeInterval(-1).dayKey
    return start.dayKey == last ? last : "\(start.dayKey) 至 \(last)"
  }
}

struct FocusBlock: Identifiable, Codable, Equatable {
  var id: UUID = UUID()
  let category: String
  let start: Date
  let end: Date
  var duration: Int { max(0, Int(end.timeIntervalSince(start).rounded())) }
}

struct Summary {
  var totals = Totals()
  var days: [Date: Totals] = [:]
  var hours = Array(repeating: Totals(), count: 24)
  var apps: [String: Totals] = [:]
  var categories: [String: Totals] = [:]
  var projects: [String: Int] = [:]
  var appSwitches = 0
  var hourlySwitches = Array(repeating: 0, count: 24)
  var focusBlocks: [FocusBlock] = []
  var focusSeconds: Int { focusBlocks.reduce(0) { $0 + $1.duration } }
  var peak: Int? {
    guard totals.operations > 0 else { return nil }
    return hours.indices.max { hours[$0].operations < hours[$1].operations }
  }
  var peakSwitchHour: Int? {
    guard appSwitches > 0 else { return nil }
    return hourlySwitches.indices.max { hourlySwitches[$0] < hourlySwitches[$1] }
  }
  var rankedApps: [String] {
    apps.keys.sorted { lhs, rhs in
      let a = apps[lhs]!
      let b = apps[rhs]!
      if a.active != b.active { return a.active > b.active }
      if a.operations != b.operations { return a.operations > b.operations }
      return lhs < rhs
    }
  }
  var rankedCategories: [String] {
    categories.keys.sorted { lhs, rhs in
      let a = categories[lhs]!
      let b = categories[rhs]!
      if a.active != b.active { return a.active > b.active }
      if a.operations != b.operations { return a.operations > b.operations }
      return lhs < rhs
    }
  }

  init(_ rows: [Activity] = [], rulesText: String = Settings.defaultCategoryRules) {
    let calendar = Period.calendar
    let chronological = rows.sorted { $0.date < $1.date }
    var lastApp: String?
    var lastAppDate: Date?

    // 连续同分类、间隔 ≤ 5 分钟、总时长 ≥ 10 分钟视为一段专注块
    var blockCategory: String?
    var blockStart: Date?
    var blockEnd: Date?

    func closeBlock() {
      if let cat = blockCategory, let s = blockStart, let e = blockEnd,
        e.timeIntervalSince(s) >= 600
      {
        focusBlocks.append(FocusBlock(category: cat, start: s, end: e))
      }
      blockCategory = nil
      blockStart = nil
      blockEnd = nil
    }

    for row in chronological {
      totals.add(row)
      days[calendar.startOfDay(for: row.date), default: Totals()].add(row)
      let hour = calendar.component(.hour, from: row.date)
      hours[hour].add(row)
      if !row.app.isEmpty {
        apps[row.app, default: Totals()].add(row)
        let cat = Settings.category(for: row.app, rulesText: rulesText)
        categories[cat, default: Totals()].add(row)

        if row.kind.isOperation || row.kind == .active {
          if let prevApp = lastApp, let prevDate = lastAppDate,
            row.date.timeIntervalSince(prevDate) <= 1800,
            prevApp != row.app
          {
            appSwitches += 1
            hourlySwitches[hour] += 1
          }
          lastApp = row.app
          lastAppDate = row.date

          if let bc = blockCategory, let be = blockEnd,
            bc == cat, row.date.timeIntervalSince(be) <= 300
          {
            blockEnd = row.date
          } else {
            closeBlock()
            blockCategory = cat
            blockStart = row.date
            blockEnd = row.date
          }
        }
      } else if row.kind == .idle {
        closeBlock()
      }
      if !row.project.isEmpty { projects[row.project, default: 0] += row.seconds }
    }
    closeBlock()
  }
}
