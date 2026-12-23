import Foundation

/// A time nagent wrote: RFC 3339, with or without a fraction. The text is
/// kept, because the first event's time goes back to nagent as it was given.
public struct Timestamp: Equatable, Hashable, Sendable, Decodable {
    public let text: String
    public let date: Date

    public init?(_ text: String) {
        guard let date = Timestamp.parse(text) else { return nil }
        self.text = text
        self.date = date
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let value = Timestamp(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not an RFC 3339 time")
        }
        self = value
    }

    /// A date as an argument for nagent: UTC, to the millisecond.
    public static func argument(_ date: Date) -> String {
        let ms = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        let seconds = floorDiv(ms, 1000), fraction = ms - seconds * 1000
        let days = floorDiv(seconds, 86400), rest = seconds - days * 86400
        let (y, m, d) = civil(fromDays: days)
        return pad(y, 4) + "-" + pad(m, 2) + "-" + pad(d, 2) + "T" + pad(rest / 3600, 2) + ":"
            + pad(rest / 60 % 60, 2) + ":" + pad(rest % 60, 2) + "." + pad(fraction, 3) + "Z"
    }

    private static func parse(_ text: String) -> Date? {
        let b = Array(text.utf8)
        guard b.count >= 20, b.count <= 40 else { return nil }
        func number(_ from: Int, _ length: Int) -> Int64? {
            guard from + length <= b.count else { return nil }
            var n: Int64 = 0
            for c in b[from..<(from + length)] {
                guard c >= 48, c <= 57 else { return nil }
                n = n * 10 + Int64(c - 48)
            }
            return n
        }
        func has(_ at: Int, _ c: Character) -> Bool { at < b.count && b[at] == c.asciiValue! }
        guard let y = number(0, 4), has(4, "-"), let mo = number(5, 2), has(7, "-"), let d = number(8, 2),
              has(10, "T") || has(10, "t"),
              let h = number(11, 2), has(13, ":"), let mi = number(14, 2), has(16, ":"), let s = number(17, 2),
              (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, s <= 60 else { return nil }
        let days = days(y, mo, d)
        let back = civil(fromDays: days)
        guard back.0 == y, back.1 == mo, back.2 == d else { return nil }

        var i = 19
        var fraction = 0.0
        if has(i, ".") {
            i += 1
            let start = i
            var scale = 0.1
            while i < b.count, b[i] >= 48, b[i] <= 57 {
                fraction += Double(b[i] - 48) * scale
                scale /= 10
                i += 1
            }
            guard i > start else { return nil }
        }
        var offset: Int64 = 0
        if has(i, "Z") || has(i, "z") {
            i += 1
        } else if has(i, "+") || has(i, "-") {
            guard let oh = number(i + 1, 2), has(i + 3, ":"), let om = number(i + 4, 2), oh < 24, om < 60 else { return nil }
            offset = (oh * 3600 + om * 60) * (has(i, "-") ? -1 : 1)
            i += 6
        }
        else { return nil }
        guard i == b.count else { return nil }
        return Date(timeIntervalSince1970: Double(days * 86400 + h * 3600 + mi * 60 + s - offset) + fraction)
    }

    private static func pad(_ n: Int64, _ width: Int) -> String {
        let s = String(n)
        return String(repeating: "0", count: max(0, width - s.count)) + s
    }

    private static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        a >= 0 ? a / b : -((-a + b - 1) / b)
    }

    /// Days since 1970-01-01 of a date in the proleptic Gregorian calendar.
    private static func days(_ y: Int64, _ m: Int64, _ d: Int64) -> Int64 {
        let y = m <= 2 ? y - 1 : y
        let era = floorDiv(y, 400), yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }

    private static func civil(fromDays days: Int64) -> (Int64, Int64, Int64) {
        let z = days + 719_468
        let era = floorDiv(z, 146_097), doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
}
