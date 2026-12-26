import CryptoKit
import Foundation
import Security

/// 所有密钥访问都在 writer 串行队列中进行，密钥不写入设置或日志目录。
final class LocalKey {
  private let service: String
  init(service: String = "com.local.activitylogger.log-v2") { self.service = service }
  private var cached: SymmetricKey?

  func get(create: Bool) throws -> SymmetricKey {
    if let cached { return cached }
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: NSUserName(),
    ]
    var result: CFTypeRef?
    var lookup = query
    lookup[kSecReturnData as String] = true
    let status = SecItemCopyMatching(lookup as CFDictionary, &result)
    if status == errSecSuccess {
      guard let bytes = result as? Data, bytes.count == 32 else {
        throw CocoaError(.fileReadCorruptFile)
      }
      let key = SymmetricKey(data: bytes)
      cached = key
      return key
    }
    guard status == errSecItemNotFound && create else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    let key = SymmetricKey(size: .bits256)
    var item = query
    item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let added = SecItemAdd(item as CFDictionary, nil)
    if added == errSecDuplicateItem {
      var retryResult: CFTypeRef?
      let retryStatus = SecItemCopyMatching(lookup as CFDictionary, &retryResult)
      if retryStatus == errSecSuccess, let bytes = retryResult as? Data, bytes.count == 32 {
        let existingKey = SymmetricKey(data: bytes)
        cached = existingKey
        return existingKey
      }
    }
    guard added == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(added))
    }
    cached = key
    return key
  }
}

struct History {
  var rows = [Activity]()
  var skipped = 0
  var failures = [String]()
  var warning: String? {
    var parts = [String]()
    if skipped > 0 { parts.append("已跳过 \(skipped) 行损坏或无法解密的记录") }
    if let first = failures.first { parts.append("\(failures.count) 个文件无法读取，\(first)") }
    return parts.isEmpty ? nil : parts.joined(separator: "。")
  }
}

struct Archive {
  let directory: URL
  let key: (Bool) throws -> SymmetricKey

  @discardableResult
  func append(_ event: LogEvent) throws -> Int {
    guard let date = Date.parse(event.time) else { throw CocoaError(.fileWriteInvalidFileName) }
    let file = directory.appendingPathComponent(date.dayKey + ".al2")
    let manager = FileManager.default
    try manager.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let secret = try key(!manager.fileExists(atPath: file.path))
    let data = try JSONEncoder().encode(event)
    guard let sealed = try AES.GCM.seal(data, using: secret).combined else {
      throw CocoaError(.fileWriteUnknown)
    }
    var line = sealed.base64EncodedData()
    line.append(10)
    let descriptor = open(file.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o600)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var info = stat()
    guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1
    else {
      throw CocoaError(.fileWriteNoPermission)
    }
    try handle.write(contentsOf: line)
    try handle.close()
    return line.count
  }

  func read(_ interval: DateInterval) -> History {
    var history = History()
    let decoder = JSONDecoder()
    // 旧版本按写入时本地日期分文件。覆盖跨午夜和时区变化，再按事件时间过滤。
    let calendar = Period.calendar
    let prevDay = calendar.date(byAdding: .day, value: -1, to: interval.start) ?? interval.start
    let rawDates = [prevDay] + interval.days + [interval.end]
    var seenKeys = Set<String>()
    let dayKeys = rawDates.map(\.dayKey).filter { seenKeys.insert($0).inserted }
    for keyName in dayKeys {
      for ext in ["jsonl", "al2"] {
        let file = directory.appendingPathComponent(keyName + "." + ext)
        guard FileManager.default.fileExists(atPath: file.path) else { continue }
        do {
          let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
          guard attrs.isRegularFile == true && attrs.isSymbolicLink != true else {
            throw CocoaError(.fileReadNoPermission)
          }
          let secret = ext == "al2" ? try key(false) : nil
          let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
          for line in bytes.split(separator: 10) {
            do {
              let data: Data
              if let secret {
                guard let raw = Data(base64Encoded: Data(line)) else {
                  throw CocoaError(.fileReadCorruptFile)
                }
                data = try AES.GCM.open(AES.GCM.SealedBox(combined: raw), using: secret)
              } else {
                data = Data(line)
              }
              if let row = try Activity.decode(data, decoder: decoder),
                row.date >= interval.start, row.date < interval.end
              {
                history.rows.append(row)
              }
            } catch { history.skipped += 1 }
          }
        } catch {
          history.failures.append("\(file.lastPathComponent) · \(error.localizedDescription)")
        }
      }
    }
    history.rows.sort { $0.date > $1.date }
    return history
  }
}

