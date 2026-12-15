import SwiftUI
import UIKit

struct MoreView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var confirmSignOut = false
    @State private var confirmErase = false

    var body: some View {
        List {
            Section {
                NavigationLink { BriefScreen() } label: { Label("Daily brief", systemImage: "text.badge.star") }
                    .accessibilityIdentifier("more.brief")
                if store.hasServerFeatures {
                    NavigationLink { InsightsView() } label: { Label("Insights", systemImage: "chart.bar.xaxis") }
                        .accessibilityIdentifier("more.insights")
                    NavigationLink { BookingLinksView() } label: { Label("Booking links", systemImage: "link") }
                        .accessibilityIdentifier("more.booking")
                }
            }
            .listRowBackground(Theme.bg2)
            Section {
                if store.hasServerFeatures {
                    NavigationLink { SourcesView() } label: { Label("Sources & sync", systemImage: "arrow.triangle.2.circlepath") }
                        .accessibilityIdentifier("more.sources")
                    NavigationLink { WebhooksView() } label: { Label("Connected apps", systemImage: "point.3.connected.trianglepath.dotted") }
                } else {
                    NavigationLink { SourcesView() } label: { Label("Calendars", systemImage: "calendar") }
                        .accessibilityIdentifier("more.sources")
                }
                NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
                    .accessibilityIdentifier("more.settings")
            }
            .listRowBackground(Theme.bg2)
            Section {
                Button { openURL(Links.privacy) } label: { Label("Privacy policy", systemImage: "hand.raised") }
                Button { openURL(Links.support) } label: { Label("Help & support", systemImage: "questionmark.circle") }
            }
            .listRowBackground(Theme.bg2)
            Section {
                switch store.mode {
                case .local:
                    Button { confirmSignOut = true } label: { Label("Switch to a server or sample data", systemImage: "arrow.left.arrow.right") }
                        .accessibilityIdentifier("more.signout")
                    Button(role: .destructive) { confirmErase = true } label: { Label("Delete all data on this iPhone", systemImage: "trash") }
                        .accessibilityIdentifier("more.erase")
                case .sample:
                    Button { Task { await store.signOut() } } label: { Label("Exit sample data", systemImage: "rectangle.portrait.and.arrow.right") }
                        .accessibilityIdentifier("more.signout")
                default:
                    Button(role: .destructive) { confirmSignOut = true } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
                        .accessibilityIdentifier("more.signout")
                }
            } footer: {
                if store.mode == .local {
                    Text("Your calendar is stored only on this iPhone. Deleting removes every event and calendar permanently.")
                } else if store.mode == .sample {
                    Text("Sample data is built into the app. Changes are not saved.")
                }
            }
            .listRowBackground(Theme.bg2)
        }
        .midnight()
        .navigationTitle("More")
        .confirmationDialog(Text(store.mode == .local ? LocalizedStringKey("Leave? Your calendar stays on this iPhone.") : LocalizedStringKey("Sign out of Chronos on this iPhone?")),
                            isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(store.mode == .local ? LocalizedStringKey("Leave") : LocalizedStringKey("Sign out"), role: .destructive) { Task { await store.signOut() } }
        }
        .confirmationDialog("Delete every event and calendar on this iPhone? This can't be undone.", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Delete all data", role: .destructive) { Task { await store.eraseLocalData() } }
                .accessibilityIdentifier("more.erase.confirm")
        }
    }
}

/// The whole brief for a chosen day.
struct BriefScreen: View {
    @Environment(Store.self) private var store
    @State private var day = Date()
    @State private var brief: Brief?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DatePicker("Day", selection: $day, displayedComponents: [.date]).foregroundStyle(Theme.ink2)
                if let error { ErrorBanner(message: error) }
                if let b = brief {
                    BriefCard(brief: b)
                    if let h = b.observance?.holidays, !h.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 6) {
                                SectionLabel(text: "Holidays")
                                ForEach(Array(h.enumerated()), id: \.offset) { _, x in
                                    Text(Locale.current.language.languageCode?.identifier == "he" ? x.title.he : x.title.en).foregroundStyle(Theme.ink1)
                                }
                            }
                        }
                    }
                    DaySection(day: day, events: store.events(from: Calendar.current.startOfDay(for: day), to: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: day))!))
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(16)
        }
        .midnight()
        .navigationTitle("Daily brief")
        .task(id: ISO.ymd(day)) {
            do {
                brief = try await store.api.get("/ui-api/brief?date=\(ISO.ymd(day))", as: Brief.self)
                error = nil
            } catch { self.error = error.localizedDescription }
            let s = Calendar.current.startOfDay(for: day)
            await store.ensure(from: s, to: Calendar.current.date(byAdding: .day, value: 1, to: s)!)
        }
    }
}

