import AppKit
import Foundation
import ServiceManagement

/// 全部配置项，持久化在 UserDefaults，SwiftUI 直接绑定。
final class Settings: ObservableObject {
  static let shared = Settings()

  private enum Keys {
    static let logDirectory = "logDirectory"
    static let thresholdMB = "thresholdMB"
    static let recordMouse = "recordMouse"
    static let recordCopy = "recordCopy"
    static let recordDuration = "recordDuration"
    static let recordTyping = "recordTyping"
    static let idleFlushSeconds = "idleFlushSeconds"
    static let ignoredAppsText = "ignoredAppsText"
    static let categoryRulesText = "categoryRulesText"
    static let lastBackupTimestamp = "lastBackupTimestamp"
    static let exportWidgetSnapshot = "exportWidgetSnapshot"
    static let acceptSuiteEvents = "acceptSuiteEvents"
    static let appearanceMode = "appearanceMode"
    static let syncSuiteAppearance = "syncSuiteAppearance"
    static let dismissedWeeklyBriefKey = "dismissedWeeklyBriefKey"
    static let isPaused = "isPaused"
    static let launchAtLogin = "launchAtLogin"
    static let dailyFocusGoalMinutes = "dailyFocusGoalMinutes"
    static let aiReflectionEnabled = "aiReflectionEnabled"
    static let aiReflectionEndpoint = "aiReflectionEndpoint"
    static let aiReflectionModel = "aiReflectionModel"
    static let aiReflectionAPIKey = "aiReflectionAPIKey"
  }

  static let defaultCategoryRules = """
    开发: Xcode, Terminal, iTerm, Ghostty, Warp, Cursor, Code, VSCode, Zed, IntelliJ, PyCharm, WebStorm, GoLand, Fleet, Postman, Docker
    设计: Figma, Sketch, Photoshop, Illustrator, Blender, Keynote, Freeform
    沟通: WeChat, 微信, Slack, Discord, Teams, Zoom, DingTalk, 钉钉, Lark, 飞书, Mail, 邮件, Messages, 信息
    浏览器: Safari, Chrome, Arc, Firefox, Edge, Brave, Dia
    文档: MarkWrite, 墨写, Obsidian, Notion, Notes, 备忘录, Pages, Word, Excel, Numbers, Typora, Bear, Craft
    """

  private let defaults: UserDefaults

  @Published var logDirectory: String {
    willSet { TextComposer.shared.flush(reason: "directoryChange") }
    didSet {
      defaults.set(logDirectory, forKey: Keys.logDirectory)
      StatsStore.shared.restore()
      StorageMeter.shared.rescan()
      UsageMeter.shared.reset()
    }
  }
  /// 容量提醒阈值（MB），默认 30
  @Published var thresholdMB: Double {
    didSet {
      defaults.set(thresholdMB, forKey: Keys.thresholdMB)
      StorageMeter.shared.reevaluate()
    }
  }
  @Published var recordMouse: Bool {
    didSet { defaults.set(recordMouse, forKey: Keys.recordMouse) }
  }
  @Published var recordCopy: Bool {
    didSet {
      defaults.set(recordCopy, forKey: Keys.recordCopy)
      ClipboardWatcher.shared.resetBaseline()
    }
  }
  @Published var recordDuration: Bool {
    didSet {
      defaults.set(recordDuration, forKey: Keys.recordDuration)
      UsageMeter.shared.reset()
    }
  }
  @Published var recordTyping: Bool {
    didSet {
      defaults.set(recordTyping, forKey: Keys.recordTyping)
      if !recordTyping { TextComposer.shared.flush(reason: "disabled") }
    }
  }
  /// 相邻按键超过该秒数即断句、落盘一段
  @Published var idleFlushSeconds: Double {
    didSet { defaults.set(idleFlushSeconds, forKey: Keys.idleFlushSeconds) }
  }
  /// 忽略名单：换行或逗号分隔，按应用名“包含且忽略大小写”匹配
  @Published var ignoredAppsText: String {
    didSet {
      defaults.set(ignoredAppsText, forKey: Keys.ignoredAppsText)
      cachedIgnoredKeywords = Self.parseIgnoredKeywords(ignoredAppsText)
      ignoredAppCache.removeAll(keepingCapacity: true)
    }
  }
  private var cachedIgnoredKeywords: [String] = []
  private var ignoredAppCache: [String: Bool] = [:]
  /// 应用分类规则：每行格式为 `分类名: 关键词1, 关键词2`
  @Published var categoryRulesText: String {
    didSet { defaults.set(categoryRulesText, forKey: Keys.categoryRulesText) }
  }
  /// 上次成功导出 .albak 加密备份的时间（秒时间戳，0 表示从未备份）
  @Published var lastBackupTimestamp: Double {
    didSet { defaults.set(lastBackupTimestamp, forKey: Keys.lastBackupTimestamp) }
  }
  var lastBackupDate: Date? {
    get { lastBackupTimestamp > 0 ? Date(timeIntervalSince1970: lastBackupTimestamp) : nil }
    set { lastBackupTimestamp = newValue?.timeIntervalSince1970 ?? 0 }
  }
  /// 当前从素序工作台（Personal Workbench）同步过来的活动项目名（仅内存态，不落盘）
  @Published var activeSuiteProjectName: String = ""

