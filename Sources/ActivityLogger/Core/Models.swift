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
  private static let timestamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

  /// 线程安全、零 DateFormatter 分配的 UTC ISO8601 毫秒格式化
  var iso8601MS: String {
    let interval = timeIntervalSince1970
    let totalMS = Int64((interval * 1000.0).rounded(.towardZero))
    var secs = Int64(totalMS >= 0 ? totalMS / 1000 : (totalMS - 999) / 1000)
    var ms = Int(totalMS - secs * 1000)
    if ms < 0 {
      ms += 1000
      secs -= 1
    }
    var t = time_t(secs)
    var tmVal = tm()
    gmtime_r(&t, &tmVal)
    let y = Int(tmVal.tm_year) + 1900
    let mo = Int(tmVal.tm_mon) + 1
    let d = Int(tmVal.tm_mday)
    let h = Int(tmVal.tm_hour)
    let mi = Int(tmVal.tm_min)
    let s = Int(tmVal.tm_sec)
    guard y >= 0 && y <= 9999 else { return Self.timestamp.format(self) }
    return String(unsafeUninitializedCapacity: 24) { buf in
      buf[0] = UInt8(48 + (y / 1000) % 10)
      buf[1] = UInt8(48 + (y / 100) % 10)
      buf[2] = UInt8(48 + (y / 10) % 10)
      buf[3] = UInt8(48 + y % 10)
      buf[4] = 45
      buf[5] = UInt8(48 + mo / 10)
      buf[6] = UInt8(48 + mo % 10)
      buf[7] = 45
      buf[8] = UInt8(48 + d / 10)
      buf[9] = UInt8(48 + d % 10)
      buf[10] = 84
      buf[11] = UInt8(48 + h / 10)
      buf[12] = UInt8(48 + h % 10)
      buf[13] = 58
      buf[14] = UInt8(48 + mi / 10)
      buf[15] = UInt8(48 + mi % 10)
      buf[16] = 58
      buf[17] = UInt8(48 + s / 10)
      buf[18] = UInt8(48 + s % 10)
      buf[19] = 46
      buf[20] = UInt8(48 + (ms / 100) % 10)
      buf[21] = UInt8(48 + (ms / 10) % 10)
      buf[22] = UInt8(48 + ms % 10)
      buf[23] = 90
      return 24
    }
  }

  /// 线程安全、零 DateFormatter 分配的本地 yyyy-MM-dd 日期键
  var dayKey: String {
    var t = time_t(floor(timeIntervalSince1970))
    var tmVal = tm()
    localtime_r(&t, &tmVal)
    let y = Int(tmVal.tm_year) + 1900
    let mo = Int(tmVal.tm_mon) + 1
    let d = Int(tmVal.tm_mday)
    return String(unsafeUninitializedCapacity: 10) { buf in
      buf[0] = UInt8(48 + (y / 1000) % 10)
      buf[1] = UInt8(48 + (y / 100) % 10)
      buf[2] = UInt8(48 + (y / 10) % 10)
      buf[3] = UInt8(48 + y % 10)
      buf[4] = 45
      buf[5] = UInt8(48 + mo / 10)
      buf[6] = UInt8(48 + mo % 10)
      buf[7] = 45
      buf[8] = UInt8(48 + d / 10)
      buf[9] = UInt8(48 + d % 10)
      return 10
    }
  }

  /// 快速解析标准 24 字节 UTC 格式 `YYYY-MM-DDTHH:MM:SS.SSSZ`（约 30x–50x 快于 ISO8601FormatStyle），非标准格式回退 Foundation
  static func parse(_ value: String) -> Date? {
    if value.utf8.count == 24 {
      var copy = value
      if let ts = copy.withUTF8({ buf -> TimeInterval? in
        guard buf[4] == 45, buf[7] == 45, buf[10] == 84,
          buf[13] == 58, buf[16] == 58, buf[19] == 46, buf[23] == 90
        else { return nil }
        @inline(__always) func d2(_ i: Int) -> Int? {
          let a = Int(buf[i]) &- 48
          let b = Int(buf[i &+ 1]) &- 48
          guard a >= 0 && a <= 9 && b >= 0 && b <= 9 else { return nil }
          return a &* 10 &+ b
        }
        guard let y1 = d2(0), let y2 = d2(2), let mo = d2(5), let da = d2(8),
          let h = d2(11), let mi = d2(14), let s = d2(17), let ms12 = d2(20)
        else { return nil }
        let ms3 = Int(buf[22]) &- 48
        guard ms3 >= 0 && ms3 <= 9,
          mo >= 1 && mo <= 12, da >= 1 && da <= 31,
          h <= 23, mi <= 59, s <= 59
        else { return nil }
        let y = y1 &* 100 &+ y2
        let ms = ms12 &* 10 &+ ms3
        let yr = y &- (mo <= 2 ? 1 : 0)
        let era = (yr >= 0 ? yr : yr &- 399) / 400
        let yoe = yr &- era &* 400
        let doy = (153 &* (mo &+ (mo > 2 ? -3 : 9)) &+ 2) / 5 &+ da &- 1
        let doe = yoe &* 365 &+ yoe / 4 &- yoe / 100 &+ doy
        let days = era &* 146097 &+ doe &- 719468
        let secs = Int64(days) &* 86400 &+ Int64(h &* 3600 &+ mi &* 60 &+ s)
        return Double(secs) + Double(ms) * 0.001
      }) {
        return Date(timeIntervalSince1970: ts)
      }
    }
    return try? timestamp.parse(value)
  }
}
