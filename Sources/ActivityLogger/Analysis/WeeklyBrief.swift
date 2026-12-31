import AppKit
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

  /// 构造严格脱敏的周度复盘请求体（仅含统计汇总数字，绝不含私人备注与原始事件）
  func desensitizedReflectionRequestBody(model: String) -> Data? {
    let prompt = "上周（\(period.title)）：\(headline)。\(details)。"
    let payload: [String: Any] = [
      "model": model,
      "temperature": 0.4,
      "messages": [
        [
          "role": "system",
          "content": "你是温和克制的个人时间复盘助手。请仅根据提供的脱敏统计数字，用简体中文写 2 句话以内、自然不鸡汤的周度节奏小结，不要臆测未提供的工作内容。"
        ],
        [
          "role": "user",
          "content": prompt
        ]
      ]
    ]
    return try? JSONSerialization.data(withJSONObject: payload)
  }

  /// 跨版本温和复盘：优先使用 macOS 26 本机模型；若用户在设置中开启了自定义接口（Ollama / DeepSeek / Kimi），则发送严格脱敏摘要。
  func polishWithConfiguredModel(
    endpoint: String,
    model: String,
    apiKey: String
  ) async throws -> String {
    guard let url = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
          let body = desensitizedReflectionRequestBody(model: model) else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.timeoutInterval = 25
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedKey.isEmpty {
      req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
    }
    req.httpBody = body
    let (data, response) = try await URLSession.shared.data(for: req)
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      throw CocoaError(.fileReadUnknown)
    }
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let choices = obj["choices"] as? [[String: Any]],
          let msg = choices.first?["message"] as? [String: Any],
          let content = msg["content"] as? String else {
      throw CocoaError(.coderReadCorrupt)
    }
    return content.trimmingCharacters(in: .whitespacesAndNewlines)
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

/// 将脱敏后的周度或任意周期节奏回顾渲染为素瓷 + 松烟青东方美学明信片 PNG（1080×1350），便于分享至朋友圈或小红书。
enum WeeklyPostcardRenderer {
  static func renderReportPNG(report: Report, period: Period) -> Data? {
    let summary = report.summary
    let syntheticBrief = WeeklyBrief(
      weekKey: period.rawValue,
      period: report.period,
      priorPeriod: report.priorPeriod,
      operations: summary.totals.operations,
      priorOperations: report.previous.totals.operations,
      activeSeconds: summary.totals.active,
      focusBlockCount: summary.focusBlocks.count,
      focusSeconds: summary.focusSeconds,
      appSwitches: summary.appSwitches,
      peakHour: summary.peak,
      topCategory: summary.rankedCategories.first,
      topApp: summary.rankedApps.first,
      markdown: report.markdown
    )
    let title: String
    switch period {
    case .day: title = "今日专注足迹"
    case .week, .last7Days: title = "一周专注足迹"
    case .month, .last30Days: title = "本月专注足迹"
    case .year: title = "年度专注足迹"
    }
    return renderPNG(brief: syntheticBrief, customTitle: title)
  }

  static func renderPNG(brief: WeeklyBrief, customTitle: String = "一周专注足迹") -> Data? {
    let width = 1080
    let height = 1350
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: width,
      pixelsHigh: height,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: width, height: height)

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let porcelain = NSColor(calibratedRed: 0.969, green: 0.961, blue: 0.941, alpha: 1)
    let surface = NSColor(calibratedRed: 0.937, green: 0.925, blue: 0.894, alpha: 1)
    let ink = NSColor(calibratedRed: 0.106, green: 0.110, blue: 0.118, alpha: 1)
    let inkSecondary = NSColor(calibratedRed: 0.361, green: 0.369, blue: 0.392, alpha: 1)
    let pineJade = NSColor(calibratedRed: 0.118, green: 0.549, blue: 0.463, alpha: 1)
    let hairline = NSColor(calibratedRed: 0.106, green: 0.110, blue: 0.118, alpha: 0.10)

    // 1. Porcelain canvas
    porcelain.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()

    // 2. Crisp editorial border frame
    let frameRect = NSRect(x: 56, y: 56, width: width - 112, height: height - 112)
    let framePath = NSBezierPath(roundedRect: frameRect, xRadius: 28, yRadius: 28)
    NSColor.white.withAlphaComponent(0.75).setFill()
    framePath.fill()
    hairline.setStroke()
    framePath.lineWidth = 2
    framePath.stroke()

