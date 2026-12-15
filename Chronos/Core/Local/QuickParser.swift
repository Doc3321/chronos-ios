import Foundation

/// On-device quick add for the local calendar, English and Hebrew: "Dentist tomorrow 10:00",
/// "Gym every Monday 7am for 90 min", "פגישה עם דנה ביום שלישי ב-14:00", "יוגה כל יום ראשון בשעה 8 בבוקר".
/// Understands a day (today, tomorrow, weekday, 16/12), a time (10, 10:30, 3pm, evening), a length
/// ("for 2 hours", "שעתיים"), a repeat ("every day", "כל שבוע") and "@ place". The rest is the title.
/// Rule-based and deterministic; when nothing but a title is found it proposes today as an all-day event
/// with low confidence so the app asks the user to check it.
struct QuickParser {
    let now: Date
    let calendar: Calendar

    struct Result: Equatable {
        var title: String
        var start: Date
        var end: Date
        var allDay: Bool
        var rrule: String?
        var location: String?
        var confidence: Double

        var json: [String: Any] {
            var j: [String: Any] = ["kind": "event", "title": title, "allDay": allDay, "confidence": confidence, "source": "device"]
            j["start"] = allDay ? ISO.allDayString(start) : ISO.string(start)
            j["end"] = allDay ? ISO.allDayString(end) : ISO.string(end)
            if let rrule { j["rrule"] = rrule }
            if let location { j["location"] = location }
            return j
        }
    }

    private static let enDays: [(String, Int)] = [
        ("sunday", 1), ("monday", 2), ("tuesday", 3), ("wednesday", 4), ("thursday", 5), ("friday", 6), ("saturday", 7),
        ("sun", 1), ("mon", 2), ("tues", 3), ("tue", 3), ("wed", 4), ("thurs", 5), ("thur", 5), ("thu", 5), ("fri", 6), ("sat", 7),
    ]
    private static let heDays: [(String, Int)] = [("ראשון", 1), ("שני", 2), ("שלישי", 3), ("רביעי", 4), ("חמישי", 5), ("שישי", 6), ("שבת", 7)]
    private static let codes = ["", "SU", "MO", "TU", "WE", "TH", "FR", "SA"]

    private static let enDayAlt = enDays.map { $0.0 }.joined(separator: "|")
    private static let heDayAlt = heDays.map { $0.0 }.joined(separator: "|")

    func parse(_ input: String) -> Result? {
        var text = " " + input.replacingOccurrences(of: "\u{05BE}", with: "-") + " "
        guard input.trimmingCharacters(in: .whitespacesAndNewlines).count >= 1 else { return nil }

        var weekday: Int?
        var dayOffset: Int?
        var explicitDate: DateComponents?
        var hour: Int?
        var minute = 0
        var meridiem: String?   // "am" | "pm"
        var durationMin: Int?
        var freq: RRule.Freq?
        var repeatDays: [Int] = []
        var location: String?
        var found = 0

        /// Finds the first match, hands its groups to `use`, and cuts it from the text.
        @discardableResult
        func take(_ pattern: String, _ use: ([String?]) -> Void) -> Bool {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
            let ns = text as NSString
            guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return false }
            var groups: [String?] = []
            for i in 0..<m.numberOfRanges {
                let r = m.range(at: i)
                groups.append(r.location == NSNotFound ? nil : ns.substring(with: r))
            }
            use(groups)
            text = ns.replacingCharacters(in: m.range, with: " ")
            found += 1
            return true
        }
        func enDay(_ s: String?) -> Int? { s.flatMap { w in Self.enDays.first { $0.0 == w.lowercased() }?.1 } }
        func heDay(_ s: String?) -> Int? { s.flatMap { w in Self.heDays.first { $0.0 == w }?.1 } }

