import Foundation

/// "On this iPhone": a complete calendar kept in a file in the app's sandbox, answering the same /ui-api requests
/// the server does (events with recurrence, calendars, the daily brief, quick-add parsing, settings) so every
/// screen works unchanged. No account and no network. Thread-safe; every write is saved atomically.
final class LocalBackend: @unchecked Sendable {
    static let shared = LocalBackend(fileURL: LocalBackend.defaultURL)

    struct LCalendar: Codable, Equatable {
        var id: String
        var name: String
        var color: String
        var isDefault: Bool
    }

    struct LEvent: Codable, Equatable {
        var id: String
        var calendarId: String
        var title: String
        var notes: String?
        var location: String?
        /// Wire format: timed = UTC ISO instant; all-day = UTC midnight of the calendar date (end exclusive).
        var start: String
        var end: String
        var allDay: Bool
        var timeZone: String?
        var rrule: String?
        var createdAt: Date
        var updatedAt: Date
    }

    struct DB: Codable, Equatable {
        var version = 1
        var calendars: [LCalendar] = []
        var events: [LEvent] = []
        var homeLocation: String?
    }

    static let maxEvents = 20_000
    static let maxTitle = 500
    static let maxText = 8_000

    private let fileURL: URL
    private let lock = NSLock()
    private var db: DB?
    /// Injected for tests.
    var now: () -> Date = Date.init
    var calendar: Calendar = .current

    init(fileURL: URL) { self.fileURL = fileURL }

    static var defaultURL: URL {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        let name = Config.demo ? "local-calendar-uitest.json" : "local-calendar.json"
        return dir.appendingPathComponent("Chronos", isDirectory: true).appendingPathComponent(name)
    }

    static func defaultCalendars() -> [LCalendar] {
        [
            LCalendar(id: "personal", name: L("Personal"), color: "#3B7BF6", isDefault: true),
            LCalendar(id: "work", name: L("Work"), color: "#7F5AF0", isDefault: false),
            LCalendar(id: "family", name: L("Family"), color: "#E0498F", isDefault: false),
        ]
    }

    // MARK: storage

    private func loaded() -> DB {
        if let db { return db }
        var d = DB()
        if let data = try? Data(contentsOf: fileURL), let decoded = try? Self.jsonDecoder.decode(DB.self, from: data) { d = decoded }
        if d.calendars.isEmpty { d.calendars = Self.defaultCalendars() }
        if !d.calendars.contains(where: \.isDefault) { d.calendars[0].isDefault = true }
        db = d
        return d
    }

