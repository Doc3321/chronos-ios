import SwiftUI

/// Natural-language quick add, Hebrew or English ("dentist tomorrow 10am", "פגישה עם דנה מחר ב-10",
/// "move my workouts to the morning"). The API's parser (/ui-api/parse) answers with an event draft or a
/// reschedule intent; a reschedule becomes a proposal the owner reviews before anything moves.
struct QuickAddView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var busy = false
    @State private var result: ServerParse?
    @State private var proposal: CChangeSet?
    @State private var editorDraft: NewEventDraft?
    @State private var message: String?
    @FocusState private var focused: Bool

    private var examples: [String] {
        let base = ["Dentist tomorrow 10:00", "פגישה עם דנה ביום שלישי ב-14:00", "Gym every Monday 7am"]
        // Rescheduling ("move my workouts…") needs a Chronos server; on this iPhone quick add creates events.
        return store.hasServerFeatures ? base + ["Move my workouts to the morning"] : base + ["Yoga every Sunday 8am for 45 min"]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                        TextField("Add or change anything…", text: $text, axis: .vertical)
                            .font(.title3)
                            .lineLimit(1...4)
                            .focused($focused)
                            .submitLabel(.go)
                            .onSubmit { Task { await parse() } }
                            .accessibilityIdentifier("quickadd.text")
                    }
                    .padding(16)
                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))

                    if busy { ProgressView().frame(maxWidth: .infinity) }
                    if let message { Text(message).font(.footnote).foregroundStyle(Theme.ink3) }

                    if let r = result { resultCard(r) }

                    if result == nil && !busy {
                        SectionLabel(text: "Try")
                        ForEach(examples, id: \.self) { ex in
                            Button { text = ex; Task { await parse() } } label: {
                                Text(ex).font(.subheadline).foregroundStyle(Theme.ink2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        Button { editorDraft = defaultDraft() } label: {
                            Label("Open the full editor", systemImage: "square.and.pencil").font(.subheadline)
                        }
                        .buttonStyle(.glass)
                        .padding(.top, 8)
                    }
                }
                .padding(16)
            }
            .midnight()
            .navigationTitle("Quick add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Go") { Task { await parse() } }
                        .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("quickadd.go")
                }
            }
            .onAppear { focused = true }
            .sheet(item: $editorDraft) { d in EventEditor(draft: d) }
            .navigationDestination(item: $proposal) { cs in ChangeSetReview(changeSet: cs, onDone: { dismiss() }) }
        }
    }

    @ViewBuilder
    private func resultCard(_ r: ServerParse) -> some View {
        if r.kind == "event", let s = ISO.date(r.start), let e = ISO.date(r.end) {
            let allDay = r.allDay ?? false
            let start = allDay ? (ISO.allDayLocal(r.start ?? "") ?? s) : s
            let end = allDay ? (ISO.allDayLocal(r.end ?? "") ?? e) : e
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "New event")
                    Text(r.title ?? "").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink1)
                    Label(allDay ? Fmt.longDay(start) : "\(Fmt.longDay(start)) · \(Fmt.range(start, end))", systemImage: "clock")
                        .font(.subheadline).foregroundStyle(Theme.ink2)
                    if let rr = r.rrule { Label(rr.replacingOccurrences(of: "RRULE:", with: ""), systemImage: "repeat").font(.caption.monospaced()).foregroundStyle(Theme.ink3) }
                    if let loc = r.location, !loc.isEmpty { Label(loc, systemImage: "mappin").font(.subheadline).foregroundStyle(Theme.ink2) }
                    if r.confidence < 0.6 { Text("Not sure I got this right. Check before adding.").font(.footnote).foregroundStyle(Theme.warn) }
                    HStack {
                        Button { Task { await add(r, start: start, end: end, allDay: allDay) } } label: { Text("Add").frame(maxWidth: .infinity) }
                            .buttonStyle(.glassProminent)
                            .accessibilityIdentifier("quickadd.add")
                        Button {
                            var d = NewEventDraft(start: start, end: allDay ? end : end, allDay: allDay)
                            d.title = r.title ?? ""
                            d.location = r.location ?? ""
                            d.rrule = r.rrule
                            editorDraft = d
                        } label: { Text("Edit").frame(maxWidth: .infinity) }
                            .buttonStyle(.glass)
                    }
                    .disabled(busy)
                }
            }
        } else if r.kind == "reschedule" {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "Change")
                    Text(r.summary ?? text).font(.headline).foregroundStyle(Theme.ink1)
                    if let intent = r.intent, !intent.isNull {
                        Button { Task { await propose(intent) } } label: { Text("Preview changes").frame(maxWidth: .infinity) }
                            .buttonStyle(.glassProminent)
                            .disabled(busy)
                    } else {
                        Text("I understood a change but not which events. Try naming them.").font(.footnote).foregroundStyle(Theme.ink3)
                    }
                }
            }
        }
    }

    private func defaultDraft() -> NewEventDraft {
        let cal = Calendar.current
        let next = cal.nextDate(after: Date(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date()
        return NewEventDraft(title: text, start: next, end: next.addingTimeInterval(3600), allDay: false)
    }

    private func parse() async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 500, !busy else { return }
        busy = true; message = nil; result = nil
        defer { busy = false }
        do {
            let r = try await store.api.call("POST", "/ui-api/parse", body: ["text": t, "mode": "auto", "now": ISO.string(Date()), "tz": TimeZone.current.identifier], as: ServerParse?.self)
            if let r { result = r } else { message = L("Couldn't read that. Open the full editor instead.") }
        } catch {
            message = error.localizedDescription
        }
    }

    private func add(_ r: ServerParse, start: Date, end: Date, allDay: Bool) async {
        busy = true; defer { busy = false }
        var body: [String: Any] = ["title": r.title ?? text, "allDay": allDay, "timeZone": TimeZone.current.identifier]
        body["start"] = allDay ? ISO.allDayString(start) : ISO.offsetString(start)
        body["end"] = allDay ? ISO.allDayString(end) : ISO.offsetString(end)
        if let rr = r.rrule { body["rrule"] = rr }
        if let loc = r.location, !loc.isEmpty { body["location"] = loc }
        do {
            _ = try await store.create(body)
            store.toast = .init(text: L("Event added"))
            dismiss()
        } catch { message = error.localizedDescription }
    }

    private func propose(_ intent: JSONValue) async {
        busy = true; defer { busy = false }
        do { proposal = try await store.propose(prompt: text, intent: intent) } catch { message = error.localizedDescription }
    }
}
