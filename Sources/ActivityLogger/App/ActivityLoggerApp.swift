import AppKit
import SwiftUI

@main
struct ActivityLoggerApp: App {
  @StateObject private var settings = Settings.shared
  @StateObject private var storage = StorageMeter.shared
  @StateObject private var permissions = PermissionManager.shared
  @StateObject private var stats = StatsStore.shared
  @Environment(\.openWindow) private var openWindow
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

  private static let pineJade = Color(red: 0.118, green: 0.549, blue: 0.463)

  var body: some Scene {
    MenuBarExtra {
      MenuRootView()
        .environmentObject(settings)
        .environmentObject(storage)
        .environmentObject(permissions)
        .environmentObject(stats)
        .tint(Self.pineJade)
    } label: {
      // 超限时菜单栏图标变红三角，正常时为铅笔图标
      Image(
        systemName: storage.overLimit
          ? "exclamationmark.triangle.fill"
          : "rectangle.and.pencil.and.ellipsis"
      )
      .foregroundStyle(storage.overLimit ? Color.red : Color.primary)
    }
    .menuBarExtraStyle(.window)

    Window("活动中心", id: "activity") {
      Dashboard()
        .environmentObject(settings)
        .environmentObject(stats)
        .environmentObject(storage)
        .tint(Self.pineJade)
        .onOpenURL { url in
          appDelegate.handleIncomingURL(url)
        }
    }
    .handlesExternalEvents(matching: Set(["activitylogger", "dashboard", "log"]))
    .defaultSize(width: 1000, height: 720)
    .windowResizability(.contentMinSize)
    .onChange(of: appDelegate.openRequest) { _, _ in
      openWindow(id: "activity")
      NSApp.activate(ignoringOtherApps: true)
    }

    SwiftUI.Settings {
      SettingsView()
        .environmentObject(settings)
        .environmentObject(storage)
        .environmentObject(permissions)
        .tint(Self.pineJade)
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
  @Published var openRequest = 0

  private var lastHandledURL: (url: String, at: Date)?

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    openRequest += 1
    return false
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      handleIncomingURL(url)
    }
  }

  func handleIncomingURL(_ url: URL) {
    let now = Date()
    if let prev = lastHandledURL, prev.url == url.absoluteString,
      now.timeIntervalSince(prev.at) < 0.35
    {
      return
    }
    lastHandledURL = (url.absoluteString, now)
    guard let command = ActivityURLCommand.parse(url) else { return }
    switch command {
    case .openDashboard:
      openRequest += 1
    case .logProject(let project, let minutes, let note):
      if let event = try? LogProjectTimeIntent.makeEvent(
        project: project, minutes: minutes, note: note)
      {
        LogWriter.shared.append(event) { ok in
          if ok { StatsStore.shared.restore(force: true) }
        }
      }
    }
  }

  func applicationWillFinishLaunching(_ notification: Notification) {
    installURLEventHandler()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // 菜单栏常驻应用，不进 Dock
    NSApp.setActivationPolicy(.accessory)
    installURLEventHandler()
    Bootstrap.start()
    if !UserDefaults.standard.bool(forKey: "didPresentActivityCenterV2") {
      DispatchQueue.main.async {
        self.openRequest += 1
      }
    }
  }

  private func installURLEventHandler() {
    NSAppleEventManager.shared().setEventHandler(
      self,
      andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
      forEventClass: AEEventClass(kInternetEventClass),
      andEventID: AEEventID(kAEGetURL)
    )
  }

  @objc private func handleGetURLEvent(
    _ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor
  ) {
    guard let raw = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
      let url = URL(string: raw)
    else { return }
    handleIncomingURL(url)
  }

  func applicationWillTerminate(_ notification: Notification) {
    TextComposer.shared.flush(reason: "appExit")
    LogWriter.shared.drain()
  }
}

/// 启动引导：权限轮询、三类采集、容量监控依次拉起
enum Bootstrap {
  static func start() {
    // 与持久化的开机启动选择与外观对齐
    Settings.shared.syncLaunchAtLogin()
    Settings.shared.applyAppearance()

    PermissionManager.shared.startPolling()
    UsageMeter.shared.start()
    ClipboardWatcher.shared.start()
    StorageMeter.shared.start()
    SuiteEventReceiver.shared.start()

    StatsStore.shared.restore()
  }
}
