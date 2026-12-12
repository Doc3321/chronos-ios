import SwiftUI

/// The pending tray: proposals from apps, the planner and quick add wait here for approve / discard.
/// Recently applied ones can be undone while their undo window is open.
struct InboxView: View {
    @Environment(Store.self) private var store

    var body: some View {
        List {
            if store.pending.isEmpty {
                EmptyState(icon: "tray", title: "Nothing waiting", detail: "Proposals from your apps and the planner show up here before anything moves.")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(store.pending) { cs in
                        NavigationLink { ChangeSetReview(changeSet: cs) } label: { ChangeSetRow(cs: cs) }
                            .accessibilityIdentifier("inbox.item")
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { Task { try? await store.decide(cs, "discard") } } label: { Label("Discard", systemImage: "xmark") }
                            }
                            .swipeActions(edge: .leading) {
                                Button { Task { try? await store.decide(cs, "apply") } } label: { Label("Approve", systemImage: "checkmark") }.tint(Theme.success)
                            }
                    }
                } header: { SectionLabel(text: "Waiting for you") }
                .listRowBackground(Theme.bg2)
            }
            if !store.recentApplied.isEmpty {
                Section {
                    ForEach(store.recentApplied) { cs in
                        HStack {
                            ChangeSetRow(cs: cs)
                            Button("Undo") { Task { await store.undo(cs.id) } }
                                .buttonStyle(.glass)
                                .accessibilityIdentifier("inbox.undo")
                        }
                    }
                } header: { SectionLabel(text: "Recently applied") }
                .listRowBackground(Theme.bg2)
            }
        }
        .midnight()
        .navigationTitle("Inbox")
        .refreshable { await store.loadPending() }
        .task { await store.loadPending() }
    }
}

struct ChangeSetRow: View {
    let cs: CChangeSet
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let p = cs.source?.project { SourceBadge(key: Sources.key(project: p, origin: nil)) }
                Text(cs.sourceName).font(.caption.weight(.semibold)).foregroundStyle(Theme.ink3)
                Spacer()
                if let d = ISO.date(cs.createdAt) { Text(Fmt.relative(d)).font(.caption).foregroundStyle(Theme.ink4) }
            }
            Text(cs.title).font(.body.weight(.medium)).foregroundStyle(Theme.ink1).lineLimit(2)
            if let s = cs.summary, !s.isEmpty { Text(s).font(.footnote).foregroundStyle(Theme.ink3).lineLimit(2) }
            if let p = cs.preview {
                HStack(spacing: 10) {
                    if !p.moves.isEmpty { Label("\(p.moves.count)", systemImage: "arrow.left.arrow.right") }
                    if !p.conflicts.isEmpty { Label("\(p.conflicts.count)", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warn) }
                    if !p.blocked.isEmpty { Label("\(p.blocked.count)", systemImage: "lock").foregroundStyle(Theme.ink3) }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.ink2)
            }
        }
        .padding(.vertical, 4)
    }
}

/// One proposal: every move as before → after, what was blocked and why, conflicts it would create.
/// Approve sends the preview's hash, so a stale preview is refused by the server instead of applied.
struct ChangeSetReview: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let changeSet: CChangeSet
    var onDone: (() -> Void)? = nil
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let cs = changeSet
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(cs.title).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink1)
                    if let s = cs.summary, !s.isEmpty { Text(s).font(.subheadline).foregroundStyle(Theme.ink2) }
                    if let p = cs.prompt, !p.isEmpty { Text("“\(p)”").font(.footnote).italic().foregroundStyle(Theme.ink3) }
                    HStack(spacing: 6) {
                        Text(cs.sourceName)
                        if let exp = ISO.date(cs.expiresAt), cs.status == "DRAFT" { Text("·"); Text(String(format: L("expires %@"), Fmt.relative(exp))) }
                    }
                    .font(.caption).foregroundStyle(Theme.ink3)
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Theme.bg2)

            if let p = cs.preview {
                if !p.moves.isEmpty {
                    Section { ForEach(Array(p.moves.enumerated()), id: \.offset) { _, m in MoveRow(move: m) } } header: { SectionLabel(text: "Changes") }
                        .listRowBackground(Theme.bg2)
                }
                if !p.conflicts.isEmpty {
                    Section {
                        ForEach(Array(p.conflicts.enumerated()), id: \.offset) { _, c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink1)
                                Text(String(format: L("Would overlap %@"), (c.others ?? []).map(\.title).joined(separator: ", ")))
                                    .font(.footnote).foregroundStyle(Theme.warn)
                            }
                        }
                    } header: { SectionLabel(text: "Conflicts") }
                    .listRowBackground(Theme.bg2)
                }
                if !p.blocked.isEmpty {
                    Section {
                        ForEach(Array(p.blocked.enumerated()), id: \.offset) { _, b in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink1)
                                Text(b.reason).font(.footnote).foregroundStyle(Theme.ink3)
                            }
                        }
                    } header: { SectionLabel(text: "Can't move") }
                    .listRowBackground(Theme.bg2)
                }
            }

            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(Theme.danger) }.listRowBackground(Theme.bg2)
            }
        }
        .midnight()
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if cs.status == "DRAFT" {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        Button { Task { await act("discard") } } label: { Text("Discard").frame(maxWidth: .infinity) }
                            .buttonStyle(.glass)
                            .accessibilityIdentifier("review.discard")
                        Button { Task { await act("apply") } } label: {
                            HStack {
                                if busy { ProgressView() }
                                Text("Approve")
                            }.frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("review.approve")
                    }
                    .controlSize(.large)
                    .disabled(busy)
                }
                .padding(.horizontal, 16).padding(.bottom, 8)
            } else if cs.canRevert {
                Button { Task { await act("revert") } } label: { Text("Undo").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass).controlSize(.large)
                    .padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
    }

    private func act(_ action: String) async {
        busy = true; error = nil
        defer { busy = false }
        do {
            try await store.decide(changeSet, action)
            if let onDone { onDone() } else { dismiss() }
        } catch let e as APIError where e.status == 409 {
            error = L("This proposal is out of date: the calendar changed since it was made. Discard it and ask again.")
            await store.loadPending()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct MoveRow: View {
    let move: CMove
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(move.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink1)
            }
            HStack(spacing: 6) {
                if let b = move.before { Text(span(b)).strikethrough(move.kind != "create").foregroundStyle(Theme.ink3) }
                if move.before != nil && move.after != nil { Image(systemName: "arrow.forward").foregroundStyle(Theme.ink3).flipsForRightToLeftLayoutDirection(true) }
                if let a = move.after { Text(span(a)).foregroundStyle(Theme.ink1) }
            }
            .font(.footnote.monospacedDigit())
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch move.kind {
        case "cancel": return "xmark.circle"
        case "create": return "plus.circle"
        default: return "arrow.left.arrow.right.circle"
        }
    }
    private var tint: Color {
        switch move.kind {
        case "cancel": return Theme.danger
        case "create": return Theme.success
        default: return Theme.accent
        }
    }
    private func span(_ s: CSpan) -> String {
        if s.allDay == true, let d = ISO.allDayLocal(s.start) { return Fmt.day(d) }
        guard let a = ISO.date(s.start), let b = ISO.date(s.end) else { return "" }
        return "\(Fmt.day(a)) \(Fmt.range(a, b))"
    }
}