/// Google connection, last sync, and each calendar (with mirror-to-Google for Chronos calendars).
struct SourcesView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var error: String?

    var body: some View {
        List {
            if store.hasServerFeatures {
            Section {
                HStack(spacing: 12) {
                    SourceBadge(key: "google")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google Calendar").foregroundStyle(Theme.ink1)
                        if let s = store.sync {
                            Text(s.connected ? (s.accounts ?? []).map(\.email).joined(separator: ", ") : L("Not connected"))
                                .font(.caption).foregroundStyle(Theme.ink3)
                        } else {
                            Text("Status unknown").font(.caption).foregroundStyle(Theme.ink3)
                        }
                    }
                    Spacer()
                    Circle().fill(store.sync?.connected == true ? Theme.success : Theme.ink4).frame(width: 8, height: 8)
                }
                if let last = ISO.date(store.sync?.lastSyncedAt) {
                    LabeledContent("Last sync", value: Fmt.relative(last))
                }
                if store.sync?.connected != true {
                    Button { openURL(API.shared.url("/api/google/auth")) } label: { Label("Connect Google", systemImage: "link.badge.plus") }
                }
            } header: { SectionLabel(text: "Sync") } footer: {
                Text("Chronos keeps a two-way sync with Google: changes here go to Google within seconds, and Google changes come back.")
            }
            .listRowBackground(Theme.bg2)
            }

            Section {
                ForEach(store.calendars) { c in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Circle().fill(Color(hex: Theme.palette[Theme.paletteName(forHex: c.color)]?.bar ?? c.color)).frame(width: 10, height: 10)
                            Text(c.name).foregroundStyle(Theme.ink1)
                            if c.isDefault == true { Text("Default").font(.caption2).foregroundStyle(Theme.ink3) }
                            Spacer()
                            if c.googleLinked == true { SourceBadge(key: "google") }
                        }
                        if c.googleLinked != true && store.hasServerFeatures {
                            Picker("Mirror to Google", selection: Binding(get: { c.mirrorToGoogle ?? "off" }, set: { v in Task { await setMirror(c, v) } })) {
                                Text("Off").tag("off")
                                Text("Busy only").tag("busy")
                                Text("Full details").tag("full")
                            }
                            .font(.subheadline)
                        }
                    }
                }
            } header: { SectionLabel(text: "Calendars") }
            .listRowBackground(Theme.bg2)

            if let error { Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) }.listRowBackground(Theme.bg2) }
        }
        .midnight()
        .navigationTitle(store.hasServerFeatures ? LocalizedStringKey("Sources & sync") : LocalizedStringKey("Calendars"))
        .refreshable { await store.loadMeta() }
        .task { await store.loadMeta() }
    }

    private func setMirror(_ c: CCalendar, _ mode: String) async {
        do {
            _ = try await store.api.call("PATCH", "/ui-api/calendars/\(enc(c.id))", body: ["mirrorToGoogle": mode], as: CCalendar.self)
            await store.loadMeta()
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

/// Booking links: share, pause, create, delete.
struct BookingLinksView: View {
    @Environment(Store.self) private var store
    @State private var links: [BookingLink] = []
    @State private var error: String?
    @State private var creating = false
    @State private var loaded = false

    var body: some View {
        List {
            if loaded && links.isEmpty {
                EmptyState(icon: "link", title: "No booking links", detail: "Share a link and people pick a free slot that fits your rules.")
                    .listRowBackground(Color.clear)
            }
            ForEach(links) { l in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(l.title).font(.headline).foregroundStyle(l.active ? Theme.ink1 : Theme.ink3)
                        Spacer()
                        Toggle("Active", isOn: Binding(get: { l.active }, set: { v in Task { await patch(l, ["active": v]) } })).labelsHidden()
                    }
                    Text(String(format: L("%@ · next %lld days · %lld booked"), Fmt.duration(l.durationMin), l.windowDays ?? 14, l.bookings ?? 0))
                        .font(.caption).foregroundStyle(Theme.ink3)
                    HStack {
                        ShareLink(item: l.publicURL) { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(.glass)
                        Button { UIPasteboard.general.url = l.publicURL; store.toast = .init(text: L("Link copied")) } label: { Label("Copy", systemImage: "doc.on.doc") }
                            .buttonStyle(.glass)
                    }
                    .font(.subheadline)
                }
                .padding(.vertical, 4)
                .swipeActions {
                    Button(role: .destructive) { Task { await remove(l) } } label: { Label("Delete", systemImage: "trash") }
                }
            }
            .listRowBackground(Theme.bg2)
            if let error { Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) }.listRowBackground(Theme.bg2) }
        }
        .midnight()
        .navigationTitle("Booking links")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel(Text("New booking link")) } }
        .sheet(isPresented: $creating) { NewBookingLink { await load() } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do { links = try await store.api.get("/ui-api/booking-links", as: [BookingLink].self); error = nil } catch { self.error = error.localizedDescription }
        loaded = true
    }

    private func patch(_ l: BookingLink, _ body: [String: Any]) async {
        do { try await store.api.callVoid("PATCH", "/ui-api/booking-links/\(enc(l.id))", body: body); await load() } catch { self.error = error.localizedDescription }
    }

    private func remove(_ l: BookingLink) async {
        do { try await store.api.callVoid("DELETE", "/ui-api/booking-links/\(enc(l.id))"); await load() } catch { self.error = error.localizedDescription }
    }
}

