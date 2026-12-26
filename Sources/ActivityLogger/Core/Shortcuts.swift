import AppIntents
import Foundation

/// 供 Apple 快捷指令 / 聚焦搜索调用：记录一笔项目用时（加密写入本地 .al2）。
struct LogProjectTimeIntent: AppIntent {
  static var title: LocalizedStringResource = "记录项目用时"
  static var description = IntentDescription("向 ActivityLogger 本地加密日志登记一笔项目用时与备注。")
  static var openAppWhenRun: Bool = false

  @Parameter(title: "项目名称")
  var project: String

  @Parameter(title: "用时（分钟）", default: 30)
  var minutes: Int

  @Parameter(title: "备注（可选）")
  var note: String?

  enum ValidationError: LocalizedError {
    case invalidProject
    case invalidMinutes
    case noteTooLong
    case writeFailed

    var errorDescription: String? {
      switch self {
      case .invalidProject: return "项目名称不能为空且不超过 80 个字符。"
      case .invalidMinutes: return "用时必须在 0 到 1440 分钟之间。"
      case .noteTooLong: return "备注长度不能超过 4000 个字符。"
      case .writeFailed: return "写入失败，请确认本机钥匙串与日志目录可用。"
      }
    }
  }

  static func makeEvent(project: String, minutes: Int, note: String?, date: Date = Date()) throws
    -> LogEvent
  {
    let trimmed = project.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 80 else { throw ValidationError.invalidProject }
    guard (0...1440).contains(minutes) else { throw ValidationError.invalidMinutes }
    let cleanNote = note ?? ""
    guard cleanNote.count <= 4000 else { throw ValidationError.noteTooLong }
    return LogEvent(
      time: date.iso8601MS, type: "journal", seconds: minutes * 60,
      project: trimmed, note: cleanNote)
  }

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    let event = try Self.makeEvent(project: project, minutes: minutes, note: note)
    let ok = await withCheckedContinuation { continuation in
      LogWriter.shared.append(event) { success in
        continuation.resume(returning: success)
      }
    }
    guard ok else { throw ValidationError.writeFailed }
    let summary =
      minutes > 0
      ? "已记录「\(event.project ?? "")」\(minutes) 分钟。"
      : "已记录「\(event.project ?? "")」备注。"
    return .result(dialog: IntentDialog(stringLiteral: summary))
  }
}

/// 供 Apple 快捷指令 / 聚焦搜索调用：返回今日聚合统计（不含备注正文）。
struct TodaySummaryIntent: AppIntent {
  static var title: LocalizedStringResource = "获取今日活动摘要"
  static var description = IntentDescription("返回 ActivityLogger 今日的纯本地聚合统计摘要（不含备注正文）。")
  static var openAppWhenRun: Bool = false

  static func formatSummary(_ summary: ActivityLogger.Summary, date: Date = Date()) -> String {
    let t = summary.totals
    var lines = [
      "ActivityLogger 今日摘要（\(date.dayKey)）",
      "操作总量：\(t.operations) 次（双击 \(t.clicks) · 剪贴板 \(t.copies) · 输入 \(t.sessions) 段 / \(t.keys) 键）",
    ]
    if t.sampled {
      lines.append("估算时长：活跃 \(durationText(t.active)) · 空闲 \(durationText(t.idle))")
    }
    if !summary.focusBlocks.isEmpty || summary.appSwitches > 0 {
      lines.append(
        "节奏：专注块 \(summary.focusBlocks.count) 段（\(durationText(summary.focusSeconds))）· 切换 \(summary.appSwitches) 次"
      )
    }
    if let topCat = summary.rankedCategories.first {
      lines.append("主要分类：\(topCat)")
    }
    if t.manual > 0 {
      lines.append("手动项目用时：\(durationText(t.manual))")
    }
    return lines.joined(separator: "\n")
  }

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let now = Date()
    let range = Period.day.range(now)
    let rules = Settings.shared.categoryRulesText
    let history = await withCheckedContinuation { continuation in
      LogWriter.shared.read(range) { result in
        continuation.resume(returning: result)
      }
    }
    let text = Self.formatSummary(
      ActivityLogger.Summary(history.rows, rulesText: rules), date: now)
    return .result(value: text, dialog: IntentDialog(stringLiteral: text))
  }
}

struct ActivityLoggerShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: LogProjectTimeIntent(),
      phrases: [
        "用 \(.applicationName) 记录项目用时",
        "在 \(.applicationName) 记一笔",
      ],
      shortTitle: "记录项目用时",
      systemImageName: "square.and.pencil"
    )
    AppShortcut(
      intent: TodaySummaryIntent(),
      phrases: [
        "查看 \(.applicationName) 今日活动摘要",
        "\(.applicationName) 今天怎么样",
      ],
      shortTitle: "今日活动摘要",
      systemImageName: "chart.bar.xaxis"
    )
  }
}
