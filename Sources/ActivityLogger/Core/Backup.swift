import CommonCrypto
import CryptoKit
import Foundation
import Security

/// 使用用户口令加密导出/导入单文件备份包（.albak），方便换机迁移。
/// 导出时解密为允许的统计事件再以口令重新加密；导入时用当前机器钥匙串密钥重新加密写入 .al2。
enum BackupManager {
  struct Envelope: Codable {
    let version: Int
    let createdAt: String
    let salt: Data
    let iterations: UInt32
    let sealed: Data
  }

  private struct Payload: Codable {
    let events: [LogEvent]
  }

  struct ImportResult {
    let imported: Int
    let skippedDuplicates: Int
  }

  struct MigrationResult {
    let migratedFiles: Int
    let migratedEvents: Int
    let skippedLines: Int
    let archiveDirectory: URL?
  }

  enum BackupError: LocalizedError {
    case emptyPassword
    case passwordTooShort
    case unsupportedVersion
    case wrongPasswordOrCorrupt
    case invalidFile

    var errorDescription: String? {
      switch self {
      case .emptyPassword: return "请输入备份口令。"
      case .passwordTooShort: return "口令至少需要 6 个字符。"
      case .unsupportedVersion: return "不支持的备份文件版本。"
      case .wrongPasswordOrCorrupt: return "口令错误或备份文件已损坏。"
      case .invalidFile: return "备份文件格式无效。"
      }
    }
  }

  static let defaultIterations: UInt32 = 200_000

  static func deriveKey(password: String, salt: Data, iterations: UInt32 = defaultIterations) throws
    -> SymmetricKey
  {
    let pwData = Data(password.utf8)
    var derived = [UInt8](repeating: 0, count: 32)
    let status = pwData.withUnsafeBytes { pwBytes in
      salt.withUnsafeBytes { saltBytes in
        CCKeyDerivationPBKDF(
          CCPBKDFAlgorithm(kCCPBKDF2),
          pwBytes.bindMemory(to: Int8.self).baseAddress,
          pwData.count,
          saltBytes.bindMemory(to: UInt8.self).baseAddress,
          salt.count,
          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
          iterations,
          &derived,
          derived.count
        )
      }
    }
    guard status == kCCSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return SymmetricKey(data: derived)
  }

