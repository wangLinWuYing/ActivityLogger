import AppKit
import CryptoKit
import Security
import SwiftUI
import XCTest

@testable import ActivityLogger

final class ActivityTests: XCTestCase {
  private let now = Period.calendar.date(
    from: DateComponents(year: 2026, month: 12, day: 25, hour: 10))!
  private var dir: URL!
  private var store: Archive!

  override func setUp() {
    dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let key = SymmetricKey(size: .bits256)
    store = Archive(directory: dir, key: { _ in key })
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: dir)
  }

  private func example(_ type: String, keys: Int? = nil, seconds: Int? = nil) -> LogEvent {
    LogEvent(time: now.iso8601MS, type: type, app: "示例", keyCount: keys, seconds: seconds)
  }

  func testEncryptedRoundTripAndRestart() throws {
    try store.append(example("typing", keys: 23))
    try store.append(example("copy"))
    let restored = Archive(directory: dir, key: store.key)
    let file = dir.appendingPathComponent(now.dayKey + ".al2")
    let contents = try String(contentsOf: file)
    XCTAssertFalse(contents.contains("示例"))
    XCTAssertFalse(contents.contains("typing"))
    let mode =
      try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
    XCTAssertEqual(mode, 0o600)
    let rows = restored.read(Period.day.range(now))
    XCTAssertNil(rows.warning)
    let s = Summary(rows.rows)
    XCTAssertEqual(s.totals.keys, 23)
    XCTAssertEqual(s.totals.sessions, 1)
    XCTAssertEqual(s.totals.copies, 1)
    XCTAssertEqual(s.rankedApps, ["示例"])
  }

  func testWrongKeyAndNoPlaintextFallback() throws {
    let locked = Archive(directory: dir) { _ in throw CocoaError(.fileWriteNoPermission) }
    XCTAssertThrowsError(try locked.append(example("copy")))
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    try store.append(example("copy"))
    let wrong = Archive(directory: dir) { _ in SymmetricKey(size: .bits256) }
    let history = wrong.read(Period.day.range(now))
    XCTAssertEqual(history.skipped, 1)
    XCTAssertTrue(history.rows.isEmpty)
    XCTAssertNotNil(locked.read(Period.day.range(now)).warning)
  }

  func testOldRecordsDoNotExposeTextOrCountMalformedRows() throws {
    try store.append(example("doubleClick"))
    let old = """
      {"time":"\(now.iso8601MS)","type":"copy","text":"不应读取","app":"旧应用","note":"不应读取"}
      broken
      {"time":"\(now.iso8601MS)","type":"lifecycle","message":"start"}
      """
    try old.write(
      to: dir.appendingPathComponent(now.dayKey + ".jsonl"), atomically: true, encoding: .utf8)
    let result = store.read(Period.day.range(now))
    XCTAssertEqual(result.rows.count, 2)
    XCTAssertEqual(result.skipped, 1)
    XCTAssertFalse(result.rows.contains { $0.matches("不应读取") })
    XCTAssertFalse(CSV.render(result.rows).contains("不应读取"))
  }

  func testDayBoundaryAndWeekStart() throws {
    let day = Period.day.range(now)
    for dt in [
      day.start.addingTimeInterval(-1), day.start, day.end.addingTimeInterval(-1), day.end,
    ] {
      try store.append(LogEvent(time: dt.iso8601MS, type: "copy"))
    }
    XCTAssertEqual(store.read(day).rows.count, 2)
    XCTAssertEqual(Period.week.range(now).start.dayKey, "2026-12-21")
    XCTAssertEqual(Period.month.range(now).days.count, 31)
    XCTAssertEqual(Period.week.range(now).days.count, 7)
  }

  func testTimeEstimatesExcludeSleepAndMidnight() throws {
    let active = UsageMeter.sample(from: now, to: now.addingTimeInterval(15), idle: 299, app: "示例")
    let idle = UsageMeter.sample(from: now, to: now.addingTimeInterval(15), idle: 300, app: "示例")
    XCTAssertEqual(active?.type, "active")
    XCTAssertEqual(idle?.type, "idle")
    XCTAssertNil(idle?.app)
    XCTAssertNil(UsageMeter.sample(from: now, to: now.addingTimeInterval(100), idle: 99, app: "a"))
    let end = Period.day.range(now).end
    XCTAssertNil(UsageMeter.sample(from: end.addingTimeInterval(-10), to: end, idle: 0, app: "a"))
  }

  func testReportStatsAndProjectSeparation() throws {
    try store.append(example("typing", keys: 12))
    try store.append(example("active", seconds: 15))
    try store.append(LogEvent(time: now.iso8601MS, type: "idle", seconds: 15))
    try store.append(
      LogEvent(time: now.iso8601MS, type: "journal", seconds: 600, project: "项目A", note: "私密备注"))
    let rows = store.read(Period.day.range(now)).rows
    let summary = Summary(rows)
    XCTAssertEqual(summary.peak, 10)
    XCTAssertEqual(summary.totals.operations, 1)
    XCTAssertEqual(summary.totals.active, 15)
    XCTAssertEqual(summary.totals.idle, 15)
    XCTAssertEqual(summary.projects["项目A"], 600)
    XCTAssertTrue(rows.contains { $0.matches("私密") })
    XCTAssertTrue(rows.contains { $0.matches("项目a") })
    XCTAssertFalse(CSV.render(rows).contains("私密备注"))
    let facts = Report(
      summary: summary, previous: Summary(), period: Period.day.range(now),
      priorPeriod: Period.day.range(now.addingTimeInterval(-86400))
    ).facts
    XCTAssertTrue(facts.contains("项目A"))
    XCTAssertFalse(facts.contains("私密备注"))
  }

  func testCSVQuotesAndFormulaSafety() {
    XCTAssertEqual(CSV.field("=1+1"), "\"'=1+1\"")
    XCTAssertEqual(CSV.field("a,\"b\""), "\"a,\"\"b\"\"\"")
    XCTAssertEqual(CSV.field("  @hello"), "\"'  @hello\"")
  }

  func testNoSensitiveFieldsInGeneratedMetadata() throws {
    for event in [example("typing", keys: 3), example("copy"), example("doubleClick")] {
      let fields = try XCTUnwrap(
        JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as? [String: Any])
      XCTAssertTrue(Set(fields.keys).isSubset(of: ["time", "type", "app", "key_count"]))
    }
  }
}

