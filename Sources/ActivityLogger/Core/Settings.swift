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
    static let isPaused = "isPaused"
    static let launchAtLogin = "launchAtLogin"
  }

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
    didSet { defaults.set(thresholdMB, forKey: Keys.thresholdMB) }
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
    didSet { defaults.set(ignoredAppsText, forKey: Keys.ignoredAppsText) }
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

  var thresholdBytes: Int64 {
    Int64((min(1_000_000, max(1, thresholdMB)) * 1024 * 1024).rounded())
  }

  private init() {
    let d = UserDefaults.standard
    // 首次启动的默认值
    d.register(defaults: [
      Keys.thresholdMB: 30.0,
      Keys.recordMouse: true,
      Keys.recordCopy: true,
      Keys.recordTyping: true,
      Keys.idleFlushSeconds: 2.5,
      Keys.ignoredAppsText: "1Password\nBitwarden\n钥匙串\n密码\nPasswords\nKeychain",
      Keys.isPaused: false,
      Keys.launchAtLogin: false,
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
    self.ignoredAppsText = d.string(forKey: Keys.ignoredAppsText) ?? ""
    self.isPaused = d.bool(forKey: Keys.isPaused)
    self.launchAtLogin = d.bool(forKey: Keys.launchAtLogin)
  }

  static func defaultLogDirectory() -> String {
    let base = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask)[0]
    return base.appendingPathComponent("ActivityLogger/logs", isDirectory: true).path
  }

  /// 判断某 App 是否命中忽略名单
  func isIgnored(_ app: String?) -> Bool {
    guard let app, !app.isEmpty else { return false }
    if app == "ActivityLogger" { return true }
    let lower = app.lowercased()
    let keywords =
      ignoredAppsText
      .components(separatedBy: CharacterSet(charactersIn: "\n,"))
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    return keywords.contains { lower.contains($0.lowercased()) }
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
