import Foundation

/// Parses the ISO 8601 timestamps pydantic emits: `2026-12-09T07:00:00`, `…T07:00:00.123456`,
/// `…Z`, `…+01:00`, `…+0100`. A space may replace the `T`. Naive timestamps are read as UTC.
enum WireDate {
    static func parse(_ string: String) -> Date? {
        let u = Array(string.trimmingCharacters(in: .whitespaces).utf8)
        guard u.count >= 19,
              u[4] == UInt8(ascii: "-"), u[7] == UInt8(ascii: "-"),
              [UInt8(ascii: "T"), UInt8(ascii: "t"), UInt8(ascii: " ")].contains(u[10]),
              u[13] == UInt8(ascii: ":"), u[16] == UInt8(ascii: ":"),
              let year = number(u, 0..<4), let month = number(u, 5..<7), let day = number(u, 8..<10),
              let hour = number(u, 11..<13), let minute = number(u, 14..<16), let second = number(u, 17..<19)
        else { return nil }

        var i = 19
        var fraction = 0.0
        if i < u.count, u[i] == UInt8(ascii: ".") || u[i] == UInt8(ascii: ",") {
            i += 1
            let start = i
            while i < u.count, isDigit(u[i]) { i += 1 }
            guard i > start, let value = Double("0." + String(decoding: u[start..<i], as: UTF8.self)) else { return nil }
            fraction = value
        }

        var offsetSeconds = 0
        if i < u.count {
            switch u[i] {
            case UInt8(ascii: "Z"), UInt8(ascii: "z"):
                i += 1
            case UInt8(ascii: "+"), UInt8(ascii: "-"):
                let sign = u[i] == UInt8(ascii: "-") ? -1 : 1
                i += 1
                guard let hh = number(u, i..<(i + 2)) else { return nil }
                i += 2
                if i < u.count, u[i] == UInt8(ascii: ":") { i += 1 }
                var mm = 0
                if i < u.count {
                    guard let value = number(u, i..<(i + 2)) else { return nil }
                    mm = value
                    i += 2
                }
                offsetSeconds = sign * (hh * 3600 + mm * 60)
            default:
                return nil
            }
        }
        guard i == u.count else { return nil }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let base = calendar.date(from: components) else { return nil }
        return base.addingTimeInterval(fraction - Double(offsetSeconds))
    }

    private static func isDigit(_ b: UInt8) -> Bool { b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9") }

    private static func number(_ u: [UInt8], _ range: Range<Int>) -> Int? {
        guard range.upperBound <= u.count else { return nil }
        var value = 0
        for b in u[range] {
            guard isDigit(b) else { return nil }
            value = value * 10 + Int(b - UInt8(ascii: "0"))
        }
        return value
    }
}
