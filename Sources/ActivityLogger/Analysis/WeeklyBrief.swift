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
    var parts: [String] = []
    if activeSeconds > 0 {
      parts.append("估算专注 \(durationText(activeSeconds))")
    }
    if focusBlockCount > 0 {
      parts.append("\(focusBlockCount) 段深度心流（\(durationText(focusSeconds))）")
    }
    if operations > 0 {
      parts.append("共 \(operations) 次操作")
      if priorOperations > 0 {
        let delta = operations - priorOperations
        if delta != 0 {
          parts.append("较前一周\(delta > 0 ? "多" : "少") \(abs(delta)) 次")
        }
      }
    }
    return parts.isEmpty ? "本周安静起步" : parts.joined(separator: " · ")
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

  /// 群聊直贴纯文本周复盘（零 `#` / `**` / Markdown 表格，适合微信、企微、飞书、钉钉）
  var plainChatText: String {
    var lines: [String] = ["【上周专注节奏回顾 · \(period.title)】"]
    lines.append("· 总览：\(headline)")
    if let topCategory { lines.append("· 主要投入领域：\(topCategory)") }
    if let topApp { lines.append("· 最常陪伴工具：\(topApp)") }
    if let peakHour {
      lines.append(String(format: "· 精力峰值时段：%02d:00–%02d:00", peakHour, (peakHour + 1) % 24))
    }
    if focusBlockCount > 0 {
      lines.append("· 深度专注块：\(focusBlockCount) 段（累计 \(durationText(focusSeconds))）")
    }
    return lines.joined(separator: "\n")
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

/// 黄金心流时段发现器：在 24 小时分布中找出累计活跃/专注最高的连续 2 小时窗口。
struct GoldenHoursWindow: Equatable {
  let startHour: Int
  let endHour: Int
  let activeSeconds: Int

  var label: String {
    String(format: "%02d:00–%02d:00", startHour, endHour)
  }

  var adviceText: String {
    "你的黄金心流时段大约在 \(label)，适合把最重要的创作或深度工作留给这段时间。"
  }
}

enum GoldenHoursAnalyzer {
  static func best2HourWindow(from summary: Summary) -> GoldenHoursWindow? {
    let useDuration = summary.hours.contains { $0.active > 0 }
    var bestStart: Int?
    var bestScore = 0
    var bestActive = 0

    for h in 0..<23 {
      let score: Int
      let activeSum = summary.hours[h].active + summary.hours[h + 1].active
      if useDuration {
        score = activeSum
      } else {
        score = summary.hours[h].operations + summary.hours[h + 1].operations
      }
      if score > bestScore {
        bestScore = score
        bestStart = h
        bestActive = activeSum
      }
    }
    guard let start = bestStart, bestScore > 0 else { return nil }
    return GoldenHoursWindow(startHour: start, endHour: start + 2, activeSeconds: bestActive)
  }
}

/// 可选读取墨写 MarkWrite 脱敏字数快照（仅本机只读，绝不碰稿件正文）
enum MarkWriteSnapshotReader {
  private struct Payload: Decodable {
    let today: String?
    let todayWordsDelta: Int?
    let workspaceName: String?
  }

  static func loadTodayWordsDelta(todayKey: String = Date().dayKey) -> (words: Int, workspace: String?)? {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    guard let url = appSupport?.appendingPathComponent("墨写/widget-snapshot.json"),
          let data = try? Data(contentsOf: url),
          let decoded = try? JSONDecoder().decode(Payload.self, from: data),
          let delta = decoded.todayWordsDelta,
          delta > 0 else {
      return nil
    }
    if let snapDay = decoded.today, snapDay != todayKey { return nil }
    return (delta, decoded.workspaceName)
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

  /// 生成 4 张 1080×1350（4:5）素瓷周期/年度复盘组图 PNG，适合朋友圈与小红书分享。
  /// `narrativeMode = true`（默认）使用去极客化叙事文案，隐藏原始双击/按键数字，并可选融入墨写字数里程碑。
  static func render4CardSeriesPNGs(
    report: Report,
    period: Period,
    narrativeMode: Bool = true,
    markWriteWordsDelta: Int? = nil
  ) -> [Data] {
    let summary = report.summary
    let totals = summary.totals
    let goldenWindow = GoldenHoursAnalyzer.best2HourWindow(from: summary)
    let periodLabel: String = {
      switch period {
      case .day: return "今日"
      case .week: return "本周"
      case .month: return "本月"
      case .year: return "年度"
      case .last7Days: return "近 7 天"
      case .last30Days: return "近 30 天"
      }
    }()
    let activeDays = summary.days.values.filter { $0.operations > 0 || $0.active > 0 }.count
    let topCats = summary.categories
      .sorted { ($0.value.active, $0.value.operations) > ($1.value.active, $1.value.operations) }
      .prefix(4)
    let topApps = Array(
      summary.apps
        .sorted { ($0.value.active, $0.value.operations) > ($1.value.active, $1.value.operations) }
        .prefix(4)
    )
    let appLines: [(String, String)] = topApps.enumerated().map { idx, item in
      let val = item.value.active > 0 ? durationText(item.value.active) : "\(item.value.operations) 次"
      return ("\(idx + 1). \(item.key)", val)
    }

    let card2Lines: [(String, String)]
    if narrativeMode {
      var rows: [(String, String)] = [
        ("最佳心流窗口", goldenWindow?.label ?? "全天均衡分布"),
        ("深度专注累计", summary.focusBlocks.count > 0 ? "\(summary.focusBlocks.count) 段 · \(durationText(summary.focusSeconds))" : "保持轻松节奏"),
        ("专注占比", totals.active > 0 ? "\(Int((Double(summary.focusSeconds) / Double(totals.active) * 100).rounded()))%" : "持续累积中"),
      ]
      if let words = markWriteWordsDelta, words > 0 {
        rows.append(("墨写文稿产出", "+\(words) 字"))
      }
      card2Lines = rows
    } else {
      card2Lines = [
        ("累计操作节奏", "\(totals.operations) 次"),
        ("输入与剪贴板", "\(totals.sessions) 段输入 · \(totals.copies) 次复制"),
        ("专注累计占比", totals.active > 0 ? "\(Int((Double(summary.focusSeconds) / Double(totals.active) * 100).rounded()))%" : "持续记录中"),
      ]
    }

    let cards: [(tag: String, title: String, hero: String, subtitle: String, lines: [(String, String)])] = [
      (
        tag: "素时账本 · \(periodLabel)复盘 1/4",
        title: "\(periodLabel)专注总览",
        hero: totals.sampled ? durationText(totals.active) : (summary.focusSeconds > 0 ? durationText(summary.focusSeconds) : "安静起步"),
        subtitle: "所有记录仅在本机钥匙串加密保存，零云端上传",
        lines: [
          ("活跃记录天数", "\(max(activeDays, (totals.operations > 0 || totals.active > 0) ? 1 : 0)) 天"),
          ("深度专注段数", "\(summary.focusBlocks.count) 段 · \(durationText(summary.focusSeconds))"),
          ("最常投入领域", topCats.first?.key ?? "自由探索"),
        ]
      ),
      (
        tag: "素时账本 · \(periodLabel)复盘 2/4",
        title: "你的黄金心流时段",
        hero: goldenWindow?.label ?? summary.peak.map { String(format: "%02d:00–%02d:00", $0, ($0 + 1) % 24) } ?? "全天均衡",
        subtitle: "找到最容易进入心流的连续两小时，把难事留给它",
        lines: card2Lines
      ),
      (
        tag: "素时账本 · \(periodLabel)复盘 3/4",
        title: "最常陪伴的领域与工具",
        hero: topCats.first?.key ?? topApps.first?.key ?? "安静起步",
        subtitle: "不读取具体键入内容，仅按应用归类呈现投入分布",
        lines: appLines.isEmpty ? [("暂无应用明细", "继续使用自动累计")] : appLines
      ),
      (
        tag: "素时账本 · \(periodLabel)复盘 4/4",
        title: "给这段时间的素瓷印章",
        hero: "\(summary.focusBlocks.count) 段心流",
        subtitle: "不必追赶别人的速度，认真度过的每一小时都算数",
        lines: [
          ("复盘周期", periodLabel),
          ("数据归属", "100% 本机加密 · 开源永久免费"),
          ("生态家族", "素序 · SuSuite（1 + 4）"),
        ]
      ),
    ]

    return cards.compactMap { card in
      renderGenericPorcelainCard(
        tag: card.tag,
        title: card.title,
        hero: card.hero,
        subtitle: card.subtitle,
        rows: card.lines
      )
    }
  }

  private static func renderGenericPorcelainCard(
    tag: String,
    title: String,
    hero: String,
    subtitle: String,
    rows: [(String, String)]
  ) -> Data? {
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

    let porcelain = NSColor(calibratedRed: 0.969, green: 0.961, blue: 0.941, alpha: 1)
    let surface = NSColor(calibratedRed: 0.937, green: 0.925, blue: 0.894, alpha: 1)
    let ink = NSColor(calibratedRed: 0.106, green: 0.110, blue: 0.118, alpha: 1)
    let inkSecondary = NSColor(calibratedRed: 0.361, green: 0.369, blue: 0.392, alpha: 1)
    let pineJade = NSColor(calibratedRed: 0.118, green: 0.549, blue: 0.463, alpha: 1)
    let rule = NSColor(calibratedRed: 0.106, green: 0.110, blue: 0.118, alpha: 0.10)

    porcelain.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()

    let outer = NSBezierPath(roundedRect: NSRect(x: 56, y: 56, width: width - 112, height: height - 112), xRadius: 28, yRadius: 28)
    rule.setStroke()
    outer.lineWidth = 2
    outer.stroke()

    func draw(_ s: String, x: CGFloat, topY: CGFloat, maxW: CGFloat, font: NSFont, color: NSColor) {
      let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
      let rect = NSRect(x: x, y: CGFloat(height) - topY - 120, width: maxW, height: 120)
      NSString(string: s).draw(in: rect, withAttributes: attrs)
    }

    pineJade.setFill()
    NSRect(x: 112, y: height - 156, width: 64, height: 6).fill()
    draw(tag, x: 112, topY: 186, maxW: 840, font: .systemFont(ofSize: 24, weight: .medium), color: pineJade)
    draw(title, x: 112, topY: 240, maxW: 840, font: NSFont(name: "Songti SC", size: 54) ?? .systemFont(ofSize: 48, weight: .semibold), color: ink)
    draw(hero, x: 112, topY: 368, maxW: 840, font: .monospacedDigitSystemFont(ofSize: 72, weight: .bold), color: pineJade)
    draw(subtitle, x: 112, topY: 486, maxW: 840, font: .systemFont(ofSize: 24, weight: .regular), color: inkSecondary)

    let cardRect = NSRect(x: 112, y: height - 990, width: width - 224, height: 410)
    surface.setFill()
    NSBezierPath(roundedRect: cardRect, xRadius: 20, yRadius: 20).fill()

    for (idx, row) in rows.prefix(4).enumerated() {
      let rowTop = 640 + CGFloat(idx) * 86
      draw(row.0, x: 152, topY: rowTop, maxW: 360, font: .systemFont(ofSize: 24, weight: .regular), color: inkSecondary)
      draw(row.1, x: 520, topY: rowTop, maxW: 410, font: .monospacedDigitSystemFont(ofSize: 25, weight: .semibold), color: ink)
    }

    draw("素序 · SuSuite · 素时账本", x: 112, topY: 1168, maxW: 840, font: .systemFont(ofSize: 21, weight: .medium), color: pineJade)
    return rep.representation(using: .png, properties: [:])
  }
}
