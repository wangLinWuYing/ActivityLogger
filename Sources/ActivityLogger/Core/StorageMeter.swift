import AppKit
import Foundation
import UserNotifications

/// 统计记录文件夹总大小；超过阈值时发系统通知并让菜单栏图标变红。
/// 按用户决策：只提醒，绝不删除任何数据。
final class StorageMeter: ObservableObject {
  static let shared = StorageMeter()

  @Published var totalBytes: Int64 = 0
  @Published var overLimit = false

  private var timer: Timer?
  /// 上一次发提醒的日期（yyyy-MM-dd），实现“超限期间每天最多提醒一次”
  private var lastAlertDay: String?

  private init() {}

  func start() {
    timer?.invalidate()
    rescan()
    let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
      self?.rescan()
    }
    timer.tolerance = 15.0
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    requestNotificationAuthorization()
  }

  func reevaluate() {
    DispatchQueue.main.async {
      self.evaluate()
    }
  }

  /// LogWriter 每写入一条实时累加，保证接近阈值时反应及时
  func noteAppended(_ bytes: Int64) {
    DispatchQueue.main.async {
      self.totalBytes += bytes
      self.evaluate()
    }
  }

  func rescan() {
    let path = Settings.shared.logDirectory
    DispatchQueue.global(qos: .utility).async {
      let size = Self.directorySize(path)
      DispatchQueue.main.async {
        guard Settings.shared.logDirectory == path else { return }
        self.totalBytes = size
        self.evaluate()
      }
    }
  }

  private func evaluate() {
    let limit = Settings.shared.thresholdBytes
    if totalBytes > limit {
      let today = Date().dayKey
      if !overLimit || lastAlertDay != today {
        overLimit = true
        lastAlertDay = today
        sendOverLimitNotification(bytes: totalBytes, limit: limit)
      }
    } else if overLimit {
      // 手动清理到阈值以下后复位，再次超限可重新提醒
      overLimit = false
      lastAlertDay = nil
    }
  }

  // MARK: - 目录大小

  static func directorySize(_ path: String) -> Int64 {
    let url = URL(fileURLWithPath: path, isDirectory: true)
    guard
      let enumerator = FileManager.default.enumerator(
        at: url,
        includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
        options: [.skipsHiddenFiles]
      )
    else { return 0 }

    var total: Int64 = 0
    for case let fileURL as URL in enumerator {
      if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
        values.isRegularFile == true
      {
        total += Int64(values.fileSize ?? 0)
      }
    }
    return total
  }

  /// 扫描文件名符合 yyyy-MM-dd.(al2|jsonl) 且早于指定天数的日志文件。
  /// 仅用于用户显式确认后的清理，不会自动调用。
  static func oldLogFiles(
    olderThanDays days: Int, in path: String, referenceDate: Date = Date()
  ) -> (files: [URL], bytes: Int64) {
    guard days > 0 else { return ([], 0) }
    guard let cutoff = Period.calendar.date(byAdding: .day, value: -days, to: referenceDate) else {
      return ([], 0)
    }
    let cutoffKey = cutoff.dayKey
    let dir = URL(fileURLWithPath: path, isDirectory: true)
    let fm = FileManager.default
    guard
      let items = try? fm.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
        options: [.skipsHiddenFiles])
    else { return ([], 0) }

    var matched: [URL] = []
    var total: Int64 = 0
    for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      let ext = url.pathExtension.lowercased()
      guard ext == "al2" || ext == "jsonl" else { continue }
      let stem = url.deletingPathExtension().lastPathComponent
      guard stem.count == 10, Self.isDayKey(stem), stem < cutoffKey,
        let attrs = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
        attrs.isRegularFile == true
      else { continue }
      matched.append(url)
      total += Int64(attrs.fileSize ?? 0)
    }
    return (matched, total)
  }

  private static func isDayKey(_ stem: String) -> Bool {
    let chars = Array(stem)
    guard chars.count == 10, chars[4] == "-", chars[7] == "-" else { return false }
    for (idx, ch) in chars.enumerated() where idx != 4 && idx != 7 {
      if !ch.isASCII || !ch.isNumber { return false }
    }
    return true
  }

  // MARK: - 通知

  private func requestNotificationAuthorization() {
    guard Bundle.main.bundleURL.pathExtension == "app" else { return }
    UNUserNotificationCenter.current()
      .requestAuthorization(options: [.alert, .sound]) { _, _ in }
  }

  private func sendOverLimitNotification(bytes: Int64, limit: Int64) {
    guard Bundle.main.bundleURL.pathExtension == "app" else { return }
    let content = UNMutableNotificationContent()
    content.title = "ActivityLogger：记录文件夹已超过容量阈值"
    content.body = String(
      format: "当前 %.2f MB，阈值 %.0f MB。按你的设置，数据原样保留、未做删除，可从菜单栏打开文件夹清理。",
      Double(bytes) / 1024 / 1024,
      Double(limit) / 1024 / 1024
    )
    let request = UNNotificationRequest(
      identifier: UUID().uuidString,
      content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { _ in }
  }
}
