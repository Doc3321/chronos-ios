import Charts
import SwiftUI

/// Where the time went (planned vs done per app / calendar), the weekly trend, the week ahead, and the
/// Sunday review headlines.
struct InsightsView: View {
    @Environment(Store.self) private var store
    @State private var groupBy = "source"
    @State private var data: Insights?
    @State private var weekly: WeeklyReview?
    @State private var error: String?

    private let groupings: [(String, LocalizedStringKey)] = [("source", "App"), ("calendar", "Calendar"), ("project", "Project")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Group by", selection: $groupBy) {
                    ForEach(groupings.indices, id: \.self) { i in Text(groupings[i].1).tag(groupings[i].0) }
                }
                .pickerStyle(.segmented)

                if let error { ErrorBanner(message: error) { Task { await load() } } }

                if let w = weekly, !w.headlines.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionLabel(text: "Last week")
                            ForEach(w.headlines, id: \.self) { h in
                                Label(h, systemImage: "sparkle").font(.subheadline).foregroundStyle(Theme.ink1)
                            }
                        }
                    }
                }

                if let d = data {
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionLabel(text: "Past 7 days")
                            HStack(spacing: 18) {
                                metric(L("Planned"), d.totals.plannedMin, Theme.ink2)
                                metric(L("Done"), d.totals.doneMin, Theme.success)
                                metric(L("Skipped"), d.totals.skippedMin ?? 0, Theme.warn)
                            }
                            ForEach(d.groups) { g in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(groupBy == "source" ? Sources.name(for: g.key) : g.label).font(.subheadline).foregroundStyle(Theme.ink1)
                                        Spacer()
                                        Text("\(Fmt.duration(g.doneMin)) / \(Fmt.duration(g.plannedMin))").font(.caption.monospacedDigit()).foregroundStyle(Theme.ink3)
                                    }
                                    GeometryReader { geo in
                                        let frac = g.plannedMin > 0 ? min(1, Double(g.doneMin) / Double(g.plannedMin)) : 0
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Theme.bg4)
                                            Capsule().fill(Theme.accent).frame(width: geo.size.width * frac)
                                        }
                                    }
                                    .frame(height: 6)
                                }
                            }
                        }
                    }

                    if let weeks = d.trend?.weeks, !weeks.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionLabel(text: "Trend")
                                Chart {
                                    ForEach(weeks) { w in
                                        BarMark(x: .value("Week", w.weekStart), y: .value("Hours", Double(w.plannedMin) / 60))
                                            .foregroundStyle(Theme.bg4)
                                        BarMark(x: .value("Week", w.weekStart), y: .value("Hours", Double(w.doneMin) / 60))
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                                .chartXAxis(.hidden)
                                .frame(height: 140)
                                Text("Planned (grey) and done (orange) hours per week").font(.caption).foregroundStyle(Theme.ink3)
                            }
                        }
                    }

                    if let ahead = d.weekAhead {
                        Card {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionLabel(text: "Week ahead")
                                HStack(spacing: 18) {
                                    metric(L("Free"), ahead.freeMin, Theme.success)
                                    metric(L("Busy"), ahead.busyMin ?? 0, Theme.ink2)
                                    metric(L("Planned"), ahead.plannedFlexibleMin ?? 0, Theme.accent)
                                }
                                ForEach(ahead.days ?? []) { day in
                                    HStack {
                                        Text(dayLabel(day.date)).font(.subheadline).foregroundStyle(Theme.ink1)
                                        Spacer()
                                        if day.overcommitted == true { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.warn) }
                                        Text(String(format: L("%@ free"), Fmt.duration(day.freeMin))).font(.caption.monospacedDigit()).foregroundStyle(Theme.ink3)
                                    }
                                }
                            }
                        }
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(40)
                }
            }
            .padding(16)
            .padding(.bottom, 80)
        }
        .midnight()
        .navigationTitle("Insights")
        .task(id: groupBy) { await load() }
        .refreshable { await load() }
    }

    private func metric(_ label: String, _ minutes: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Fmt.duration(minutes)).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(Theme.ink3)
        }
    }

    private func dayLabel(_ ymd: String) -> String {
        let p = ymd.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return ymd }
        return Fmt.day(d)
    }

    private func load() async {
        let cal = Calendar.chronos
        let to = cal.startOfDay(for: Date())
        let from = cal.date(byAdding: .day, value: -7, to: to)!
        do {
            data = try await store.api.get("/ui-api/insights?from=\(enc(ISO.string(from)))&to=\(enc(ISO.string(to)))&groupBy=\(groupBy)", as: Insights.self)
            error = nil
        } catch { self.error = error.localizedDescription }
        weekly = try? await store.api.get("/ui-api/insights/weekly", as: WeeklyReview.self)
    }
}
