import Foundation

/// 旧 JSONL 和新文件共用字段。未识别的字段由 Decodable 跳过。
struct LogEvent: Codable {
  var time = Date().iso8601MS
  let type: String
  var app: String?
  var keyCount: Int?
  var startedAt: String?
  var endedAt: String?
  var flushReason: String?
  var seconds: Int?
  var project: String?
  var note: String?

  enum CodingKeys: String, CodingKey {
    case time, type, app, seconds, project, note
    case keyCount = "key_count"
    case startedAt = "started_at"
    case endedAt = "ended_at"
    case flushReason = "flush_reason"
  }

}

extension Date {
  private static let isoFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: 0)
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
    return f
  }()

  private static let dayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = .autoupdatingCurrent
    f.dateFormat = "yyyy-MM-dd"
    return f
  }()

  var iso8601MS: String { Self.isoFormatter.string(from: self) }
  var dayKey: String { Self.dayFormatter.string(from: self) }
  private static let timestamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
  static func parse(_ value: String) -> Date? { try? timestamp.parse(value) }
}
