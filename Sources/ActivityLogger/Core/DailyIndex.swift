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

  /// 一次性扫描目录构造所有日文件的指纹映射，避免逐天多次 stat 系统调用。
  private static func buildFingerprintMap(in directory: URL) -> [String: String] {
    let fm = FileManager.default
    guard
      let items = try? fm.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
        options: [.skipsHiddenFiles]
      )
    else { return [:] }

    var perDay: [String: (jsonl: String?, al2: String?)] = [:]
    for url in items {
      let ext = url.pathExtension
      guard ext == "jsonl" || ext == "al2" else { continue }
      let stem = url.deletingPathExtension().lastPathComponent
      guard stem.count == 10 else { continue }
      guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
      else { continue }
      let size = vals.fileSize ?? 0
      let mtime = vals.contentModificationDate?.timeIntervalSince1970 ?? 0
      let token = "\(ext):\(size):\(Int64((mtime * 1000).rounded()))"
      var slot = perDay[stem] ?? (nil, nil)
      if ext == "jsonl" {
        slot.jsonl = token
      } else {
        slot.al2 = token
      }
      perDay[stem] = slot
    }

    var map: [String: String] = [:]
    map.reserveCapacity(perDay.count)
    for (stem, slot) in perDay {
      switch (slot.jsonl, slot.al2) {
      case let (j?, a?): map[stem] = "\(j)|\(a)"
      case let (j?, nil): map[stem] = j
      case let (nil, a?): map[stem] = a
      case (nil, nil): break
      }
    }
    return map
  }

  /// 对大范围区间优先命中历史日期的加密聚合缓存，并对未命中日期按文件单次读取分桶，消除 3x 重复解密。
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
    let fpMap = buildFingerprintMap(in: archive.directory)
    var dirty = false
    let res = summarizeSingle(
      interval: interval, archive: archive, rulesText: rulesText,
      todayKey: todayKey, fpMap: fpMap, cache: &cache, dirty: &dirty)
    if dirty, let secret {
      saveCache(cache, to: fileURL, key: secret)
    }
    return res
  }

  /// 一次加解密缓存文件，同时计算 current 与 previous 两个周期。
  static func summarizePair(
    current: DateInterval,
    previous: DateInterval,
    archive: Archive,
    rulesText: String,
    todayKey: String = Date().dayKey
  ) -> (current: QueryResult, previous: QueryResult) {
    let hash = rulesHash(rulesText)
    let fileURL = cacheURL(for: archive.directory)
    let secret = try? archive.key(false)
    var cache = secret.map { loadCache(from: fileURL, key: $0, expectedRulesHash: hash) }
      ?? DailyIndexCache(version: 1, rulesHash: hash, entries: [:])
    let fpMap = buildFingerprintMap(in: archive.directory)
    var dirty = false
    let cur = summarizeSingle(
      interval: current, archive: archive, rulesText: rulesText,
      todayKey: todayKey, fpMap: fpMap, cache: &cache, dirty: &dirty)
    let prev = summarizeSingle(
      interval: previous, archive: archive, rulesText: rulesText,
      todayKey: todayKey, fpMap: fpMap, cache: &cache, dirty: &dirty)
    if dirty, let secret {
      saveCache(cache, to: fileURL, key: secret)
    }
    return (cur, prev)
  }

  private static func summarizeSingle(
    interval: DateInterval,
    archive: Archive,
    rulesText: String,
    todayKey: String,
    fpMap: [String: String],
    cache: inout DailyIndexCache,
    dirty: inout Bool
  ) -> QueryResult {
    var merged = Summary()
    var hits = 0
    var misses = 0
    let cal = Period.calendar

    struct MissedDay {
      let dayKey: String
      let dayStart: Date
      let fp: String
      let isHistorical: Bool
      let prevKey: String
      let nextKey: String
    }

    var missedDays: [MissedDay] = []
    var neededFileKeys = Set<String>()

    for day in interval.days {
      let dayKey = day.dayKey
      let dayStart = cal.startOfDay(for: day)
      let prevKey = cal.date(byAdding: .day, value: -1, to: dayStart)?.dayKey ?? ""
      let nextKey = cal.date(byAdding: .day, value: 1, to: dayStart)?.dayKey ?? ""
      let dayFP = fpMap[dayKey] ?? ""
      let prevFP = fpMap[prevKey] ?? ""
      let nextFP = fpMap[nextKey] ?? ""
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

      missedDays.append(
        MissedDay(
          dayKey: dayKey, dayStart: dayStart, fp: fp, isHistorical: isHistorical,
          prevKey: prevKey, nextKey: nextKey))
      if !prevFP.isEmpty { neededFileKeys.insert(prevKey) }
      if !dayFP.isEmpty { neededFileKeys.insert(dayKey) }
      if !nextFP.isEmpty { neededFileKeys.insert(nextKey) }
    }

    var skippedTotal = 0
    var failures: [String] = []
    var seenFailures = Set<String>()

    if !missedDays.isEmpty {
      let missedDayStarts = Set(missedDays.map(\.dayStart))
      var rowsByDay: [Date: [Activity]] = [:]
      var fileHadError = Set<String>()
      let decoder = JSONDecoder()
      let fm = FileManager.default

      for fileKey in neededFileKeys.sorted() {
        for ext in ["jsonl", "al2"] {
          let file = archive.directory.appendingPathComponent("\(fileKey).\(ext)")
          guard fm.fileExists(atPath: file.path) else { continue }
          var fileSkipped = 0
          do {
            try archive.readFile(
              file, ext: ext, decoder: decoder,
              onRow: { row in
                let ds = cal.startOfDay(for: row.date)
                if missedDayStarts.contains(ds) {
                  rowsByDay[ds, default: []].append(row)
                }
              },
              onSkip: { fileSkipped += 1 }
            )
            if fileSkipped > 0 {
              skippedTotal += fileSkipped
              fileHadError.insert(fileKey)
            }
          } catch {
            fileHadError.insert(fileKey)
            let msg = "\(file.lastPathComponent) · \(error.localizedDescription)"
            if seenFailures.insert(msg).inserted {
              failures.append(msg)
            }
          }
        }
      }

      for m in missedDays {
        let dayRows = rowsByDay[m.dayStart] ?? []
        let daySummary = Summary(dayRows, rulesText: rulesText)
        let entry = DailySummaryEntry(
          dayKey: m.dayKey,
          fingerprint: m.fp,
          totals: daySummary.totals,
          hours: daySummary.hours,
          apps: daySummary.apps,
          categories: daySummary.categories,
          projects: daySummary.projects,
          appSwitches: daySummary.appSwitches,
          hourlySwitches: daySummary.hourlySwitches,
          focusBlocks: daySummary.focusBlocks
        )
        merged.merge(entry: entry, dayStart: m.dayStart)
        misses += 1
        let clean =
          !fileHadError.contains(m.dayKey)
          && !fileHadError.contains(m.prevKey)
          && !fileHadError.contains(m.nextKey)
        if m.isHistorical && clean {
          cache.entries[m.dayKey] = entry
          dirty = true
        }
      }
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