struct NewBookingLink: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var onSaved: () async -> Void
    @State private var title = ""
    @State private var duration = 30
    @State private var windowDays = 14
    @State private var buffer = 10
    @State private var notice = 12
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title (e.g. Intro call)", text: $title)
                    Stepper(value: $duration, in: 5...480, step: 5) { LabeledContent("Length", value: Fmt.duration(duration)) }
                    Stepper(value: $windowDays, in: 1...90) { LabeledContent("Bookable ahead", value: String(format: L("%lld days"), windowDays)) }
                    Stepper(value: $buffer, in: 0...120, step: 5) { LabeledContent("Buffer before and after", value: Fmt.duration(buffer)) }
                    Stepper(value: $notice, in: 0...168) { LabeledContent("Minimum notice", value: String(format: L("%lld h"), notice)) }
                }
                .listRowBackground(Theme.bg2)
                if let error { Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) }.listRowBackground(Theme.bg2) }
            }
            .midnight()
            .navigationTitle("New booking link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { Task { await save() } }.disabled(busy || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() async {
        busy = true; defer { busy = false }
        do {
            try await store.api.callVoid("POST", "/ui-api/booking-links", body: [
                "title": title.trimmingCharacters(in: .whitespaces), "durationMin": duration, "windowDays": windowDays,
                "bufferBeforeMin": buffer, "bufferAfterMin": buffer, "minNoticeHours": notice,
            ])
            await onSaved()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// Apps that get Chronos webhooks: enable / disable each subscription.
struct WebhooksView: View {
    @Environment(Store.self) private var store
    @State private var subs: [WebhookSub] = []
    @State private var error: String?

    var body: some View {
        List {
            ForEach(subs) { s in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if let p = s.client?.project { SourceBadge(key: Sources.key(project: p, origin: nil)) }
                        Text(s.client?.name ?? s.client.map { Sources.name(for: Sources.key(project: $0.project, origin: nil)) } ?? L("App"))
                            .font(.headline).foregroundStyle(Theme.ink1)
                        Spacer()
                        Toggle("Active", isOn: Binding(get: { s.active }, set: { v in Task { await setActive(s, v) } })).labelsHidden()
                    }
                    Text(URL(string: s.url)?.host ?? s.url).font(.caption.monospaced()).foregroundStyle(Theme.ink3)
                    Text(s.events.joined(separator: ", ")).font(.caption).foregroundStyle(Theme.ink3).lineLimit(2)
                    if let f = s.failureCount, f > 0 {
                        Label(String(format: L("%lld failed deliveries"), f), systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warn)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Theme.bg2)
            if let error { Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) }.listRowBackground(Theme.bg2) }
        }
        .midnight()
        .navigationTitle("Connected apps")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do { subs = try await store.api.get("/ui-api/webhooks", as: [WebhookSub].self); error = nil } catch { self.error = error.localizedDescription }
    }

    private func setActive(_ s: WebhookSub, _ v: Bool) async {
        do { try await store.api.callVoid("PATCH", "/ui-api/webhooks/\(enc(s.id))", body: ["active": v]); await load() } catch { self.error = error.localizedDescription }
    }
}