  private static func randomSalt(count: Int = 16) throws -> Data {
    var bytes = [UInt8](repeating: 0, count: count)
    let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
    guard status == errSecSuccess else {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
    return Data(bytes)
  }

  static func eventFingerprint(_ event: LogEvent) -> String {
    [
      event.time,
      event.type,
      event.app ?? "",
      event.keyCount.map(String.init) ?? "",
      event.seconds.map(String.init) ?? "",
      event.project ?? "",
      event.note ?? "",
    ].joined(separator: "\u{1F}")
  }

  static func readAllEvents(from archive: Archive, requireKeyIfEncrypted: Bool = false) throws
    -> (events: [LogEvent], skipped: Int)
  {
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(
      at: archive.directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
      options: [.skipsHiddenFiles])
    else {
      return ([], 0)
    }

    let sortedItems = items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
    let hasEncrypted = sortedItems.contains { $0.pathExtension.lowercased() == "al2" }
    let secret: SymmetricKey?
    if hasEncrypted && requireKeyIfEncrypted {
      secret = try archive.key(false)
    } else {
      secret = try? archive.key(false)
    }

    var events: [LogEvent] = []
    var skipped = 0
    let decoder = JSONDecoder()

    for url in sortedItems {
      let ext = url.pathExtension.lowercased()
      guard ext == "al2" || ext == "jsonl" else { continue }
      guard let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
        attrs.isRegularFile == true, attrs.isSymbolicLink != true
      else { continue }
      guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
      for line in bytes.split(separator: 10) {
        do {
          let data: Data
          if ext == "al2" {
            guard let secret else { throw CocoaError(.fileReadNoPermission) }
            guard let raw = Data(base64Encoded: Data(line)) else {
              throw CocoaError(.fileReadCorruptFile)
            }
            data = try AES.GCM.open(AES.GCM.SealedBox(combined: raw), using: secret)
          } else {
            data = Data(line)
          }
          if let row = try Activity.decode(data, decoder: decoder) {
            events.append(
              LogEvent(
                time: row.date.iso8601MS,
                type: row.kind.rawValue,
                app: row.app.isEmpty ? nil : row.app,
                keyCount: row.kind == .typing ? row.keys : nil,
                seconds: row.kind.isOperation ? nil : row.seconds,
                project: row.kind == .journal && !row.project.isEmpty ? row.project : nil,
                note: row.kind == .journal && !row.note.isEmpty ? row.note : nil
              )
            )
          }
        } catch {
          skipped += 1
        }
      }
    }
    return (events, skipped)
  }

  static func exportBackup(
    from archive: Archive, to destination: URL, password: String,
    iterations: UInt32 = defaultIterations
  ) throws -> Int {
    guard !password.isEmpty else { throw BackupError.emptyPassword }
    guard password.count >= 6 else { throw BackupError.passwordTooShort }
    let (events, _) = try readAllEvents(from: archive, requireKeyIfEncrypted: true)
    let salt = try randomSalt()
    let key = try deriveKey(password: password, salt: salt, iterations: iterations)
    let plaintext = try JSONEncoder().encode(Payload(events: events))
    guard let sealed = try AES.GCM.seal(plaintext, using: key).combined else {
      throw CocoaError(.fileWriteUnknown)
    }
    let envelope = Envelope(
      version: 1,
      createdAt: Date().iso8601MS,
      salt: salt,
      iterations: iterations,
      sealed: sealed
    )
    let encoded = try JSONEncoder().encode(envelope)
    try encoded.write(to: destination, options: .atomic)
    return events.count
  }

  static func importBackup(from source: URL, into archive: Archive, password: String) throws
    -> ImportResult
  {
    guard !password.isEmpty else { throw BackupError.emptyPassword }
    let raw = try Data(contentsOf: source)
    let envelope: Envelope
    do {
      envelope = try JSONDecoder().decode(Envelope.self, from: raw)
    } catch {
      throw BackupError.invalidFile
    }
    guard envelope.version == 1 else { throw BackupError.unsupportedVersion }
    guard !envelope.salt.isEmpty, (1_000...2_000_000).contains(envelope.iterations) else {
      throw BackupError.invalidFile
    }
    let key = try deriveKey(
      password: password, salt: envelope.salt, iterations: envelope.iterations)
    let plaintext: Data
    do {
      plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key)
    } catch {
      throw BackupError.wrongPasswordOrCorrupt
    }
    let payload: Payload
    do {
      payload = try JSONDecoder().decode(Payload.self, from: plaintext)
    } catch {
      throw BackupError.invalidFile
    }

    // 仅解密与待导入事件涉及相同日期的现有日志文件来去重，并用 appendBatch 一次性按日落盘。
    var targetDayKeys = Set<String>()
    for event in payload.events {
      if let d = Date.parse(event.time) {
        targetDayKeys.insert(d.dayKey)
      }
    }
    var seen = Set<String>()
    if !targetDayKeys.isEmpty {
      let fm = FileManager.default
      let decoder = JSONDecoder()
      for dk in targetDayKeys {
        for ext in ["jsonl", "al2"] {
          let file = archive.directory.appendingPathComponent("\(dk).\(ext)")
          guard fm.fileExists(atPath: file.path) else { continue }
          try? archive.readFile(
            file, ext: ext, decoder: decoder,
            onRow: { row in
              let evt = LogEvent(
                time: row.date.iso8601MS,
                type: row.kind.rawValue,
                app: row.app.isEmpty ? nil : row.app,
                keyCount: row.kind == .typing ? row.keys : nil,
                seconds: row.kind.isOperation ? nil : row.seconds,
                project: row.kind == .journal && !row.project.isEmpty ? row.project : nil,
                note: row.kind == .journal && !row.note.isEmpty ? row.note : nil
              )
              seen.insert(eventFingerprint(evt))
            },
            onSkip: {}
          )
        }
      }
    }

    var toImport: [LogEvent] = []
    toImport.reserveCapacity(payload.events.count)
    var duplicates = 0
    for event in payload.events {
      let fp = eventFingerprint(event)
      if seen.contains(fp) {
        duplicates += 1
        continue
      }
      seen.insert(fp)
      toImport.append(event)
    }
    try archive.appendBatch(toImport)
    return ImportResult(imported: toImport.count, skippedDuplicates: duplicates)
  }

