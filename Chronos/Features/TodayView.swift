import SwiftUI

/// Today: the brief (next up, free time, conflicts, at-risk work, pending proposals) and the agenda for
/// today and the next days.
struct TodayView: View {
    @Environment(Store.self) private var store
    @Binding var quickAdd: Bool
    private let days = 4

    var body: some View {
        let cal = Calendar.chronos
        let start = cal.startOfDay(for: .now)
        let end = cal.date(byAdding: .day, value: days, to: start)!
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                if let err = store.lastError, store.lastOkAt == nil {
                    ErrorBanner(message: err) { Task { await store.refreshAll() } }
                }
                if let b = store.brief { BriefCard(brief: b) }
                ForEach(0..<days, id: \.self) { i in
                    let day = cal.date(byAdding: .day, value: i, to: start)!
                    DaySection(day: day, events: store.events(from: day, to: cal.date(byAdding: .day, value: 1, to: day)!))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
        }
        .refreshable { await store.refreshAll() }
        .task { await store.ensure(from: start, to: end) }
        .midnight()
        .navigationTitle("Today")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { quickAdd = true } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("today.add")
                    .accessibilityLabel(Text("New event"))
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Fmt.longDay(.now)).font(.largeTitle.weight(.semibold)).foregroundStyle(Theme.ink1)
            if let h = store.brief?.observance?.hebrewDate {
                Text(Locale.current.language.languageCode?.identifier == "he" ? h.he : h.en)
                    .font(.subheadline).foregroundStyle(Theme.ink3)
            }
        }
        .padding(.top, 8)
    }
}

struct DaySection: View {
    @Environment(Store.self) private var store
    let day: Date
    let events: [CEvent]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline).foregroundStyle(Calendar.current.isDateInToday(day) ? Theme.accent : Theme.ink1)
                Spacer()
                Text(Fmt.day(day)).font(.caption).foregroundStyle(Theme.ink3)
            }
            if events.isEmpty {
                Text("Nothing scheduled").font(.subheadline).foregroundStyle(Theme.ink3).padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    ForEach(events) { e in
                        NavigationLink { EventDetailView(event: e) } label: { EventRow(event: e, day: day) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private var title: String {
        let c = Calendar.current
        if c.isDateInToday(day) { return L("Today") }
        if c.isDateInTomorrow(day) { return L("Tomorrow") }
        return day.formatted(.dateTime.weekday(.wide))
    }
}

/// One event in a list: colour bar, time, title, source badge, location; ghosts are dashed.
struct EventRow: View {
    @Environment(Store.self) private var store
    let event: CEvent
    var day: Date? = nil

    var body: some View {
        let c = eventColors(event, calendars: store.calendars)
        let now = Date()
        let live = !event.allDay && event.startDate <= now && event.endDate > now
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(c.bar).frame(width: 4)
                .opacity(event.isGhost ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if event.isGhost {
                        Text("Proposed").font(.caption2.weight(.bold)).foregroundStyle(Theme.accent)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.accentSoft, in: Capsule())
                    }
                    Text(event.title.isEmpty ? L("(No title)") : event.title)
                        .font(.body.weight(.medium)).foregroundStyle(Theme.ink1).lineLimit(2)
                    if Sources.showsBadge(event.sourceKey) { SourceBadge(key: event.sourceKey) }
                }
                HStack(spacing: 6) {
                    Text(timeText).monospacedDigit()
                    if let loc = event.location, !loc.isEmpty { Text("·"); Text(loc).lineLimit(1) }
                }
                .font(.footnote).foregroundStyle(Theme.ink3)
                if let note = event.plannerNote, !note.isEmpty {
                    Label(note, systemImage: "sparkles").font(.caption).foregroundStyle(Theme.ink3).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if live { Text("Now").font(.caption.weight(.bold)).foregroundStyle(Theme.accent) }
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .background(event.isGhost ? Color.clear : c.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if event.isGhost {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.bar.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .opacity(event.blockState == "done" || event.endDate < now ? 0.55 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var timeText: String {
        if event.allDay { return L("All day") }
        if let day, !Calendar.current.isDate(event.startDate, inSameDayAs: day) {
            return String(format: L("Until %@"), Fmt.time(event.endDate))
        }
        return Fmt.range(event.startDate, event.endDate)
    }
}

/// The daily brief (GET /ui-api/brief).
struct BriefCard: View {
    @Environment(Store.self) private var store
    let brief: Brief

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let n = brief.nextEvent {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(n.ongoing == true ? "Happening now" : "Next up").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                        Text(n.title).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink1).lineLimit(2)
                    }
                    Spacer()
                    if let m = n.minutesUntil, n.ongoing != true {
                        Text(String(format: L("in %@"), Fmt.duration(m))).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.ink2)
                    }
                }
            }
            HStack(spacing: 10) {
                stat(L("Free today"), Fmt.duration(brief.freeMinutesRemaining ?? brief.freeMinutes), Theme.success)
                stat(L("Busy"), Fmt.duration(brief.busyMinutes ?? 0), Theme.ink2)
                stat(L("Planned"), Fmt.duration(brief.plannedFlexibleMinutes ?? 0), Theme.accent)
            }
            if brief.overcommitted == true {
                Label(String(format: L("Overcommitted by %@"), Fmt.duration(brief.overcommitDelta ?? 0)), systemImage: "exclamationmark.circle.fill")
                    .font(.footnote).foregroundStyle(Theme.warn)
            }
            if let slot = brief.firstFreeSlot, let s = ISO.date(slot.start), let e = ISO.date(slot.end) {
                Label(String(format: L("First free slot %@ (%@)"), Fmt.range(s, e), Fmt.duration(slot.minutes)), systemImage: "clock")
                    .font(.footnote).foregroundStyle(Theme.ink2)
            }
            ForEach(Array((brief.conflicts ?? []).prefix(3).enumerated()), id: \.offset) { _, c in
                Label(c.message ?? String(format: L("%@ overlaps %@"), c.a.title, c.b.title), systemImage: c.kind == "travel" ? "car" : "rectangle.on.rectangle")
                    .font(.footnote).foregroundStyle(Theme.warn)
            }
            ForEach(brief.atRisk ?? [], id: \.id) { r in
                Label(r.message ?? r.title, systemImage: "hourglass").font(.footnote).foregroundStyle(Theme.danger)
            }
            if let o = brief.observance, let cl = o.candleLighting, let d = ISO.date(cl.at) {
                Label(String(format: L("Candle lighting %@"), Fmt.time(d)), systemImage: "flame").font(.footnote).foregroundStyle(Theme.ink2)
            }
            if let p = brief.pending, p.count > 0 {
                NavigationLink { InboxView() } label: {
                    HStack {
                        Label(String(format: L("%lld proposals waiting"), p.count), systemImage: "tray.full")
                        Spacer()
                        Image(systemName: "chevron.forward").font(.caption)
                    }
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                .accessibilityIdentifier("brief.pending")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(Theme.accent.opacity(0.05)), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityIdentifier("brief.card")
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(Theme.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.bg3.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
