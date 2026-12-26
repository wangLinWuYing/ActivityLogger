import CryptoKit
import Foundation

/// 按天加密缓存的轻量聚合索引，支撑年度热力图与跨月/跨年统计秒开。
/// 仅保存聚合数字与专注块时间戳，不含任何明细行或备注正文。
struct DailySummaryEntry: Codable {
  let dayKey: String
  let fingerprint: String
  let totals: Totals
  let hours: [Totals]
  let apps: [String: Totals]
  let categories: [String: Totals]
  let projects: [String: Int]
  let appSwitches: Int
  let hourlySwitches: [Int]
  let focusBlocks: [FocusBlock]
}

struct DailyIndexCache: Codable {
  let version: Int
  let rulesHash: String
  var entries: [String: DailySummaryEntry]
}

extension Summary {
  mutating func merge(entry: DailySummaryEntry, dayStart: Date) {
    totals.merge(entry.totals)
    days[dayStart, default: Totals()].merge(entry.totals)
    for h in 0..<min(24, entry.hours.count) {
      hours[h].merge(entry.hours[h])
    }
    for (app, stats) in entry.apps {
      apps[app, default: Totals()].merge(stats)
    }
    for (cat, stats) in entry.categories {
      categories[cat, default: Totals()].merge(stats)
    }
    for (project, secs) in entry.projects {
      projects[project, default: 0] += secs
    }
    appSwitches += entry.appSwitches
    for h in 0..<min(24, entry.hourlySwitches.count) {
      hourlySwitches[h] += entry.hourlySwitches[h]
    }
    focusBlocks.append(contentsOf: entry.focusBlocks)
  }
}

enum DailyIndex {
  struct QueryResult {
    let summary: Summary
    let warning: String?
    let cacheHits: Int
    let cacheMisses: Int
  }

  static func cacheURL(for logDirectory: URL) -> URL {
    logDirectory.appendingPathComponent(".cache/daily-index.al2idx")
  }

  static func rulesHash(_ rulesText: String) -> String {
    let digest = SHA256.hash(data: Data(rulesText.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  static func sourceFingerprint(for dayKey: String, in directory: URL) -> String {
    let fm = FileManager.default
    var parts: [String] = []
    for ext in ["jsonl", "al2"] {
      let url = directory.appendingPathComponent("\(dayKey).\(ext)")
      guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { continue }
      let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
      let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
      parts.append("\(ext):\(size):\(Int64((mtime * 1000).rounded()))")
    }
    return parts.joined(separator: "|")
  }

  static func loadCache(from url: URL, key: SymmetricKey, expectedRulesHash: String)
    -> DailyIndexCache
  {
    guard let raw = try? Data(contentsOf: url),
      let box = try? AES.GCM.SealedBox(combined: raw),
      let plain = try? AES.GCM.open(box, using: key),
      let cache = try? JSONDecoder().decode(DailyIndexCache.self, from: plain),
      cache.version == 1,
      cache.rulesHash == expectedRulesHash
    else {
      return DailyIndexCache(version: 1, rulesHash: expectedRulesHash, entries: [:])
    }
    return cache
  }

  static func saveCache(_ cache: DailyIndexCache, to url: URL, key: SymmetricKey) {
    let fm = FileManager.default
    do {
      try fm.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      let plain = try JSONEncoder().encode(cache)
      guard let sealed = try AES.GCM.seal(plain, using: key).combined else { return }
      try sealed.write(to: url, options: .atomic)
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    } catch {
      // 缓存写入失败不影响主流程
    }
  }

  static func clear(in logDirectory: URL) {
    try? FileManager.default.removeItem(at: cacheURL(for: logDirectory))
  }

  /// 对大范围区间优先命中历史日期的加密聚合缓存，大幅加速年度热力图与长周期统计。
  static func summarize(
    interval: DateInterval,
    archive: Archive,
    rulesText: String,
    todayKey: String = Date().dayKey
  ) -> QueryResult {
    let hash = rulesHash(rulesText)
    let fileURL = cacheURL(for: archive.directory)
    let secret = try? archive.key(false)
    var cache = secret.map { loadCache(from: fileURL, key: $0, expectedRulesHash: hash) }
      ?? DailyIndexCache(version: 1, rulesHash: hash, entries: [:])

    var merged = Summary()
    var dirty = false
    var hits = 0
    var misses = 0
    var skippedTotal = 0
    var failures: [String] = []
    let cal = Period.calendar

    var seenFailures = Set<String>()
    for day in interval.days {
      let dayKey = day.dayKey
      let dayStart = cal.startOfDay(for: day)
      let prevKey = cal.date(byAdding: .day, value: -1, to: dayStart)?.dayKey ?? ""
      let nextKey = cal.date(byAdding: .day, value: 1, to: dayStart)?.dayKey ?? ""
      let dayFP = sourceFingerprint(for: dayKey, in: archive.directory)
      let prevFP = sourceFingerprint(for: prevKey, in: archive.directory)
      let nextFP = sourceFingerprint(for: nextKey, in: archive.directory)
      let fp = "\(prevFP)|\(dayFP)|\(nextFP)"
      let isHistorical = dayKey < todayKey

      if isHistorical, let cached = cache.entries[dayKey], cached.fingerprint == fp {
        merged.merge(entry: cached, dayStart: dayStart)
        hits += 1
        continue
      }

      if dayFP.isEmpty && prevFP.isEmpty && nextFP.isEmpty {
        if isHistorical {
          let empty = DailySummaryEntry(
            dayKey: dayKey, fingerprint: fp, totals: Totals(),
            hours: Array(repeating: Totals(), count: 24),
            apps: [:], categories: [:], projects: [:],
            appSwitches: 0, hourlySwitches: Array(repeating: 0, count: 24), focusBlocks: [])
          cache.entries[dayKey] = empty
          dirty = true
        }
        misses += 1
        continue
      }

      let dayRange = Period.day.range(dayStart)
      let history = archive.read(dayRange)
      skippedTotal += history.skipped
      for f in history.failures where seenFailures.insert(f).inserted {
        failures.append(f)
      }
      let daySummary = Summary(history.rows, rulesText: rulesText)
      let entry = DailySummaryEntry(
        dayKey: dayKey,
        fingerprint: fp,
        totals: daySummary.totals,
        hours: daySummary.hours,
        apps: daySummary.apps,
        categories: daySummary.categories,
        projects: daySummary.projects,
        appSwitches: daySummary.appSwitches,
        hourlySwitches: daySummary.hourlySwitches,
        focusBlocks: daySummary.focusBlocks
      )
      merged.merge(entry: entry, dayStart: dayStart)
      misses += 1
      if isHistorical && history.skipped == 0 && history.failures.isEmpty {
        cache.entries[dayKey] = entry
        dirty = true
      }
    }

    if dirty, let secret {
      saveCache(cache, to: fileURL, key: secret)
    }

    var warningParts: [String] = []
    if skippedTotal > 0 { warningParts.append("已跳过 \(skippedTotal) 行损坏或无法解密的记录") }
    if let first = failures.first { warningParts.append("\(failures.count) 个文件无法读取，\(first)") }
    return QueryResult(
      summary: merged,
      warning: warningParts.isEmpty ? nil : warningParts.joined(separator: "。"),
      cacheHits: hits,
      cacheMisses: misses
    )
  }
}
