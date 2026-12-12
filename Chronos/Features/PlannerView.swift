import SwiftUI

/// The planner's week (GET /ui-api/plan): blocks it placed and why, flexible rules (workouts, habits) with
/// how many sessions fit, work items with what is left and what is at risk. "Re-plan now" asks for a new
/// proposal; nothing moves until it is approved in the Inbox.
struct PlannerView: View {
    @Environment(Store.self) private var store
    @State private var weekOffset = 0
    @State private var plan: PlanView?
    @State private var error: String?
    @State private var busy = false

    private var weekDate: Date { Calendar.chronos.date(byAdding: .weekOfYear, value: weekOffset, to: Date()) ?? Date() }

    var body: some View {
        List {
            Section {
                HStack {
                    Button { weekOffset -= 1 } label: { Image(systemName: "chevron.backward") }.buttonStyle(.glass)
                    Spacer()
                    VStack(spacing: 2) {
                        Text(weekOffset == 0 ? L("This week") : weekLabel).font(.headline).foregroundStyle(Theme.ink1)
                        if weekOffset != 0 { Button("Back to this week") { weekOffset = 0 }.font(.caption) }
                    }
                    Spacer()
                    Button { weekOffset += 1 } label: { Image(systemName: "chevron.forward") }.buttonStyle(.glass)
                }
            }
            .listRowBackground(Color.clear)

            if let error { Section { ErrorBanner(message: error) { Task { await load() } } }.listRowBackground(Color.clear) }

            if let p = plan {
                if !p.proposals.isEmpty {
                    Section {
                        ForEach(p.proposals) { pr in
                            NavigationLink {
                                if let cs = store.pending.first(where: { $0.id == pr.id }) { ChangeSetReview(changeSet: cs) } else { InboxView() }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pr.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink1)
                                    if let s = pr.summary { Text(s).font(.footnote).foregroundStyle(Theme.ink3).lineLimit(2) }
                                }
                            }
                        }
                    } header: { SectionLabel(text: "Planner proposals") }
                    .listRowBackground(Theme.bg2)
                }

                let atRisk = p.workItems.filter { $0.atRisk == true }
                if !atRisk.isEmpty {
                    Section {
                        ForEach(atRisk) { w in
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.title).foregroundStyle(Theme.ink1)
                                    Text(String(format: L("%@ short before the deadline"), Fmt.duration(w.shortfallMin ?? 0))).font(.footnote).foregroundStyle(Theme.danger)
                                }
                            } icon: { Image(systemName: "hourglass").foregroundStyle(Theme.danger) }
                        }
                    } header: { SectionLabel(text: "At risk") }
                    .listRowBackground(Theme.bg2)
                }

                Section {
                    if p.blocks.isEmpty {
                        Text("No planner blocks this week").foregroundStyle(Theme.ink3)
                    }
                    ForEach(p.blocks) { b in BlockRow(block: b, onDone: { await done(b) }) }
                } header: { SectionLabel(text: "Blocks") }
                .listRowBackground(Theme.bg2)

                if !p.rules.isEmpty {
                    Section {
                        ForEach(p.rules) { r in
                            HStack {
                                if let s = r.source { SourceBadge(key: Sources.key(project: s, origin: nil)) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.title).foregroundStyle(r.active == false ? Theme.ink3 : Theme.ink1)
                                    Text(String(format: L("%@ · %lld per week"), Fmt.duration(r.durationMin ?? 0), r.perWeek ?? 0)).font(.caption).foregroundStyle(Theme.ink3)
                                }
                                Spacer()
                                let placed = r.placedThisWeek ?? 0, want = r.perWeek ?? 0
                                Text("\(placed)/\(want)").font(.subheadline.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(placed >= want ? Theme.success : Theme.warn)
                            }
                        }
                    } header: { SectionLabel(text: "Flexible rules") }
                    .listRowBackground(Theme.bg2)
                }

                if !p.workItems.isEmpty {
                    Section {
                        ForEach(p.workItems) { w in
                            HStack {
                                if let s = w.source { SourceBadge(key: Sources.key(project: s, origin: nil)) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.title).foregroundStyle(Theme.ink1)
                                    HStack(spacing: 4) {
                                        Text(String(format: L("%@ left"), Fmt.duration(w.remainingMin ?? 0)))
                                        if let due = ISO.date(w.dueAt) {
                                            Text("·")
                                            Text(String(format: L("due %@"), Fmt.day(due)))
                                            if w.hardDeadline == true { Image(systemName: "exclamationmark").foregroundStyle(Theme.warn) }
                                        }
                                    }
                                    .font(.caption).foregroundStyle(Theme.ink3)
                                }
                                Spacer()
                                if let est = w.estimateMin, est > 0 {
                                    let doneFrac = 1 - Double(w.remainingMin ?? est) / Double(est)
                                    Gauge(value: max(0, min(1, doneFrac))) { EmptyView() }
                                        .gaugeStyle(.accessoryCircularCapacity).tint(Theme.accent).scaleEffect(0.6).frame(width: 34, height: 34)
                                }
                            }
                        }
                    } header: { SectionLabel(text: "Work items") }
                    .listRowBackground(Theme.bg2)
                }
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .midnight()
        .navigationTitle("Plan")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await replan() } } label: {
                    if busy { ProgressView() } else { Label("Re-plan now", systemImage: "arrow.triangle.2.circlepath") }
                }
                .disabled(busy)
                .accessibilityIdentifier("plan.run")
            }
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink { InsightsView() } label: { Image(systemName: "chart.bar.xaxis") }
                    .accessibilityLabel(Text("Insights"))
                    .accessibilityIdentifier("plan.insights")
            }
        }
        .task(id: weekOffset) { await load() }
        .refreshable { await load() }
    }

    private var weekLabel: String {
        let s = Calendar.chronos.dateInterval(of: .weekOfYear, for: weekDate)?.start ?? weekDate
        return String(format: L("Week of %@"), Fmt.day(s))
    }

    private func load() async {
        do {
            plan = try await store.api.get("/ui-api/plan?week=\(ISO.ymd(weekDate))", as: PlanView.self)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func replan() async {
        busy = true; defer { busy = false }
        do {
            try await store.api.callVoid("POST", "/ui-api/plan/run")
            await store.loadPending()
            store.toast = .init(text: store.pending.isEmpty ? L("The plan is already up to date") : L("New proposal in the Inbox"))
            await load()
        } catch { self.error = error.localizedDescription }
    }

    private func done(_ b: PlanView.Block) async {
        do {
            try await store.markBlockDone(b.id)
            store.toast = .init(text: L("Marked done"))
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

struct BlockRow: View {
    let block: PlanView.Block
    var onDone: () async -> Void
    @State private var busy = false

    var body: some View {
        let s = ISO.date(block.start) ?? Date(), e = ISO.date(block.end) ?? Date()
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: stateIcon).foregroundStyle(stateColor).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(block.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink1)
                    if block.pinned == true { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(Theme.ink3) }
                }
                Text("\(Fmt.day(s)) · \(Fmt.range(s, e))").font(.caption.monospacedDigit()).foregroundStyle(Theme.ink3)
                if let x = block.explanation, !x.isEmpty { Text(x).font(.caption).foregroundStyle(Theme.ink2) }
            }
            Spacer()
            if block.state == "scheduled" && e < Date().addingTimeInterval(86_400) {
                Button {
                    Task { busy = true; await onDone(); busy = false }
                } label: { Image(systemName: "checkmark") }
                .buttonStyle(.glass)
                .disabled(busy)
                .accessibilityLabel(Text("Mark done"))
            }
        }
        .opacity(block.state == "skipped" || block.state == "removed" ? 0.5 : 1)
    }

    private var stateIcon: String {
        switch block.state {
        case "done": return "checkmark.circle.fill"
        case "skipped", "removed": return "minus.circle"
        default: return "circle.dashed"
        }
    }
    private var stateColor: Color {
        switch block.state {
        case "done": return Theme.success
        case "skipped", "removed": return Theme.ink3
        default: return Theme.accent
        }
    }
}
