import Foundation

// Shapes returned by the Chronos web's /ui-api (the API's JSON, relayed). Dates stay ISO strings in the
// models and are parsed on use, so one odd field never fails a whole screen. Optional where the server may omit.

enum ISO {
    nonisolated(unsafe) private static let frac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()
    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        return frac.date(from: s) ?? plain.date(from: s)
    }
    /// UTC with milliseconds, like the web sends.
    static func string(_ d: Date) -> String { frac.string(from: d) }

    /// Local date-time with its offset ("2026-12-16T09:00:00+02:00"), as the web's toOffsetIso.
    static func offsetString(_ d: Date, tz: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return f.string(from: d)
    }

    /// All-day boundaries are stored as UTC midnight of the calendar date.
    static func allDayString(_ localDay: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: localDay)
        return String(format: "%04d-%02d-%02dT00:00:00.000Z", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    /// UTC-midnight all-day boundary → local midnight of the same calendar date.
    static func allDayLocal(_ s: String) -> Date? {
        guard let d = date(s) else { return nil }
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let c = utc.dateComponents([.year, .month, .day], from: d)
        return Calendar.current.date(from: c)
    }

    static func ymd(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }
}

/// Any JSON value (used for opaque fields the app passes back unchanged, e.g. a reschedule intent).
enum JSONValue: Codable, Hashable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    /// Foundation form for JSONSerialization bodies.
    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n
        case .string(let s): return s
        case .array(let a): return a.map(\.any)
        case .object(let o): return o.mapValues(\.any)
        }
    }

    var isNull: Bool { if case .null = self { return true }; return false }
}

struct CEvent: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var seriesId: String?
    var title: String
    var notes: String?
    var location: String?
    var start: String
    var end: String
    var allDay: Bool
    var timeZone: String?
    var rrule: String?
    var status: String?
    var transparent: Bool?
    var project: String?
    var origin: String?
    var calendarId: String?
    var kind: String?
    var parentEventId: String?
    var travelLeg: String?
    var ruleId: String?
    var workItemId: String?
    var blockState: String?
    var plannerNote: String?
    var sourceUrl: String?
    /// Set on ghost events (draft proposal items) the app draws from /changesets/overlay.
    var ghostChangeSetId: String?

    enum CodingKeys: String, CodingKey {
        case id, seriesId, title, location, start, end, allDay, timeZone, rrule, status, transparent, project, origin, calendarId
        case kind, parentEventId, travelLeg, ruleId, workItemId, blockState, plannerNote, sourceUrl, ghostChangeSetId
        case notes = "description"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        seriesId = try? c.decodeIfPresent(String.self, forKey: .seriesId)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        notes = try? c.decodeIfPresent(String.self, forKey: .notes)
        location = try? c.decodeIfPresent(String.self, forKey: .location)
        start = try c.decode(String.self, forKey: .start)
        end = try c.decode(String.self, forKey: .end)
        allDay = (try? c.decodeIfPresent(Bool.self, forKey: .allDay)) ?? false
        timeZone = try? c.decodeIfPresent(String.self, forKey: .timeZone)
        rrule = try? c.decodeIfPresent(String.self, forKey: .rrule)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        transparent = try? c.decodeIfPresent(Bool.self, forKey: .transparent)
        project = try? c.decodeIfPresent(String.self, forKey: .project)
        origin = try? c.decodeIfPresent(String.self, forKey: .origin)
        calendarId = try? c.decodeIfPresent(String.self, forKey: .calendarId)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        parentEventId = try? c.decodeIfPresent(String.self, forKey: .parentEventId)
        travelLeg = try? c.decodeIfPresent(String.self, forKey: .travelLeg)
        ruleId = try? c.decodeIfPresent(String.self, forKey: .ruleId)
        workItemId = try? c.decodeIfPresent(String.self, forKey: .workItemId)
        blockState = try? c.decodeIfPresent(String.self, forKey: .blockState)
        plannerNote = try? c.decodeIfPresent(String.self, forKey: .plannerNote)
        sourceUrl = try? c.decodeIfPresent(String.self, forKey: .sourceUrl)
        ghostChangeSetId = nil
    }

    init(id: String, title: String, start: Date, end: Date, allDay: Bool, calendarId: String?) {
        self.id = id
        self.title = title
        self.start = allDay ? ISO.allDayString(start) : ISO.string(start)
        self.end = allDay ? ISO.allDayString(end) : ISO.string(end)
        self.allDay = allDay
        self.calendarId = calendarId
        self.status = "CONFIRMED"
    }

    /// Local start (all-day: local midnight of the calendar date).
    var startDate: Date { (allDay ? ISO.allDayLocal(start) : ISO.date(start)) ?? .distantPast }
    /// Local end, exclusive.
    var endDate: Date { (allDay ? ISO.allDayLocal(end) : ISO.date(end)) ?? startDate }
    var isOccurrence: Bool { id.contains(":") }
    var isGhost: Bool { ghostChangeSetId != nil }
    var isTravel: Bool { kind == "TRAVEL" }
    var isPlannerBlock: Bool { ruleId != nil || workItemId != nil }
    var isCancelled: Bool { status == "CANCELLED" }
    var isTentative: Bool { status == "TENTATIVE" }
    /// Readable, editable here (expanded recurring occurrences and travel legs are not).
    var isEditable: Bool { !isOccurrence && !isGhost && !isTravel }
    var sourceKey: String { Sources.key(project: project, origin: origin) }

    func overlaps(_ from: Date, _ to: Date) -> Bool { startDate < to && endDate > from }
    func occurs(on day: Date, cal: Calendar = .current) -> Bool {
        let s = cal.startOfDay(for: day)
        guard let e = cal.date(byAdding: .day, value: 1, to: s) else { return false }
        return startDate < e && max(endDate, startDate.addingTimeInterval(1)) > s
    }
}

