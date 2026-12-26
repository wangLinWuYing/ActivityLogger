import AppKit
import Foundation

/// 前台应用信息工具：通过系统通知缓存当前前台应用，避免每次按键/点击触发 LaunchServices IPC。
enum AppInspector {
  private static let lock = NSLock()
  private static var started = false
  private static var cachedName: String?
  private static var cachedBundleID: String?

  private static func ensureStarted() {
    lock.lock()
    let already = started
    if !already {
      started = true
      let front = NSWorkspace.shared.frontmostApplication
      cachedName = front?.localizedName
      cachedBundleID = front?.bundleIdentifier
    }
    lock.unlock()

    guard !already else { return }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: nil
    ) { note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      let name = app?.localizedName
      let bundleID = app?.bundleIdentifier
      lock.lock()
      cachedName = name
      cachedBundleID = bundleID
      lock.unlock()
    }
  }

  static var frontmostName: String? {
    ensureStarted()
    lock.lock()
    defer { lock.unlock() }
    return cachedName
  }

  static var frontmostBundleID: String? {
    ensureStarted()
    lock.lock()
    defer { lock.unlock() }
    return cachedBundleID
  }
}
