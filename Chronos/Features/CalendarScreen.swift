import SwiftUI

enum CalMode: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        }
    }
}

/// Day / week / month views with ghost events for pending proposals.
struct CalendarScreen: View {
    @Environment(Store.self) private var store
    @Binding var quickAdd: Bool
    @AppStorage("calendar.mode") private var modeRaw = CalMode.week.rawValue
    @State private var anchor = Date()
    @State private var newEvent: NewEventDraft?

    private var mode: CalMode { CalMode(rawValue: modeRaw) ?? .week }
    private var cal: Calendar { .chronos }

    private var range: (Date, Date) {
        switch mode {
        case .day:
            let s = cal.startOfDay(for: anchor)
            return (s, cal.date(byAdding: .day, value: 1, to: s)!)
        case .week:
            let s = cal.dateInterval(of: .weekOfYear, for: anchor)?.start ?? cal.startOfDay(for: anchor)
            return (s, cal.date(byAdding: .day, value: 7, to: s)!)
        case .month:
            let m = cal.dateInterval(of: .month, for: anchor)?.start ?? cal.startOfDay(for: anchor)
            let gridStart = cal.dateInterval(of: .weekOfYear, for: m)?.start ?? m
            return (gridStart, cal.date(byAdding: .day, value: 42, to: gridStart)!)
        }
    }

    var body: some View {
        let r = range
        let from = r.0, to = r.1
        VStack(spacing: 0) {
            Picker("View", selection: $modeRaw) {
                ForEach(CalMode.allCases) { m in Text(m.label).tag(m.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .accessibilityIdentifier("calendar.mode")

            switch mode {
            case .day:
                TimeGrid(days: [from], hourHeight: 60, onTapSlot: create)
            case .week:
                TimeGrid(days: (0..<7).map { cal.date(byAdding: .day, value: $0, to: from)! }, hourHeight: 46, onTapSlot: create)
            case .month:
                MonthGrid(anchor: anchor, gridStart: from) { day in anchor = day; modeRaw = CalMode.day.rawValue }
            }
        }
        .midnight()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button { step(-1) } label: { Image(systemName: "chevron.backward") }.accessibilityLabel(Text("Previous"))
                Button { step(1) } label: { Image(systemName: "chevron.forward") }.accessibilityLabel(Text("Next"))
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Today") { anchor = Date() }
                Button { quickAdd = true } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("calendar.add")
                    .accessibilityLabel(Text("New event"))
            }
        }
        .task(id: "\(from.timeIntervalSince1970)") { await store.ensure(from: from, to: to) }
        .refreshable { await store.ensure(from: from, to: to, force: true) }
        .gesture(DragGesture(minimumDistance: 40).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) * 2 else { return }
            let rtl = Locale.current.language.characterDirection == .rightToLeft
            step((v.translation.width < 0) != rtl ? 1 : -1)
        })
        .sheet(item: $newEvent) { d in EventEditor(draft: d) }
    }

    private var title: String {
        switch mode {
        case .day: return Fmt.longDay(anchor)
        case .week, .month: return anchor.formatted(.dateTime.month(.abbreviated).year())
        }
    }

    private func step(_ n: Int) {
        let comp: Calendar.Component = mode == .day ? .day : mode == .week ? .weekOfYear : .month
        withAnimation(.snappy) { anchor = cal.date(byAdding: comp, value: n, to: anchor) ?? anchor }
    }

    private func create(_ start: Date) {
        newEvent = NewEventDraft(start: start, end: start.addingTimeInterval(3600), allDay: false)
    }
}

// MARK: time grid

/// Hour grid for one or more days; events are laid out in side-by-side columns when they overlap.
struct TimeGrid: View {
    @Environment(Store.self) private var store
    let days: [Date]
    let hourHeight: CGFloat
    var onTapSlot: (Date) -> Void

    private let gutter: CGFloat = 44

