import SwiftUI
import UniformTypeIdentifiers

private enum SectionName: String, CaseIterable {
  case overview = "活动概览"
  case history = "时间轴"
  case assistant = "本机助手"
  var icon: String {
    switch self {
    case .overview: return "chart.bar.xaxis"
    case .history: return "clock.arrow.circlepath"
    case .assistant: return "sparkles"
    }
  }
}

private struct Snapshot {
  let rows: [Activity]
  let rowsLoaded: Bool
  let report: Report
  let warning: String?

  init(rows: [Activity], report: Report, warning: String?) {
    self.rows = rows
    self.rowsLoaded = true
    self.report = report
    self.warning = warning
  }

  init(report: Report, warning: String?) {
    self.rows = []
    self.rowsLoaded = false
    self.report = report
    self.warning = warning
  }
}

/// 独立观察 StorageMeter，避免每次后台写日志字节变化触发整个 Dashboard 重绘。
private struct BackupReminderBadge: View {
  @EnvironmentObject var settings: Settings
  @EnvironmentObject var storage: StorageMeter
  let openSettings: () -> Void

  var body: some View {
    if Settings.needsBackupReminder(
      lastBackup: settings.lastBackupDate, hasLogs: storage.totalBytes > 0)
    {
      Button(action: openSettings) {
        Label("建议导出加密备份", systemImage: "externaldrive.badge.exclamationmark")
          .font(.caption)
          .foregroundStyle(.orange)
      }
    }
  }
}

struct Dashboard: View {
  @EnvironmentObject var settings: Settings
  @Environment(\.openSettings) private var openSettings
  @State private var tab: SectionName = .overview
  @State private var period = Period.week
  @State private var date = Date()
  @State private var data: Snapshot?
  @State private var request = UUID()
  @State private var adding = false
  @State private var prefilledProject = ""
  @State private var message: String?
  @State private var query = ""
  @State private var kind: ActivityKind?
  @State private var categoryFilter: String?
  @State private var weeklyBrief: WeeklyBrief?
  @State private var cachedBriefKey = ""
  @State private var rulesRefreshTask: Task<Void, Never>?

  private var range: DateInterval { period.range(date) }

