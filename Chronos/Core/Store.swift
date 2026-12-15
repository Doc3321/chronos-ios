import Foundation
import Observation
import SwiftUI
import WidgetKit

/// App state: session, calendars, cached event ranges, ghost (draft) events, pending proposals.
/// Everything goes through /ui-api; mutations update every cached range so all screens agree.
@MainActor
@Observable
final class Store {
    enum Phase: Equatable { case signedOut, signedIn }

    var phase: Phase = Store.initialPhase
    /// Where the data comes from (on this iPhone, sample data, or a server). nil = the welcome screen.
    private(set) var mode: AppMode? = Mode.current

    private static var initialPhase: Phase {
        if Config.demo && ProcessInfo.processInfo.environment["CHRONOS_RESET"] == "1" { LocalBackend.shared.eraseAll() }
        if Config.demo && ProcessInfo.processInfo.environment["CHRONOS_SEED_LOCAL"] == "1" { LocalBackend.shared.seedForScreenshots(DemoData.events) }
        // Builds before modes existed kept only a session: that is server mode.
        if Mode.current == nil && !Config.demo && SessionVault.shared.hasSession { Mode.current = .server }
        switch Mode.current {
        case .local, .sample: return .signedIn
        case .server: return Config.demo || SessionVault.shared.hasSession ? .signedIn : .signedOut
        case nil: return .signedOut
        }
    }