    // Helper: draw text using top-down y coordinate
    func drawText(
      _ text: String, x: CGFloat, topY: CGFloat, maxWidth: CGFloat, font: NSFont, color: NSColor
    ) {
      let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
      ]
      let ns = NSString(string: text)
      let bounds = ns.boundingRect(
        with: NSSize(width: maxWidth, height: 400),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: attrs
      )
      let rect = NSRect(x: x, y: CGFloat(height) - topY - ceil(bounds.height), width: maxWidth, height: ceil(bounds.height))
      ns.draw(in: rect, withAttributes: attrs)
    }

    // 3. Brand seal & title
    let dotRect = NSRect(x: 112, y: CGFloat(height) - 140, width: 16, height: 16)
    pineJade.setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    drawText(
      "素序 · 素时账本",
      x: 140, topY: 120, maxWidth: 600,
      font: NSFont.systemFont(ofSize: 24, weight: .medium),
      color: pineJade
    )

    let serifTitle = NSFont(name: "Songti SC", size: 64) ?? NSFont.systemFont(ofSize: 56, weight: .semibold)
    drawText(
      customTitle,
      x: 112, topY: 196, maxWidth: 840,
      font: serifTitle,
      color: ink
    )
    drawText(
      brief.period.title,
      x: 112, topY: 288, maxWidth: 840,
      font: NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .regular),
      color: inkSecondary
    )

    // Divider line
    cg.saveGState()
    hairline.setFill()
    NSRect(x: 112, y: CGFloat(height) - 356, width: CGFloat(width - 224), height: 2).fill()
    cg.restoreGState()

    // 4. Primary stat block
    let primaryMetricValue = brief.activeSeconds > 0
      ? durationText(brief.activeSeconds)
      : (brief.focusSeconds > 0 ? durationText(brief.focusSeconds) : "\(brief.operations) 次")
    let primaryMetricLabel = brief.activeSeconds > 0
      ? "本周活跃时长"
      : (brief.focusSeconds > 0 ? "累计深度专注" : "记录操作次数")

    drawText(
      primaryMetricLabel,
      x: 112, topY: 398, maxWidth: 500,
      font: NSFont.systemFont(ofSize: 24, weight: .medium),
      color: inkSecondary
    )
    drawText(
      primaryMetricValue,
      x: 112, topY: 444, maxWidth: 840,
      font: NSFont.monospacedDigitSystemFont(ofSize: 84, weight: .semibold),
      color: ink
    )

    // 5. Three quiet summary rows inside a warm porcelain surface card
    let cardRect = NSRect(x: 112, y: CGFloat(height) - 960, width: CGFloat(width - 224), height: 356)
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 20, yRadius: 20)
    surface.setFill()
    cardPath.fill()

    let rows: [(String, String)] = [
      ("深度专注块", brief.focusBlockCount > 0 ? "\(brief.focusBlockCount) 段 · \(durationText(brief.focusSeconds))" : "保持平和节奏"),
      ("主要投入领域", brief.topCategory ?? "自由探索"),
      ("最常陪伴应用", brief.topApp ?? "本机记录"),
      ("灵感峰值时段", brief.peakHour.map { String(format: "%02d:00 – %02d:00", $0, ($0 + 1) % 24) } ?? "全天均衡"),
    ]
    for (idx, row) in rows.enumerated() {
      let rowTop = 640 + CGFloat(idx) * 76
      drawText(
        row.0,
        x: 152, topY: rowTop, maxWidth: 320,
        font: NSFont.systemFont(ofSize: 24, weight: .regular),
        color: inkSecondary
      )
      drawText(
        row.1,
        x: 472, topY: rowTop, maxWidth: 460,
        font: NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .semibold),
        color: ink
      )
    }

    // 6. Footer privacy seal
    drawText(
      "所有统计仅在你的电脑本地完成，绝不上传原文与隐私记录。",
      x: 112, topY: 1140, maxWidth: 840,
      font: NSFont.systemFont(ofSize: 22, weight: .regular),
      color: inkSecondary
    )
    drawText(
      "SuSuite · 开源永久免费 · \(brief.weekKey)",
      x: 112, topY: 1188, maxWidth: 840,
      font: NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .medium),
      color: pineJade
    )

    return rep.representation(using: .png, properties: [:])
  }
}