final class LogWriter {
  static let shared = LogWriter()
  private let queue = DispatchQueue(label: "com.local.activitylogger.writer")
  private let reader = DispatchQueue(label: "com.local.activitylogger.reader", qos: .userInitiated)
  private let local = LocalKey()

  private init() {}

  func append(_ event: LogEvent, done: ((Bool) -> Void)? = nil) {
    let path = Settings.shared.logDirectory
    queue.async {
      do {
        let archive = Archive(directory: URL(fileURLWithPath: path), key: self.local.get)
        let size = try archive.append(event)
        DispatchQueue.main.async {
          if path == Settings.shared.logDirectory {
            StorageMeter.shared.noteAppended(Int64(size))
            StatsStore.shared.accept(event)
          }
          done?(true)
        }
      } catch {
        DispatchQueue.main.async {
          StatsStore.shared.reportError("加密保存失败，未写入明文。\(error.localizedDescription)")
          done?(false)
        }
      }
    }
  }

  func read(_ interval: DateInterval, forMenu: Bool = false, done: @escaping (History) -> Void) {
    let path = Settings.shared.logDirectory
    queue.async {
      let dir = URL(fileURLWithPath: path)
      if forMenu {
        // 与追加操作保持顺序，避免恢复今日统计时重复计数。
        let snapshot = Archive(directory: dir, key: self.local.get).read(interval)
        DispatchQueue.main.async { done(snapshot) }
      } else {
        let secret = Result { try self.local.get(create: false) }
        self.reader.async {
          let snapshot = Archive(directory: dir, key: { _ in try secret.get() }).read(interval)
          DispatchQueue.main.async { done(snapshot) }
        }
      }
    }
  }

  func drain() { queue.sync {} }

  func summarize(
    current: DateInterval, previous: DateInterval, rulesText: String,
    done: @escaping (Report, String?) -> Void
  ) {
    let path = Settings.shared.logDirectory
    queue.async {
      let dir = URL(fileURLWithPath: path)
      let secret = Result { try self.local.get(create: false) }
      self.reader.async {
        let archive = Archive(directory: dir, key: { _ in try secret.get() })
        let curRes = DailyIndex.summarize(interval: current, archive: archive, rulesText: rulesText)
        let prevRes = DailyIndex.summarize(
          interval: previous, archive: archive, rulesText: rulesText)
        let report = Report(
          summary: curRes.summary, previous: prevRes.summary, period: current, priorPeriod: previous
        )
        let warning = curRes.warning ?? prevRes.warning
        DispatchQueue.main.async { done(report, warning) }
      }
    }
  }

  func clearDailyIndex(done: (() -> Void)? = nil) {
    let path = Settings.shared.logDirectory
    queue.async {
      self.reader.async {
        DailyIndex.clear(in: URL(fileURLWithPath: path))
        DispatchQueue.main.async { done?() }
      }
    }
  }

  func exportBackup(to url: URL, password: String, done: @escaping (Result<Int, Error>) -> Void) {
    let path = Settings.shared.logDirectory
    queue.async {
      let archive = Archive(directory: URL(fileURLWithPath: path), key: self.local.get)
      let result = Result {
        try BackupManager.exportBackup(from: archive, to: url, password: password)
      }
      DispatchQueue.main.async { done(result) }
    }
  }

  func importBackup(
    from url: URL, password: String, done: @escaping (Result<BackupManager.ImportResult, Error>) -> Void
  ) {
    let path = Settings.shared.logDirectory
    queue.async {
      let archive = Archive(directory: URL(fileURLWithPath: path), key: self.local.get)
      let result = Result {
        try BackupManager.importBackup(from: url, into: archive, password: password)
      }
      DispatchQueue.main.async {
        if case .success = result {
          StatsStore.shared.restore(force: true)
          StorageMeter.shared.rescan()
        }
        done(result)
      }
    }
  }

  func migrateLegacyJSONL(done: @escaping (Result<BackupManager.MigrationResult, Error>) -> Void) {
    let path = Settings.shared.logDirectory
    queue.async {
      let archive = Archive(directory: URL(fileURLWithPath: path), key: self.local.get)
      let result = Result { try BackupManager.migrateLegacyJSONL(in: archive) }
      DispatchQueue.main.async {
        if case .success = result {
          StatsStore.shared.restore(force: true)
          StorageMeter.shared.rescan()
        }
        done(result)
      }
    }
  }
}
