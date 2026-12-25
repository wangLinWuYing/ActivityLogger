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

  var body: some Scene {
    MenuBarExtra {
      MenuRootView()
        .environmentObject(settings)
        .environmentObject(storage)
        .environmentObject(permissions)
        .environmentObject(stats)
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
    }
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
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
  @Published var openRequest = 0

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    openRequest += 1
    return false
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    // 菜单栏常驻应用，不进 Dock
    NSApp.setActivationPolicy(.accessory)
    Bootstrap.start()
    if !UserDefaults.standard.bool(forKey: "didPresentActivityCenterV2") {
      DispatchQueue.main.async {
        self.openRequest += 1
      }
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    TextComposer.shared.flush(reason: "appExit")
    LogWriter.shared.drain()
  }
}

/// 启动引导：权限轮询、三类采集、容量监控依次拉起
enum Bootstrap {
  static func start() {
    // 与持久化的开机启动选择对齐
    Settings.shared.syncLaunchAtLogin()

    PermissionManager.shared.startPolling()
    UsageMeter.shared.start()
    ClipboardWatcher.shared.start()
    StorageMeter.shared.start()

    StatsStore.shared.restore()
  }
}
