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
    try appendBatch([event])
  }

  /// 批量加密写入：按日期分组，每个日期文件只执行一次目录检查、编码器复用与 open/fstat/write/close。
  @discardableResult
  func appendBatch(_ events: [LogEvent]) throws -> Int {
    guard !events.isEmpty else { return 0 }
    let manager = FileManager.default
    try manager.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])

    var grouped: [String: [LogEvent]] = [:]
    var dayOrder: [String] = []
    for event in events {
      guard let date = Date.parse(event.time) else { throw CocoaError(.fileWriteInvalidFileName) }
      let dk = date.dayKey
      if grouped[dk] == nil { dayOrder.append(dk) }
      grouped[dk, default: []].append(event)
    }

    let encoder = JSONEncoder()
    var totalBytes = 0
    for dk in dayOrder {
      guard let dayEvents = grouped[dk], !dayEvents.isEmpty else { continue }
      let file = directory.appendingPathComponent(dk + ".al2")
      let secret = try key(!manager.fileExists(atPath: file.path))
      var buffer = Data()
      buffer.reserveCapacity(dayEvents.count * 180)
      for event in dayEvents {
        let data = try encoder.encode(event)
        guard let sealed = try AES.GCM.seal(data, using: secret).combined else {
          throw CocoaError(.fileWriteUnknown)
        }
        buffer.append(sealed.base64EncodedData())
        buffer.append(10)
      }
      let descriptor = open(file.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o600)
      guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
      let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
      var info = stat()
      guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1
      else {
        throw CocoaError(.fileWriteNoPermission)
      }
      try handle.write(contentsOf: buffer)
      try handle.close()
      totalBytes += buffer.count
    }
    return totalBytes
  }

  /// 零拷贝逐行读取单个文件（不构造整行切片数组，不复制每行 Data）。
  func readFile(
    _ file: URL, ext: String, decoder: JSONDecoder,
    onRow: (Activity) -> Void, onSkip: () -> Void
  ) throws {
    let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard attrs.isRegularFile == true && attrs.isSymbolicLink != true else {
      throw CocoaError(.fileReadNoPermission)
    }
    let secret = ext == "al2" ? try key(false) : nil
    let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
    bytes.withUnsafeBytes { rawBuf in
      guard let base = rawBuf.baseAddress else { return }
      let ptr = base.assumingMemoryBound(to: UInt8.self)
      let count = rawBuf.count
      var start = 0
      while start < count {
        var end = start
        while end < count && ptr[end] != 10 { end &+= 1 }
        let len = end - start
        if len > 0 {
          let slice = Data(
            bytesNoCopy: UnsafeMutableRawPointer(mutating: ptr.advanced(by: start)),
            count: len,
            deallocator: .none)
          do {
            let data: Data
            if let secret {
              guard let raw = Data(base64Encoded: slice) else {
                throw CocoaError(.fileReadCorruptFile)
              }
              data = try AES.GCM.open(AES.GCM.SealedBox(combined: raw), using: secret)
            } else {
              data = slice
            }
            if let row = try Activity.decode(data, decoder: decoder) {
              onRow(row)
            }
          } catch {
            onSkip()
          }
        }
        start = end &+ 1
      }
    }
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
    let fm = FileManager.default
    for keyName in dayKeys {
      for ext in ["jsonl", "al2"] {
        let file = directory.appendingPathComponent(keyName + "." + ext)
        guard fm.fileExists(atPath: file.path) else { continue }
        do {
          try readFile(
            file, ext: ext, decoder: decoder,
            onRow: { row in
              if row.date >= interval.start && row.date < interval.end {
                history.rows.append(row)
              }
            },
            onSkip: { history.skipped += 1 }
          )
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
        let pair = DailyIndex.summarizePair(
          current: current, previous: previous, archive: archive, rulesText: rulesText)
        let report = Report(
          summary: pair.current.summary, previous: pair.previous.summary,
          period: current, priorPeriod: previous)
        let warning = pair.current.warning ?? pair.previous.warning
        DispatchQueue.main.async { done(report, warning) }
      }
    }
  }

  /// 在后台 reader 队列完成读盘 + 过滤 + 两次 Summary 聚合，主线程零阻塞。
  func readAndBuildReport(
    current: DateInterval, previous: DateInterval, rulesText: String,
    done: @escaping ([Activity], Report, String?) -> Void
  ) {
    let path = Settings.shared.logDirectory
    queue.async {
      let dir = URL(fileURLWithPath: path)
      let secret = Result { try self.local.get(create: false) }
      self.reader.async {
        let archive = Archive(directory: dir, key: { _ in try secret.get() })
        let history = archive.read(DateInterval(start: previous.start, end: current.end))
        var rows: [Activity] = []
        var earlier: [Activity] = []
        rows.reserveCapacity(history.rows.count / 2)
        earlier.reserveCapacity(history.rows.count / 2)
        for row in history.rows {
          if row.date >= current.start && row.date < current.end {
            rows.append(row)
          } else if row.date >= previous.start && row.date < current.start {
            earlier.append(row)
          }
        }
        let report = Report(
          summary: Summary(rows, rulesText: rulesText),
          previous: Summary(earlier, rulesText: rulesText),
          period: current, priorPeriod: previous)
        DispatchQueue.main.async { done(rows, report, history.warning) }
      }
    }
  }

  /// 在后台用 DailyIndex 聚合上周简报（上周全为历史日期，缓存命中后几乎零开销）。
  func loadWeeklyBrief(
    spec: WeeklyBrief.WeekSpec, rulesText: String,
    done: @escaping (WeeklyBrief) -> Void
  ) {
    let path = Settings.shared.logDirectory
    queue.async {
      let dir = URL(fileURLWithPath: path)
      let secret = Result { try self.local.get(create: false) }
      self.reader.async {
        let archive = Archive(directory: dir, key: { _ in try secret.get() })
        let pair = DailyIndex.summarizePair(
          current: spec.current, previous: spec.prior, archive: archive, rulesText: rulesText)
        let brief = WeeklyBrief.build(
          currentSummary: pair.current.summary, priorSummary: pair.previous.summary, spec: spec)
        DispatchQueue.main.async { done(brief) }
      }
    }
  }

  /// 仅计算今日 Totals（不做排序、分类和专注块分析），在后台完成。
  func readTodayTotals(for date: Date, done: @escaping (Totals, String?) -> Void) {
    let path = Settings.shared.logDirectory
    let interval = Period.day.range(date)
    queue.async {
      let dir = URL(fileURLWithPath: path)
      let history = Archive(directory: dir, key: self.local.get).read(interval)
      var totals = Totals()
      for row in history.rows { totals.add(row) }
      DispatchQueue.main.async { done(totals, history.warning) }
    }
  }

  /// 用 DailyIndex 后台生成 7 天 WidgetSnapshot，避免每 30 秒全量解密 7 天日志。
  func buildWidgetSnapshot(
    now: Date, rulesText: String, done: @escaping (WidgetSnapshot) -> Void
  ) {
    let path = Settings.shared.logDirectory
    let interval = Period.last7Days.range(now)
    queue.async {
      let dir = URL(fileURLWithPath: path)
      let secret = Result { try self.local.get(create: false) }
      self.reader.async {
        let archive = Archive(directory: dir, key: { _ in try secret.get() })
        let res = DailyIndex.summarize(interval: interval, archive: archive, rulesText: rulesText)
        let snapshot = WidgetSnapshot.build(from: res.summary, now: now)
        DispatchQueue.main.async { done(snapshot) }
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
