import AppKit
import SwiftUI

/// 菜单栏弹出面板
struct MenuRootView: View {
  @EnvironmentObject var settings: Settings
  @EnvironmentObject var storage: StorageMeter
  @EnvironmentObject var permissions: PermissionManager
  @EnvironmentObject var stats: StatsStore
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings
  @State private var showQuickNote = false
  @State private var quickProject = ""
  @State private var quickMinutes = 0
  @State private var quickNote = ""
  @State private var quickStatus = ""
  @State private var quickSaving = false

  private static let pineJade = Color(red: 0.118, green: 0.549, blue: 0.463)

  private var needsOptionalPermission: Bool {
    (settings.recordMouse && !permissions.accessibilityGranted)
      || (settings.recordTyping && !permissions.inputMonitoringGranted)
  }

  private var hasAnyGeekTracker: Bool {
    settings.recordMouse || settings.recordTyping || settings.recordCopy
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Circle()
          .fill(settings.isPaused ? Color.orange : Self.pineJade)
          .frame(width: 9, height: 9)
        Text(
          settings.isPaused
            ? "已暂停记录"
            : (hasAnyGeekTracker ? "统计已启用" : "免权限专注记录中")
        )
        .font(.headline)
        Spacer()
        Text("素时账本")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      if needsOptionalPermission {
        permissionBanner
      }

      if !settings.activeSuiteProjectName.isEmpty {
        HStack(spacing: 6) {
          Image(systemName: "folder.fill")
            .font(.caption2)
            .foregroundStyle(Self.pineJade)
          Button {
            SuiteEventReceiver.openWorkbench(projectName: settings.activeSuiteProjectName)
          } label: {
            Text("工作台项目：\(settings.activeSuiteProjectName)")
              .font(.caption)
              .lineLimit(1)
          }
          .buttonStyle(.plain)
          .help("在素序工作台打开此项目")
          Spacer()
          Button {
            quickProject = settings.activeSuiteProjectName
            showQuickNote = true
          } label: {
            Text("记一笔")
              .font(.caption2.weight(.medium))
          }
          .buttonStyle(.bordered)
          .controlSize(.mini)
          Button {
            settings.activeSuiteProjectName = ""
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .help("清除当前项目上下文")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Self.pineJade.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 6))
      }

      Divider()

      HStack {
        Text("今日专注节奏").font(.headline)
        Spacer()
        Button("活动中心") {
          openWindow(id: "activity")
          NSApp.activate(ignoringOtherApps: true)
        }
        .buttonStyle(.borderedProminent)
      }

      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline) {
          Text(stats.today.active > 0 ? durationText(stats.today.active) : "刚起步")
            .font(.system(size: 24, weight: .semibold, design: .rounded))
            .monospacedDigit()
          Spacer()
          if settings.dailyFocusGoalMinutes > 0 {
            let goalSec = max(60, settings.dailyFocusGoalMinutes * 60)
            let pct = min(100, Int((Double(stats.today.active) / Double(goalSec) * 100).rounded()))
            let goalLabel = settings.dailyFocusGoalMinutes % 60 == 0
              ? "\(settings.dailyFocusGoalMinutes / 60)h"
              : String(format: "%.1fh", Double(settings.dailyFocusGoalMinutes) / 60.0)
            Text("目标 \(goalLabel) · \(pct)%")
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
          }
        }
        if settings.dailyFocusGoalMinutes > 0 {
          let goalSec = max(60, settings.dailyFocusGoalMinutes * 60)
          ProgressView(value: min(1.0, Double(stats.today.active) / Double(goalSec)))
            .tint(Self.pineJade)
        }
        if !hasAnyGeekTracker {
          Text("仅统计前台专注时长，不读键盘内容、不联网。")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
      }

      if settings.recordMouse {
        statRow("鼠标双击", "\(stats.today.clicks) 次")
      }
      if settings.recordCopy {
        statRow("剪贴板变化", "\(stats.today.copies) 条")
      }
      if settings.recordTyping {
        statRow("键盘打字", "\(stats.today.sessions) 段 · \(stats.today.keys) 键")
      }

      Divider()

