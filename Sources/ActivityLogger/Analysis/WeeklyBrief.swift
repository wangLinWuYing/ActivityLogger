import Foundation

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// 上一个完整自然周（周一至周日）的静默节奏回顾卡片。
struct WeeklyBrief: Equatable {
  let weekKey: String
  let period: DateInterval
  let priorPeriod: DateInterval
  let operations: Int
  let priorOperations: Int
  let activeSeconds: Int
  let focusBlockCount: Int
  let focusSeconds: Int
  let appSwitches: Int
  let peakHour: Int?
  let topCategory: String?
  let topApp: String?
  let markdown: String

  var hasData: Bool { operations > 0 || activeSeconds > 0 }

  var headline: String {
    var parts = ["共 \(operations) 次操作"]
    if priorOperations > 0 {
      let delta = operations - priorOperations
      if delta != 0 {
        parts.append("较前一周\(delta > 0 ? "多" : "少") \(abs(delta)) 次")
      }
    }
    if focusBlockCount > 0 {
      parts.append("\(focusBlockCount) 段专注块（\(durationText(focusSeconds))）")
    }
    return parts.joined(separator: " · ")
  }

  var details: String {
    var parts: [String] = []
    if let topCategory { parts.append("主要分类：\(topCategory)") }
    if let topApp { parts.append("最常使用：\(topApp)") }
    if let peakHour { parts.append("峰值时段：\(peakHour):00–\(peakHour + 1):00") }
    if appSwitches > 0 { parts.append("应用切换：\(appSwitches) 次") }
    if activeSeconds > 0 { parts.append("估算活跃：\(durationText(activeSeconds))") }
    return parts.joined(separator: " · ")
  }

  typealias WeekSpec = (weekKey: String, current: DateInterval, prior: DateInterval)

  static func lastCompletedWeek(relativeTo now: Date = Date()) -> WeekSpec {
    let thisWeek = Period.week.range(now)
    let lastWeek = Period.week.previousRange(for: thisWeek)
    let priorWeek = Period.week.previousRange(for: lastWeek)
    let cal = Period.calendar
    let year = cal.component(.yearForWeekOfYear, from: lastWeek.start)
    let week = cal.component(.weekOfYear, from: lastWeek.start)
    let key = String(format: "%04d-W%02d", year, week)
    return (key, lastWeek, priorWeek)
  }

  static func build(
    currentSummary summary: Summary, priorSummary prior: Summary, spec: WeekSpec
  ) -> WeeklyBrief {
    let report = Report(
      summary: summary, previous: prior, period: spec.current, priorPeriod: spec.prior)
    return WeeklyBrief(
      weekKey: spec.weekKey,
      period: spec.current,
      priorPeriod: spec.prior,
      operations: summary.totals.operations,
      priorOperations: prior.totals.operations,
      activeSeconds: summary.totals.active,
      focusBlockCount: summary.focusBlocks.count,
      focusSeconds: summary.focusSeconds,
      appSwitches: summary.appSwitches,
      peakHour: summary.peak,
      topCategory: summary.rankedCategories.first,
      topApp: summary.rankedApps.first,
      markdown: report.markdown
    )
  }

  static func build(
    rows: [Activity], rulesText: String, relativeTo now: Date = Date()
  ) -> WeeklyBrief {
    let spec = lastCompletedWeek(relativeTo: now)
    let currentRows = rows.filter { $0.date >= spec.current.start && $0.date < spec.current.end }
    let priorRows = rows.filter { $0.date >= spec.prior.start && $0.date < spec.prior.end }
    let summary = Summary(currentRows, rulesText: rulesText)
    let prior = Summary(priorRows, rulesText: rulesText)
    return build(currentSummary: summary, priorSummary: prior, spec: spec)
  }

  func polishWithLocalModel() async throws -> String {
    #if canImport(FoundationModels)
      if #available(macOS 26, *), Report.available {
        let session = LanguageModelSession(
          model: SystemLanguageModel.default,
          instructions:
            "你是本地活动分析助手。根据上周统计数据用简体中文写 2 句话以内、客观温和的周度节奏总结。不要夸大或臆测工作内容。"
        )
        let prompt = "上周（\(period.title)）：\(headline)。\(details)。"
        return try await session.respond(to: prompt).content
      }
    #endif
    throw CocoaError(.featureUnsupported)
  }
}
