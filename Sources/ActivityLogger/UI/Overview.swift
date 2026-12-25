import Charts
import SwiftUI

struct Overview: View {
  let report: Report
  let isDay: Bool
  let selectDay: (Date) -> Void
  @EnvironmentObject var settings: Settings
  private var summary: Summary { report.summary }
  private var totals: Totals { summary.totals }
  private var days: [Date] { report.period.days }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 12) {
          metric(
            "操作总量", "\(totals.operations)", "上期 \(report.previous.totals.operations) 次",
            "chart.bar.fill", .indigo)
          metric("输入段数", "\(totals.sessions)", "共 \(totals.keys) 键", "keyboard", .blue)
          metric("剪贴板变化", "\(totals.copies)", "双击 \(totals.clicks) 次", "doc.on.doc", .teal)
          metric(
            "活跃估算", totals.sampled ? durationText(totals.active) : "—",
            totals.sampled ? "空闲 \(durationText(totals.idle))" : "暂无时长采样", "timer", .orange)
          metric(
            "专注块 / 切换", "\(summary.focusBlocks.count) 段",
            "切换 \(summary.appSwitches) 次"
              + (summary.focusSeconds > 0 ? " · \(durationText(summary.focusSeconds))" : ""),
            "bolt.horizontal", .green)
        }
        if !settings.recordDuration {
          Toggle("估算前台应用时长", isOn: $settings.recordDuration)
            .toggleStyle(.switch).controlSize(.small)
          Text("启用后每 15 秒采样，连续 5 分钟没有操作后计为空闲。历史时长不会补算。")
            .font(.caption).foregroundStyle(.secondary).padding(.top, -10)
        }
        if totals.operations == 0 && !totals.sampled && summary.projects.isEmpty {
          ContentUnavailableView(
            "这个时段还没有记录", systemImage: "calendar.badge.clock",
            description: Text("可从左侧添加项目备注，或在使用电脑一段时间后点击刷新。")
          )
          .padding(.vertical, 25)
        } else {
          if !isDay {
            panel("每日操作趋势", hint: "双击、剪贴板变化和输入段数之和") {
              Chart(days, id: \.self) { day in
                BarMark(
                  x: .value("日期", day, unit: .day),
                  y: .value("操作", summary.days[day]?.operations ?? 0)
                )
                .foregroundStyle(.indigo.gradient).cornerRadius(4)
              }.chartYScale(domain: 0...max(1, summary.days.values.map(\.operations).max() ?? 1))
                .frame(height: 135)
            }
          }
          panel("小时分布", hint: summary.peak.map { "操作峰值  \($0)–\($0 + 1) 时" } ?? "无操作") {
            Chart(0..<24, id: \.self) { h in
              BarMark(x: .value("小时", h), y: .value("操作", summary.hours[h].operations))
                .foregroundStyle(h == summary.peak ? Color.indigo : Color.teal.opacity(0.8))
                .cornerRadius(3)
            }.chartXScale(domain: -0.5...23.5)
              .chartXAxis { AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) }
              .chartYScale(domain: 0...max(1, summary.hours.map(\.operations).max() ?? 1))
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
              }.chartForegroundStyleScale(["活跃": Color.teal, "空闲": Color.orange])
                .chartXScale(domain: -0.5...23.5)
                .chartXAxis { AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) }
                .frame(height: 148)
            }
          }
          HStack(alignment: .top, spacing: 14) {
            panel("应用分类", hint: "可在「设置 → 权限与忽略」调整规则") {
              if summary.categories.isEmpty {
                Text("暂无可归类记录").foregroundStyle(.secondary)
              }
              ForEach(Array(summary.rankedCategories.prefix(8)), id: \.self) { name in
                let row = summary.categories[name]!
                let fraction =
                  totals.sampled
                  ? Double(row.active) / Double(max(1, totals.active))
                  : Double(row.operations) / Double(max(1, totals.operations))
                VStack(spacing: 5) {
                  HStack {
                    Text(name).lineLimit(1)
                    Spacer()
                    Text("\(row.operations) 次").foregroundStyle(.secondary)
                    if totals.sampled && row.active > 0 { Text(durationText(row.active)) }
                  }
                  ProgressView(value: fraction).tint(.indigo)
                }
              }
            }
            if !isDay {
              panel("活动热力图", hint: "点击日期查看时间轴") {
                calendarGrid
                HStack(spacing: 4) {
                  Spacer()
                  Text("少").font(.caption2).foregroundStyle(.secondary)
                  ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { w in
                    RoundedRectangle(cornerRadius: 2)
                      .fill(w == 0 ? Color.secondary.opacity(0.12) : Color.indigo.opacity(0.2 + w * 0.8))
                      .frame(width: 10, height: 10)
                  }
                  Text("多").font(.caption2).foregroundStyle(.secondary)
                }
              }
            }
          }
          panel("应用排行", hint: totals.sampled ? "按活跃时长" : "按操作量") {
            if summary.apps.isEmpty { Text("暂无应用记录").foregroundStyle(.secondary) }
            ForEach(Array(summary.rankedApps.prefix(10)), id: \.self) { name in
              let row = summary.apps[name]!
              let fraction =
                totals.sampled
                ? Double(row.active) / Double(max(1, totals.active))
                : Double(row.operations) / Double(max(1, totals.operations))
              VStack(spacing: 5) {
                HStack {
                  Text(name).lineLimit(1)
                  Spacer()
                  Text("\(row.operations) 次").foregroundStyle(.secondary)
                  if totals.sampled { Text(durationText(row.active)) }
                }
                ProgressView(value: fraction).tint(.teal)
              }
            }
          }
          if !summary.projects.isEmpty {
            panel("项目用时", hint: "手动填写，独立于活跃估算") {
              ForEach(summary.projects.keys.sorted(), id: \.self) { name in
                HStack {
                  Text(name)
                  Spacer()
                  Text(durationText(summary.projects[name] ?? 0)).monospacedDigit()
                }
              }
            }
          }
        }
      }.padding(20)
    }.background(Color(nsColor: .windowBackgroundColor))
  }

  private var calendarGrid: some View {
    let cal = Period.calendar
    let offset = (cal.component(.weekday, from: report.period.start) + 5) % 7
    let high = max(1, summary.days.values.map(\.operations).max() ?? 0)
    return LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 5
    ) {
      ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) {
        Text($0).font(.caption).foregroundStyle(.secondary)
      }
      ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 26) }
      ForEach(days, id: \.self) { day in
        let count = summary.days[day]?.operations ?? 0
        let weight = Double(count) / Double(high)
        Button {
          selectDay(day)
        } label: {
          Text("\(cal.component(.day, from: day))").font(.caption.monospacedDigit())
            .frame(maxWidth: .infinity, minHeight: 26)
            .foregroundStyle(weight > 0.55 ? Color.white : Color.primary)
            .background(
              count == 0 ? Color.secondary.opacity(0.09) : Color.indigo.opacity(0.2 + weight * 0.8),
              in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).disabled(day > Date())
          .help("\(day.dayKey) · \(count) 次操作")
      }
    }
  }

  private func metric(
    _ title: String, _ value: String, _ caption: String, _ icon: String, _ color: Color
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Label(title, systemImage: icon).foregroundStyle(color).font(.callout.weight(.medium))
      Text(value).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.55)
      Text(caption).font(.caption).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
      .padding(14).background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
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