struct CCalendar: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var color: String
    var isDefault: Bool?
    var mirrorToGoogle: String?
    var googleLinked: Bool?
}

struct SyncStatus: Codable, Hashable, Sendable {
    struct Account: Codable, Hashable, Sendable { var email: String }
    var connected: Bool
    var accounts: [Account]?
    var lastSyncedAt: String?
}

/// Draft CREATE/UPDATE item of a pending proposal, drawn as a ghost event.
struct CGhost: Codable, Hashable, Sendable {
    var changeSetId: String
    var itemId: String
    var op: String
    var eventId: String?
    var title: String
    var start: String
    var end: String
    var allDay: Bool
    var calendarId: String?
    var changeSetTitle: String?

    var asEvent: CEvent {
        var e = CEvent(id: "ghost:\(itemId)", title: title, start: Date(), end: Date(), allDay: allDay, calendarId: calendarId)
        e.start = start
        e.end = end
        e.ghostChangeSetId = changeSetId
        return e
    }
}

// MARK: change-sets / proposals

struct CSpan: Codable, Hashable, Sendable {
    var start: String
    var end: String
    var allDay: Bool?
}

struct CMove: Codable, Hashable, Sendable {
    var kind: String
    var eventId: String?
    var title: String
    var source: String?
    var before: CSpan?
    var after: CSpan?
    var scope: String?
}

struct CBlocked: Codable, Hashable, Sendable {
    var eventId: String?
    var title: String
    var source: String?
    var start: String?
    var end: String?
    var code: String?
    var reason: String
}

struct CConflict: Codable, Hashable, Sendable {
    struct Other: Codable, Hashable, Sendable { var id: String?; var title: String; var start: String?; var end: String? }
    var eventId: String?
    var title: String
    var start: String?
    var end: String?
    var others: [Other]?

    enum CodingKeys: String, CodingKey { case eventId, title, start, end, others = "with" }
}

