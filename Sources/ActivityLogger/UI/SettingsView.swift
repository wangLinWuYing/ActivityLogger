import AppKit
import SwiftUI

struct SettingsView: View {
  var body: some View {
    TabView {
      GeneralSettingsTab()
        .tabItem { Label("记录", systemImage: "square.and.pencil") }
      PrivacySettingsTab()
        .tabItem { Label("权限与忽略", systemImage: "hand.raised") }
      AboutTab()
        .tabItem { Label("关于", systemImage: "info.circle") }
    }
    .frame(width: 500, height: 480)
  }
}

// MARK: - 记录设置

private struct GeneralSettingsTab: View {
  @EnvironmentObject var settings: Settings
  @EnvironmentObject var storage: StorageMeter

  var body: some View {
    Form {
      Section("记录文件夹（按天加密保存）") {
        HStack {
          Text(settings.logDirectory)
            .lineLimit(2).truncationMode(.middle)
            .font(.system(size: 12, design: .monospaced))
          Button("选择…", action: chooseDirectory)
          Button("打开", action: openFolder)
        }
        Text("更换目录后立即生效；旧文件不会被移动。")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Section("容量提醒") {
        HStack {
          Text("提醒阈值")
          Stepper(
            "\(settings.thresholdBytes / 1_048_576)", value: $settings.thresholdMB,
            in: 1...1_000_000)
          Text("MB（当前 \(MenuRootView.formatMB(storage.totalBytes))）")
          Spacer()
          Button("重新统计") { storage.rescan() }
        }
        Text("超过阈值只弹系统通知、菜单栏图标变红，不会删除任何记录。")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Section("记录内容开关") {
        Toggle("鼠标双击次数", isOn: $settings.recordMouse)
        Toggle("剪贴板变化次数（来源为估计）", isOn: $settings.recordCopy)
        Toggle("按键次数和输入段数（不保存原文）", isOn: $settings.recordTyping)
      }

      Section("时间统计") {
        Toggle("估算前台应用活跃和空闲时长", isOn: $settings.recordDuration)
        Text("每 15 秒采样，连续 5 分钟无操作后计为空闲。暂停和休眠期间不补记。")
          .font(.caption).foregroundStyle(.secondary)
      }

      Section("打字断句") {
        HStack {
          Text("空闲多少秒后落盘一段")
          Spacer()
          Stepper(
            "\(settings.idleFlushSeconds, specifier: "%.1f")", value: $settings.idleFlushSeconds,
            in: 0.5...60, step: 0.5)
          Text("秒")
        }
      }

      Section {
        Toggle("开机自动启动", isOn: $settings.launchAtLogin)
          .onChange(of: settings.launchAtLogin) { _, newValue in
            settings.applyLaunchAtLogin(enabled: newValue)
          }
      }
    }
    .formStyle(.grouped)
    .padding()
  }

  private func chooseDirectory() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "选择 ActivityLogger 的记录文件夹"
    if panel.runModal() == .OK, let url = panel.url {
      settings.logDirectory = url.path
    }
  }

  private func openFolder() {
    let url = URL(fileURLWithPath: settings.logDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    NSWorkspace.shared.open(url)
  }
}

// MARK: - 权限与忽略

private struct PrivacySettingsTab: View {
  @EnvironmentObject var settings: Settings
  @EnvironmentObject var permissions: PermissionManager

  var body: some View {
    Form {
      Section("系统权限（授权后自动生效，无需重启）") {
        permissionRow(
          "辅助功能（Accessibility）",
          granted: permissions.accessibilityGranted,
          actionTitle: "打开设置",
          action: permissions.openAccessibilitySettings)
        permissionRow(
          "输入监控（Input Monitoring）",
          granted: permissions.inputMonitoringGranted,
          actionTitle: "打开设置",
          action: permissions.openInputMonitoringSettings)
        Button("重新检测权限") { permissions.refresh() }
      }

      Section("忽略的 App（换行或逗号分隔，名称包含即忽略）") {
        TextEditor(text: $settings.ignoredAppsText)
          .font(.system(size: 12))
          .frame(height: 120)
          .border(Color.secondary.opacity(0.2))
      }

      Section("隐私说明") {
        bulletRow("不读取按键字符、剪贴板原文或点击坐标。输入法候选和中文上屏内容不会被保存。")
        bulletRow("日志由本机钥匙串密钥加密。移除密钥后将无法恢复，请勿单独迁移日志。")
        bulletRow("本机助手仅在你点击生成后使用统计数据。导出的 CSV 是明文。")
      }
    }
    .formStyle(.grouped)
    .padding()
  }

  private func permissionRow(
    _ title: String, granted: Bool,
    actionTitle: String, action: @escaping () -> Void
  ) -> some View {
    HStack {
      Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
        .foregroundStyle(granted ? Color.green : Color.red)
      Text(title)
      Spacer()
      Text(granted ? "已授权" : "未授权")
        .font(.caption)
        .foregroundStyle(.secondary)
      Button(actionTitle, action: action)
    }
  }

  private func bulletRow(_ text: String) -> some View {
    HStack(alignment: .top, spacing: 6) {
      Text("•").foregroundStyle(.secondary)
      Text(text).font(.caption).foregroundStyle(.secondary)
    }
  }
}

// MARK: - 关于

private struct AboutTab: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("ActivityLogger 2.0").font(.title2.bold())
      Text("在菜单栏打开「活动中心」查看趋势、时间轴和本机报告。")
      Text("按天保存加密的 .al2 文件。超出容量阈值只提醒，旧文件由你自行管理。")
        .foregroundStyle(.secondary)
    }
    .padding()
  }
}
