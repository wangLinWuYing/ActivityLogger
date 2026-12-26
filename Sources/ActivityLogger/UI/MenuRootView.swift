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

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Circle()
          .fill(settings.isPaused ? Color.orange : Color.green)
          .frame(width: 9, height: 9)
        Text(settings.isPaused ? "已暂停记录" : "统计已启用")
          .font(.headline)
        Spacer()
        Text("ActivityLogger")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      if !permissions.accessibilityGranted || !permissions.inputMonitoringGranted {
        permissionBanner
      }

      Divider()

      HStack {
        Text("今日统计").font(.headline)
        Spacer()
        Button("活动中心") {
          openWindow(id: "activity")
          NSApp.activate(ignoringOtherApps: true)
        }
        .buttonStyle(.borderedProminent)
      }
      statRow("鼠标双击", "\(stats.today.clicks) 次")
      statRow("剪贴板变化", "\(stats.today.copies) 条")
      statRow("键盘打字", "\(stats.today.sessions) 段 · \(stats.today.keys) 键")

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

      Divider()

      Toggle("暂停记录", isOn: $settings.isPaused)
      Button("打开记录文件夹") { openLogFolder() }
      Button("设置…") {
        openSettings()
        NSApp.activate(ignoringOtherApps: true)
      }
      Button("退出 ActivityLogger") { NSApp.terminate(nil) }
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