struct CPreview: Codable, Hashable, Sendable {
    var moves: [CMove]
    var blocked: [CBlocked]
    var conflicts: [CConflict]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        moves = (try? c.decodeIfPresent([CMove].self, forKey: .moves)) ?? []
        blocked = (try? c.decodeIfPresent([CBlocked].self, forKey: .blocked)) ?? []
        conflicts = (try? c.decodeIfPresent([CConflict].self, forKey: .conflicts)) ?? []
    }
}

struct CChangeSet: Codable, Identifiable, Hashable, Sendable {
    struct Source: Codable, Hashable, Sendable { var project: String; var name: String? }
    let id: String
    var status: String
    var origin: String?
    var title: String
    var summary: String?
    var prompt: String?
    var preview: CPreview?
    var hash: String?
    var expiresAt: String?
    var appliedAt: String?
    var revertibleUntil: String?
    var source: Source?
    var createdAt: String?

    var canRevert: Bool {
        guard status == "APPLIED", let until = ISO.date(revertibleUntil) else { return false }
        return until > Date()
    }
    var sourceName: String { source?.name ?? source.map { Sources.name(for: Sources.key(project: $0.project, origin: nil)) } ?? Sources.originName(origin) }
}

// MARK: brief

struct Brief: Codable, Hashable, Sendable {
    struct Counts: Codable, Hashable, Sendable { var events: Int; var timed: Int?; var allDay: Int?; var busy: Int? }
    struct Ref: Codable, Hashable, Sendable { var id: String?; var title: String }
    struct Conflict: Codable, Hashable, Sendable {
        var a: Ref; var b: Ref; var overlapMinutes: Int?; var kind: String?; var shortMinutes: Int?; var message: String?
    }
    struct AtRisk: Codable, Hashable, Sendable { var id: String; var title: String; var dueAt: String?; var shortfallMin: Int?; var source: String?; var message: String? }
    struct Pending: Codable, Hashable, Sendable {
        struct Item: Codable, Hashable, Sendable { var id: String; var title: String; var source: String? }
        var count: Int; var items: [Item]?
    }
    struct Bilingual: Codable, Hashable, Sendable { var en: String; var he: String }
    struct Holiday: Codable, Hashable, Sendable { var title: Bilingual; var yomtov: Bool? }
    struct At: Codable, Hashable, Sendable { var at: String; var local: String? }
    struct Observance: Codable, Hashable, Sendable {
        var hebrewDate: Bilingual?
        var holidays: [Holiday]?
        var candleLighting: At?
        var havdalah: At?
    }
    struct Next: Codable, Hashable, Sendable { var id: String; var title: String; var start: String; var end: String; var ongoing: Bool?; var minutesUntil: Int? }
    struct Slot: Codable, Hashable, Sendable { var start: String; var end: String; var minutes: Int }

    var date: String
    var counts: Counts?
    var workMinutes: Int?
    var freeMinutes: Int
    var freeMinutesRemaining: Int?
    var busyMinutes: Int?
    var plannedFlexibleMinutes: Int?
    var overcommitDelta: Int?
    var overcommitted: Bool?
    var conflicts: [Conflict]?
    var atRisk: [AtRisk]?
    var pending: Pending?
    var observance: Observance?
    var nextEvent: Next?
    var firstFreeSlot: Slot?
}

// MARK: planner

