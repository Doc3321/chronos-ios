import Foundation

/// The subset of RFC 5545 recurrence rules the app writes: FREQ=DAILY|WEEKLY|MONTHLY|YEARLY with INTERVAL,
/// BYDAY (weekly only), COUNT and UNTIL. Unknown parts are ignored; an unknown FREQ means "does not repeat".
struct RRule: Equatable, Sendable {
    enum Freq: String, Sendable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    var freq: Freq
    var interval: Int = 1
    /// Weekdays as Calendar weekday numbers (1 = Sunday ... 7 = Saturday).
    var byDay: [Int] = []
    var count: Int?
    var until: Date?

    static let dayCodes = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

    /// Accepts "RRULE:FREQ=WEEKLY;BYDAY=MO" or "FREQ=WEEKLY;BYDAY=MO".
    init?(_ raw: String?) {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.uppercased().hasPrefix("RRULE:") { s = String(s.dropFirst(6)) }
        var parts: [String: String] = [:]
        for p in s.split(separator: ";") {
            let kv = p.split(separator: "=", maxSplits: 1).map { String($0).uppercased() }
            if kv.count == 2 { parts[kv[0]] = kv[1] }
        }
        guard let f = parts["FREQ"].flatMap(Freq.init(rawValue:)) else { return nil }
        freq = f
        if let i = parts["INTERVAL"].flatMap(Int.init), i >= 1 { interval = min(i, 1000) }
        if let c = parts["COUNT"].flatMap(Int.init), c >= 1 { count = min(c, 10_000) }
        if let u = parts["UNTIL"] { until = RRule.parseUntil(u) }
        if let d = parts["BYDAY"] {
            // "MO", "TU", ... (an ordinal prefix like "1MO" is kept as the plain weekday).
            byDay = Array(Set(d.split(separator: ",").compactMap { RRule.dayCodes[String($0.suffix(2))] })).sorted()
        }
    }

    init(freq: Freq, interval: Int = 1, byDay: [Int] = [], count: Int? = nil, until: Date? = nil) {
        self.freq = freq; self.interval = interval; self.byDay = byDay; self.count = count; self.until = until
    }

    /// "20261231" (a date: through the end of that local day) or "20261231T120000Z".
    static func parseUntil(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if s.count == 8 {
            f.dateFormat = "yyyyMMdd"
            f.timeZone = .current
            return f.date(from: s).flatMap { Calendar.current.date(byAdding: .second, value: 86_399, to: $0) }
        }
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = s.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
        return f.date(from: s)
    }

    /// Occurrence starts from `start` (the series' first one) up to but not including `before`; only those at or
    /// after `notBefore` are returned (COUNT still counts the earlier ones). Bounded: at most `limit` results and a
    /// fixed number of steps, so a bad rule can't hang the app.
    func starts(from start: Date, notBefore: Date = .distantPast, before: Date, limit: Int = 2_000, calendar cal: Calendar = .current) -> [Date] {
        var out: [Date] = []
        var produced = 0
        let time = cal.dateComponents([.hour, .minute, .second], from: start)
        func accept(_ d: Date) -> Bool {
            // false = stop iterating.
            if let until, d > until { return false }
            if let count, produced >= count { return false }
            if d >= before { return false }
            produced += 1
            if d >= notBefore { out.append(d) }
            return out.count < limit
        }

        if freq == .weekly && !byDay.isEmpty {
            var wc = cal
            wc.firstWeekday = 1
            guard let weekStart = wc.dateInterval(of: .weekOfYear, for: start)?.start else { return [] }
            for week in stride(from: 0, to: 52 * 200, by: interval) {
                guard let ws = wc.date(byAdding: .day, value: week * 7, to: weekStart) else { break }
                if ws >= before { break }
                for wd in byDay {
                    guard let day = wc.date(byAdding: .day, value: wd - 1, to: ws),
                          let d = cal.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day)
                    else { continue }
                    if d < start { continue }
                    if !accept(d) { return out }
                }
            }
            return out
        }

        let unit: Calendar.Component
        switch freq {
        case .daily: unit = .day
        case .weekly: unit = .weekOfYear
        case .monthly: unit = .month
        case .yearly: unit = .year
        }
        let startDay = cal.component(.day, from: start)
        let startMonth = cal.component(.month, from: start)
        var i = 0
        while i < 100_000 {
            defer { i += 1 }
            guard let d = cal.date(byAdding: unit, value: i * interval, to: start) else { break }
            // Monthly on the 31st / yearly on Feb 29: skip months or years without that date (RFC 5545), don't clamp.
            if freq == .monthly && cal.component(.day, from: d) != startDay {
                if d >= before { break } else { continue }
            }
            if freq == .yearly && (cal.component(.day, from: d) != startDay || cal.component(.month, from: d) != startMonth) {
                if d >= before { break } else { continue }
            }
            if !accept(d) { break }
        }
        return out
    }
}
