import AppKit
import Foundation

/// LocalSuite 协议解析（activitylogger://）
enum ActivityURLCommand: Equatable {
  case openDashboard
  case logProject(project: String, minutes: Int, note: String?)
  case applyPreset(mode: String)

  static func parse(_ url: URL) -> ActivityURLCommand? {
    guard url.scheme?.lowercased() == "activitylogger" else { return nil }
    let host = (url.host ?? "").lowercased()
    let pathSegment = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    let action = host.isEmpty ? pathSegment : host
    let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    let query = Dictionary(
      (components?.queryItems ?? []).compactMap { item -> (String, String)? in
        guard let value = item.value else { return nil }
        return (item.name.lowercased(), value)
      },
      uniquingKeysWith: { _, last in last }
    )

    switch action {
    case "", "dashboard", "open":
      return .openDashboard
    case "log":
      guard let project = query["project"]?.trimmingCharacters(in: .whitespacesAndNewlines),
        !project.isEmpty
      else { return nil }
      let rawMinutes = query["minutes"].flatMap(Int.init) ?? 0
      let minutes = max(0, min(1440, rawMinutes))
      let note = query["note"]?.trimmingCharacters(in: .whitespacesAndNewlines)
      return .logProject(project: project, minutes: minutes, note: (note?.isEmpty == false) ? note : nil)
    case "preset":
      guard let mode = query["mode"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        ["writer", "office", "quiet"].contains(mode)
      else { return nil }
      return .applyPreset(mode: mode)
    default:
      return nil
    }
  }
}

/// 监听「素序 · SuSuite」（CalendarTodo / MarkWrite）发出的实时脱敏事件并自动记入本机加密日志。
final class SuiteEventReceiver {
  static let shared = SuiteEventReceiver()

  enum EventName {
    static let projectActivated = Notification.Name("com.wanglinwuying.suite.project.activated")
    static let focusEnded = Notification.Name("com.wanglinwuying.suite.focus.ended")
    static let writingMilestone = Notification.Name("com.wanglinwuying.suite.writing.milestone")
    static let appearanceChanged = Notification.Name("com.wanglinwuying.suite.appearance.changed")
    static let presetApplied = Notification.Name("com.wanglinwuying.suite.preset.applied")
  }

  static func applyScenePreset(_ mode: String, broadcast: Bool = false) {
    let normalized = mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch normalized {
    case "writer", "office":
      Settings.shared.acceptSuiteEvents = true
      Settings.shared.exportWidgetSnapshot = true
    case "quiet":
      Settings.shared.acceptSuiteEvents = false
    default:
      return
    }
    if broadcast, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
      DistributedNotificationCenter.default().postNotificationName(
        EventName.presetApplied,
        object: nil,
        userInfo: ["mode": normalized, "source": "ActivityLogger"],
        deliverImmediately: true
      )
    }
  }

  static func postAppearanceChanged(mode: String) {
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
    DistributedNotificationCenter.default().postNotificationName(
      EventName.appearanceChanged,
      object: nil,
      userInfo: ["mode": mode, "source": "ActivityLogger"],
      deliverImmediately: true
    )
  }

  private var observers: [NSObjectProtocol] = []

  private init() {}

  func start() {
    guard observers.isEmpty else { return }
    if Settings.shared.acceptSuiteEvents {
      if let hydrated = Self.readWorkbenchActiveProject() {
        Settings.shared.activeSuiteProjectName = hydrated
      }
    }
    let dnc = DistributedNotificationCenter.default()

    let projectObs = dnc.addObserver(forName: EventName.projectActivated, object: nil, queue: .main) { note in
      guard Settings.shared.acceptSuiteEvents else { return }
      if let name = Self.projectName(fromActivatedUserInfo: note.userInfo) {
        Settings.shared.activeSuiteProjectName = name
      }
    }

    let focusObs = dnc.addObserver(forName: EventName.focusEnded, object: nil, queue: .main) { note in
      guard Settings.shared.acceptSuiteEvents, !Settings.shared.isPaused else { return }
      guard let event = Self.event(
        fromFocusUserInfo: note.userInfo,
        fallbackProject: Settings.shared.activeSuiteProjectName
      ) else { return }
      LogWriter.shared.append(event) { ok in
        if ok { StatsStore.shared.restore(force: true) }
      }
    }

    let writingObs = dnc.addObserver(forName: EventName.writingMilestone, object: nil, queue: .main) { note in
      guard Settings.shared.acceptSuiteEvents, !Settings.shared.isPaused else { return }
      guard let event = Self.event(fromWritingMilestoneUserInfo: note.userInfo) else { return }
      LogWriter.shared.append(event) { ok in
        if ok { StatsStore.shared.restore(force: true) }
      }
    }

    let appearanceObs = dnc.addObserver(forName: EventName.appearanceChanged, object: nil, queue: .main) { note in
      if let source = note.userInfo?["source"] as? String, source == "ActivityLogger" { return }
      guard let mode = note.userInfo?["mode"] as? String else { return }
      Settings.shared.applyRemoteAppearance(mode)
    }

    let presetObs = dnc.addObserver(forName: EventName.presetApplied, object: nil, queue: .main) { note in
      if let source = note.userInfo?["source"] as? String, source == "ActivityLogger" { return }
      guard let mode = note.userInfo?["mode"] as? String else { return }
      Self.applyScenePreset(mode, broadcast: false)
    }

    observers = [projectObs, focusObs, writingObs, appearanceObs, presetObs]
  }

