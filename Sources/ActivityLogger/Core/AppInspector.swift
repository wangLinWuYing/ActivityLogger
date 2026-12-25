import AppKit
import Foundation

/// 前台应用信息工具
enum AppInspector {
  static var frontmostName: String? {
    NSWorkspace.shared.frontmostApplication?.localizedName
  }

  static var frontmostBundleID: String? {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier
  }
}
