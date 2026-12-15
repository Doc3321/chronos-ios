import SwiftUI

/// One event: when, where, which calendar / app, the planner's reason; edit, delete, mark a block done.
struct EventDetailView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let event: CEvent
    @State private var editing: CEvent?
    @State private var confirmDelete = false
    @State private var confirmDeleteSeries = false
    @State private var busy = false
    @State private var error: String?

    private var current: CEvent { store.find(event.id) ?? event }

    var body: some View {
        let e = current
        let c = eventColors(e, calendars: store.calendars)
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(c.bar).frame(width: 4, height: 24)
                        Text(e.title.isEmpty ? L("(No title)") : e.title).font(.title2.weight(.semibold)).foregroundStyle(Theme.ink1)
                    }
                    Text(whenText(e)).font(.subheadline).foregroundStyle(Theme.ink2)
                    if e.isTentative { Label("Tentative", systemImage: "questionmark.circle").font(.footnote).foregroundStyle(Theme.warn) }
                    if e.isGhost { Label("Proposed change, not applied yet", systemImage: "sparkles").font(.footnote).foregroundStyle(Theme.accent) }
                }
                .padding(.vertical, 4)
                .listRowBackground(Theme.bg2)
            }

            Section {
                if let cal = store.calendars.first(where: { $0.id == e.calendarId }) {
                    row("calendar", L("Calendar"), cal.name)
                }
                row("app.badge", L("Source"), Sources.name(for: e.sourceKey))
                if let loc = e.location, !loc.isEmpty {
                    Button {
                        if let u = URL(string: "maps://?q=\(enc(loc))") { openURL(u) }
                    } label: { row("mappin.and.ellipse", L("Location"), loc) }
                }
                if e.rrule != nil || e.seriesId != nil { row("repeat", L("Repeats"), L("Recurring event")) }
                if let note = e.plannerNote, !note.isEmpty { row("sparkles", L("Why here"), note) }
                if e.isTravel { row("car", L("Travel"), e.travelLeg == "RETURN" ? L("Return trip") : L("Getting there")) }
            }
            .listRowBackground(Theme.bg2)

            if let notes = e.notes, !notes.isEmpty {
                Section("Notes") {
                    Text(notes).font(.body).foregroundStyle(Theme.ink1).textSelection(.enabled)
                }
                .listRowBackground(Theme.bg2)
            }

            if let error {
                Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) }.listRowBackground(Theme.bg2)
            }

            Section {
                if let s = e.sourceUrl, let u = URL(string: s), u.scheme == "https" {
                    Button { openURL(u) } label: {
                        Label(String(format: L("Open in %@"), Sources.name(for: e.sourceKey)), systemImage: "arrow.up.forward.app")
                    }
                }
                if e.isPlannerBlock && e.blockState == "scheduled" {
                    Button { Task { await markDone() } } label: { Label("Mark done", systemImage: "checkmark.circle") }
                        .disabled(busy)
                }
                if e.isEditable {
                    Button { editing = e } label: { Label("Edit", systemImage: "pencil") }
                        .accessibilityIdentifier("event.edit")
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                        .disabled(busy)
                } else if e.isOccurrence, !store.hasServerFeatures, let sid = e.seriesId {
                    // On this iPhone a repeating event is edited or deleted as a whole series.
                    Button { Task { await editSeries(sid) } } label: { Label("Edit the series", systemImage: "pencil") }
                        .disabled(busy)
                        .accessibilityIdentifier("event.editSeries")
                    Button(role: .destructive) { confirmDeleteSeries = true } label: { Label("Delete the series", systemImage: "trash") }
                        .disabled(busy)
                } else if e.isOccurrence {
                    Text("Recurring occurrences are read-only here. Edit the series in Google Calendar.")
                        .font(.footnote).foregroundStyle(Theme.ink3)
                } else if e.isGhost {
                    NavigationLink { InboxView() } label: { Label("Review the proposal", systemImage: "tray") }
                }
            }
            .listRowBackground(Theme.bg2)
        }
        .midnight()
        .navigationTitle("Event")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { ev in EventEditor(editing: ev) }
        .confirmationDialog("Delete this event?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        }
        .confirmationDialog("Delete every occurrence of this event?", isPresented: $confirmDeleteSeries, titleVisibility: .visible) {
            Button("Delete the series", role: .destructive) { Task { await deleteSeries() } }
        }
    }

    private func row(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.ink3).frame(width: 22)
            Text(label).foregroundStyle(Theme.ink3)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(Theme.ink1).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func whenText(_ e: CEvent) -> String {
        if e.allDay {
            let last = Calendar.current.date(byAdding: .day, value: -1, to: e.endDate) ?? e.startDate
            if Calendar.current.isDate(last, inSameDayAs: e.startDate) || last < e.startDate { return "\(Fmt.longDay(e.startDate)) · \(L("All day"))" }
            return "\(Fmt.day(e.startDate)) → \(Fmt.day(last))"
        }
        if Calendar.current.isDate(e.startDate, inSameDayAs: e.endDate) {
            return "\(Fmt.longDay(e.startDate)) · \(Fmt.range(e.startDate, e.endDate))"
        }
        return "\(Fmt.day(e.startDate)) \(Fmt.time(e.startDate)) → \(Fmt.day(e.endDate)) \(Fmt.time(e.endDate))"
    }

    private func delete() async {
        busy = true; defer { busy = false }
        do {
            try await store.delete(event.id)
            store.toast = .init(text: L("Event deleted"))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func editSeries(_ id: String) async {
        busy = true; defer { busy = false }
        do { editing = try await store.api.get("/ui-api/events/\(enc(id))", as: CEvent.self) } catch { self.error = error.localizedDescription }
    }

    private func deleteSeries() async {
        guard let sid = current.seriesId else { return }
        busy = true; defer { busy = false }
        do {
            try await store.delete(sid)
            store.toast = .init(text: L("Event deleted"))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    private func markDone() async {
        busy = true; defer { busy = false }
        do {
            try await store.markBlockDone(event.id)
            store.toast = .init(text: L("Marked done"))
        } catch { self.error = error.localizedDescription }
    }
}

enum Repeat: String, CaseIterable, Identifiable {
    case never, daily, weekdays, weekly, monthly, yearly
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .never: return "Never"
        case .daily: return "Every day"
        case .weekdays: return "Sunday to Thursday"
        case .weekly: return "Every week"
        case .monthly: return "Every month"
        case .yearly: return "Every year"
        }
    }
    var rrule: String? {
        switch self {
        case .never: return nil
        case .daily: return "RRULE:FREQ=DAILY"
        case .weekdays: return "RRULE:FREQ=WEEKLY;BYDAY=SU,MO,TU,WE,TH"
        case .weekly: return "RRULE:FREQ=WEEKLY"
        case .monthly: return "RRULE:FREQ=MONTHLY"
        case .yearly: return "RRULE:FREQ=YEARLY"
        }
    }
}

/// Create or edit an event (POST / PATCH /ui-api/events). Recurrence can be set on new events only,
/// like the web.
struct EventEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let editingId: String?
    @State private var title: String
    @State private var allDay: Bool
    @State private var start: Date
    @State private var end: Date
    @State private var calendarId: String
    @State private var location: String
    @State private var notes: String
    @State private var repeatRule: Repeat = .never
    @State private var presetRRule: String?
    @State private var busy = false
    @State private var error: String?

    init(draft: NewEventDraft) {
        editingId = nil
        _title = State(initialValue: draft.title)
        _allDay = State(initialValue: draft.allDay)
        _start = State(initialValue: draft.start)
        _end = State(initialValue: draft.allDay ? Calendar.current.date(byAdding: .day, value: -1, to: draft.end) ?? draft.start : draft.end)
        _calendarId = State(initialValue: "")
        _location = State(initialValue: draft.location)
        _notes = State(initialValue: "")
        _presetRRule = State(initialValue: draft.rrule)
    }

    init(editing e: CEvent) {
        editingId = e.id
        _title = State(initialValue: e.title)
        _allDay = State(initialValue: e.allDay)
        _start = State(initialValue: e.startDate)
        // All-day ends are exclusive on the server; the form shows the last day.
        _end = State(initialValue: e.allDay ? Calendar.current.date(byAdding: .day, value: -1, to: e.endDate) ?? e.startDate : e.endDate)
        _calendarId = State(initialValue: e.calendarId ?? "")
        _location = State(initialValue: e.location ?? "")
        _notes = State(initialValue: e.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title).font(.title3).accessibilityIdentifier("editor.title")
                    TextField("Location", text: $location)
                }
                .listRowBackground(Theme.bg2)
                Section {
                    Toggle("All day", isOn: $allDay)
                    DatePicker("Starts", selection: $start, displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                        .onChange(of: start) { old, new in
                            // Keep the duration when the start moves.
                            end = end.addingTimeInterval(new.timeIntervalSince(old))
                        }
                    DatePicker("Ends", selection: $end, in: (allDay ? Calendar.current.startOfDay(for: start) : start)..., displayedComponents: allDay ? [.date] : [.date, .hourAndMinute])
                    if editingId == nil {
                        if let presetRRule {
                            HStack { Text("Repeats"); Spacer(); Text(presetRRule.replacingOccurrences(of: "RRULE:", with: "")).font(.caption.monospaced()).foregroundStyle(Theme.ink3) }
                        } else {
                            Picker("Repeat", selection: $repeatRule) {
                                ForEach(Repeat.allCases) { r in Text(r.label).tag(r) }
                            }
                        }
                    }
                }
                .listRowBackground(Theme.bg2)
                if !store.calendars.isEmpty {
                    Section {
                        Picker("Calendar", selection: $calendarId) {
                            if editingId == nil { Text("Default").tag("") }
                            ForEach(store.calendars) { c in
                                HStack { Circle().fill(Color(hex: Theme.palette[Theme.paletteName(forHex: c.color)]?.bar ?? c.color)).frame(width: 10, height: 10); Text(c.name) }.tag(c.id)
                            }
                        }
                    }
                    .listRowBackground(Theme.bg2)
                }
                Section("Notes") {
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...8)
                }
                .listRowBackground(Theme.bg2)
                if let error {
                    Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) }.listRowBackground(Theme.bg2)
                }
            }
            .midnight()
            .navigationTitle(editingId == nil ? Text("New event") : Text("Edit event"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if busy { ProgressView() } else { Text("Save") } }
                        .disabled(busy || title.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("editor.save")
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() async {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { error = L("Title is required"); return }
        var body: [String: Any] = ["title": t, "allDay": allDay]
        if allDay {
            let last = max(Calendar.current.startOfDay(for: end), Calendar.current.startOfDay(for: start))
            body["start"] = ISO.allDayString(start)
            body["end"] = ISO.allDayString(Calendar.current.date(byAdding: .day, value: 1, to: last)!)
        } else {
            guard end > start else { error = L("The end must be after the start"); return }
            body["start"] = ISO.offsetString(start)
            body["end"] = ISO.offsetString(end)
        }
        body["location"] = location.trimmingCharacters(in: .whitespacesAndNewlines)
        body["description"] = notes
        if !calendarId.isEmpty { body["calendarId"] = calendarId }
        busy = true; error = nil
        defer { busy = false }
        do {
            if let id = editingId {
                _ = try await store.update(id, patch: body)
                store.toast = .init(text: L("Saved"))
            } else {
                body["timeZone"] = TimeZone.current.identifier
                if let r = presetRRule ?? repeatRule.rrule { body["rrule"] = r }
                if (body["location"] as? String)?.isEmpty == true { body.removeValue(forKey: "location") }
                if notes.isEmpty { body.removeValue(forKey: "description") }
                _ = try await store.create(body)
                store.toast = .init(text: L("Event added"))
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
