import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// 免权限模式下自动以「活跃专注分钟」驱动热力图、趋势图与小时图，避免因默认关闭键鼠统计导致图表空白。
enum OverviewMetricAxis {
  static func dayValue(for day: Date, summary: Summary, useDuration: Bool) -> Double {
    guard let t = summary.days[day] else { return 0 }
    return useDuration ? Double(t.active) / 60.0 : Double(t.operations)
  }

  static func hourValue(for hour: Int, summary: Summary, useDuration: Bool) -> Double {
    guard (0..<24).contains(hour) else { return 0 }
    let t = summary.hours[hour]
    return useDuration ? Double(t.active) / 60.0 : Double(t.operations)
  }

  static func peakHour(summary: Summary, useDuration: Bool) -> Int? {
    if !useDuration { return summary.peak }
    var bestH: Int?
    var bestVal = 0
    for h in 0..<24 where summary.hours[h].active > bestVal {
      bestVal = summary.hours[h].active
      bestH = h
    }
    return bestH
  }

  static func dayCaption(day: Date, summary: Summary, useDuration: Bool) -> String {
    let t = summary.days[day] ?? Totals()
    if useDuration {
      return t.active > 0 ? "\(day.dayKey) · 专注活跃 \(durationText(t.active))" : "\(day.dayKey) · 暂无专注记录"
    }
    return "\(day.dayKey) · \(t.operations) 次操作"
  }
}

struct Overview: View {
  let report: Report
  let period: Period
  let weeklyBrief: WeeklyBrief?
  let dismissWeeklyBrief: (String) -> Void
  let selectDay: (Date) -> Void
  let selectApp: (String) -> Void
  let selectCategory: (String) -> Void
  var selectProject: (String) -> Void = { _ in }
  var logActiveProject: (String) -> Void = { _ in }
  @EnvironmentObject var settings: Settings
  @State private var showAllFocusBlocks = false
  @State private var polishedBrief = ""
  @State private var polishingBrief = false
  @State private var polishTask: Task<Void, Never>?
  @State private var copiedBrief = false
  @State private var copiedChatBrief = false
  @State private var hoveredDay: Date?

  private static let pineJade = Color(red: 0.118, green: 0.549, blue: 0.463)
  private static let pineJadeDeep = Color(red: 0.082, green: 0.420, blue: 0.353)
  private static let amberIdle = Color(red: 0.875, green: 0.420, blue: 0.153)
  private static let inkSlate = Color(red: 0.36, green: 0.42, blue: 0.46)