extension ActivityTests {
  func testQuickQuestionsWithoutModel() throws {
    try store.append(example("typing", keys: 3))
    try store.append(LogEvent(time: now.iso8601MS, type: "journal", seconds: 1800, project: "新功能"))
    let summary = Summary(store.read(Period.day.range(now)).rows)
    let report = Report(
      summary: summary, previous: Summary(), period: Period.day.range(now),
      priorPeriod: Period.day.range(now.addingTimeInterval(-86400)))
    XCTAssertTrue(QuickQuestion.project.answer(report).contains("新功能"))
    XCTAssertTrue(QuickQuestion.peak.answer(report).contains("10 点"))
    XCTAssertTrue(QuickQuestion.app.answer(report).contains("无法比较使用时长"))
    XCTAssertTrue(QuickQuestion.rest.answer(report).contains("没有时长采样"))
    XCTAssertTrue(QuickQuestion.habit.answer(report).contains("上期 0 次"))
  }
}

extension ActivityTests {
  func testConservativeAttribution() {
    XCTAssertEqual(ClipboardWatcher.source(before: "A", after: "A"), "A")
    XCTAssertNil(ClipboardWatcher.source(before: "A", after: "B"))
    XCTAssertNil(ClipboardWatcher.source(before: nil, after: "B"))
    XCTAssertTrue(EventMonitor.isDoubleClick(count: 2, first: "A", current: "A"))
    XCTAssertFalse(EventMonitor.isDoubleClick(count: 1, first: "A", current: "A"))
    XCTAssertFalse(EventMonitor.isDoubleClick(count: 3, first: "A", current: "A"))
    XCTAssertFalse(EventMonitor.isDoubleClick(count: 2, first: "B", current: "A"))
  }

