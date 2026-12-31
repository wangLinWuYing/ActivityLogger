import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
    .frame(width: 520, height: 540)
  }
}

// MARK: - 记录设置

private struct GeneralSettingsTab: View {
  @EnvironmentObject var settings: Settings
  @EnvironmentObject var storage: StorageMeter
  @State private var backupMessage: String?
  @State private var busy = false
  @State private var checkingUpdate = false
  @State private var updateMessage: String?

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
        HStack {
          Text("超过阈值只弹系统通知、菜单栏图标变红，不会自动删除。")
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer()
          Button("清理 90 天前日志…") { confirmCleanup(days: 90) }
            .controlSize(.small)
        }
      }

      Section("免高危权限 · 轻量时间账本（推荐默认开启）") {
        Toggle("记录前台应用活跃与专注时长", isOn: $settings.recordDuration)
        Picker("每日温和专注目标", selection: $settings.dailyFocusGoalMinutes) {
          Text("关闭").tag(0)
          Text("1 小时").tag(60)
          Text("2 小时").tag(120)
          Text("3 小时").tag(180)
          Text("4 小时").tag(240)
        }
        Text("仅记录前台应用切换与空闲间隔，不需要输入监控或辅助功能权限。暂停与休眠期间不补记。")
          .font(.caption).foregroundStyle(.secondary)
      }

      Section("进阶操作统计（可选，需辅助功能 / 输入监控）") {
        Toggle("鼠标双击次数", isOn: $settings.recordMouse)
        Toggle("剪贴板变化次数（仅计次数，不读原文）", isOn: $settings.recordCopy)
        Toggle("按键次数与输入段数（不保存具体字符）", isOn: $settings.recordTyping)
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

      Section("备份、恢复与迁移") {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            Button("导出加密备份…") { exportBackup() }
            Button("备份到 iCloud 素序目录") { exportBackupToICloud() }
            Button("导入加密备份…") { importBackup() }
          }
          HStack(spacing: 8) {
            Button("迁移旧版 JSONL") { migrateLegacy() }
            Button("重建统计缓存") {
              LogWriter.shared.clearDailyIndex {
                backupMessage = "已清除加密每日聚合缓存，下次查看年度/长周期统计时自动重建。"
              }
            }
          }
        }
        .disabled(busy)
        if let backupMessage {
          Text(backupMessage)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        } else if Settings.needsBackupReminder(
          lastBackup: settings.lastBackupDate, hasLogs: storage.totalBytes > 0)
        {
          let reminderText: String = {
            if let last = settings.lastBackupDate {
              return "距离上次加密备份已超过 30 天（上次：\(last.dayKey)），建议重新导出。"
            }
            return "尚未导出过加密备份。建议定期导出 .albak，以防换机或重装导致密钥丢失。"
          }()
          Label(reminderText, systemImage: "exclamationmark.circle")
          .font(.caption)
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
        } else {
          let lastText = settings.lastBackupDate.map { "上次备份：\($0.dayKey)。" } ?? ""
          Text("\(lastText)备份使用你的口令加密（.albak），换机导入时自动用新机器钥匙串密钥重加密。")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }

      Section("素序 · SuSuite 生态协同") {
        ActivitySuiteStripView()
        Picker("外观", selection: $settings.appearanceMode) {
          ForEach(Settings.AppearanceMode.allCases) { mode in
            Text(mode.label).tag(mode)
          }
        }
        Toggle("同步素序外观模式（跟随系统 / 浅色 / 深色）", isOn: $settings.syncSuiteAppearance)
        Toggle("向 CalendarTodo 共享聚合节奏", isOn: $settings.exportWidgetSnapshot)
        HStack {
          Text("仅输出今日与近 7 天聚合数字（仅当前账户只读），绝不包含备注正文或原始事件。")
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer()
          if settings.exportWidgetSnapshot {
            Button("查看文件") {
              NSWorkspace.shared.activateFileViewerSelecting([WidgetSnapshot.defaultURL])
            }
            .controlSize(.small)
          }
        }
        Toggle("自动记录 CalendarTodo 专注与 MarkWrite 写作里程碑", isOn: $settings.acceptSuiteEvents)
        DisclosureGroup("自动化与快捷指令") {
          Text("已在系统「快捷指令」中注册「记录项目用时」与「获取今日活动摘要」。")
            .font(.caption)
            .foregroundStyle(.secondary)
          Text("activitylogger://dashboard  ·  activitylogger://log?project=…&minutes=25")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        HStack(spacing: 8) {
          Text("一键场景套餐：").font(.caption).foregroundStyle(.secondary)
          Button("写作者套餐") {
            SuiteEventReceiver.applyScenePreset("writer", broadcast: true)
          }
          .controlSize(.small)
          Button("上班族套餐") {
            SuiteEventReceiver.applyScenePreset("office", broadcast: true)
          }
          .controlSize(.small)
          Button("安静单品") {
            SuiteEventReceiver.applyScenePreset("quiet", broadcast: true)
          }
          .controlSize(.small)
        }
      }

      Section("温和周复盘（可选 · 默认关闭）") {
        Toggle("允许在 macOS 14/15 使用自定义模型生成周小结", isOn: $settings.aiReflectionEnabled)
        Text("仅发送上周的脱敏汇总数字（专注块、分类与时长），绝不上传备注正文或原始记录。")
          .font(.caption).foregroundStyle(.secondary)
        if settings.aiReflectionEnabled {
          HStack(spacing: 8) {
            Text("快速预设：").font(.caption).foregroundStyle(.secondary)
            Button("本机 Ollama") {
              settings.aiReflectionEndpoint = "http://localhost:11434/v1/chat/completions"
              settings.aiReflectionModel = "qwen2.5:7b"
              settings.aiReflectionAPIKey = ""
            }
            .controlSize(.small)
            Button("DeepSeek") {
              settings.aiReflectionEndpoint = "https://api.deepseek.com/v1/chat/completions"
              settings.aiReflectionModel = "deepseek-chat"
            }
            .controlSize(.small)
            Button("Kimi") {
              settings.aiReflectionEndpoint = "https://api.moonshot.cn/v1/chat/completions"
              settings.aiReflectionModel = "moonshot-v1-8k"
            }
            .controlSize(.small)
          }
          TextField("接口地址", text: $settings.aiReflectionEndpoint)
          TextField("模型名称", text: $settings.aiReflectionModel)
          SecureField("API Key（本机 Ollama 可留空）", text: $settings.aiReflectionAPIKey)
        }
      }

      Section {
        Toggle("开机自动启动", isOn: $settings.launchAtLogin)
          .onChange(of: settings.launchAtLogin) { _, newValue in
            settings.applyLaunchAtLogin(enabled: newValue)
          }
        HStack {
          Text("当前版本 v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.5.0")")
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer()
          if let updateMessage {
            Text(updateMessage)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Button(checkingUpdate ? "检查中…" : "检查新版本") {
            checkLatestRelease()
          }
          .controlSize(.small)
          .disabled(checkingUpdate)
        }
      }
    }
    .formStyle(.grouped)
    .padding()
  }

  private func promptPassword(title: String, message: String, confirm: Bool) -> String? {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.addButton(withTitle: "确定")
    alert.addButton(withTitle: "取消")
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.spacing = 6
    stack.frame = NSRect(x: 0, y: 0, width: 260, height: confirm ? 54 : 24)
    let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    field.translatesAutoresizingMaskIntoConstraints = false
    field.widthAnchor.constraint(equalToConstant: 260).isActive = true
    field.placeholderString = "至少 6 位口令"
    stack.addArrangedSubview(field)
    let confirmField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    confirmField.translatesAutoresizingMaskIntoConstraints = false
    confirmField.widthAnchor.constraint(equalToConstant: 260).isActive = true
    confirmField.placeholderString = "再次输入口令"
    if confirm { stack.addArrangedSubview(confirmField) }
    alert.accessoryView = stack
    alert.window.initialFirstResponder = field
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let password = field.stringValue
    if confirm && password != confirmField.stringValue {
      backupMessage = "两次输入的口令不一致。"
      return nil
    }
    return password
  }

  private func exportBackupToICloud() {
    let icloudRoot = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    guard FileManager.default.fileExists(atPath: icloudRoot.path) else {
      backupMessage = "本机未开启 iCloud 云盘，请使用「导出加密备份…」手动选择目录。"
      return
    }
    guard
      let password = promptPassword(
        title: "加密备份到 iCloud 素序目录",
        message: "数据将先用你的口令完成本地 AES-GCM 加密，再写入 iCloud 云盘 / SuSuite / ActivityLogger-Backups。",
        confirm: true)
    else { return }
    let dir = icloudRoot.appendingPathComponent("SuSuite/ActivityLogger-Backups", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    } catch {
      backupMessage = "创建 iCloud 目录失败：\(error.localizedDescription)"
      return
    }
    let url = dir.appendingPathComponent("ActivityLogger-备份-\(Date().dayKey).albak")
    busy = true
    backupMessage = "正在加密写入 iCloud 素序目录…"
    LogWriter.shared.exportBackup(to: url, password: password) { result in
      busy = false
      switch result {
      case .success(let count):
        settings.lastBackupDate = Date()
        backupMessage = "已加密备份 \(count) 条记录至 iCloud 云盘 / SuSuite / ActivityLogger-Backups。"
      case .failure(let error):
        backupMessage = "导出失败：\(error.localizedDescription)"
      }
    }
  }

  private func checkLatestRelease() {
    guard !checkingUpdate,
      let url = URL(string: "https://api.github.com/repos/wangLinWuYing/ActivityLogger/releases/latest")
    else { return }
    checkingUpdate = true
    updateMessage = nil
    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    var req = URLRequest(url: url, timeoutInterval: 8)
    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    URLSession.shared.dataTask(with: req) { data, _, error in
      DispatchQueue.main.async {
        checkingUpdate = false
        guard error == nil, let data,
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tag = obj["tag_name"] as? String
        else {
          updateMessage = "暂时无法连接 GitHub"
          return
        }
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        if latest.compare(current, options: .numeric) == .orderedDescending {
          updateMessage = "发现新版 \(tag)"
          if let html = obj["html_url"] as? String, let page = URL(string: html) {
            NSWorkspace.shared.open(page)
          }
        } else {
          updateMessage = "已是最新版"
        }
      }
    }.resume()
  }

  private func exportBackup() {
    guard
      let password = promptPassword(
        title: "导出加密备份", message: "请设置备份口令（至少 6 个字符）。请妥善保存口令，遗忘后无法恢复。", confirm: true)
    else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "albak") ?? .data]
    panel.nameFieldStringValue = "ActivityLogger-备份-\(Date().dayKey).albak"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    busy = true
    backupMessage = "正在导出…"
    LogWriter.shared.exportBackup(to: url, password: password) { result in
      busy = false
      switch result {
      case .success(let count):
        settings.lastBackupDate = Date()
        backupMessage = "已导出 \(count) 条记录到 \(url.lastPathComponent)。"
      case .failure(let error):
        backupMessage = "导出失败：\(error.localizedDescription)"
      }
    }
  }

  private func importBackup() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "albak") ?? .data]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard
      let password = promptPassword(
        title: "导入加密备份", message: "请输入导出该备份时设置的口令。", confirm: false)
    else { return }
    busy = true
    backupMessage = "正在导入…"
    LogWriter.shared.importBackup(from: url, password: password) { result in
      busy = false
      switch result {
      case .success(let res):
        backupMessage = "已导入 \(res.imported) 条新记录，跳过 \(res.skippedDuplicates) 条重复记录。"
      case .failure(let error):
        backupMessage = "导入失败：\(error.localizedDescription)"
      }
    }
  }

  private func migrateLegacy() {
    busy = true
    backupMessage = "正在扫描并迁移旧版 JSONL…"
    LogWriter.shared.migrateLegacyJSONL { result in
      busy = false
      switch result {
      case .success(let res):
        if res.migratedFiles == 0 {
          backupMessage = "当前目录没有需要迁移的旧版 .jsonl 文件。"
        } else {
          backupMessage =
            "已迁移 \(res.migratedFiles) 个文件（\(res.migratedEvents) 条统计记录，跳过 \(res.skippedLines) 行异常数据），原文件已移至 legacy-migrated/。"
        }
      case .failure(let error):
        backupMessage = "迁移失败：\(error.localizedDescription)"
      }
    }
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

  private func confirmCleanup(days: Int) {
    let result = StorageMeter.oldLogFiles(olderThanDays: days, in: settings.logDirectory)
    if result.files.isEmpty {
      backupMessage = "没有早于 \(days) 天的日志文件需要清理。"
      return
    }
    let alert = NSAlert()
    alert.messageText = "将 \(result.files.count) 个旧日志文件移到废纸篓？"
    alert.informativeText =
      "将清理 \(days) 天前的日志文件，共 \(MenuRootView.formatMB(result.bytes))。文件会移入废纸篓，不会永久删除，建议清理前先导出加密备份。"
    alert.alertStyle = .warning
    alert.addButton(withTitle: "移到废纸篓")
    alert.addButton(withTitle: "取消")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    var moved = 0
    for url in result.files {
      if (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil {
        moved += 1
      }
    }
    LogWriter.shared.clearDailyIndex()
    storage.rescan()
    StatsStore.shared.restore(force: true)
    backupMessage = "已将 \(moved) 个旧日志文件移到废纸篓。"
  }

  private func openFolder() {
    let url = URL(fileURLWithPath: settings.logDirectory, isDirectory: true)
    try? FileManager.default.createDirectory(
      at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    NSWorkspace.shared.open(url)
  }
}

// MARK: - 权限与忽略

private struct PrivacySettingsTab: View {
  @EnvironmentObject var settings: Settings
  @EnvironmentObject var permissions: PermissionManager

  var body: some View {
    Form {
      Section("系统权限（更新版本后若开关已开但仍显示未授权，请点「-」移除后重新添加）") {
        permissionRow(
          "辅助功能（Accessibility）",
          granted: permissions.accessibilityGranted,
          actionTitle: "打开设置",
          action: permissions.requestAccessibilityPrompt)
        permissionRow(
          "输入监控（Input Monitoring）",
          granted: permissions.inputMonitoringGranted,
          actionTitle: "打开设置",
          action: permissions.requestInputMonitoringPrompt)
        Button("重新检测权限") { permissions.refresh() }
      }

      Section("忽略的 App（换行或逗号分隔，名称包含即忽略）") {
        TextEditor(text: $settings.ignoredAppsText)
          .font(.system(size: 12))
          .frame(height: 100)
          .border(Color.secondary.opacity(0.2))
      }

      Section("应用分类规则（每行：分类名: 关键词1, 关键词2）") {
        TextEditor(text: $settings.categoryRulesText)
          .font(.system(size: 12))
          .frame(height: 100)
          .border(Color.secondary.opacity(0.2))
        HStack {
          Text("仅在本地按应用名匹配归类，不读取窗口标题。")
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer()
          Button("恢复默认") { settings.categoryRulesText = Settings.defaultCategoryRules }
            .controlSize(.small)
        }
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
  private var version: String {
    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "3.5.0"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("素时账本 · ActivityLogger \(version)").font(.title2.bold())
      Text("在菜单栏打开「活动中心」查看趋势、时间轴、专注时段和本机报告。")
      Text("按天保存加密的 .al2 文件与加密聚合缓存。超出容量阈值只提醒，旧文件由你自行管理。")
        .foregroundStyle(.secondary)
    }
    .padding()
  }
}

private struct ActivitySuiteStripView: View {
  private struct Member: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let mineralColor: Color
  }

  @State private var resolvedApps: [String: (url: URL, icon: NSImage)] = [:]

  private let members: [Member] = [
    .init(id: "suworkbench", name: "工作台", symbol: "square.grid.2x2", mineralColor: Color(red: 0.169, green: 0.357, blue: 0.471)),
    .init(id: "clipstack", name: "ClipStack", symbol: "doc.on.clipboard", mineralColor: Color(red: 0.114, green: 0.435, blue: 0.886)),
    .init(id: "calendartodo", name: "CalendarTodo", symbol: "calendar", mineralColor: Color(red: 0.875, green: 0.420, blue: 0.153)),
    .init(id: "markwrite", name: "MarkWrite", symbol: "doc.text", mineralColor: Color(red: 0.784, green: 0.235, blue: 0.180)),
    .init(id: "activitylogger", name: "素时账本", symbol: "chart.bar.xaxis", mineralColor: Color(red: 0.118, green: 0.549, blue: 0.463)),
  ]

  var body: some View {
    HStack(spacing: 8) {
      ForEach(members) { m in
        let isSelf = m.id == "activitylogger"
        let resolved = resolvedApps[m.id]
        let installed = isSelf || resolved != nil
        Button {
          if let url = resolved?.url, !isSelf {
            NSWorkspace.shared.openApplication(
              at: url, configuration: NSWorkspace.OpenConfiguration())
          } else if !installed,
            let portal = URL(string: "https://wanglinwuying.github.io/SuSuite/")
          {
            NSWorkspace.shared.open(portal)
          }
        } label: {
          VStack(spacing: 4) {
            if let icon = resolved?.icon {
              Image(nsImage: icon)
                .resizable()
                .frame(width: 24, height: 24)
            } else {
              Image(systemName: m.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
            }
            Text(m.name)
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(installed ? .primary : .secondary)
              .lineLimit(1)
            HStack(spacing: 3) {
              Circle()
                .fill(installed ? m.mineralColor : Color.secondary.opacity(0.32))
                .frame(width: 5, height: 5)
              Text(isSelf ? "本应用" : (installed ? "已就绪" : "未安装"))
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            }
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 7)
          .padding(.horizontal, 4)
          .background(
            isSelf ? m.mineralColor.opacity(0.08) : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .strokeBorder(
                isSelf ? m.mineralColor.opacity(0.28) : Color.primary.opacity(0.07),
                lineWidth: isSelf ? 0.8 : 0.5
              )
          )
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.vertical, 2)
    .onAppear(perform: refreshResolvedApps)
  }

  private func refreshResolvedApps() {
    var next: [String: (url: URL, icon: NSImage)] = [:]
    for m in members {
      if let url = URL(string: "\(m.id)://").flatMap({ NSWorkspace.shared.urlForApplication(toOpen: $0) }) {
        next[m.id] = (url, NSWorkspace.shared.icon(forFile: url.path))
      }
    }
    resolvedApps = next
  }
}