    /// Server-only screens (Inbox, Plan, insights, booking links, sync, connected apps) are hidden on this iPhone.
    var hasServerFeatures: Bool { mode != .local }
    var calendars: [CCalendar] = []
    var sync: SyncStatus?
    var pending: [CChangeSet] = []
    var recentApplied: [CChangeSet] = []
    var brief: Brief?
    var lastError: String?
    var lastOkAt: Date?
    /// A brief message at the bottom of the screen ("Moved 3 events · Undo").
    var toast: Toast?

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var undoChangeSetId: String?
    }

    private struct CachedRange { var from: Date; var to: Date; var events: [CEvent]; var ghosts: [CEvent]; var fetchedAt: Date }
    private var ranges: [String: CachedRange] = [:]
    /// Bumped on every cache change so views re-read `events(from:to:)`.
    private(set) var version = 0
    private var inflight: Set<String> = []

    let api = API.shared

    // MARK: session

    func signIn(username: String, password: String, remember: Bool) async throws {
        Mode.current = nil
        try await api.signIn(username: username, password: password, remember: remember)
        enter(.server)
        await refreshAll()
    }

    /// "Use on this iPhone" or "Explore with sample data": no account, nothing leaves the device.
    func start(_ m: AppMode) async {
        guard m != .server else { return }
        enter(m)
        await refreshAll()
    }

    private func enter(_ m: AppMode) {
        Mode.current = m
        mode = m
        ranges = [:]; version += 1
        phase = .signedIn
    }

    /// Back to the welcome screen. Server: signs out. On this iPhone: the calendar stays on the device.
    func signOut() async {
        if mode == .server { await api.signOut() }
        handleSignedOut()
    }

    /// "Delete all data on this iPhone": the local calendar, reminders, widget and settings of this app.
    func eraseLocalData() async {
        LocalBackend.shared.eraseAll()
        Reminders.clearAll()
        handleSignedOut()
    }

    func handleSignedOut() {
        if mode == .server { SessionVault.shared.clear() }
        Mode.current = nil
        mode = nil
        phase = .signedOut
        ranges = [:]; calendars = []; pending = []; recentApplied = []; brief = nil; sync = nil
        version += 1
        WidgetSnapshot.clear()
        WidgetCenter.shared.reloadAllTimelines()
        Reminders.clearAll()
    }

    // MARK: loading

    func refreshAll() async {
        guard phase == .signedIn else { return }
        async let meta: Void = loadMeta()
        async let p: Void = loadPending()
        async let b: Void = loadBrief()
        async let today: Void = ensure(from: Calendar.chronos.startOfDay(for: .now), to: Calendar.chronos.date(byAdding: .day, value: 8, to: Calendar.chronos.startOfDay(for: .now))!, force: true)
        _ = await (meta, p, b, today)
        let keys = Array(ranges.keys)
        for k in keys { if let r = ranges[k] { await ensure(from: r.from, to: r.to, force: true) } }
        afterRefresh()
    }

    func loadMeta() async {
        do { calendars = try await api.get("/ui-api/calendars", as: [CCalendar].self) } catch { note(error) }
        sync = try? await api.get("/ui-api/status", as: SyncStatus?.self)
    }

    func loadBrief() async {
        do { brief = try await api.get("/ui-api/brief", as: Brief.self) } catch { note(error) }
    }

    func loadPending() async {
        do {
            pending = try await api.get("/ui-api/changesets?status=DRAFT", as: [CChangeSet].self)
            let applied = try await api.get("/ui-api/changesets?status=APPLIED", as: [CChangeSet].self)
            recentApplied = applied.filter(\.canRevert)
        } catch { note(error) }
    }

    private func key(_ a: Date, _ b: Date) -> String { "\(Int(a.timeIntervalSince1970))|\(Int(b.timeIntervalSince1970))" }

    /// Loads [from, to) unless a fresh copy is cached (30 s).
    func ensure(from: Date, to: Date, force: Bool = false) async {
        guard phase == .signedIn else { return }
        let k = key(from, to)
        if inflight.contains(k) { return }
        if !force, let r = ranges[k], Date().timeIntervalSince(r.fetchedAt) < 30 { return }
        inflight.insert(k); defer { inflight.remove(k) }
        let q = "from=\(enc(ISO.string(from)))&to=\(enc(ISO.string(to)))"
        do {
            let evs = try await api.get("/ui-api/events?\(q)", as: [CEvent].self).filter { !$0.isCancelled }
            let ghosts = ((try? await api.get("/ui-api/changesets/overlay?\(q)", as: [CGhost].self)) ?? []).map(\.asEvent)
            ranges[k] = CachedRange(from: from, to: to, events: evs, ghosts: ghosts, fetchedAt: Date())
            if ranges.count > 24, let oldest = ranges.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key, oldest != k { ranges.removeValue(forKey: oldest) }
            lastOkAt = Date(); lastError = nil
            version += 1
        } catch { note(error) }
    }

    /// Events (and ghosts) overlapping [from, to), from any cached range.
    func events(from: Date, to: Date, ghosts: Bool = true) -> [CEvent] {
        _ = version
        var seen: [String: CEvent] = [:]
        for r in ranges.values {
            for e in r.events where e.overlaps(from, to) { seen[e.id] = e }
            if ghosts { for g in r.ghosts where g.overlaps(from, to) { seen[g.id] = g } }
        }
        return seen.values.sorted { ($0.allDay ? 0 : 1, $0.startDate, $0.title) < ($1.allDay ? 0 : 1, $1.startDate, $1.title) }
    }

    func isLoaded(from: Date, to: Date) -> Bool {
        _ = version
        return ranges.values.contains { $0.from <= from && $0.to >= to }
    }

    func find(_ id: String) -> CEvent? {
        for r in ranges.values { if let e = r.events.first(where: { $0.id == id }) { return e } }
        return nil
    }

    private func upsertLocal(_ e: CEvent) {
        for k in Array(ranges.keys) {
            guard var r = ranges[k] else { continue }
            r.events.removeAll { $0.id == e.id }
            if e.overlaps(r.from, r.to) { r.events.append(e) }
            ranges[k] = r
        }
        version += 1
    }

    private func removeLocal(_ id: String) {
        for k in Array(ranges.keys) {
            guard var r = ranges[k] else { continue }
            r.events.removeAll { $0.id == id }
            ranges[k] = r
        }
        version += 1
    }

    // MARK: event mutations

    func create(_ body: [String: Any]) async throws -> CEvent {
        let saved = try await api.call("POST", "/ui-api/events", body: body, as: CEvent.self)
        if body["rrule"] != nil { await reloadRanges() } else { upsertLocal(saved) }
        afterRefresh()
        return saved
    }

    func update(_ id: String, patch: [String: Any]) async throws -> CEvent {
        let saved = try await api.call("PATCH", "/ui-api/events/\(enc(id))", body: patch, as: CEvent.self)
        if saved.rrule != nil { await reloadRanges() } else { upsertLocal(saved) }
        afterRefresh()
        return saved
    }

    func delete(_ id: String) async throws {
        try await api.callVoid("DELETE", "/ui-api/events/\(enc(id))")
        removeLocal(id)
        // A deleted series takes its expanded occurrences with it.
        if ranges.values.contains(where: { $0.events.contains { $0.seriesId == id } }) { await reloadRanges() }
        afterRefresh()
    }

    func markBlockDone(_ id: String) async throws {
        try await api.callVoid("POST", "/ui-api/plan/blocks/\(enc(id))/done")
        await reloadRanges()
    }

    private func reloadRanges() async {
        for r in Array(ranges.values) { await ensure(from: r.from, to: r.to, force: true) }
    }

    // MARK: proposals

    func decide(_ cs: CChangeSet, _ action: String) async throws {
        var body: [String: Any] = [:]
        if action == "apply", let h = cs.hash { body["hash"] = h }
        try await api.callVoid("POST", "/ui-api/changesets/\(enc(cs.id))/\(action)", body: body)
        switch action {
        case "apply": toast = Toast(text: L("Applied"), undoChangeSetId: cs.id)
        case "revert": toast = Toast(text: L("Undone"))
        default: toast = Toast(text: L("Discarded"))
        }
        await loadPending()
        await reloadRanges()
        await loadBrief()
        afterRefresh()
    }

    func undo(_ id: String) async {
        do {
            try await api.callVoid("POST", "/ui-api/changesets/\(enc(id))/revert")
            toast = Toast(text: L("Undone"))
            await loadPending(); await reloadRanges(); afterRefresh()
        } catch { toast = Toast(text: error.localizedDescription) }
    }

    /// A reschedule intent from the parser → a DRAFT change-set with its preview.
    func propose(prompt: String, intent: JSONValue) async throws -> CChangeSet {
        let cs = try await api.call("POST", "/ui-api/changesets", body: ["prompt": String(prompt.prefix(300)), "intent": intent.any], as: CChangeSet.self)
        await loadPending()
        return cs
    }

    // MARK: side effects

    private func note(_ error: Error) {
        if let e = error as? APIError, e.isUnauthorized { return }
        lastError = error.localizedDescription
    }

    /// Widget snapshot + "starting soon" reminders from what is cached for the coming days.
    func afterRefresh() {
        let now = Date()
        let horizon = now.addingTimeInterval(48 * 3600)
        let upcoming = events(from: Calendar.chronos.startOfDay(for: now), to: horizon, ghosts: false)
            .filter { !$0.isTravel && $0.endDate > now }
        let items = upcoming.prefix(12).map {
            WidgetSnapshot.Item(id: $0.id, title: $0.title, start: $0.startDate, end: $0.endDate, allDay: $0.allDay, colorHex: paletteHex($0, calendars: calendars))
        }
        WidgetSnapshot(updatedAt: now, items: Array(items), pending: pending.count).save()
        WidgetCenter.shared.reloadAllTimelines()
        Reminders.schedule(upcoming.filter { !$0.allDay && $0.startDate > now })
    }
}

func enc(_ s: String) -> String {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "+&=?/#:")
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
}