  var body: some View {
    NavigationSplitView {
      List(SectionName.allCases, id: \.self, selection: $tab) { item in
        Label(item.rawValue, systemImage: item.icon).tag(item)
      }
      .listStyle(.sidebar)
      .safeAreaInset(edge: .bottom) {
        VStack(alignment: .leading, spacing: 12) {
          Button {
            adding = true
          } label: {
            Label("添加项目备注", systemImage: "square.and.pencil")
          }
          Button {
            let folder = URL(fileURLWithPath: settings.logDirectory, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(folder)
          } label: {
            Label("管理日志文件", systemImage: "folder")
          }
          Button {
            openSettings()
          } label: {
            Label("设置", systemImage: "gearshape")
          }
          Divider()
          BackupReminderBadge { openSettings() }
          Label(
            settings.isPaused ? "统计已暂停" : "本地加密保存",
            systemImage: settings.isPaused ? "pause.circle" : "lock.shield"
          )
          .font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(16)
      }
      .navigationSplitViewColumnWidth(min: 160, ideal: 175, max: 215)
    } detail: {
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          Picker("范围", selection: $period) {
            ForEach(Period.allCases, id: \.self) { Text($0.rawValue) }
          }
          .labelsHidden().pickerStyle(.segmented).frame(width: 310)
          Spacer()
          Button {
            move(-1)
          } label: {
            Image(systemName: "chevron.left")
          }
          DatePicker("选择日期", selection: $date, in: ...Date(), displayedComponents: .date)
            .labelsHidden()
          Button {
            move(1)
          } label: {
            Image(systemName: "chevron.right")
          }
          .disabled(range.end > Date())
          Button("今天") { date = Date() }
          Button {
            refresh()
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .help("刷新统计").keyboardShortcut("r")
        }.padding(18)
        Divider()
        if let data {
          if let warning = data.warning {
            Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
              .font(.caption).padding(8)
          }
          switch tab {
          case .overview:
            Overview(
              report: data.report,
              period: period,
              weeklyBrief: activeWeeklyBrief,
              dismissWeeklyBrief: { key in
                settings.dismissedWeeklyBriefKey = key
              },
              selectDay: { selected in
                date = min(Date(), selected)
                period = .day
                query = ""
                kind = nil
                categoryFilter = nil
                tab = .history
              },
              selectApp: { app in
                query = app
                kind = nil
                categoryFilter = nil
                tab = .history
              },
              selectCategory: { cat in
                query = ""
                kind = nil
                categoryFilter = cat
                tab = .history
              },
              selectProject: { proj in
                query = proj
                kind = nil
                categoryFilter = nil
                tab = .history
              },
              logActiveProject: { proj in
                prefilledProject = proj
                adding = true
              }
            )
          case .history:
            Timeline(
              rows: data.rows, range: range, rulesText: settings.categoryRulesText,
              query: $query, kind: $kind, categoryFilter: $categoryFilter, error: $message)
          case .assistant:
            AssistantPanel(
              report: data.report,
              empty: data.report.summary.totals.operations == 0
                && !data.report.summary.totals.sampled
                && data.report.summary.projects.isEmpty
            )
            .id(request)
          }
        } else {
          Spacer()
          ProgressView("读取本地记录…")
          Spacer()
        }
      }
      .frame(minWidth: 700, minHeight: 540)
      .navigationTitle(tab.rawValue)
      .navigationSubtitle(range.title)
    }
    .frame(minWidth: 900, minHeight: 570)
    .onAppear {
      UserDefaults.standard.set(true, forKey: "didPresentActivityCenterV2")
      refresh()
    }
    .onChange(of: range) { _, _ in refresh() }
    .onChange(of: tab) { _, newTab in
      if newTab == .history, period == .year, data?.rowsLoaded != true {
        refresh()
      }
    }
    .onChange(of: settings.logDirectory) { _, _ in
      cachedBriefKey = ""
      refresh()
    }
    .onChange(of: settings.categoryRulesText) { _, _ in
      cachedBriefKey = ""
      rulesRefreshTask?.cancel()
      rulesRefreshTask = Task {
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        refresh()
      }
    }
    .onDisappear {
      rulesRefreshTask?.cancel()
    }
    .sheet(isPresented: $adding) {
      JournalEditor(
        date: min(Date(), date),
        recentProjects: StatsStore.shared.recentProjects,
        initialProject: prefilledProject.isEmpty ? settings.activeSuiteProjectName : prefilledProject
      ) { day in
        prefilledProject = ""
        date = day
        tab = .history
        query = ""
        kind = nil
        categoryFilter = nil
        refresh()
      }
    }
    .alert("导出失败", isPresented: Binding(get: { message != nil }, set: { _ in message = nil })) {
      Button("好") { message = nil }
    } message: {
      Text(message ?? "")
    }
  }

  private var activeWeeklyBrief: WeeklyBrief? {
    guard let brief = weeklyBrief, brief.hasData,
      settings.dismissedWeeklyBriefKey != brief.weekKey
    else { return nil }
    return brief
  }

  private func move(_ amount: Int) {
    date = min(period.step(date, by: amount), Date())
  }

  private func refresh() {
    let token = UUID()
    request = token
    data = nil
    let current = range
    let previous = period.previousRange(for: current)
    let rules = settings.categoryRulesText
    if period == .year && tab != .history {
      // 年度概览与助手走加密每日聚合缓存，实现 52 周热力图秒开；切到时间轴时再按需加载原始行
      LogWriter.shared.summarize(current: current, previous: previous, rulesText: rules) {
        report, warning in
        guard request == token, tab != .history else { return }
        data = Snapshot(report: report, warning: warning)
      }
    } else {
      LogWriter.shared.readAndBuildReport(current: current, previous: previous, rulesText: rules) {
        rows, report, warning in
        guard request == token else { return }
        data = Snapshot(rows: rows, report: report, warning: warning)
      }
    }
    refreshWeeklyBrief(rules: rules, token: token)
  }

  private func refreshWeeklyBrief(rules: String, token: UUID) {
    let spec = WeeklyBrief.lastCompletedWeek()
    guard settings.dismissedWeeklyBriefKey != spec.weekKey else {
      weeklyBrief = nil
      return
    }
    let dir = settings.logDirectory
    let briefKey = "\(spec.weekKey)|\(dir)|\(rules)"
    if cachedBriefKey == briefKey && weeklyBrief != nil {
      return
    }
    LogWriter.shared.loadWeeklyBrief(spec: spec, rulesText: rules) { brief in
      guard request == token, settings.logDirectory == dir else { return }
      cachedBriefKey = briefKey
      weeklyBrief = brief.hasData ? brief : nil
    }
  }
}

private struct Timeline: View {
  let rows: [Activity]
  let range: DateInterval
  let rulesText: String
  @Binding var query: String
  @Binding var kind: ActivityKind?
  @Binding var categoryFilter: String?
  @Binding var error: String?

  private static let rowDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "M月d日 HH:mm:ss"
    return f
  }()