    private func save(_ d: DB) throws {
        db = d
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Self.jsonEncoder.encode(d)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// "Delete all data on this iPhone": removes the file and forgets everything.
    func eraseAll() {
        lock.lock(); defer { lock.unlock() }
        db = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    var snapshot: DB { lock.lock(); defer { lock.unlock() }; return loaded() }

    /// UI tests / App Store screenshots only (`-demo` + CHRONOS_SEED_LOCAL=1): fills an empty local calendar with
    /// the sample week, mapped onto the local calendars.
    func seedForScreenshots(_ events: [[String: Any]]) {
        lock.lock(); defer { lock.unlock() }
        var d = loaded()
        guard d.events.isEmpty else { return }
        let map = ["cal-personal": "personal", "cal-google": "work", "cal-family": "family"]
        let t = now()
        for e in events {
            guard let title = e["title"] as? String, let s = e["start"] as? String, let en = e["end"] as? String else { continue }
            d.events.append(LEvent(id: UUID().uuidString.lowercased(), calendarId: map[e["calendarId"] as? String ?? ""] ?? "personal",
                                   title: title, notes: nil, location: e["location"] as? String, start: s, end: en,
                                   allDay: e["allDay"] as? Bool ?? false, timeZone: TimeZone.current.identifier, rrule: nil, createdAt: t, updatedAt: t))
        }
        try? save(d)
    }

    private static let jsonEncoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private static let jsonDecoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    // MARK: routing

    func answer(method: String, path: String, query: String, body: Data?) -> (Int, Data) {
        lock.lock(); defer { lock.unlock() }
        let q = Self.queryItems(query)
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        switch (method, path) {
        case ("POST", "/ui-api/auth/login"), ("POST", "/ui-api/auth/logout"): return (204, Data())
        case ("GET", "/ui-api/calendars"): return ok(loaded().calendars.map(calendarJSON))
        case ("GET", "/ui-api/status"): return ok(["connected": false, "accounts": [Any]()] as [String: Any])
        case ("GET", "/ui-api/events"):
            guard let from = ISO.date(q["from"]), let to = ISO.date(q["to"]), to > from else { return fail(400, "from and to are required") }
            guard to.timeIntervalSince(from) <= 400 * 86_400 else { return fail(400, "Range too long") }
            return ok(events(from: from, to: to))
        case ("POST", "/ui-api/events"): return create(json)
        case ("GET", "/ui-api/changesets"), ("GET", "/ui-api/changesets/overlay"): return ok([Any]())
        case ("GET", "/ui-api/brief"):
            let day = q["date"].flatMap(Self.localDay) ?? calendar.startOfDay(for: now())
            return ok(brief(for: day))
        case ("POST", "/ui-api/parse"):
            let text = (json["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 500 else { return fail(400, "Enter some text") }
            let parsed: Any = QuickParser(now: now(), calendar: calendar).parse(text)?.json ?? NSNull()
            return ok(parsed)
        case ("GET", "/ui-api/settings"):
            var s: [String: Any] = ["timeZone": TimeZone.current.identifier]
            if let h = loaded().homeLocation { s["homeLocation"] = h }
            return ok(s)
        case ("PATCH", "/ui-api/settings"):
            var d = loaded()
            if let h = json["homeLocation"] as? String { d.homeLocation = String(h.prefix(200)) } else if json["homeLocation"] is NSNull { d.homeLocation = nil }
            return persist(d) ?? (204, Data())
        default:
            if path.hasPrefix("/ui-api/events/") {
                let id = String(path.dropFirst("/ui-api/events/".count)).removingPercentEncoding ?? ""
                switch method {
                case "GET":
                    guard let e = loaded().events.first(where: { $0.id == id }) else { return fail(404, "Event not found") }
                    return ok(eventJSON(e, start: e.start, end: e.end, occurrenceOf: nil))
                case "PATCH": return update(id, json)
                case "DELETE": return delete(id)
                default: break
                }
            }
            if path.hasPrefix("/ui-api/calendars/"), method == "PATCH" {
                let id = String(path.dropFirst("/ui-api/calendars/".count)).removingPercentEncoding ?? ""
                return patchCalendar(id, json)
            }
            return fail(404, L("Not available on this iPhone"))
        }
    }

    // MARK: events

    private func create(_ b: [String: Any]) -> (Int, Data) {
        var d = loaded()
        guard d.events.count < Self.maxEvents else { return fail(422, "Too many events") }
        let fields: Fields
        switch validate(b, existing: nil, db: d) { case .failure(let m): return fail(422, m.message); case .success(let f): fields = f }
        var rrule: String?
        if let r = b["rrule"] as? String, !r.isEmpty {
            guard RRule(r) != nil else { return fail(422, "Unsupported repeat rule") }
            rrule = r.uppercased().hasPrefix("RRULE:") ? r : "RRULE:" + r
        }
        let t = now()
        let e = LEvent(id: UUID().uuidString.lowercased(), calendarId: fields.calendarId, title: fields.title, notes: fields.notes,
                       location: fields.location, start: fields.start, end: fields.end, allDay: fields.allDay,
                       timeZone: (b["timeZone"] as? String).map { String($0.prefix(64)) } ?? TimeZone.current.identifier,
                       rrule: rrule, createdAt: t, updatedAt: t)
        d.events.append(e)
        if let err = persist(d) { return err }
        return ok(eventJSON(e, start: e.start, end: e.end, occurrenceOf: nil), 201)
    }

    private func update(_ id: String, _ b: [String: Any]) -> (Int, Data) {
        var d = loaded()
        guard !id.contains(":") else { return fail(422, L("Edit the whole series from its first event.")) }
        guard let i = d.events.firstIndex(where: { $0.id == id }) else { return fail(404, "Event not found") }
        let f: Fields
        switch validate(b, existing: d.events[i], db: d) { case .failure(let m): return fail(422, m.message); case .success(let x): f = x }
        d.events[i].title = f.title
        d.events[i].notes = f.notes
        d.events[i].location = f.location
        d.events[i].start = f.start
        d.events[i].end = f.end
        d.events[i].allDay = f.allDay
        d.events[i].calendarId = f.calendarId
        d.events[i].updatedAt = now()
        if let err = persist(d) { return err }
        let e = d.events[i]
        return ok(eventJSON(e, start: e.start, end: e.end, occurrenceOf: nil))
    }

    private func delete(_ id: String) -> (Int, Data) {
        var d = loaded()
        guard !id.contains(":") else { return fail(422, L("Delete the whole series instead.")) }
        guard d.events.contains(where: { $0.id == id }) else { return fail(404, "Event not found") }
        d.events.removeAll { $0.id == id }
        return persist(d) ?? (204, Data())
    }

    private func patchCalendar(_ id: String, _ b: [String: Any]) -> (Int, Data) {
        var d = loaded()
        guard let i = d.calendars.firstIndex(where: { $0.id == id }) else { return fail(404, "Calendar not found") }
        if let n = b["name"] as? String {
            let t = n.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t.count <= 80 else { return fail(422, "Name must be 1–80 characters") }
            d.calendars[i].name = t
        }
        if let c = b["color"] as? String {
            guard c.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil else { return fail(422, "Invalid colour") }
            d.calendars[i].color = c
        }
        if let err = persist(d) { return err }
        return ok(calendarJSON(d.calendars[i]))
    }

    private struct Fields { var title: String; var notes: String?; var location: String?; var start: String; var end: String; var allDay: Bool; var calendarId: String }

    private func validate(_ b: [String: Any], existing: LEvent?, db d: DB) -> Result<Fields, LocalError> {
        let allDay = (b["allDay"] as? Bool) ?? existing?.allDay ?? false
        let title = ((b["title"] as? String) ?? existing?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return .failure(LocalError(L("Title is required"))) }
        guard title.count <= Self.maxTitle else { return .failure(LocalError("Title is too long")) }
        func text(_ key: String, _ old: String?) -> String? {
            if b[key] is NSNull { return nil }
            guard let s = b[key] as? String else { return old }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : String(t.prefix(Self.maxText))
        }
        let rawStart = (b["start"] as? String) ?? existing?.start
        let rawEnd = (b["end"] as? String) ?? existing?.end
        guard let sDate = ISO.date(rawStart), let eDate = ISO.date(rawEnd) else { return .failure(LocalError("Start and end are required")) }
        guard eDate > sDate else { return .failure(LocalError(L("The end must be after the start"))) }
        guard eDate.timeIntervalSince(sDate) <= 366 * 86_400 else { return .failure(LocalError("An event can last at most a year")) }
        let start: String, end: String
        if allDay {
            // Normalize to UTC midnight of the calendar date the client meant.
            guard let s = Self.utcMidnight(rawStart!), let e = Self.utcMidnight(rawEnd!), e > s else {
                return .failure(LocalError(L("The end must be after the start")))
            }
            start = s; end = e
        } else {
            start = ISO.string(sDate); end = ISO.string(eDate)
        }
        var calId = (b["calendarId"] as? String) ?? existing?.calendarId ?? ""
        if !d.calendars.contains(where: { $0.id == calId }) { calId = d.calendars.first(where: \.isDefault)?.id ?? d.calendars[0].id }
        return .success(Fields(title: title, notes: text("description", existing?.notes), location: text("location", existing?.location),
                               start: start, end: end, allDay: allDay, calendarId: calId))
    }

    /// "2026-12-16T00:00:00.000Z" or "2026-12-16" → "2026-12-16T00:00:00.000Z".
    static func utcMidnight(_ s: String) -> String? {
        let ymd = String(s.prefix(10))
        guard ymd.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        return ymd + "T00:00:00.000Z"
    }

    /// "2026-12-16" → local midnight.
    static func localDay(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// Events and expanded occurrences overlapping [from, to), as the server's JSON.
    func events(from: Date, to: Date) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for e in loaded().events {
            let cev = CEventLike(e)
            let dur = cev.end.timeIntervalSince(cev.start)
            guard let rule = RRule(e.rrule) else {
                if cev.start < to && max(cev.end, cev.start.addingTimeInterval(1)) > from { out.append(eventJSON(e, start: e.start, end: e.end, occurrenceOf: nil)) }
                continue
            }
            let starts = rule.starts(from: cev.start, notBefore: from.addingTimeInterval(-max(dur, 1)), before: to, limit: 1_000, calendar: calendar)
            for s in starts {
                let en = e.allDay ? (calendar.date(byAdding: .day, value: cev.days, to: s) ?? s) : s.addingTimeInterval(dur)
                guard s < to && en > from else { continue }
                let sw = e.allDay ? ISO.allDayString(s) : ISO.string(s)
                let ew = e.allDay ? ISO.allDayString(en) : ISO.string(en)
                out.append(eventJSON(e, start: sw, end: ew, occurrenceOf: Int(s.timeIntervalSince1970)))
            }
        }
        return out
    }

    /// Local start/end of a stored event (all-day: local midnights).
    private struct CEventLike {
        var start: Date; var end: Date; var days: Int
        init(_ e: LEvent) {
            if e.allDay {
                start = ISO.allDayLocal(e.start) ?? .distantPast
                end = ISO.allDayLocal(e.end) ?? start
                days = max(1, Calendar.current.dateComponents([.day], from: start, to: end).day ?? 1)
            } else {
                start = ISO.date(e.start) ?? .distantPast
                end = ISO.date(e.end) ?? start
                days = 0
            }
        }
    }

    private func eventJSON(_ e: LEvent, start: String, end: String, occurrenceOf: Int?) -> [String: Any] {
        var j: [String: Any] = ["id": occurrenceOf.map { "\(e.id):\($0)" } ?? e.id, "title": e.title, "start": start, "end": end,
                                "allDay": e.allDay, "status": "CONFIRMED", "calendarId": e.calendarId, "origin": "LOCAL", "kind": "NORMAL"]
        if occurrenceOf != nil { j["seriesId"] = e.id }
        if let v = e.notes { j["description"] = v }
        if let v = e.location { j["location"] = v }
        if let v = e.timeZone { j["timeZone"] = v }
        if let v = e.rrule { j["rrule"] = v }
        return j
    }

    private func calendarJSON(_ c: LCalendar) -> [String: Any] {
        ["id": c.id, "name": c.name, "color": c.color, "isDefault": c.isDefault, "mirrorToGoogle": "off", "googleLinked": false]
    }

    // MARK: brief

    /// The day at a glance: next event, free and busy time in working hours (09:00–18:00), overlaps, first free
    /// slot of 30+ minutes, the Hebrew date. Same shape as the server's /brief (no planner or proposals).
    func brief(for day: Date) -> [String: Any] {
        let cal = calendar
        let s = cal.startOfDay(for: day)
        let e = cal.date(byAdding: .day, value: 1, to: s)!
        let ws = cal.date(bySettingHour: 9, minute: 0, second: 0, of: s)!
        let we = cal.date(bySettingHour: 18, minute: 0, second: 0, of: s)!
        let t = now()
        let evs = events(from: s, to: e).compactMap { j -> (id: String, title: String, s: Date, e: Date, allDay: Bool)? in
            let allDay = j["allDay"] as? Bool ?? false
            let st = allDay ? ISO.allDayLocal(j["start"] as? String ?? "") : ISO.date(j["start"] as? String)
            let en = allDay ? ISO.allDayLocal(j["end"] as? String ?? "") : ISO.date(j["end"] as? String)
            guard let st, let en else { return nil }
            return (j["id"] as? String ?? "", j["title"] as? String ?? "", st, en, allDay)
        }
        let timed = evs.filter { !$0.allDay }.sorted { $0.s < $1.s }
        func merged(_ lo: Date, _ hi: Date) -> [(Date, Date)] {
            var out: [(Date, Date)] = []
            for x in timed {
                let a = max(x.s, lo), b = min(x.e, hi)
                guard b > a else { continue }
                if let last = out.last, a <= last.1 { out[out.count - 1].1 = max(last.1, b) } else { out.append((a, b)) }
            }
            return out
        }
        func minutes(_ iv: [(Date, Date)]) -> Int { iv.reduce(0) { $0 + Int($1.1.timeIntervalSince($1.0) / 60) } }
        let workMin = Int(we.timeIntervalSince(ws) / 60)
        let busyWork = minutes(merged(ws, we))
        let busyDay = minutes(merged(s, e))
        let free = max(0, workMin - busyWork)
        let restFrom = max(ws, t)
        let remaining = restFrom >= we ? 0 : max(0, Int(we.timeIntervalSince(restFrom) / 60) - minutes(merged(restFrom, we)))

        var conflicts: [[String: Any]] = []
        for i in timed.indices where conflicts.count < 5 {
            for j in timed.indices where j > i {
                let a = timed[i], b = timed[j]
                if b.s >= a.e { continue }
                let overlap = Int((min(a.e, b.e).timeIntervalSince(b.s)) / 60)
                conflicts.append(["a": ["id": a.id, "title": a.title], "b": ["id": b.id, "title": b.title], "overlapMinutes": overlap, "kind": "overlap"] as [String: Any])
                if conflicts.count >= 5 { break }
            }
        }

        var out: [String: Any] = [
            "date": ISO.ymd(s), "generatedAt": ISO.string(t),
            "counts": ["events": evs.count, "timed": timed.count, "allDay": evs.count - timed.count, "busy": timed.count],
            "workMinutes": workMin, "freeMinutes": free, "freeMinutesRemaining": remaining, "busyMinutes": busyDay,
            "busyWorkMinutes": busyWork, "plannedFlexibleMinutes": 0, "overcommitted": false,
            "conflicts": conflicts, "atRisk": [Any](), "pending": ["count": 0, "items": [Any]()] as [String: Any],
            "observance": ["hebrewDate": Self.hebrewDate(s), "holidays": [Any]()] as [String: Any],
        ]
        // Next up: today, the first event not over yet; a future day, its first event; a past day, none.
        let upcoming = cal.isDate(t, inSameDayAs: s) ? timed.first(where: { $0.e > t }) : (s > t ? timed.first : nil)
        if let n = upcoming {
            out["nextEvent"] = ["id": n.id, "title": n.title, "start": ISO.string(n.s), "end": ISO.string(n.e), "ongoing": n.s <= t,
                                "minutesUntil": max(0, Int(ceil(n.s.timeIntervalSince(t) / 60)))] as [String: Any]
        }
        // First free slot (30+ min) in working hours, from now on.
        var cursor = max(ws, t)
        if cursor < we {
            for b in merged(cursor, we) {
                if b.0.timeIntervalSince(cursor) >= 1800 { break }
                cursor = max(cursor, b.1)
            }
            let next = merged(cursor, we).first?.0 ?? we
            let m = Int(next.timeIntervalSince(cursor) / 60)
            if m >= 30 { out["firstFreeSlot"] = ["start": ISO.string(cursor), "end": ISO.string(next), "minutes": m] as [String: Any] }
        }
        return out
    }

    static func hebrewDate(_ d: Date) -> [String: String] {
        func fmt(_ locale: String, _ format: String?) -> String {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .hebrew)
            f.locale = Locale(identifier: locale)
            if let format { f.dateFormat = format } else { f.dateStyle = .long }
            return f.string(from: d)
        }
        return ["en": fmt("en_US", "d MMMM y"), "he": fmt("he_IL", nil)]
    }

    // MARK: helpers

    struct LocalError: Error { let message: String; init(_ m: String) { message = m } }

    private func persist(_ d: DB) -> (Int, Data)? {
        do { try save(d); return nil } catch { return fail(500, L("Couldn't save on this iPhone.")) }
    }

    private func ok(_ v: Any, _ status: Int = 200) -> (Int, Data) {
        (status, (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])) ?? Data("null".utf8))
    }

    private func fail(_ status: Int, _ message: String) -> (Int, Data) { ok(["error": message], status) }

    static func queryItems(_ query: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in query.split(separator: "&") {
            let p = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if p.count == 2 { out[p[0]] = p[1].removingPercentEncoding ?? p[1] }
        }
        return out
    }
}