  private var isDay: Bool { period == .day }
  private var summary: Summary { report.summary }
  private var totals: Totals { summary.totals }
  private var days: [Date] { report.period.days }
  private var goldenHours: GoldenHoursWindow? { GoldenHoursAnalyzer.best2HourWindow(from: summary) }
  private var showGeekMetrics: Bool { settings.recordMouse || settings.recordTyping || settings.recordCopy }
  private var useDurationAxis: Bool { !showGeekMetrics || (totals.operations == 0 && totals.active > 0) }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if let brief = weeklyBrief {
          weeklyBriefCard(brief)
        }
        if isDay && settings.dailyFocusGoalMinutes > 0 {
          dailyFocusGoalBar
        }
        HStack(spacing: 8) {
          Spacer()
          Button {
            exportPeriodPostcard()
          } label: {
            Label("导出单张明信片", systemImage: "photo.on.rectangle.angled")
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          Button {
            export4CardSeries()
          } label: {
            Label("导出 4 张复盘组图", systemImage: "square.grid.2x2")
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
        HStack(spacing: 12) {
          if showGeekMetrics {
            metric(
              "操作总量", "\(totals.operations)", "上期 \(report.previous.totals.operations) 次",
              "chart.bar.fill", Self.pineJade)
            metric("输入段数", "\(totals.sessions)", "共 \(totals.keys) 键", "keyboard", Self.inkSlate)
            metric("剪贴板变化", "\(totals.copies)", "双击 \(totals.clicks) 次", "doc.on.doc", Self.inkSlate)
            metric(
              "活跃估算", totals.sampled ? durationText(totals.active) : "—",
              totals.sampled ? "空闲 \(durationText(totals.idle))" : "暂无时长采样", "timer", Self.amberIdle)
            metric(
              "专注块 / 切换", "\(summary.focusBlocks.count) 段",
              "切换 \(summary.appSwitches) 次"
                + (summary.focusSeconds > 0 ? " · \(durationText(summary.focusSeconds))" : ""),
              "bolt.horizontal", Self.pineJade)
          } else {
            metric(
              "专注活跃时长", totals.sampled ? durationText(totals.active) : "—",
              totals.sampled ? "休息空闲 \(durationText(totals.idle))" : "使用 1 分钟后自动出现",
              "timer", Self.pineJade)
            metric(
              "深度专注段数", "\(summary.focusBlocks.count) 段",
              summary.focusSeconds > 0 ? "累计 \(durationText(summary.focusSeconds))" : "单次持续 ≥15 分钟计为一段",
              "scope", Self.pineJadeDeep)
            metric(
              "黄金心流时段", goldenHours?.label ?? "探索中",
              goldenHours != nil ? "能量最集中的连续两小时" : "持续记录后自动发现",
              "sun.max", Self.amberIdle)
            metric(
              "主要投入领域", summary.rankedCategories.first ?? "自由探索",
              summary.rankedApps.first.map { "最常陪伴：\($0)" } ?? "仅按应用归类，不读内容",
              "leaf", Self.inkSlate)
          }
        }
        if let golden = goldenHours {
          HStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
              .foregroundStyle(Self.amberIdle)
            Text(golden.adviceText)
              .font(.callout)
              .foregroundStyle(.primary.opacity(0.86))
            Spacer()
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(Self.amberIdle.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
        if !settings.recordDuration {
          Toggle("估算前台应用时长", isOn: $settings.recordDuration)
            .toggleStyle(.switch).controlSize(.small)
          Text("启用后每 15 秒采样，连续 5 分钟没有操作后计为空闲。历史时长不会补算。")
            .font(.caption).foregroundStyle(.secondary).padding(.top, -10)
        }
        if totals.operations == 0 && !totals.sampled && summary.projects.isEmpty {
          VStack(spacing: 10) {
            Image(systemName: "leaf.circle")
              .font(.system(size: 32))
              .foregroundStyle(Self.pineJade)
            Text(isDay ? "素时账本已就绪 · 免权限模式运行中" : "这个时段还没有记录")
              .font(.headline)
            Text(
              isDay
                ? "当前仅在本机安静记录前台专注时长，不读键盘内容、不联网、不上传。使用电脑 1–2 分钟后即可看到你的第一段专注节奏，也可以在左侧手动记一笔项目用时。"
                : "可从左侧添加项目备注，或在使用电脑一段时间后点击刷新。"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 32)
          .padding(.horizontal, 20)
          .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 12))
        } else {
          if period == .year {
            panel("年度活动热力图", hint: "52 周视图 · 点击日期查看时间轴") {
              yearHeatmap
              heatmapLegend
            }
          } else if !isDay {
            let maxDayVal = max(1.0, days.map { OverviewMetricAxis.dayValue(for: $0, summary: summary, useDuration: useDurationAxis) }.max() ?? 1.0)
            panel(
              useDurationAxis ? "每日专注趋势" : "每日操作趋势",
              hint: useDurationAxis ? "按每日专注活跃分钟统计" : "双击、剪贴板变化和输入段数之和"
            ) {
              Chart(days, id: \.self) { day in
                BarMark(
                  x: .value("日期", day, unit: .day),
                  y: .value(useDurationAxis ? "分钟" : "操作", OverviewMetricAxis.dayValue(for: day, summary: summary, useDuration: useDurationAxis))
                )
                .foregroundStyle(Self.pineJade.gradient).cornerRadius(4)
              }.chartYScale(domain: 0...maxDayVal)
                .frame(height: 135)
            }
          }
          let peakH = OverviewMetricAxis.peakHour(summary: summary, useDuration: useDurationAxis)
          let maxHourVal = max(1.0, (0..<24).map { OverviewMetricAxis.hourValue(for: $0, summary: summary, useDuration: useDurationAxis) }.max() ?? 1.0)
          panel(
            useDurationAxis ? "每小时专注分布" : "小时分布",
            hint: peakH.map { (useDurationAxis ? "专注峰值  " : "操作峰值  ") + "\($0)–\($0 + 1) 时" } ?? "暂无记录"
          ) {
            Chart(0..<24, id: \.self) { h in
              BarMark(
                x: .value("小时", h),
                y: .value(useDurationAxis ? "分钟" : "操作", OverviewMetricAxis.hourValue(for: h, summary: summary, useDuration: useDurationAxis))
              )
                .foregroundStyle(h == peakH ? Self.pineJadeDeep : Self.pineJade.opacity(0.68))
                .cornerRadius(3)
            }.chartXScale(domain: -0.5...23.5)
              .chartXAxis { AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) }
              .chartYScale(domain: 0...maxHourVal)
              .frame(height: 124)
          }
          if totals.sampled {
            panel("每小时活跃与空闲", hint: "按分钟累计") {
              Chart(0..<24, id: \.self) { hour in
                BarMark(
                  x: .value("小时", hour), y: .value("分钟", Double(summary.hours[hour].active) / 60)
                )
                .foregroundStyle(by: .value("类型", "活跃"))
                BarMark(
                  x: .value("小时", hour), y: .value("分钟", Double(summary.hours[hour].idle) / 60)
                )
                .foregroundStyle(by: .value("类型", "空闲"))
              }.chartForegroundStyleScale(["活跃": Self.pineJade, "空闲": Self.amberIdle.opacity(0.75)])
                .chartXScale(domain: -0.5...23.5)
                .chartXAxis { AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) }
                .frame(height: 148)
            }
          }
          if !summary.focusBlocks.isEmpty {
            let sortedBlocks = summary.focusBlocks.sorted { $0.start > $1.start }
            let visibleBlocks = showAllFocusBlocks ? sortedBlocks : Array(sortedBlocks.prefix(6))
            panel(
              "专注时段",
              hint: "共 \(sortedBlocks.count) 段 · 累计 \(durationText(summary.focusSeconds)) · 点击查看当天"
            ) {
              VStack(spacing: 6) {
                ForEach(visibleBlocks) { block in
                  Button {
                    selectDay(block.start)
                  } label: {
                    HStack(spacing: 10) {
                      Image(systemName: "scope").foregroundStyle(Self.pineJade)
                      Text(formatFocusRange(block))
                        .font(.callout.monospacedDigit())
                      Text(block.category)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Self.pineJade.opacity(0.12), in: Capsule())
                      Spacer()
                      Text(durationText(block.duration))
                        .foregroundStyle(.secondary).monospacedDigit()
                      Image(systemName: "chevron.right")
                        .font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 4).padding(.horizontal, 6)
                    .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                }
                if sortedBlocks.count > 6 {
                  HStack {
                    Spacer()
                    Button(showAllFocusBlocks ? "收起" : "展开全部 \(sortedBlocks.count) 段") {
                      showAllFocusBlocks.toggle()
                    }
                    .buttonStyle(.link).font(.caption)
                  }
                }
              }
            }
          }
          HStack(alignment: .top, spacing: 14) {
            panel("应用分类", hint: "点击下钻到时间轴") {
              if summary.categories.isEmpty {
                Text("暂无可归类记录").foregroundStyle(.secondary)
              }
              ForEach(Array(summary.rankedCategories.prefix(8)), id: \.self) { name in
                let row = summary.categories[name] ?? Totals()
                let fraction = min(
                  1,
                  max(
                    0,
                    totals.active > 0
                      ? Double(row.active) / Double(max(1, totals.active))
                      : Double(row.operations) / Double(max(1, totals.operations))
                  )
                )
                Button {
                  selectCategory(name)
                } label: {
                  VStack(spacing: 5) {
                    HStack {
                      Text(name).lineLimit(1)
                      Spacer()
                      if showGeekMetrics && row.operations > 0 {
                        Text("\(row.operations) 次").foregroundStyle(.secondary)
                      }
                      if totals.sampled && row.active > 0 { Text(durationText(row.active)) }
                      Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    ProgressView(value: fraction).tint(Self.pineJade)
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
            }
            if !isDay && period != .year {
              panel("活动热力图", hint: "点击日期查看时间轴") {
                calendarGrid
                heatmapLegend
              }
            }
          }
          if !summary.projects.isEmpty || !settings.activeSuiteProjectName.isEmpty {
            let rankedProjects = summary.projects.sorted { lhs, rhs in
              lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
            }
            let totalProjectSeconds = max(1, rankedProjects.reduce(0) { $0 + $1.value })
            let activeName = settings.activeSuiteProjectName.trimmingCharacters(in: .whitespacesAndNewlines)
            panel("项目投入分布", hint: "汇总专注计时、墨写里程碑与手动记笔 · 点击下钻时间轴") {
              if !activeName.isEmpty && summary.projects[activeName] == nil {
                HStack(spacing: 8) {
                  Image(systemName: "folder.fill")
                    .font(.caption)
                    .foregroundStyle(Self.pineJade)
                  Button(activeName) {
                    SuiteEventReceiver.openWorkbench(projectName: activeName)
                  }
                  .buttonStyle(.plain)
                  .font(.subheadline.weight(.medium))
                  Text("当前工作台")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Self.pineJade.opacity(0.14), in: Capsule())
                    .foregroundStyle(Self.pineJade)
                  Spacer()
                  Button("+ 记一笔") {
                    logActiveProject(activeName)
                  }
                  .buttonStyle(.bordered)
                  .controlSize(.small)
                }
              }
              ForEach(rankedProjects, id: \.key) { name, seconds in
                let fraction = min(1.0, max(0.0, Double(seconds) / Double(totalProjectSeconds)))
                let pct = Int((fraction * 100).rounded())
                Button {
                  selectProject(name)
                } label: {
                  VStack(spacing: 5) {
                    HStack(spacing: 6) {
                      Text(name).lineLimit(1)
                      if !activeName.isEmpty && name == activeName {
                        Text("当前工作台")
                          .font(.caption2.weight(.medium))
                          .padding(.horizontal, 6)
                          .padding(.vertical, 2)
                          .background(Self.pineJade.opacity(0.14), in: Capsule())
                          .foregroundStyle(Self.pineJade)
                      }
                      Spacer()
                      Text("\(pct)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                      Text(durationText(seconds)).monospacedDigit()
                      Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    ProgressView(value: fraction).tint(Self.pineJade)
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
              }
            }
          }
          panel("应用排行", hint: (totals.active > 0 ? "按活跃时长" : "按操作量") + " · 点击下钻到时间轴") {
            if summary.apps.isEmpty { Text("暂无应用记录").foregroundStyle(.secondary) }
            ForEach(Array(summary.rankedApps.prefix(10)), id: \.self) { name in
              let row = summary.apps[name] ?? Totals()
              let fraction = min(
                1,
                max(
                  0,
                  totals.active > 0
                    ? Double(row.active) / Double(max(1, totals.active))
                    : Double(row.operations) / Double(max(1, totals.operations))
                )
              )
              Button {
                selectApp(name)
              } label: {
                VStack(spacing: 5) {
                  HStack {
                    Text(name).lineLimit(1)
                    Spacer()
                    if showGeekMetrics && row.operations > 0 {
                      Text("\(row.operations) 次").foregroundStyle(.secondary)
                    }
                    if totals.sampled { Text(durationText(row.active)) }
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                  }
                  ProgressView(value: fraction).tint(Self.pineJade)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
        }
      }.padding(20)
    }.background(Color(nsColor: .windowBackgroundColor))
  }

  private var dailyFocusGoalBar: some View {
    let goalSeconds = max(60, settings.dailyFocusGoalMinutes * 60)
    let achieved = max(summary.focusSeconds, totals.active)
    let progress = min(1.0, Double(achieved) / Double(goalSeconds))
    let pct = Int((progress * 100).rounded())
    return VStack(alignment: .leading, spacing: 6) {
      HStack {
        Label("今日专注目标", systemImage: "leaf")
          .font(.subheadline.weight(.medium))
          .foregroundStyle(Self.pineJade)
        Spacer()
        Text("\(durationText(achieved)) / \(settings.dailyFocusGoalMinutes / 60) 小时 · \(pct)%")
          .font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
      }
      ProgressView(value: progress)
        .tint(Self.pineJade)
    }
    .padding(12)
    .background(Self.pineJade.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
  }

  private func exportPeriodPostcard() {
    guard let data = WeeklyPostcardRenderer.renderReportPNG(report: report, period: period) else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "素时明信片-\(period.rawValue).png"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    try? data.write(to: url, options: .atomic)
  }

  private func export4CardSeries() {
    let mwWords = MarkWriteSnapshotReader.loadTodayWordsDelta()?.words
    let pages = WeeklyPostcardRenderer.render4CardSeriesPNGs(
      report: report,
      period: period,
      narrativeMode: !showGeekMetrics,
      markWriteWordsDelta: mwWords
    )
    guard !pages.isEmpty else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.prompt = "导出 4 张素瓷复盘组图到此文件夹"
    guard panel.runModal() == .OK, let folder = panel.url else { return }
    var firstURL: URL?
    for (idx, data) in pages.enumerated() {
      let dest = folder.appendingPathComponent("素时复盘-\(period.rawValue)-0\(idx + 1).png")
      try? data.write(to: dest, options: .atomic)
      if firstURL == nil { firstURL = dest }
    }
    if let firstURL {
      NSWorkspace.shared.activateFileViewerSelecting([firstURL])
    }
  }

  private func exportPostcard(_ brief: WeeklyBrief) {
    guard let data = WeeklyPostcardRenderer.renderPNG(brief: brief) else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "素时周报-\(brief.weekKey).png"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    try? data.write(to: url, options: .atomic)
  }

  private func weeklyBriefCard(_ brief: WeeklyBrief) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label("上周节奏回顾（\(brief.period.title)）", systemImage: "calendar.badge.checkmark")
          .font(.headline)
          .foregroundStyle(Self.pineJade)
        Spacer()
        Button(copiedChatBrief ? "已复制纯文本" : "复制群聊纯文本") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(brief.plainChatText, forType: .string)
          copiedChatBrief = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedChatBrief = false }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button(copiedBrief ? "已复制" : "复制 Markdown") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(brief.markdown, forType: .string)
          copiedBrief = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedBrief = false }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        Button("导出周报明信片") {
          exportPostcard(brief)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        if Report.available || settings.aiReflectionEnabled {
          Button(polishingBrief ? "生成中…" : (Report.available ? "本机润色" : "生成周小结")) {
            polishingBrief = true
            polishTask?.cancel()
            polishTask = Task { @MainActor in
              if Report.available, let text = try? await brief.polishWithLocalModel(), !Task.isCancelled {
                polishedBrief = text
              } else if settings.aiReflectionEnabled,
                        let text = try? await brief.polishWithConfiguredModel(
                          endpoint: settings.aiReflectionEndpoint,
                          model: settings.aiReflectionModel,
                          apiKey: settings.aiReflectionAPIKey
                        ), !Task.isCancelled {
                polishedBrief = text
              }
              polishingBrief = false
            }
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
          .disabled(polishingBrief)
        }
        Button {
          dismissWeeklyBrief(brief.weekKey)
        } label: {
          Image(systemName: "xmark")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("本周不再显示")
      }
      Text(brief.headline).font(.subheadline.weight(.medium))
      if !brief.details.isEmpty {
        Text(brief.details).font(.caption).foregroundStyle(.secondary)
      }
      if !polishedBrief.isEmpty {
        Text(polishedBrief)
          .font(.callout)
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Self.pineJade.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Self.pineJade.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Self.pineJade.opacity(0.22)))
    .onChange(of: brief.weekKey) { _, _ in
      polishTask?.cancel()
      polishedBrief = ""
      polishingBrief = false
    }
    .onDisappear {
      polishTask?.cancel()
    }
  }

  private func formatFocusRange(_ block: FocusBlock) -> String {
    let startTime = block.start.formatted(.dateTime.hour().minute())
    let endTime = block.end.formatted(.dateTime.hour().minute())
    if isDay {
      return "\(startTime)–\(endTime)"
    }
    let dayPart = block.start.formatted(.dateTime.month().day())
    return "\(dayPart) \(startTime)–\(endTime)"
  }

  private var heatmapLegend: some View {
    HStack(spacing: 4) {
      Spacer()
      Text("少").font(.caption2).foregroundStyle(.secondary)
      ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { w in
        RoundedRectangle(cornerRadius: 2)
          .fill(w == 0 ? Color.secondary.opacity(0.12) : Self.pineJade.opacity(0.22 + w * 0.78))
          .frame(width: 10, height: 10)
      }
      Text("多").font(.caption2).foregroundStyle(.secondary)
    }
  }

  private var yearHeatmap: some View {
    let cal = Period.calendar
    let now = Date()
    let high = max(1.0, days.map { OverviewMetricAxis.dayValue(for: $0, summary: summary, useDuration: useDurationAxis) }.max() ?? 0)
    let firstWeekdayOffset = (cal.component(.weekday, from: report.period.start) + 5) % 7
    let padded: [Date?] = Array(repeating: nil, count: firstWeekdayOffset) + days.map { Optional($0) }
    let weekCount = (padded.count + 6) / 7
    let cell: CGFloat = 11
    let gap: CGFloat = 3
    let step = cell + gap
    let canvasWidth = max(1, CGFloat(weekCount) * step - gap)
    let canvasHeight = CGFloat(7) * step - gap

    func dayAt(_ loc: CGPoint) -> Date? {
      let col = Int(loc.x / step)
      let row = Int(loc.y / step)
      guard col >= 0 && col < weekCount && row >= 0 && row < 7 else { return nil }
      let idx = col * 7 + row
      guard idx < padded.count, let day = padded[idx], day <= now else { return nil }
      return day
    }

    return VStack(alignment: .leading, spacing: 6) {
      ScrollView(.horizontal, showsIndicators: true) {
        HStack(alignment: .top, spacing: 4) {
          VStack(spacing: gap) {
            ForEach(Array(["一", "", "三", "", "五", "", "日"].enumerated()), id: \.offset) { _, label in
              Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .frame(width: 12, height: cell)
            }
          }
          Canvas { ctx, _ in
            for weekIndex in 0..<weekCount {
              for row in 0..<7 {
                let idx = weekIndex * 7 + row
                guard idx < padded.count, let day = padded[idx] else { continue }
                let val = OverviewMetricAxis.dayValue(for: day, summary: summary, useDuration: useDurationAxis)
                let weight = val / high
                let rect = CGRect(
                  x: CGFloat(weekIndex) * step,
                  y: CGFloat(row) * step,
                  width: cell,
                  height: cell)
                let path = Path(roundedRect: rect, cornerRadius: 2.5)
                let fill: Color =
                  val <= 0
                  ? Color.secondary.opacity(0.11)
                  : Self.pineJade.opacity(0.22 + weight * 0.78)
                ctx.fill(path, with: .color(fill))
                if hoveredDay == day {
                  ctx.stroke(path, with: .color(.primary.opacity(0.6)), lineWidth: 1)
                }
              }
            }
          }
          .frame(width: canvasWidth, height: canvasHeight)
          .contentShape(Rectangle())
          .onContinuousHover { phase in
            switch phase {
            case .active(let loc): hoveredDay = dayAt(loc)
            case .ended: hoveredDay = nil
            }
          }
          .onTapGesture { loc in
            if let day = dayAt(loc) { selectDay(day) }
          }
        }
        .padding(.vertical, 4)
      }
      if let day = hoveredDay {
        Text("\(OverviewMetricAxis.dayCaption(day: day, summary: summary, useDuration: useDurationAxis))（点击查看时间轴）")
          .font(.caption2)
          .foregroundStyle(.secondary)
      }
    }
  }

  private var calendarGrid: some View {
    let cal = Period.calendar
    let offset = (cal.component(.weekday, from: report.period.start) + 5) % 7
    let high = max(1.0, days.map { OverviewMetricAxis.dayValue(for: $0, summary: summary, useDuration: useDurationAxis) }.max() ?? 0)
    return LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 5
    ) {
      ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) {
        Text($0).font(.caption).foregroundStyle(.secondary)
      }
      ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 26) }
      ForEach(days, id: \.self) { day in
        let val = OverviewMetricAxis.dayValue(for: day, summary: summary, useDuration: useDurationAxis)
        let weight = val / high
        Button {
          selectDay(day)
        } label: {
          Text("\(cal.component(.day, from: day))").font(.caption.monospacedDigit())
            .frame(maxWidth: .infinity, minHeight: 26)
            .foregroundStyle(weight > 0.55 ? Color.white : Color.primary)
            .background(
              val <= 0 ? Color.secondary.opacity(0.09) : Self.pineJade.opacity(0.22 + weight * 0.78),
              in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).disabled(day > Date())
          .help(OverviewMetricAxis.dayCaption(day: day, summary: summary, useDuration: useDurationAxis))
      }
    }
  }

  private func metric(
    _ title: String, _ value: String, _ caption: String, _ icon: String, _ color: Color
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(title, systemImage: icon)
        .foregroundStyle(color)
        .font(.callout.weight(.medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      Text(value).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.55)
      Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding(14)
      .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.13)))
  }

  private func panel<Content: View>(
    _ title: String, hint: String, @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(title).font(.headline)
        Spacer()
        Text(hint).font(.caption).foregroundStyle(.secondary)
      }
      content()
    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.secondary.opacity(0.13)))
  }
}