  func testTemporaryKeychainRoundTrip() throws {
    guard ProcessInfo.processInfo.environment["ACTIVITY_TEST_KEYCHAIN"] == "1" else {
      throw XCTSkip("设置 ACTIVITY_TEST_KEYCHAIN=1 可测试本机钥匙串")
    }
    let service = "com.local.activitylogger.tests." + UUID().uuidString
    defer {
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service, kSecAttrAccount as String: NSUserName(),
      ]
      XCTAssertEqual(SecItemDelete(query as CFDictionary), errSecSuccess)
    }
    let first = Archive(directory: dir, key: LocalKey(service: service).get)
    try first.append(example("copy"))
    let second = Archive(directory: dir, key: LocalKey(service: service).get)
    XCTAssertEqual(second.read(Period.day.range(now)).rows.count, 1)
  }

  func testEncryptedBackupRoundTripAndDeduplication() throws {
    try store.append(example("typing", keys: 15))
    try store.append(
      LogEvent(time: now.iso8601MS, type: "journal", seconds: 900, project: "备份测试", note: "仅本地备注"))
    let backupURL = dir.appendingPathComponent("test.albak")
    let exportedCount = try BackupManager.exportBackup(
      from: store, to: backupURL, password: "strong-password-1", iterations: 1000)
    XCTAssertEqual(exportedCount, 2)

    let rawText = try String(contentsOf: backupURL, encoding: .utf8)
    XCTAssertFalse(rawText.contains("备份测试"))
    XCTAssertFalse(rawText.contains("仅本地备注"))

    let targetDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: targetDir) }
    let otherKey = SymmetricKey(size: .bits256)
    let targetArchive = Archive(directory: targetDir, key: { _ in otherKey })

    XCTAssertThrowsError(
      try BackupManager.importBackup(from: backupURL, into: targetArchive, password: "wrong-pass"))

    let firstImport = try BackupManager.importBackup(
      from: backupURL, into: targetArchive, password: "strong-password-1")
    XCTAssertEqual(firstImport.imported, 2)
    XCTAssertEqual(firstImport.skippedDuplicates, 0)

    let secondImport = try BackupManager.importBackup(
      from: backupURL, into: targetArchive, password: "strong-password-1")
    XCTAssertEqual(secondImport.imported, 0)
    XCTAssertEqual(secondImport.skippedDuplicates, 2)

    let rows = targetArchive.read(Period.day.range(now)).rows
    XCTAssertEqual(rows.count, 2)
  }

  func testLegacyJSONLMigrationDropsSensitiveFields() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let legacy = """
      {"time":"\(now.iso8601MS)","type":"copy","app":"Safari","text":"密码原文不应迁移"}
      {"time":"\(now.iso8601MS)","type":"typing","app":"Xcode","key_count":42,"text":"secret"}
      corrupt-line
      """
    let legacyFile = dir.appendingPathComponent(now.dayKey + ".jsonl")
    try legacy.write(to: legacyFile, atomically: true, encoding: .utf8)

    let result = try BackupManager.migrateLegacyJSONL(in: store)
    XCTAssertEqual(result.migratedFiles, 1)
    XCTAssertEqual(result.migratedEvents, 2)
    XCTAssertEqual(result.skippedLines, 1)
    XCTAssertFalse(FileManager.default.fileExists(atPath: legacyFile.path))

    let migratedDir = try XCTUnwrap(result.archiveDirectory)
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: migratedDir.appendingPathComponent(now.dayKey + ".jsonl").path))

    let readBack = store.read(Period.day.range(now)).rows
    XCTAssertEqual(readBack.count, 2)
    XCTAssertFalse(readBack.contains { $0.matches("密码原文") })
    XCTAssertFalse(readBack.contains { $0.matches("secret") })
  }

  func testMarkdownReportExcludesNotesAndIncludesTables() throws {
    try store.append(example("typing", keys: 10))
    try store.append(example("active", seconds: 120))
    try store.append(
      LogEvent(time: now.iso8601MS, type: "journal", seconds: 1800, project: "周报项目", note: "私密内容"))
    let summary = Summary(store.read(Period.day.range(now)).rows)
    let report = Report(
      summary: summary, previous: Summary(), period: Period.day.range(now),
      priorPeriod: Period.day.range(now.addingTimeInterval(-86400)))
    let md = report.markdown
    XCTAssertTrue(md.contains("# 活动报告"))
    XCTAssertTrue(md.contains("常用应用"))
    XCTAssertTrue(md.contains("周报项目"))
    XCTAssertTrue(md.contains("30 分 0 秒"))
    XCTAssertFalse(md.contains("私密内容"))
  }

  func testUsageMeterRespectsSuspendedFlag() {
    XCTAssertNil(
      UsageMeter.sample(
        from: now, to: now.addingTimeInterval(15), idle: 0, app: "Xcode", suspended: true))
    XCTAssertNotNil(
      UsageMeter.sample(
        from: now, to: now.addingTimeInterval(15), idle: 0, app: "Xcode", suspended: false))
  }

  func testCategoryRulesAndFocusBlockDetection() throws {
    let rules = """
      开发: Xcode, Terminal
      沟通: 微信, Slack
      """
    XCTAssertEqual(Settings.category(for: "Xcode", rulesText: rules), "开发")
    XCTAssertEqual(Settings.category(for: "微信", rulesText: rules), "沟通")
    XCTAssertEqual(Settings.category(for: "未知应用", rulesText: rules), "其他")

    // 连续 12 分钟同分类（每 4 分钟一条）→ 1 段专注块
    let rows: [Activity] = [
      Activity(
        date: now, kind: .typing, app: "Xcode", keys: 10, seconds: 0, project: "", note: ""),
      Activity(
        date: now.addingTimeInterval(240), kind: .typing, app: "Terminal", keys: 10, seconds: 0,
        project: "", note: ""),
      Activity(
        date: now.addingTimeInterval(480), kind: .copy, app: "Xcode", keys: 0, seconds: 0,
        project: "", note: ""),
      Activity(
        date: now.addingTimeInterval(720), kind: .typing, app: "Xcode", keys: 10, seconds: 0,
        project: "", note: ""),
      // 切换到沟通应用，打断专注块
      Activity(
        date: now.addingTimeInterval(780), kind: .copy, app: "微信", keys: 0, seconds: 0,
        project: "", note: ""),
    ]

    let summary = Summary(rows, rulesText: rules)
    XCTAssertEqual(summary.categories["开发"]?.operations, 4)
    XCTAssertEqual(summary.categories["沟通"]?.operations, 1)
    XCTAssertEqual(summary.appSwitches, 3)  // Xcode->Terminal, Terminal->Xcode, Xcode->微信
    XCTAssertEqual(summary.focusBlocks.count, 1)
    XCTAssertEqual(summary.focusBlocks.first?.category, "开发")
    XCTAssertEqual(summary.focusSeconds, 720)

    let report = Report(
      summary: summary, previous: Summary(), period: Period.day.range(now),
      priorPeriod: Period.day.range(now.addingTimeInterval(-86400)))
    XCTAssertTrue(QuickQuestion.category.answer(report).contains("开发"))
    XCTAssertTrue(QuickQuestion.focus.answer(report).contains("3 次应用切换"))
    XCTAssertTrue(report.markdown.contains("应用分类"))
    XCTAssertTrue(report.markdown.contains("专注块 1 段"))
  }

  func testOldLogFilesSelection() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let oldFile = dir.appendingPathComponent("2026-08-01.al2")
    let recentFile = dir.appendingPathComponent("2026-12-20.al2")
    let noteFile = dir.appendingPathComponent("readme.txt")
    try Data("old-log".utf8).write(to: oldFile)
    try Data("recent-log".utf8).write(to: recentFile)
    try Data("ignore-me".utf8).write(to: noteFile)

    let found = StorageMeter.oldLogFiles(olderThanDays: 90, in: dir.path, referenceDate: now)
    XCTAssertEqual(found.files.map(\.lastPathComponent), ["2026-08-01.al2"])
    XCTAssertEqual(found.bytes, Int64("old-log".utf8.count))
  }

  func testExtendedPeriodsRecentProjectsAndBackupReminder() {
    let last7 = Period.last7Days.range(now)
    XCTAssertEqual(last7.days.count, 7)
    XCTAssertEqual(last7.days.last?.dayKey, "2026-12-25")
    XCTAssertEqual(Period.last7Days.previousRange(for: last7).days.count, 7)

    let last30 = Period.last30Days.range(now)
    XCTAssertEqual(last30.days.count, 30)
    XCTAssertEqual(Period.last30Days.previousRange(for: last30).days.count, 30)

    let year = Period.year.range(now)
    XCTAssertEqual(year.days.count, 365)
    XCTAssertEqual(year.start.dayKey, "2026-01-01")

    let rows: [Activity] = [
      Activity(
        date: now.addingTimeInterval(-3600), kind: .journal, app: "", keys: 0, seconds: 600,
        project: "旧项目", note: ""),
      Activity(
        date: now.addingTimeInterval(-600), kind: .journal, app: "", keys: 0, seconds: 600,
        project: "新项目", note: ""),
      Activity(
        date: now, kind: .journal, app: "", keys: 0, seconds: 300, project: "旧项目", note: ""),
    ]
    XCTAssertEqual(StatsStore.extractRecentProjects(from: rows), ["旧项目", "新项目"])

    XCTAssertFalse(Settings.needsBackupReminder(lastBackup: nil, hasLogs: false, now: now))
    XCTAssertTrue(Settings.needsBackupReminder(lastBackup: nil, hasLogs: true, now: now))
    XCTAssertFalse(
      Settings.needsBackupReminder(
        lastBackup: now.addingTimeInterval(-10 * 86_400), hasLogs: true, now: now))
    XCTAssertTrue(
      Settings.needsBackupReminder(
        lastBackup: now.addingTimeInterval(-31 * 86_400), hasLogs: true, now: now))
  }

  func testWidgetSnapshotWeeklyBriefAndShortcuts() throws {
    let rows: [Activity] = [
      Activity(
        date: now, kind: .typing, app: "Xcode", keys: 50, seconds: 0, project: "", note: ""),
      Activity(
        date: now, kind: .journal, app: "", keys: 0, seconds: 1200, project: "项目X", note: "绝密备注"),
    ]
    let summary = Summary(rows, rulesText: Settings.defaultCategoryRules)
    let snapshot = WidgetSnapshot.build(from: summary, now: now)
    let snapURL = dir.appendingPathComponent("widget-snapshot.json")
    try WidgetSnapshot.write(snapshot, to: snapURL)
    let snapText = try String(contentsOf: snapURL, encoding: .utf8)
    XCTAssertTrue(snapText.contains("\"operations\" : 1"))
    XCTAssertEqual(snapshot.last7Days.count, 7)
    XCTAssertEqual(snapshot.hourlyActiveMinutes?.count, 24)
    XCTAssertFalse(snapText.contains("绝密备注"))
    WidgetSnapshot.remove(at: snapURL)
    XCTAssertFalse(FileManager.default.fileExists(atPath: snapURL.path))

    let intentText = TodaySummaryIntent.formatSummary(summary, date: now)
    XCTAssertTrue(intentText.contains("操作总量：1 次"))
    XCTAssertFalse(intentText.contains("绝密备注"))

    let event = try LogProjectTimeIntent.makeEvent(project: " 测试项目 ", minutes: 25, note: "备注", date: now)
    XCTAssertEqual(event.project, "测试项目")
    XCTAssertEqual(event.seconds, 1500)
    XCTAssertThrowsError(try LogProjectTimeIntent.makeEvent(project: " ", minutes: 10, note: nil))
    XCTAssertThrowsError(try LogProjectTimeIntent.makeEvent(project: "A", minutes: 2000, note: nil))

    let lastWeekSpec = WeeklyBrief.lastCompletedWeek(relativeTo: now)
    XCTAssertEqual(lastWeekSpec.current.days.count, 7)
    let lastWeekRow = Activity(
      date: lastWeekSpec.current.start.addingTimeInterval(3600 * 10),
      kind: .typing, app: "Xcode", keys: 20, seconds: 0, project: "", note: "")
    let brief = WeeklyBrief.build(
      rows: [lastWeekRow], rulesText: Settings.defaultCategoryRules, relativeTo: now)
    XCTAssertTrue(brief.hasData)
    XCTAssertEqual(brief.operations, 1)
    XCTAssertEqual(brief.topCategory, "开发")
    XCTAssertTrue(brief.headline.contains("共 1 次操作"))
  }

  func testEncryptedDailyIndexCacheHitInvalidationAndNoNotes() throws {
    let day1 = Period.calendar.date(
      from: DateComponents(year: 2026, month: 12, day: 20, hour: 10))!
    let day2 = Period.calendar.date(
      from: DateComponents(year: 2026, month: 12, day: 21, hour: 14))!
    let day3 = Period.calendar.date(
      from: DateComponents(year: 2026, month: 12, day: 22, hour: 15))!
    try store.append(LogEvent(time: day1.iso8601MS, type: "typing", app: "Xcode", keyCount: 40))
    try store.append(
      LogEvent(time: day1.iso8601MS, type: "journal", seconds: 600, project: "缓存项目", note: "私密不入缓存"))
    try store.append(LogEvent(time: day2.iso8601MS, type: "copy", app: "Safari"))
    try store.append(LogEvent(time: day3.iso8601MS, type: "copy", app: "Safari"))

    let interval = DateInterval(
      start: Period.calendar.startOfDay(for: day1),
      end: Period.day.range(day3).end)

    let first = DailyIndex.summarize(
      interval: interval, archive: store, rulesText: Settings.defaultCategoryRules,
      todayKey: "2026-12-25")
    XCTAssertEqual(first.cacheHits, 0)
    XCTAssertEqual(first.cacheMisses, 3)
    XCTAssertEqual(first.summary.totals.operations, 3)
    XCTAssertEqual(first.summary.projects["缓存项目"], 600)

    // 确认缓存文件已加密且不含明文备注
    let cacheURL = DailyIndex.cacheURL(for: dir)
    let rawCache = try Data(contentsOf: cacheURL)
    XCTAssertNil(String(data: rawCache, encoding: .utf8)?.range(of: "私密不入缓存"))

    // 第二次相同规则与文件指纹应全部命中缓存
    let second = DailyIndex.summarize(
      interval: interval, archive: store, rulesText: Settings.defaultCategoryRules,
      todayKey: "2026-12-25")
    XCTAssertEqual(second.cacheHits, 3)
    XCTAssertEqual(second.cacheMisses, 0)
    XCTAssertEqual(second.summary.totals, first.summary.totals)
    XCTAssertEqual(second.summary.categories["开发"]?.operations, 1)

    // 变更分类规则后缓存自动失效并按新规则重算
    let customRules = "工作: Xcode, Safari"
    let third = DailyIndex.summarize(
      interval: interval, archive: store, rulesText: customRules, todayKey: "2026-12-25")
    XCTAssertEqual(third.cacheHits, 0)
    XCTAssertEqual(third.summary.categories["工作"]?.operations, 3)

    // 源文件追加新事件后指纹变动：当天及相邻跨午夜日重算，非相邻的 day3 仍命中缓存
    try store.append(LogEvent(time: day1.addingTimeInterval(60).iso8601MS, type: "copy", app: "Xcode"))
    let fourth = DailyIndex.summarize(
      interval: interval, archive: store, rulesText: customRules, todayKey: "2026-12-25")
    XCTAssertEqual(fourth.cacheHits, 1)
    XCTAssertEqual(fourth.cacheMisses, 2)
    XCTAssertEqual(fourth.summary.totals.operations, 4)

    DailyIndex.clear(in: dir)
    XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path))
  }

  func testLocalSuiteURLAndEventConversion() {
    XCTAssertEqual(
      ActivityURLCommand.parse(URL(string: "activitylogger://dashboard")!),
      .openDashboard
    )
    XCTAssertEqual(
      ActivityURLCommand.parse(URL(string: "activitylogger://log?project=MarkWrite&minutes=25&note=Ch1")!),
      .logProject(project: "MarkWrite", minutes: 25, note: "Ch1")
    )
    XCTAssertNil(ActivityURLCommand.parse(URL(string: "activitylogger://log?minutes=25")!))

    let focusEvent = SuiteEventReceiver.event(fromFocusUserInfo: [
      "project": "写第三章",
      "elapsedSeconds": 1500,
      "completed": true,
      "source": "CalendarTodo",
    ])
    XCTAssertEqual(focusEvent?.project, "写第三章")
    XCTAssertEqual(focusEvent?.seconds, 1500)
    XCTAssertTrue(focusEvent?.note?.contains("CalendarTodo") == true)

    let writingEvent = SuiteEventReceiver.event(fromWritingMilestoneUserInfo: [
      "project": "潮汐邮局",
      "wordsDelta": 420,
      "totalWords": 3200,
      "minutes": 30,
      "source": "MarkWrite",
    ])
    XCTAssertEqual(writingEvent?.project, "潮汐邮局")
    XCTAssertEqual(writingEvent?.seconds, 1800)
    XCTAssertTrue(writingEvent?.note?.contains("420") == true)

    // 少于 50 字的细碎保存不刷屏记入里程碑
    XCTAssertNil(SuiteEventReceiver.event(fromWritingMilestoneUserInfo: [
      "project": "潮汐邮局",
      "wordsDelta": 12,
    ]))

    // 默认分类规则已包含 墨写 / MarkWrite
    XCTAssertEqual(Settings.category(for: "墨写", rulesText: Settings.defaultCategoryRules), "文档")
    XCTAssertEqual(Settings.category(for: "MarkWrite", rulesText: Settings.defaultCategoryRules), "文档")

    // 跨应用浅色/深色外观同步
    let prevMode = Settings.shared.appearanceMode
    let prevSync = Settings.shared.syncSuiteAppearance
    defer {
      Settings.shared.syncSuiteAppearance = prevSync
      Settings.shared.appearanceMode = prevMode
    }
    Settings.shared.syncSuiteAppearance = true
    Settings.shared.applyRemoteAppearance("dark")
    XCTAssertEqual(Settings.shared.appearanceMode, .dark)
    Settings.shared.applyRemoteAppearance("light")
    XCTAssertEqual(Settings.shared.appearanceMode, .light)
    Settings.shared.applyRemoteAppearance("system")
    XCTAssertEqual(Settings.shared.appearanceMode, .system)
    Settings.shared.syncSuiteAppearance = false
    Settings.shared.applyRemoteAppearance("dark")
    XCTAssertEqual(Settings.shared.appearanceMode, .system)
  }

  @MainActor
  func testRenderPortalScreenshotIfRequested() throws {
    guard let outPath = ProcessInfo.processInfo.environment["ACTIVITY_SCREENSHOT_OUT"],
      !outPath.isEmpty
    else {
      throw XCTSkip("设置 ACTIVITY_SCREENSHOT_OUT 可渲染官网用脱敏演示截图")
    }

    let prevRecordDuration = Settings.shared.recordDuration
    Settings.shared.recordDuration = true
    defer { Settings.shared.recordDuration = prevRecordDuration }

    let cal = Period.calendar
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 11))!
    let week = Period.week.range(now)
    let prev = Period.week.step(now, by: -1)
    let prevRange = Period.week.range(prev)

    var rows: [Activity] = []
    var prevRows: [Activity] = []
    let dailyWeights = [6, 9, 8, 11, 10, 7, 5]
    let apps = ["Xcode", "MarkWrite", "Safari", "Terminal", "Figma"]
    for (dIdx, day) in week.days.enumerated() {
      let w = dailyWeights[dIdx % dailyWeights.count]
      let baseHours = [9, 10, 11, 14, 15, 16, 17, 20, 21, 22]
      for (hIdx, h) in baseHours.enumerated() {
        let count = max(1, (w + ((hIdx * 3 + dIdx) % 5)) / 2)
        for i in 0..<count {
          let t = day.addingTimeInterval(Double(h * 3600 + i * 160))
          let app = apps[(dIdx + hIdx + (i == 0 ? 1 : 0)) % apps.count]
          rows.append(Activity(date: t, kind: .typing, app: app, keys: 42 + (i * 7), seconds: 0, project: "", note: ""))
          if i % 2 == 0 {
            rows.append(Activity(date: t.addingTimeInterval(25), kind: .copy, app: app, keys: 0, seconds: 0, project: "", note: ""))
          }
          if i % 3 == 0 {
            rows.append(Activity(date: t.addingTimeInterval(45), kind: .doubleClick, app: app, keys: 0, seconds: 0, project: "", note: ""))
          }
          rows.append(Activity(date: t.addingTimeInterval(65), kind: .active, app: app, keys: 0, seconds: 210, project: "", note: ""))
        }
      }
      rows.append(Activity(date: day.addingTimeInterval(18 * 3600), kind: .idle, app: "", keys: 0, seconds: 780, project: "", note: ""))
    }
    for i in 0..<380 {
      prevRows.append(Activity(date: prevRange.start.addingTimeInterval(Double(i * 600)), kind: .typing, app: "Xcode", keys: 30, seconds: 0, project: "", note: ""))
    }
    rows.append(Activity(date: now.addingTimeInterval(-7200), kind: .journal, app: "", keys: 0, seconds: 2700, project: "素序 · SuSuite 架构打磨", note: ""))
    rows.append(Activity(date: now.addingTimeInterval(-3600), kind: .journal, app: "", keys: 0, seconds: 1800, project: "潮汐邮局", note: ""))

    let isDark = ProcessInfo.processInfo.environment["ACTIVITY_SCREENSHOT_THEME"]?.lowercased() == "dark"
    let nsAppTheme = NSAppearance(named: isDark ? .darkAqua : .aqua)

    let summary = Summary(rows, rulesText: Settings.defaultCategoryRules)
    let report = Report(summary: summary, previous: Summary(prevRows, rulesText: Settings.defaultCategoryRules), period: week, priorPeriod: prevRange)
    let view = Overview(
      report: report,
      period: .week,
      weeklyBrief: nil,
      dismissWeeklyBrief: { _ in },
      selectDay: { _ in },
      selectApp: { _ in },
      selectCategory: { _ in }
    )
    .environmentObject(Settings.shared)
    .frame(width: 860, height: 540)
    .clipped()
    .environment(\.colorScheme, isDark ? .dark : .light)

    let hosting = NSHostingView(rootView: view)
    hosting.appearance = nsAppTheme
    let size = NSSize(width: 860, height: 540)
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled],
      backing: .buffered,
      defer: false
    )
    window.appearance = nsAppTheme
    hosting.frame = NSRect(origin: .zero, size: size)
    window.contentView = hosting
    window.layoutIfNeeded()
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.35))

    guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
      XCTFail("Failed to allocate bitmap rep")
      return
    }
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else {
      XCTFail("Failed to encode PNG")
      return
    }
    try png.write(to: URL(fileURLWithPath: outPath), options: .atomic)
  }

  func testPerformanceBenchmarks() throws {
    guard ProcessInfo.processInfo.environment["PERF_BENCH"] == "1" else {
      throw XCTSkip("设置 PERF_BENCH=1 运行性能基准测试")
    }
    let apps = ["Xcode", "Safari", "WeChat", "MarkWrite", "Figma", "Terminal", "Slack", "Notes"]
    let base = Date(timeIntervalSince1970: 1_798_000_000)

    // 1. Date.parse 50,000 timestamps
    let isoStrings = (0..<50_000).map { i in
      base.addingTimeInterval(Double(i)).iso8601MS
    }
    let t0 = CFAbsoluteTimeGetCurrent()
    var parsedCount = 0
    for s in isoStrings {
      if Date.parse(s) != nil { parsedCount += 1 }
    }
    let parseMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
    XCTAssertEqual(parsedCount, 50_000)

    // 2. Summary.init on 20,000 rows (descending, as returned by Archive.read)
    var rows: [Activity] = []
    rows.reserveCapacity(20_000)
    for i in (0..<20_000).reversed() {
      rows.append(
        Activity(
          date: base.addingTimeInterval(Double(i * 15)),
          kind: i % 5 == 0 ? .active : (i % 3 == 0 ? .typing : .copy),
          app: apps[i % apps.count],
          keys: i % 3 == 0 ? 40 : 0,
          seconds: i % 5 == 0 ? 15 : 0,
          project: "",
          note: ""
        )
      )
    }
    let t1 = CFAbsoluteTimeGetCurrent()
    let summary = Summary(rows, rulesText: Settings.defaultCategoryRules)
    let summaryMs = (CFAbsoluteTimeGetCurrent() - t1) * 1000
    XCTAssertGreaterThan(summary.totals.operations, 0)

    // 3. CSV.render on 20,000 rows
    let t2 = CFAbsoluteTimeGetCurrent()
    let csv = CSV.render(rows)
    let csvMs = (CFAbsoluteTimeGetCurrent() - t2) * 1000
    XCTAssertGreaterThan(csv.count, 100_000)

    // 4. BackupManager.importBackup on 1,500 events
    let tmpSrc = FileManager.default.temporaryDirectory.appendingPathComponent("al-bench-src-\(UUID().uuidString)")
    let tmpDst = FileManager.default.temporaryDirectory.appendingPathComponent("al-bench-dst-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpSrc, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tmpDst, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: tmpSrc)
      try? FileManager.default.removeItem(at: tmpDst)
    }
    let key = SymmetricKey(size: .bits256)
    let srcArchive = Archive(directory: tmpSrc, key: { _ in key })
    let dstArchive = Archive(directory: tmpDst, key: { _ in key })
    for i in 0..<1_500 {
      try srcArchive.append(
        LogEvent(
          time: base.addingTimeInterval(Double(i * 30)).iso8601MS,
          type: "copy",
          app: apps[i % apps.count]
        )
      )
    }
    let bakURL = tmpSrc.appendingPathComponent("bench.albak")
    _ = try BackupManager.exportBackup(from: srcArchive, to: bakURL, password: "bench-password")
    let t3 = CFAbsoluteTimeGetCurrent()
    let imported = try BackupManager.importBackup(from: bakURL, into: dstArchive, password: "bench-password")
    let importMs = (CFAbsoluteTimeGetCurrent() - t3) * 1000
    XCTAssertEqual(imported.imported, 1_500)

    print(String(format: "PERF_AL | parse50k=%.2fms | summary20k=%.2fms | csv20k=%.2fms | import1500=%.2fms",
                 parseMs, summaryMs, csvMs, importMs))
  }

  func testWeeklyPostcardRendererProducesValidPNG() throws {
    let spec = WeeklyBrief.lastCompletedWeek(relativeTo: now)
    let sampleRows = [
      Activity(date: spec.current.start.addingTimeInterval(3600), kind: .active, app: "MarkWrite", keys: 0, seconds: 1800, project: "", note: ""),
      Activity(date: spec.current.start.addingTimeInterval(5400), kind: .active, app: "MarkWrite", keys: 0, seconds: 1800, project: "", note: ""),
      Activity(date: spec.current.start.addingTimeInterval(7200), kind: .copy, app: "MarkWrite", keys: 0, seconds: 0, project: "", note: ""),
    ]
    let brief = WeeklyBrief.build(rows: sampleRows, rulesText: Settings.defaultCategoryRules, relativeTo: now)
    let pngData = try XCTUnwrap(WeeklyPostcardRenderer.renderPNG(brief: brief))
    XCTAssertGreaterThan(pngData.count, 4096)
    // Verify PNG magic signature
    XCTAssertEqual([UInt8](pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    let img = try XCTUnwrap(NSImage(data: pngData))
    XCTAssertEqual(Int(img.size.width), 1080)
    XCTAssertEqual(Int(img.size.height), 1350)

    let report = Report(
      summary: Summary(sampleRows, rulesText: Settings.defaultCategoryRules),
      previous: Summary(),
      period: spec.current,
      priorPeriod: spec.prior
    )
    let periodPNG = try XCTUnwrap(WeeklyPostcardRenderer.renderReportPNG(report: report, period: .year))
    XCTAssertEqual([UInt8](periodPNG.prefix(4)), [0x89, 0x50, 0x4E, 0x47])

    let series = WeeklyPostcardRenderer.render4CardSeriesPNGs(report: report, period: .year)
    XCTAssertEqual(series.count, 4)
    XCTAssertTrue(series.allSatisfy { [UInt8]($0.prefix(4)) == [0x89, 0x50, 0x4E, 0x47] && $0.count > 4096 })

    // Desensitized AI weekly reflection payload must never leak private notes
    let reqData = try XCTUnwrap(brief.desensitizedReflectionRequestBody(model: "deepseek-chat"))
    let reqText = try XCTUnwrap(String(data: reqData, encoding: .utf8))
    XCTAssertTrue(reqText.contains("deepseek-chat"))
    XCTAssertTrue(reqText.contains("MarkWrite"))
    XCTAssertFalse(reqText.contains("私密"))
  }

  func testScenePresetURLAndApplication() {
    XCTAssertEqual(
      ActivityURLCommand.parse(URL(string: "activitylogger://preset?mode=writer")!),
      .applyPreset(mode: "writer")
    )
    XCTAssertNil(ActivityURLCommand.parse(URL(string: "activitylogger://preset?mode=unknown")!))
    let prev = Settings.shared.acceptSuiteEvents
    defer { Settings.shared.acceptSuiteEvents = prev }
    SuiteEventReceiver.applyScenePreset("quiet", broadcast: false)
    XCTAssertFalse(Settings.shared.acceptSuiteEvents)
    SuiteEventReceiver.applyScenePreset("writer", broadcast: false)
    XCTAssertTrue(Settings.shared.acceptSuiteEvents)
  }

  func testWave9GoldenHoursAndNarrativePostcard() throws {
    let cal = Period.calendar
    let baseDay = cal.startOfDay(for: Date())
    func atHour(_ h: Int, seconds: Int) -> Activity {
      let dt = cal.date(byAdding: .hour, value: h, to: baseDay)!
      return Activity(
        date: dt,
        kind: .active,
        app: "MarkWrite",
        keys: 0,
        seconds: seconds,
        project: "",
        note: ""
      )
    }

    // 10:00 and 11:00 have the highest combined active focus (3000s + 3200s)
    let rows = [
      atHour(9, seconds: 600),
      atHour(10, seconds: 3000),
      atHour(11, seconds: 3200),
      atHour(15, seconds: 1800),
    ]
    let summary = Summary(rows, rulesText: Settings.defaultCategoryRules)
    let golden = try XCTUnwrap(GoldenHoursAnalyzer.best2HourWindow(from: summary))
    XCTAssertEqual(golden.startHour, 10)
    XCTAssertEqual(golden.endHour, 12)
    XCTAssertEqual(golden.label, "10:00–12:00")
    XCTAssertTrue(golden.adviceText.contains("10:00–12:00"))

    let spec = WeeklyBrief.lastCompletedWeek()
    let brief = WeeklyBrief.build(currentSummary: summary, priorSummary: Summary(), spec: spec)
    XCTAssertTrue(brief.headline.contains("估算专注"))
    XCTAssertFalse(brief.headline.contains("共 0 次操作"))

    let report = Report(summary: summary, previous: Summary(), period: spec.current, priorPeriod: spec.prior)
    let narrativeSeries = WeeklyPostcardRenderer.render4CardSeriesPNGs(
      report: report,
      period: .week,
      narrativeMode: true,
      markWriteWordsDelta: 1680
    )
    XCTAssertEqual(narrativeSeries.count, 4)
    XCTAssertTrue(narrativeSeries.allSatisfy { [UInt8]($0.prefix(4)) == [0x89, 0x50, 0x4E, 0x47] && $0.count > 4096 })

    // Wave 11: zero-permission duration axis drives heatmaps & charts + plain-chat weekly brief
    XCTAssertEqual(OverviewMetricAxis.hourValue(for: 10, summary: summary, useDuration: true), 50.0, accuracy: 0.01)
    XCTAssertEqual(OverviewMetricAxis.hourValue(for: 10, summary: summary, useDuration: false), 0.0, accuracy: 0.01)
    XCTAssertEqual(OverviewMetricAxis.peakHour(summary: summary, useDuration: true), 11)
    XCTAssertTrue(OverviewMetricAxis.dayCaption(day: baseDay, summary: summary, useDuration: true).contains("专注活跃"))

    let chatBrief = brief.plainChatText
    XCTAssertTrue(chatBrief.contains("【上周专注节奏回顾"))
    XCTAssertFalse(chatBrief.contains("##"))
    XCTAssertFalse(chatBrief.contains("**"))
  }

  func testSuiteProjectActivatedParsingAndFocusFallback() throws {
    XCTAssertEqual(
      SuiteEventReceiver.projectName(fromActivatedUserInfo: [
        "projectName": "  素序生态  ",
        "source": "PersonalWorkbench",
      ]),
      "素序生态"
    )
    XCTAssertNil(SuiteEventReceiver.projectName(fromActivatedUserInfo: ["projectName": "   "]))

    let event = try XCTUnwrap(
      SuiteEventReceiver.event(
        fromFocusUserInfo: [
          "project": "",
          "elapsedSeconds": 1500,
          "completed": true,
          "source": "CalendarTodo",
        ],
        fallbackProject: "素序生态"
      )
    )
    XCTAssertEqual(event.project, "素序生态")
    XCTAssertEqual(event.seconds, 1500)

    // Wave 14: Workbench snapshot hydration & suworkbench:// deep-link builder
    let snapFile = dir.appendingPathComponent("wb-snap.json")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try #"{"version":1,"updatedAt":1700000000,"activeProjectName":" 潮汐邮局 ","projectCount":3}"#
      .write(to: snapFile, atomically: true, encoding: .utf8)
    XCTAssertEqual(SuiteEventReceiver.readWorkbenchActiveProject(from: snapFile), "潮汐邮局")
    XCTAssertEqual(
      SuiteEventReceiver.workbenchURL(projectName: "潮汐邮局")?.scheme,
      "suworkbench"
    )
    XCTAssertEqual(
      SuiteEventReceiver.workbenchURL(projectName: nil)?.absoluteString,
      "suworkbench://home"
    )
  }
}