  /// 是否导出只读聚合快照（widget-snapshot.json，供小组件/快捷指令/外部工具读取，默认关闭）
  @Published var exportWidgetSnapshot: Bool {
    didSet {
      defaults.set(exportWidgetSnapshot, forKey: Keys.exportWidgetSnapshot)
      if exportWidgetSnapshot {
        StatsStore.shared.refreshWidgetSnapshot()
      } else {
        WidgetSnapshot.remove()
      }
    }
  }
  enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
      switch self {
      case .system: return "跟随系统"
      case .light: return "浅色"
      case .dark: return "深色"
      }
    }
    var nsAppearance: NSAppearance? {
      switch self {
      case .system: return nil
      case .light: return NSAppearance(named: .aqua)
      case .dark: return NSAppearance(named: .darkAqua)
      }
    }
  }

  /// 是否接收来自 SuSuite（CalendarTodo / MarkWrite）的专注与写作里程碑事件
  @Published var acceptSuiteEvents: Bool {
    didSet { defaults.set(acceptSuiteEvents, forKey: Keys.acceptSuiteEvents) }
  }
  /// 外观模式（跟随系统 / 浅色 / 深色）
  @Published var appearanceMode: AppearanceMode {
    didSet {
      guard oldValue != appearanceMode else { return }
      defaults.set(appearanceMode.rawValue, forKey: Keys.appearanceMode)
      applyAppearance()
      if !isApplyingRemoteAppearance && syncSuiteAppearance {
        SuiteEventReceiver.postAppearanceChanged(mode: appearanceMode.rawValue)
      }
    }
  }
  /// 是否与其它素序应用同步浅色 / 深色外观
  @Published var syncSuiteAppearance: Bool {
    didSet { defaults.set(syncSuiteAppearance, forKey: Keys.syncSuiteAppearance) }
  }
  private var isApplyingRemoteAppearance = false
  /// 已收起的周报卡片标识（例如 2026-W51）
  @Published var dismissedWeeklyBriefKey: String {
    didSet { defaults.set(dismissedWeeklyBriefKey, forKey: Keys.dismissedWeeklyBriefKey) }
  }
  @Published var isPaused: Bool {
    didSet {
      defaults.set(isPaused, forKey: Keys.isPaused)
      UsageMeter.shared.reset()
      if isPaused {
        TextComposer.shared.flush(reason: "manualPause")
        EventMonitor.shared.stop()
      }
      ClipboardWatcher.shared.resetBaseline()
    }
  }
  @Published var launchAtLogin: Bool {
    didSet { defaults.set(launchAtLogin, forKey: Keys.launchAtLogin) }
  }
  /// 每日温和专注目标（分钟），0 表示隐藏
  @Published var dailyFocusGoalMinutes: Int {
    didSet { defaults.set(dailyFocusGoalMinutes, forKey: Keys.dailyFocusGoalMinutes) }
  }
  /// 可选外部温和复盘（默认关闭，仅发送脱敏后的周报汇总数字，绝不发送备注与原始事件）
  @Published var aiReflectionEnabled: Bool {
    didSet { defaults.set(aiReflectionEnabled, forKey: Keys.aiReflectionEnabled) }
  }
  @Published var aiReflectionEndpoint: String {
    didSet { defaults.set(aiReflectionEndpoint, forKey: Keys.aiReflectionEndpoint) }
  }
  @Published var aiReflectionModel: String {
    didSet { defaults.set(aiReflectionModel, forKey: Keys.aiReflectionModel) }
  }
  @Published var aiReflectionAPIKey: String {
    didSet { defaults.set(aiReflectionAPIKey, forKey: Keys.aiReflectionAPIKey) }
  }

  var thresholdBytes: Int64 {
    Int64((min(1_000_000, max(1, thresholdMB)) * 1024 * 1024).rounded())
  }

  private init() {
    let d = UserDefaults.standard
    // 首次启动的默认值：默认启用免高危权限的前台时长估算，按键与双击统计作为可选进阶项
    d.register(defaults: [
      Keys.thresholdMB: 30.0,
      Keys.recordDuration: true,
      Keys.recordMouse: false,
      Keys.recordCopy: true,
      Keys.recordTyping: false,
      Keys.idleFlushSeconds: 2.5,
      Keys.ignoredAppsText: "1Password\nBitwarden\n钥匙串\n密码\nPasswords\nKeychain",
      Keys.categoryRulesText: Self.defaultCategoryRules,
      Keys.acceptSuiteEvents: true,
      Keys.appearanceMode: AppearanceMode.system.rawValue,
      Keys.syncSuiteAppearance: true,
      Keys.isPaused: false,
      Keys.launchAtLogin: false,
      Keys.dailyFocusGoalMinutes: 120,
      Keys.aiReflectionEnabled: false,
      Keys.aiReflectionEndpoint: "http://localhost:11434/v1/chat/completions",
      Keys.aiReflectionModel: "qwen2.5:7b",
      Keys.aiReflectionAPIKey: "",
    ])
    self.defaults = d

    let savedDir = d.string(forKey: Keys.logDirectory) ?? Self.defaultLogDirectory()
    self.logDirectory = savedDir
    self.thresholdMB = d.double(forKey: Keys.thresholdMB)
    self.recordMouse = d.bool(forKey: Keys.recordMouse)
    self.recordCopy = d.bool(forKey: Keys.recordCopy)
    self.recordDuration = d.bool(forKey: Keys.recordDuration)
    self.recordTyping = d.bool(forKey: Keys.recordTyping)
    self.idleFlushSeconds = d.double(forKey: Keys.idleFlushSeconds)
    let initialIgnored = d.string(forKey: Keys.ignoredAppsText) ?? ""
    self.ignoredAppsText = initialIgnored
    self.cachedIgnoredKeywords = Self.parseIgnoredKeywords(initialIgnored)
    self.categoryRulesText =
      d.string(forKey: Keys.categoryRulesText) ?? Self.defaultCategoryRules
    self.lastBackupTimestamp = d.double(forKey: Keys.lastBackupTimestamp)
    self.exportWidgetSnapshot = d.bool(forKey: Keys.exportWidgetSnapshot)
    self.acceptSuiteEvents = d.bool(forKey: Keys.acceptSuiteEvents)
    self.appearanceMode = AppearanceMode(rawValue: d.string(forKey: Keys.appearanceMode) ?? "") ?? .system
    self.syncSuiteAppearance = d.bool(forKey: Keys.syncSuiteAppearance)
    self.dismissedWeeklyBriefKey = d.string(forKey: Keys.dismissedWeeklyBriefKey) ?? ""
    self.isPaused = d.bool(forKey: Keys.isPaused)
    self.launchAtLogin = d.bool(forKey: Keys.launchAtLogin)
    self.dailyFocusGoalMinutes = d.integer(forKey: Keys.dailyFocusGoalMinutes)
    self.aiReflectionEnabled = d.bool(forKey: Keys.aiReflectionEnabled)
    self.aiReflectionEndpoint =
      d.string(forKey: Keys.aiReflectionEndpoint) ?? "http://localhost:11434/v1/chat/completions"
    self.aiReflectionModel = d.string(forKey: Keys.aiReflectionModel) ?? "qwen2.5:7b"
    self.aiReflectionAPIKey = d.string(forKey: Keys.aiReflectionAPIKey) ?? ""
  }

  static func needsBackupReminder(
    lastBackup: Date?, hasLogs: Bool, now: Date = Date(), intervalDays: Int = 30
  ) -> Bool {
    guard hasLogs else { return false }
    guard let lastBackup else { return true }
    return now.timeIntervalSince(lastBackup) >= Double(intervalDays) * 86_400
  }

  static func parseCategoryRules(_ text: String) -> [(category: String, keywords: [String])] {
    var result: [(String, [String])] = []
    for rawLine in text.components(separatedBy: .newlines) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard !line.isEmpty else { continue }
      let parts = line.split(maxSplits: 1, whereSeparator: { $0 == ":" || $0 == "：" })
      guard parts.count == 2 else { continue }
      let name = String(parts[0]).trimmingCharacters(in: .whitespaces)
      let keywords = parts[1]
        .components(separatedBy: CharacterSet(charactersIn: ",，"))
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
      if !name.isEmpty && !keywords.isEmpty {
        result.append((name, keywords))
      }
    }
    return result
  }

  static func category(for app: String, rulesText: String = Settings.shared.categoryRulesText)
    -> String
  {
    var matcher = CategoryMatcher(rulesText: rulesText)
    return matcher.category(for: app)
  }

  static func defaultLogDirectory() -> String {
    let base = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask)[0]
    return base.appendingPathComponent("ActivityLogger/logs", isDirectory: true).path
  }

  private static func parseIgnoredKeywords(_ text: String) -> [String] {
    text
      .components(separatedBy: CharacterSet(charactersIn: "\n,"))
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
      .filter { !$0.isEmpty }
  }

  /// 判断某 App 是否命中忽略名单（O(1) 内存命中缓存）
  func isIgnored(_ app: String?) -> Bool {
    guard let app, !app.isEmpty else { return false }
    if app == "ActivityLogger" { return true }
    if let hit = ignoredAppCache[app] { return hit }
    let lower = app.lowercased()
    let matched = cachedIgnoredKeywords.contains { lower.contains($0) }
    if ignoredAppCache.count < 512 {
      ignoredAppCache[app] = matched
    }
    return matched
  }

  func applyAppearance() {
    let apply: () -> Void = { NSApp?.appearance = self.appearanceMode.nsAppearance }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }

  func applyRemoteAppearance(_ raw: String) {
    guard syncSuiteAppearance, let mapped = AppearanceMode(rawValue: raw), mapped != appearanceMode else { return }
    isApplyingRemoteAppearance = true
    appearanceMode = mapped
    isApplyingRemoteAppearance = false
  }

  /// 与当前持久化状态对齐开机启动项
  func syncLaunchAtLogin() {
    applyLaunchAtLogin(enabled: launchAtLogin)
  }

  func applyLaunchAtLogin(enabled: Bool) {
    do {
      if enabled {
        if SMAppService.mainApp.status != .enabled {
          try SMAppService.mainApp.register()
        }
      } else {
        if SMAppService.mainApp.status == .enabled {
          try SMAppService.mainApp.unregister()
        }
      }
    } catch {
      NSLog("[ActivityLogger] toggle launch-at-login failed: \(error.localizedDescription)")
    }
  }
}