struct PlanView: Codable, Hashable, Sendable {
    struct Block: Codable, Hashable, Sendable, Identifiable {
        var id: String; var title: String; var start: String; var end: String
        var state: String?; var pinned: Bool?; var explanation: String?; var ruleId: String?; var workItemId: String?
    }
    struct Rule: Codable, Hashable, Sendable, Identifiable {
        var id: String; var externalId: String?; var title: String; var durationMin: Int?; var perWeek: Int?
        var placedThisWeek: Int?; var active: Bool?; var source: String?; var priority: Int?
    }
    struct WorkItem: Codable, Hashable, Sendable, Identifiable {
        var id: String; var externalId: String?; var title: String; var estimateMin: Int?; var remainingMin: Int?
        var paddedMin: Int?; var dueAt: String?; var hardDeadline: Bool?; var priority: Int?; var status: String?
        var atRisk: Bool?; var shortfallMin: Int?; var source: String?
    }
    struct Proposal: Codable, Hashable, Sendable, Identifiable {
        var id: String; var title: String; var summary: String?; var createdAt: String?; var expiresAt: String?
    }
    var week: String
    var from: String?
    var to: String?
    var timeZone: String?
    var blocks: [Block]
    var rules: [Rule]
    var workItems: [WorkItem]
    var proposals: [Proposal]
}

// MARK: insights

struct Insights: Codable, Hashable, Sendable {
    struct Totals: Codable, Hashable, Sendable { var plannedMin: Int; var doneMin: Int; var skippedMin: Int?; var pendingMin: Int?; var count: Int? }
    struct Group: Codable, Hashable, Sendable, Identifiable {
        var key: String; var label: String; var plannedMin: Int; var doneMin: Int; var skippedMin: Int?; var pendingMin: Int?; var count: Int?
        var id: String { key }
    }
    struct Week: Codable, Hashable, Sendable, Identifiable {
        var weekStart: String; var plannedMin: Int; var doneMin: Int; var skippedMin: Int?
        var id: String { weekStart }
    }
    struct Trend: Codable, Hashable, Sendable { var weeks: [Week]; var averagePlannedMin: Int?; var averageDoneMin: Int? }
    struct Day: Codable, Hashable, Sendable, Identifiable {
        var date: String; var freeMin: Int; var plannedMin: Int?; var busyMin: Int?; var overcommitted: Bool?
        var id: String { date }
    }
    struct Ahead: Codable, Hashable, Sendable { var freeMin: Int; var plannedFlexibleMin: Int?; var busyMin: Int?; var overcommitted: Bool?; var days: [Day]? }

    var from: String
    var to: String
    var totals: Totals
    var groups: [Group]
    var trend: Trend?
    var weekAhead: Ahead?
}

struct WeeklyReview: Codable, Hashable, Sendable {
    var weekStart: String
    var weekEnd: String?
    var headlines: [String]
    var totals: Insights.Totals?
}

// MARK: booking links, webhooks, settings

struct BookingLink: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var token: String
    var title: String
    var durationMin: Int
    var windowDays: Int?
    var bufferBeforeMin: Int?
    var bufferAfterMin: Int?
    var dailyCap: Int?
    var minNoticeHours: Int?
    var active: Bool
    var expiresAt: String?
    var calendarId: String?
    var createdAt: String?
    var bookings: Int?

    var publicURL: URL { API.shared.url("/book/\(token)") }
}

struct WebhookSub: Codable, Identifiable, Hashable, Sendable {
    struct Client: Codable, Hashable, Sendable { var project: String; var name: String? }
    let id: String
    var url: String
    var events: [String]
    var active: Bool
    var failureCount: Int?
    var client: Client?
}

struct OwnerSettings: Codable, Hashable, Sendable {
    struct Range: Codable, Hashable, Sendable { var start: String; var end: String }
    struct Window: Codable, Hashable, Sendable { var name: String; var days: [String]?; var ranges: [Range] }
    struct Planner: Codable, Hashable, Sendable { var preferenceWindows: [Window]?; var paddingPct: Int? }
    var timeZone: String?
    var homeLocation: String?
    var planner: Planner?
}

// MARK: natural-language parse

struct ServerParse: Codable, Hashable, Sendable {
    var kind: String
    var title: String?
    var start: String?
    var end: String?
    var allDay: Bool?
    var rrule: String?
    var location: String?
    var intent: JSONValue?
    var summary: String?
    var confidence: Double
    var source: String?
}

struct Empty: Codable, Sendable {}
