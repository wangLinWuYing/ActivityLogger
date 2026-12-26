import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 辅助功能 / 输入监控权限状态查询与引导
final class PermissionManager: ObservableObject {
  static let shared = PermissionManager()

  @Published var accessibilityGranted = false
  @Published var inputMonitoringGranted = false

  private var pollTimer: Timer?

  private init() {}

  func refresh() {
    let ax = AXIsProcessTrusted()
    let im = Self.checkInputMonitoring()
    if accessibilityGranted != ax { accessibilityGranted = ax }
    if inputMonitoringGranted != im { inputMonitoringGranted = im }

    let settings = Settings.shared
    if ax && im && !settings.isPaused
      && (settings.recordMouse || settings.recordTyping)
    {
      // 首次启动可能尚未授权；权限齐备后重试，已有监听时 start() 会直接返回。
      EventMonitor.shared.start()
    } else {
      EventMonitor.shared.stop()
    }
  }

  /// 权限在系统设置里授予后，轮询自动感知，无需重启 App
  func startPolling() {
    refresh()
    pollTimer?.invalidate()
    pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
      self?.refresh()
    }
  }

  /// 弹出系统的辅助功能授权引导弹窗
  func requestAccessibilityPrompt() {
    let options =
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
  }

  func openAccessibilitySettings() {
    openSettingsPane(
      "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
  }

  func openInputMonitoringSettings() {
    openSettingsPane(
      "x-apple.systempreferences:com.apple.preference.security?Privacy_InputMonitoring")
  }

  private func openSettingsPane(_ scheme: String) {
    if let url = URL(string: scheme) {
      NSWorkspace.shared.open(url)
    }
  }

  /// 查询输入监控权限，不主动弹出授权请求。
  private static func checkInputMonitoring() -> Bool {
    CGPreflightListenEventAccess()
  }
}
