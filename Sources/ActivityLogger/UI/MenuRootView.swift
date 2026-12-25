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

      Toggle("暂停记录", isOn: $settings.isPaused)
      Button("打开记录文件夹") { openLogFolder() }
      Button("设置…") { openSettings() }
      Button("退出 ActivityLogger") { NSApp.terminate(nil) }
        .keyboardShortcut("q")
    }
    .padding(12)
    .frame(width: 310)
    .onAppear { stats.restore(force: true) }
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
          Button("输入监控") { permissions.openInputMonitoringSettings() }
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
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

  private func openLogFolder() {
    let url = URL(fileURLWithPath: settings.logDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    NSWorkspace.shared.open(url)
  }

  static func formatMB(_ bytes: Int64) -> String {
    String(format: "%.2f MB", Double(bytes) / 1024 / 1024)
  }
}