      HStack {
        Text("记录文件夹大小")
        Spacer()
        Text(Self.formatMB(storage.totalBytes))
          .foregroundStyle(storage.overLimit ? Color.red : Color.secondary)
          .monospacedDigit()
      }
      HStack {
        Text("阈值 \(settings.thresholdBytes / 1_048_576) MB")
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
        if storage.overLimit {
          Text("已超限 · 数据未删除")
            .font(.caption)
            .foregroundStyle(.red)
        }
      }

      if let error = stats.lastError ?? stats.warning {
        Text(error)
          .font(.caption2)
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
      }

      Divider()

      DisclosureGroup("快速记一笔", isExpanded: $showQuickNote) {
        VStack(alignment: .leading, spacing: 6) {
          TextField("项目名（如：开发 / 周报）", text: $quickProject)
            .textFieldStyle(.roundedBorder)
          if !stats.recentProjects.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: 4) {
                ForEach(stats.recentProjects.prefix(6), id: \.self) { name in
                  Button(name) { quickProject = name }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
              }
            }
          }
          HStack(spacing: 6) {
            TextField("分钟", value: $quickMinutes, format: .number)
              .textFieldStyle(.roundedBorder)
              .frame(width: 64)
            Text("分钟")
              .font(.caption)
              .foregroundStyle(.secondary)
            Spacer()
            Button("保存") { saveQuickNote() }
              .buttonStyle(.borderedProminent)
              .controlSize(.small)
              .disabled(
                quickSaving
                  || quickProject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  || !(0...1440).contains(quickMinutes)
                  || quickProject.count > 80
                  || quickNote.count > 4000)
          }
          TextField("备注（可选，仅本机查询）", text: $quickNote)
            .textFieldStyle(.roundedBorder)
          if !quickStatus.isEmpty {
            Text(quickStatus)
              .font(.caption2)
              .foregroundStyle(quickStatus.hasPrefix("已保存") ? Color.green : Color.orange)
          }
        }
        .padding(.top, 4)
      }
      .onChange(of: showQuickNote) { _, expanded in
        if expanded && quickProject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          && !settings.activeSuiteProjectName.isEmpty
        {
          quickProject = settings.activeSuiteProjectName
        }
      }

      Divider()

      Toggle("暂停记录", isOn: $settings.isPaused)
      Button("打开记录文件夹") { openLogFolder() }
      Button("设置…") {
        openSettings()
        NSApp.activate(ignoringOtherApps: true)
      }
      .keyboardShortcut(",")
      Button("退出素时账本") { NSApp.terminate(nil) }
        .keyboardShortcut("q")
    }
    .padding(12)
    .frame(width: 310)
    .onAppear {
      permissions.refresh()
      stats.restore(force: false)
    }
  }

  private var permissionBanner: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label("缺少权限，双击和按键统计不可用", systemImage: "exclamationmark.triangle")
        .font(.caption)
        .foregroundStyle(.orange)
      HStack {
        if !permissions.accessibilityGranted {
          Button("辅助功能") { permissions.requestAccessibilityPrompt() }
        }
        if !permissions.inputMonitoringGranted {
          Button("输入监控") { permissions.requestInputMonitoringPrompt() }
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      Text("更新版本后若系统开关已开仍提示未授权，请在系统设置中点「-」移除旧项后重新添加（输入监控需重启生效）。")
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(8)
    .background(Color.orange.opacity(0.10))
    .clipShape(RoundedRectangle(cornerRadius: 6))
  }

  private func statRow(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit()
    }
    .font(.subheadline)
  }

  private func saveQuickNote() {
    let trimmed = quickProject.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, (0...1440).contains(quickMinutes) else { return }
    quickSaving = true
    quickStatus = ""
    let event = LogEvent(
      time: Date().iso8601MS, type: "journal", seconds: quickMinutes * 60,
      project: trimmed, note: quickNote)
    LogWriter.shared.append(event) { success in
      quickSaving = false
      if success {
        quickProject = ""
        quickMinutes = 0
        quickNote = ""
        quickStatus = "已保存"
      } else {
        quickStatus = "保存失败，请检查钥匙串或目录"
      }
    }
  }

  private func openLogFolder() {
    let url = URL(fileURLWithPath: settings.logDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(
      at: url, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    NSWorkspace.shared.open(url)
  }

  static func formatMB(_ bytes: Int64) -> String {
    String(format: "%.2f MB", Double(bytes) / 1024 / 1024)
  }
}