    var body: some View {
        let cal = Calendar.chronos
        let from = days.first!
        let to = cal.date(byAdding: .day, value: 1, to: days.last!)!
        let all = store.events(from: from, to: to)
        let allDay = all.filter { $0.allDay || $0.endDate.timeIntervalSince($0.startDate) >= 86_400 }
        let timed = all.filter { !($0.allDay || $0.endDate.timeIntervalSince($0.startDate) >= 86_400) }

        VStack(spacing: 0) {
            if days.count > 1 { dayHeader }
            if !allDay.isEmpty { allDayStrip(allDay) }
            Divider().overlay(Theme.line)
            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: hourHeight * 7)
                            Color.clear.frame(height: 1).id("seven")
                            Spacer(minLength: 0)
                        }
                        hourLines
                        HStack(spacing: 0) {
                            Color.clear.frame(width: gutter)
                            ForEach(days, id: \.self) { day in
                                dayColumn(day, events: timed.filter { $0.occurs(on: day) })
                            }
                        }
                        nowLine
                    }
                    .frame(height: hourHeight * 24)
                }
                .onAppear { proxy.scrollTo("seven", anchor: .top) }
            }
        }
    }

    private var dayHeader: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter)
            ForEach(days, id: \.self) { d in
                let today = Calendar.current.isDateInToday(d)
                VStack(spacing: 2) {
                    Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(Theme.ink3)
                    Text(d.formatted(.dateTime.day())).font(.subheadline.weight(today ? .bold : .regular).monospacedDigit())
                        .foregroundStyle(today ? Theme.bg0 : Theme.ink1)
                        .frame(width: 28, height: 28)
                        .background(today ? Theme.accent : .clear, in: Circle())
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func allDayStrip(_ events: [CEvent]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(events) { e in
                    let c = eventColors(e, calendars: store.calendars)
                    NavigationLink { EventDetailView(event: e) } label: {
                        Text(e.title).font(.caption.weight(.medium)).foregroundStyle(c.text).lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(c.fill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, gutter).padding(.vertical, 4)
        }
    }

    private var hourLines: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { h in
                HStack(alignment: .top, spacing: 4) {
                    Text(hourLabel(h)).font(.caption2.monospacedDigit()).foregroundStyle(Theme.ink4)
                        .frame(width: gutter - 6, alignment: .trailing)
                        .offset(y: -6)
                        .opacity(h == 0 ? 0 : 1)
                    Rectangle().fill(Theme.line).frame(height: 1)
                }
                .frame(height: hourHeight, alignment: .top)
            }
        }
    }

    private func hourLabel(_ h: Int) -> String {
        let d = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!
        return d.formatted(.dateTime.hour())
    }

    @ViewBuilder private var nowLine: some View {
        if let i = days.firstIndex(where: { Calendar.current.isDateInToday($0) }) {
            GeometryReader { g in
                let colW = (g.size.width - gutter) / CGFloat(days.count)
                let y = minutesIntoDay(Date()) / 60 * hourHeight
                Rectangle().fill(Theme.accent).frame(width: colW, height: 2)
                    .overlay(alignment: .leading) { Circle().fill(Theme.accent).frame(width: 8, height: 8).offset(x: -4) }
                    .offset(x: gutter + colW * CGFloat(i), y: y - 1)
            }
            .allowsHitTesting(false)
        }
    }

    private func minutesIntoDay(_ d: Date) -> CGFloat {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return CGFloat((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    private func dayColumn(_ day: Date, events: [CEvent]) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let laid = layout(events, dayStart: dayStart)
        return GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Calendar.current.isDateInToday(day) ? Theme.accent.opacity(0.035) : .clear)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { p in
                        let minutes = Int(p.y / hourHeight * 60) / 30 * 30
                        if let d = Calendar.current.date(byAdding: .minute, value: minutes, to: dayStart) { onTapSlot(d) }
                    }
                ForEach(laid, id: \.event.id) { item in
                    let w = g.size.width / CGFloat(item.columns)
                    NavigationLink { EventDetailView(event: item.event) } label: {
                        GridEventView(event: item.event, compact: days.count > 1)
                    }
                    .buttonStyle(.plain)
                    .frame(width: max(w - 2, 10), height: max(item.height, 18))
                    .offset(x: w * CGFloat(item.column) + 1, y: item.top)
                }
            }
        }
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
    }

    struct Placed { var event: CEvent; var top: CGFloat; var height: CGFloat; var column: Int; var columns: Int }

    /// Greedy column assignment per overlapping cluster (like the web's lib/layout.ts).
    private func layout(_ events: [CEvent], dayStart: Date) -> [Placed] {
        let dayEnd = dayStart.addingTimeInterval(86_400)
        let sorted = events.sorted { ($0.startDate, $1.endDate) < ($1.startDate, $0.endDate) }
        var out: [Placed] = []
        var cluster: [(CEvent, Int)] = []
        var colEnds: [Date] = []
        var clusterEnd = Date.distantPast

        func flush() {
            let n = max(colEnds.count, 1)
            for (e, col) in cluster {
                let s = max(e.startDate, dayStart), en = min(e.endDate, dayEnd)
                let top = CGFloat(s.timeIntervalSince(dayStart) / 3600) * hourHeight
                let h = CGFloat(en.timeIntervalSince(s) / 3600) * hourHeight
                out.append(Placed(event: e, top: top, height: h, column: col, columns: n))
            }
            cluster = []; colEnds = []
        }

        for e in sorted {
            if e.startDate >= clusterEnd && !cluster.isEmpty { flush() }
            if let col = colEnds.firstIndex(where: { $0 <= e.startDate }) {
                colEnds[col] = e.endDate
                cluster.append((e, col))
            } else {
                colEnds.append(e.endDate)
                cluster.append((e, colEnds.count - 1))
            }
            clusterEnd = max(clusterEnd, e.endDate)
        }
        flush()
        return out
    }
}