  static func projectName(fromActivatedUserInfo userInfo: [AnyHashable: Any]?) -> String? {
    guard let raw = userInfo?["projectName"] as? String else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return String(trimmed.prefix(80))
  }

  static func readWorkbenchActiveProject(from url: URL? = nil) -> String? {
    let targetURL: URL = url ?? {
      let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
      return base.appendingPathComponent("com.wanglinwuying.personal-workbench/widget-snapshot.json")
    }()
    guard let data = try? Data(contentsOf: targetURL),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let raw = obj["activeProjectName"] as? String
    else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : String(trimmed.prefix(80))
  }

  static func workbenchURL(projectName: String?) -> URL? {
    var comps = URLComponents()
    comps.scheme = "suworkbench"
    let clean = projectName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if clean.isEmpty {
      comps.host = "home"
    } else {
      comps.host = "project"
      comps.queryItems = [URLQueryItem(name: "name", value: clean)]
    }
    return comps.url
  }

  static func openWorkbench(projectName: String?) {
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
      let url = workbenchURL(projectName: projectName)
    else { return }
    NSWorkspace.shared.open(url)
  }

  static func event(
    fromFocusUserInfo userInfo: [AnyHashable: Any]?,
    fallbackProject: String? = nil,
    date: Date = Date()
  ) -> LogEvent? {
    guard let userInfo else { return nil }
    let completed = (userInfo["completed"] as? Bool) ?? false
    let elapsedSeconds: Int
    if let exact = userInfo["elapsedSeconds"] as? Int {
      elapsedSeconds = exact
    } else if let num = userInfo["elapsedSeconds"] as? NSNumber {
      elapsedSeconds = Int(num.doubleValue.rounded())
    } else {
      elapsedSeconds = 0
    }
    guard completed || elapsedSeconds >= 60 else { return nil }
    let rawProject = (userInfo["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let cleanFallback = fallbackProject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let resolvedRaw = !rawProject.isEmpty ? rawProject : cleanFallback
    let project = resolvedRaw.isEmpty ? "CalendarTodo 专注" : String(resolvedRaw.prefix(80))
    let minutes = max(1, min(1440, Int((Double(elapsedSeconds) / 60.0).rounded())))
    let source = (userInfo["source"] as? String) ?? "CalendarTodo"
    let note = completed ? "[\(source)] 完成专注时段（\(minutes) 分钟）" : "[\(source)] 提前结束专注（\(minutes) 分钟）"
    return try? LogProjectTimeIntent.makeEvent(project: project, minutes: minutes, note: note, date: date)
  }

  static func event(fromWritingMilestoneUserInfo userInfo: [AnyHashable: Any]?, date: Date = Date()) -> LogEvent? {
    guard let userInfo else { return nil }
    let delta = (userInfo["wordsDelta"] as? Int) ?? 0
    guard delta >= 50 else { return nil }
    let rawProject = (userInfo["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let project = rawProject.isEmpty ? "MarkWrite 创作" : String(rawProject.prefix(80))
    let totalWords = (userInfo["totalWords"] as? Int) ?? 0
    let minutes = max(0, min(1440, (userInfo["minutes"] as? Int) ?? 0))
    let note = "[MarkWrite] 本次净增 \(delta) 字（当前文档共 \(totalWords) 字）"
    return try? LogProjectTimeIntent.makeEvent(project: project, minutes: minutes, note: note, date: date)
  }
}
