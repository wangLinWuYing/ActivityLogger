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
  private var currentPollInterval: TimeInterval = 0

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
    if pollTimer != nil {
      adjustPollingCadence(allGranted: ax && im)
    }
  }

  /// 权限在系统设置里授予后，轮询自动感知；两项均授权后降频至 30 秒减少空闲唤醒。
  func startPolling() {
    refresh()
    adjustPollingCadence(allGranted: accessibilityGranted && inputMonitoringGranted)
  }

  private func adjustPollingCadence(allGranted: Bool) {
    let desired: TimeInterval = allGranted ? 30.0 : 2.0
    guard desired != currentPollInterval || pollTimer == nil else { return }
    currentPollInterval = desired
    pollTimer?.invalidate()
    let timer = Timer(timeInterval: desired, repeats: true) { [weak self] _ in
      self?.refresh()
    }
    timer.tolerance = allGranted ? 5.0 : 0.3
    RunLoop.main.add(timer, forMode: .common)
    pollTimer = timer
  }

  /// 触发系统辅助功能注册，并直接跳转到「系统设置 → 辅助功能」避免旧签名条目被静默忽略
  func requestAccessibilityPrompt() {
    let options =
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
    openAccessibilitySettings()
  }

  /// 触发系统输入监控注册，并直接跳转到「系统设置 → 输入监控」
  func requestInputMonitoringPrompt() {
    _ = CGRequestListenEventAccess()
    openInputMonitoringSettings()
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