        // Location: "@ Café Levinsky" (to the end).
        take(#"\s@\s*([^@]+?)\s*$"#) { g in location = g[1].map { String($0.prefix(200)) } }

        // Repeats.
        _ = take(#"(?:\s|^)(?:every|each)\s+(day|week|month|year|weekday)s?\b"#) { g in
            switch g[1]?.lowercased() {
            case "day": freq = .daily
            case "week": freq = .weekly
            case "month": freq = .monthly
            case "year": freq = .yearly
            default: freq = .weekly; repeatDays = [2, 3, 4, 5, 6]
            }
        } || take(#"(?:\s|^)(?:every|each)\s+(\#(Self.enDayAlt))s?\b"#) { g in
            freq = .weekly; if let d = enDay(g[1]) { repeatDays = [d]; weekday = d }
        } || take(#"\b(daily|weekly|monthly|yearly)\b"#) { g in
            let m: [String: RRule.Freq] = ["daily": .daily, "weekly": .weekly, "monthly": .monthly, "yearly": .yearly]
            freq = m[g[1]!.lowercased()]
        } || take(#"(?:\s|^)כל\s+(?:יום\s+)(\#(Self.heDayAlt))(?=\s|$)"#) { g in
            freq = .weekly; if let d = heDay(g[1]) { repeatDays = [d]; weekday = d }
        } || take(#"(?:\s|^)כל\s+(יום|שבוע|חודש|שנה)(?=\s|$)"#) { g in
            let m: [String: RRule.Freq] = ["יום": .daily, "שבוע": .weekly, "חודש": .monthly, "שנה": .yearly]
            freq = m[g[1]!]
        }

        // Length.
        _ = take(#"\bfor\s+(\d+(?:\.\d+)?)\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b"#) { g in
            let n = Double(g[1] ?? "") ?? 1
            durationMin = Int((g[2]!.lowercased().hasPrefix("h") ? n * 60 : n).rounded())
        } || take(#"(?:\s|^)(?:למשך\s+)?(\d+(?:\.\d+)?)\s*(שעות|שעה|דקות|דק׳|דק')(?=\s|$)"#) { g in
            let n = Double(g[1] ?? "") ?? 1
            durationMin = Int((g[2]!.hasPrefix("שע") ? n * 60 : n).rounded())
        } || take(#"(?:\s|^)(?:למשך\s+)?(שעתיים|חצי שעה|רבע שעה|שעה וחצי)(?=\s|$)"#) { g in
            durationMin = ["שעתיים": 120, "חצי שעה": 30, "רבע שעה": 15, "שעה וחצי": 90][g[1]!]
        }

        // Day.
        _ = take(#"\bday after tomorrow\b"#) { _ in dayOffset = 2 }
            || take(#"\b(today|tonight)\b"#) { g in dayOffset = 0; if g[1]?.lowercased() == "tonight" { meridiem = "pm" } }
            || take(#"\btomorrow\b"#) { _ in dayOffset = 1 }
            || take(#"(?:\s|^)(?:ה)?מחרתיים(?=\s|$)"#) { _ in dayOffset = 2 }
            || take(#"(?:\s|^)(?:ה)?מחר(?=\s|$)"#) { _ in dayOffset = 1 }
            || take(#"(?:\s|^)היום(?=\s|$)"#) { _ in dayOffset = 0 }
        if weekday == nil, dayOffset == nil {
            _ = take(#"(?:\b(?:on|next)\s+)?\b(\#(Self.enDayAlt))\b"#) { g in weekday = enDay(g[1]) }
                || take(#"(?:\s|^)(?:ב?יום\s+|ב)(\#(Self.heDayAlt))(?=\s|$)"#) { g in weekday = heDay(g[1]) }
        }
        if weekday == nil, dayOffset == nil {
            take(#"(?:\s|^)(?:on\s+|ב-?)?(\d{1,2})[/.](\d{1,2})(?:[/.](\d{2,4}))?(?=\s|$|,)"#) { g in
                let a = Int(g[1]!)!, b = Int(g[2]!)!
                let monthFirst = Locale.current.region?.identifier == "US"
                var c = DateComponents(month: monthFirst ? a : b, day: monthFirst ? b : a)
                if let y = g[3].flatMap({ Int($0) }) { c.year = y < 100 ? 2000 + y : y }
                explicitDate = c
            }
        }

        // Part of day.
        take(#"\b(?:in the )?(morning)\b|(?:\s|^)(בבוקר)(?=\s|$)"#) { _ in meridiem = meridiem ?? "am" }
        take(#"\b(?:in the )?(evening|afternoon|night)\b|(?:\s|^)(בערב|בלילה|אחה״צ|אחה"צ|אחר הצהריים)(?=\s|$)"#) { _ in meridiem = "pm" }
        take(#"\b(noon|midday)\b|(?:\s|^)(בצהריים)(?=\s|$)"#) { _ in if hour == nil { hour = 12 } }

        // Time.
        _ = take(#"(?:\bat\s+)?\b(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)(?=\s|$|,)"#) { g in
            hour = Int(g[1]!); minute = Int(g[2] ?? "0") ?? 0; meridiem = g[3]!.lowercased().hasPrefix("p") ? "pm" : "am"
        } || take(#"(?:\s|^)(?:at\s+|בשעה\s+|ב-?\s?)?(\d{1,2}):(\d{2})(?=\s|$|,)"#) { g in
            hour = Int(g[1]!); minute = Int(g[2]!) ?? 0
        } || take(#"(?:\s|^)(?:at|בשעה)\s+(\d{1,2})(?=\s|$|,)"#) { g in
            hour = Int(g[1]!)
        } || take(#"(?:\s|^)ב-?(\d{1,2})(?=\s|$|,)"#) { g in
            hour = Int(g[1]!)
        }

        // Resolve.
        let cal = calendar
        let today = cal.startOfDay(for: now)
        var day = today
        var hasDay = true
        if let o = dayOffset {
            day = cal.date(byAdding: .day, value: o, to: today)!
        } else if let wd = weekday {
            let diff = (wd - cal.component(.weekday, from: today) + 7) % 7
            day = cal.date(byAdding: .day, value: diff, to: today)!
        } else if var c = explicitDate {
            guard let m = c.month, let dd = c.day, (1...12).contains(m), (1...31).contains(dd) else { return nil }
            c.year = c.year ?? cal.component(.year, from: today)
            guard let d = cal.date(from: c), cal.component(.day, from: d) == c.day else { return nil }
            day = d
            if explicitDate?.year == nil, d < today, let next = cal.date(byAdding: .year, value: 1, to: d) { day = next }
        } else {
            hasDay = false
        }

        var allDay = true
        var start = day
        if var h = hour, (0...23).contains(h), (0...59).contains(minute) {
            if meridiem == "pm" && h < 12 { h += 12 }
            if meridiem == "am" && h == 12 { h = 0 }
            // "at 3" with no am/pm: afternoon (people rarely mean 03:00).
            if meridiem == nil && h >= 1 && h <= 6 { h += 12 }
            allDay = false
            start = cal.date(bySettingHour: h, minute: minute, second: 0, of: day)!
            // A time with no day that already passed today means tomorrow.
            if !hasDay && freq == nil && start <= now { start = cal.date(byAdding: .day, value: 1, to: start)! }
        } else if hour != nil {
            return nil
        }

        let end: Date
        if allDay {
            end = cal.date(byAdding: .day, value: max(1, (durationMin ?? 0) / 1440), to: start)!
        } else {
            end = start.addingTimeInterval(TimeInterval(min(max(durationMin ?? 60, 5), 24 * 60) * 60))
        }

        var rrule: String?
        if let f = freq {
            if f == .weekly && repeatDays.isEmpty { repeatDays = [cal.component(.weekday, from: start)] }
            rrule = "RRULE:FREQ=\(f.rawValue)" + (f == .weekly ? ";BYDAY=" + repeatDays.map { Self.codes[$0] }.joined(separator: ",") : "")
            // Weekly on other days: start on the first of them.
            if f == .weekly, !repeatDays.contains(cal.component(.weekday, from: start)), let first = RRule(rrule)?.starts(from: start, before: start.addingTimeInterval(8 * 86_400), limit: 1, calendar: cal).first {
                let len = end.timeIntervalSince(start)
                start = first
                return finish(text, start: start, end: start.addingTimeInterval(len), allDay: allDay, rrule: rrule, location: location, found: found)
            }
        }
        return finish(text, start: start, end: end, allDay: allDay, rrule: rrule, location: location, found: found)
    }

    private func finish(_ rest: String, start: Date, end: Date, allDay: Bool, rrule: String?, location: String?, found: Int) -> Result? {
        var title = rest
        // Leftover connectors at the edges ("on", "at", "ב", "ביום", "-", ",").
        let edge = #"^(?:\s|,|-|–|on\b|at\b|for\b|in\b|ב(?=\s)|ביום\b|בשעה\b|יום\b)+|(?:\s|,|-|–|on\b|at\b|for\b|in\b|ב(?=\s|$)|ביום\b|בשעה\b|יום\b)+$"#
        for _ in 0..<3 {
            title = title.replacingOccurrences(of: edge, with: "", options: [.regularExpression, .caseInsensitive])
        }
        title = title.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = L("New event") }
        let confidence = found == 0 ? 0.4 : (allDay && rrule == nil ? 0.7 : 0.9)
        return Result(title: String(title.prefix(LocalBackend.maxTitle)), start: start, end: end, allDay: allDay, rrule: rrule, location: location, confidence: confidence)
    }
}