  private func filterRows() -> [Activity] {
    var matcher = categoryFilter != nil ? CategoryMatcher(rulesText: rulesText) : nil
    let hasQuery = !query.isEmpty
    return rows.filter { row in
      if let kind, row.kind != kind { return false }
      if let categoryFilter {
        guard !row.app.isEmpty, matcher?.category(for: row.app) == categoryFilter else {
          return false
        }
      }
      return !hasQuery || row.matches(query)
    }
  }

  var body: some View {
    let filtered = filterRows()
    VStack(spacing: 12) {
      HStack {
        TextField("搜索应用、项目、备注或日期", text: $query)
          .textFieldStyle(.roundedBorder)
        if let cat = categoryFilter {
          Button {
            categoryFilter = nil
          } label: {
            Label("分类：\(cat)", systemImage: "xmark.circle.fill")
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
        Picker("类型", selection: $kind) {
          Text("全部类型").tag(ActivityKind?.none)
          ForEach(ActivityKind.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
        }.labelsHidden().frame(width: 135)
        Button("导出 CSV") { export(filtered) }.disabled(filtered.isEmpty)
      }.padding([.top, .horizontal], 16)
      HStack {
        Text("共 \(filtered.count) 条 · 按时间倒序")
        Spacer()
        Text("每次剪贴板变化的来源均为估计")
      }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18)
      List(filtered) { row in
        HStack(spacing: 12) {
          Text(Self.rowDateFormatter.string(from: row.date))
            .monospacedDigit().foregroundStyle(.secondary).frame(width: 140, alignment: .leading)
          Label(row.kind.label, systemImage: row.kind.icon).frame(width: 100, alignment: .leading)
          Text(row.project.isEmpty ? row.app : row.project).fontWeight(.medium)
          Spacer()
          Text(row.detail).foregroundStyle(.secondary).textSelection(.enabled)
        }.padding(.vertical, 7)
      }
      .overlay {
        if filtered.isEmpty {
          ContentUnavailableView("没有匹配的记录", systemImage: "clock", description: Text("尝试更改日期或筛选条件。"))
        }
      }
    }
  }

  private func export(_ filtered: [Activity]) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    panel.nameFieldStringValue = "活动统计-\(range.start.dayKey).csv"
    panel.message = "导出筛选出的 \(filtered.count) 条明文记录，含应用和项目名，不含备注正文。"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let snapshot = filtered
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try CSV.render(snapshot).write(to: url, atomically: true, encoding: .utf8)
      } catch {
        DispatchQueue.main.async {
          self.error = error.localizedDescription
        }
      }
    }
  }
}

private struct JournalEditor: View {
  @Environment(\.dismiss) private var dismiss
  @State var date: Date
  let recentProjects: [String]
  let saved: (Date) -> Void
  @State private var project: String
  @State private var note = ""
  @State private var minutes = 0
  @State private var status = ""
  @State private var saving = false

  init(date: Date, recentProjects: [String], initialProject: String = "", saved: @escaping (Date) -> Void) {
    _date = State(initialValue: date)
    self.recentProjects = recentProjects
    self.saved = saved
    _project = State(initialValue: initialProject)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("添加项目备注").font(.title2.bold())
      DatePicker("日期", selection: $date, in: ...Date(), displayedComponents: .date)
      TextField("项目名称", text: $project)
      if !recentProjects.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            Text("最近：").font(.caption).foregroundStyle(.secondary)
            ForEach(recentProjects, id: \.self) { name in
              Button(name) { project = name }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
          }
        }
      }
      TextField("今天完成了什么？（可选）", text: $note, axis: .vertical).lineLimit(4...8)
      HStack {
        Text("手动用时")
        TextField("分钟", value: $minutes, format: .number).frame(width: 80)
        Text("分钟，0 表示仅记录备注")
      }
      Text("备注正文仅用于本机查询。项目名和用时会用于报告和导出。")
        .foregroundStyle(.secondary).font(.caption)
      if !status.isEmpty { Text(status).foregroundStyle(.red) }
      HStack {
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("保存") { save() }.keyboardShortcut(.defaultAction)
          .disabled(
            project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || !(0...1440).contains(minutes) || project.count > 80 || note.count > 4000)
      }
    }.padding(24).frame(width: 465).disabled(saving)
  }

  private func save() {
    saving = true
    let event = LogEvent(
      time: date.iso8601MS, type: "journal", seconds: minutes * 60,
      project: project.trimmingCharacters(in: .whitespacesAndNewlines), note: note)
    LogWriter.shared.append(event) { success in
      saving = false
      if success {
        saved(date)
        dismiss()
      } else {
        status = "未保存，请检查钥匙串权限和记录目录。"
      }
    }
  }
}