/// Reminders, planner preferences (home + preference windows, as the web shows them), language, server.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var remindersOn = Reminders.enabled
    @State private var lead = Reminders.lead
    @State private var settings: OwnerSettings?
    @State private var home = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Toggle("Starting-soon reminders", isOn: $remindersOn)
                    .onChange(of: remindersOn) { _, on in
                        Reminders.enabled = on
                        Task {
                            if on { _ = await Reminders.requestPermission() }
                            store.afterRefresh()
                        }
                    }
                if remindersOn {
                    Picker("Remind me", selection: $lead) {
                        ForEach([5, 10, 15, 30, 60], id: \.self) { m in Text(String(format: L("%lld min before"), m)).tag(m) }
                    }
                    .onChange(of: lead) { _, v in Reminders.lead = v; store.afterRefresh() }
                }
            } header: { SectionLabel(text: "Notifications") }
            .listRowBackground(Theme.bg2)

            if store.hasServerFeatures {
            Section {
                TextField("Home location (for travel time)", text: $home)
                    .onSubmit { Task { await saveHome() } }
                if let windows = settings?.planner?.preferenceWindows, !windows.isEmpty {
                    ForEach(windows, id: \.name) { w in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(w.name.capitalized).foregroundStyle(Theme.ink1)
                            Text(w.ranges.map { "\($0.start)–\($0.end)" }.joined(separator: ", ") + (w.days.map { " · " + $0.joined(separator: " ") } ?? ""))
                                .font(.caption.monospacedDigit()).foregroundStyle(Theme.ink3)
                        }
                    }
                }
            } header: { SectionLabel(text: "Planner") } footer: {
                Text("Preference windows are edited on the web.")
            }
            .listRowBackground(Theme.bg2)
            }

            Section {
                Button { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } } label: {
                    LabeledContent("Language", value: Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "")
                }
                if let tz = settings?.timeZone { LabeledContent("Time zone", value: tz) }
                switch store.mode {
                case .local: LabeledContent("Data", value: L("On this iPhone"))
                case .sample: LabeledContent("Data", value: L("Sample data"))
                default: LabeledContent("Server", value: Config.baseURL.host ?? "")
                }
                LabeledContent("Version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
            } header: { SectionLabel(text: "App") }
            .listRowBackground(Theme.bg2)

            if let error { Section { Text(error).foregroundStyle(Theme.danger).font(.footnote) }.listRowBackground(Theme.bg2) }
        }
        .midnight()
        .navigationTitle("Settings")
        .task {
            do {
                settings = try await store.api.get("/ui-api/settings", as: OwnerSettings.self)
                home = settings?.homeLocation ?? ""
            } catch { self.error = error.localizedDescription }
        }
    }

    private func saveHome() async {
        let h = home.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await store.api.callVoid("PATCH", "/ui-api/settings", body: ["homeLocation": h.isEmpty ? (NSNull() as Any) : (h as Any)])
            store.toast = .init(text: L("Saved"))
        } catch { self.error = error.localizedDescription }
    }
}
