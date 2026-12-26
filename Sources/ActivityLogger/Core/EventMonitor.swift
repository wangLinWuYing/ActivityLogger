import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 基于 CGEventTap 的全局鼠标 / 键盘监听（只监听、不吞事件）。
/// 需要“辅助功能”与“输入监控”权限；密码等 Secure Input 场景由系统直接屏蔽按键事件。
final class EventMonitor {
  static let shared = EventMonitor()
  private static let startFailureMessage =
    "事件监听启动失败：请到「系统设置 → 隐私与安全性 → 辅助功能 / 输入监控」勾选授权"

  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var firstClickApp: String?

  private init() {}

  func start() {
    guard eventTap == nil else { return }

    let mask: CGEventMask =
      CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
      | CGEventMask(1 << CGEventType.keyDown.rawValue)

    let context = Unmanaged.passUnretained(self).toOpaque()

    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .listenOnly,
        eventsOfInterest: mask,
        callback: { _, type, event, userInfo in
          if let userInfo {
            let monitor = Unmanaged<EventMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            monitor.handle(type: type, event: event)
          }
          return Unmanaged.passUnretained(event)
        },
        userInfo: context
      )
    else {
      StatsStore.shared.reportError(Self.startFailureMessage)
      return
    }

    eventTap = tap
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    runLoopSource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    StatsStore.shared.clearError(ifMatching: Self.startFailureMessage)
  }

  func stop() {
    let tap = eventTap
    let source = runLoopSource
    eventTap = nil
    runLoopSource = nil
    firstClickApp = nil
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
    }
    if let source {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
      CFRunLoopSourceInvalidate(source)
    }
    if let tap {
      CFMachPortInvalidate(tap)
    }
  }

  // MARK: - 事件分发

  private func handle(type: CGEventType, event: CGEvent) {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      // 系统超时回收 tap 时重新启用（暂停或已停用时不再重新开启）
      if let tap = eventTap, !Settings.shared.isPaused {
        CGEvent.tapEnable(tap: tap, enable: true)
      }
    case .leftMouseDown:
      handleLeftDown(event)
    case .keyDown:
      handleKeyDown(event)
    default:
      break
    }
  }

  static func isDoubleClick(count: Int64, first: String?, current: String) -> Bool {
    count == 2 && current == first
  }

  private func handleLeftDown(_ event: CGEvent) {
    let settings = Settings.shared
    guard settings.recordMouse, !settings.isPaused else {
      firstClickApp = nil
      return
    }

    let count = event.getIntegerValueField(.mouseEventClickState)
    let app = AppInspector.frontmostName
    defer { firstClickApp = count == 1 ? app : nil }
    guard let app, Self.isDoubleClick(count: count, first: firstClickApp, current: app),
      !settings.isIgnored(app)
    else { return }
    Recorder.record(LogEvent(type: "doubleClick", app: app))
  }

  private func handleKeyDown(_ event: CGEvent) {
    let settings = Settings.shared
    guard settings.recordTyping, !settings.isPaused else { return }
    guard let app = AppInspector.frontmostName, !settings.isIgnored(app) else {
      TextComposer.shared.flush(reason: "ignoredApp")
      return
    }
    // 不读取键码或字符，中文输入法也只统计按键次数。
    if !event.flags.intersection([.maskCommand, .maskControl]).isEmpty {
      TextComposer.shared.flush(reason: "shortcut")
    } else {
      TextComposer.shared.count(app: app)
    }
  }
}