  /// 一次性将旧版明文 .jsonl 中的统计字段安全转存为加密 .al2。
  /// 成功后将旧 .jsonl 移动到 <目录>/legacy-migrated/ 下保留，不直接删除。
  static func migrateLegacyJSONL(in archive: Archive) throws -> MigrationResult {
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(
      at: archive.directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
      options: [.skipsHiddenFiles])
    else {
      return MigrationResult(
        migratedFiles: 0, migratedEvents: 0, skippedLines: 0, archiveDirectory: nil)
    }
    let jsonlFiles = items.filter { $0.pathExtension.lowercased() == "jsonl" }.sorted {
      $0.lastPathComponent < $1.lastPathComponent
    }
    guard !jsonlFiles.isEmpty else {
      return MigrationResult(
        migratedFiles: 0, migratedEvents: 0, skippedLines: 0, archiveDirectory: nil)
    }

    // 仅从 .al2 构建已有指纹集合，避免把待迁移的旧 .jsonl 当作已存在记录而跳过。
    var seen = Set<String>()
    if let secret = try? archive.key(false) {
      let decoder = JSONDecoder()
      for url in items where url.pathExtension.lowercased() == "al2" {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
        for line in bytes.split(separator: 10) {
          guard let raw = Data(base64Encoded: Data(line)),
            let data = try? AES.GCM.open(AES.GCM.SealedBox(combined: raw), using: secret),
            let row = try? Activity.decode(data, decoder: decoder)
          else { continue }
          let evt = LogEvent(
            time: row.date.iso8601MS,
            type: row.kind.rawValue,
            app: row.app.isEmpty ? nil : row.app,
            keyCount: row.kind == .typing ? row.keys : nil,
            seconds: row.kind.isOperation ? nil : row.seconds,
            project: row.kind == .journal && !row.project.isEmpty ? row.project : nil,
            note: row.kind == .journal && !row.note.isEmpty ? row.note : nil
          )
          seen.insert(eventFingerprint(evt))
        }
      }
    }
    let backupDir = archive.directory.appendingPathComponent("legacy-migrated", isDirectory: true)
    try fm.createDirectory(
      at: backupDir, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])

    var migratedFiles = 0
    var migratedEvents = 0
    var skippedLines = 0
    let decoder = JSONDecoder()

    for url in jsonlFiles {
      guard let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
        attrs.isRegularFile == true, attrs.isSymbolicLink != true
      else { continue }
      let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
      var fileEvents: [LogEvent] = []
      for line in bytes.split(separator: 10) {
        do {
          if let row = try Activity.decode(Data(line), decoder: decoder) {
            let evt = LogEvent(
              time: row.date.iso8601MS,
              type: row.kind.rawValue,
              app: row.app.isEmpty ? nil : row.app,
              keyCount: row.kind == .typing ? row.keys : nil,
              seconds: row.kind.isOperation ? nil : row.seconds,
              project: row.kind == .journal && !row.project.isEmpty ? row.project : nil,
              note: row.kind == .journal && !row.note.isEmpty ? row.note : nil
            )
            fileEvents.append(evt)
          }
        } catch {
          skippedLines += 1
        }
      }
      var toMigrate: [LogEvent] = []
      toMigrate.reserveCapacity(fileEvents.count)
      for event in fileEvents {
        let fp = eventFingerprint(event)
        if !seen.contains(fp) {
          seen.insert(fp)
          toMigrate.append(event)
        }
      }
      try archive.appendBatch(toMigrate)
      migratedEvents += toMigrate.count
      var target = backupDir.appendingPathComponent(url.lastPathComponent)
      if fm.fileExists(atPath: target.path) {
        let stamped = "\(Int(Date().timeIntervalSince1970))-\(url.lastPathComponent)"
        target = backupDir.appendingPathComponent(stamped)
      }
      try fm.moveItem(at: url, to: target)
      migratedFiles += 1
    }
    return MigrationResult(
      migratedFiles: migratedFiles,
      migratedEvents: migratedEvents,
      skippedLines: skippedLines,
      archiveDirectory: migratedFiles > 0 ? backupDir : nil
    )
  }
}