struct GridEventView: View {
    @Environment(Store.self) private var store
    let event: CEvent
    var compact: Bool

    var body: some View {
        let c = eventColors(event, calendars: store.calendars)
        VStack(alignment: .leading, spacing: 1) {
            Text(event.title.isEmpty ? L("(No title)") : event.title)
                .font(compact ? .caption2.weight(.semibold) : .caption.weight(.semibold))
                .foregroundStyle(c.text)
                .lineLimit(compact ? 3 : 2)
            if !compact {
                Text(Fmt.range(event.startDate, event.endDate)).font(.caption2.monospacedDigit()).foregroundStyle(c.text.opacity(0.7))
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(event.isGhost ? Color.clear : c.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(alignment: .leading) {
            if !event.isGhost { Rectangle().fill(c.bar).frame(width: 3).clipShape(RoundedRectangle(cornerRadius: 1.5)) }
        }
        .overlay {
            if event.isGhost {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(c.bar, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .opacity(event.blockState == "done" ? 0.5 : 1)
    }
}

// MARK: month

struct MonthGrid: View {
    @Environment(Store.self) private var store
    let anchor: Date
    let gridStart: Date
    var onPick: (Date) -> Void
    @State private var selected = Date()

    var body: some View {
        let cal = Calendar.chronos
        let days = (0..<42).map { cal.date(byAdding: .day, value: $0, to: gridStart)! }
        let month = cal.component(.month, from: anchor)
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(days[i].formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(Theme.ink3).frame(maxWidth: .infinity)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                    ForEach(days, id: \.self) { d in
                        let evs = store.events(from: d, to: cal.date(byAdding: .day, value: 1, to: d)!)
                        let inMonth = cal.component(.month, from: d) == month
                        let isSel = cal.isDate(d, inSameDayAs: selected)
                        let today = cal.isDateInToday(d)
                        Button { selected = d } label: {
                            VStack(spacing: 4) {
                                Text(d.formatted(.dateTime.day())).font(.subheadline.monospacedDigit().weight(today ? .bold : .regular))
                                    .foregroundStyle(today ? Theme.bg0 : inMonth ? Theme.ink1 : Theme.ink4)
                                    .frame(width: 28, height: 28)
                                    .background(today ? Theme.accent : .clear, in: Circle())
                                HStack(spacing: 2) {
                                    ForEach(evs.prefix(3)) { e in
                                        Circle().fill(eventColors(e, calendars: store.calendars).bar).frame(width: 5, height: 5)
                                    }
                                }
                                .frame(height: 6)
                            }
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(isSel ? Theme.bg3 : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture(count: 2).onEnded { onPick(d) })
                    }
                }
                DaySection(day: selected, events: store.events(from: cal.startOfDay(for: selected), to: cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: selected))!))
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 120)
        }
        .onAppear { if !cal.isDate(selected, equalTo: anchor, toGranularity: .month) { selected = anchor } }
    }
}

/// Starting values for a new event (from a tapped slot, quick add or the + button).
struct NewEventDraft: Identifiable {
    let id = UUID()
    var title = ""
    var start: Date
    var end: Date
    var allDay: Bool
    var location = ""
    var rrule: String?
}
