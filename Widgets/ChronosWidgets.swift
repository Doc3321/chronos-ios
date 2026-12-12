import SwiftUI
import WidgetKit

/// "Today" widget: what's next, from the snapshot the app saves after each refresh (no network here).
struct TodayEntry: TimelineEntry {
    let date: Date
    let items: [WidgetSnapshot.Item]
    let pending: Int
    let stale: Bool
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        let now = Date()
        return TodayEntry(date: now, items: [
            .init(id: "1", title: "Design review", start: now.addingTimeInterval(1800), end: now.addingTimeInterval(5400), allDay: false, colorHex: "#9b80fa"),
            .init(id: "2", title: "Workout", start: now.addingTimeInterval(9000), end: now.addingTimeInterval(12600), allDay: false, colorHex: "#62c26a"),
        ], pending: 1, stale: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(entry(at: Date()) ?? placeholder(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        guard let snap = WidgetSnapshot.load() else {
            completion(Timeline(entries: [TodayEntry(date: now, items: [], pending: 0, stale: true)], policy: .after(now.addingTimeInterval(1800))))
            return
        }
        // One entry now and one at each event end in the next 12 hours, so finished events drop off on time.
        var dates = [now]
        for i in snap.items where i.end > now && i.end < now.addingTimeInterval(12 * 3600) { dates.append(i.end) }
        let entries = Array(Set(dates)).sorted().prefix(20).compactMap { entry(at: $0, snap: snap) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3600))))
    }

    private func entry(at date: Date, snap: WidgetSnapshot? = WidgetSnapshot.load()) -> TodayEntry? {
        guard let snap else { return nil }
        let items = snap.items.filter { $0.end > date }
        return TodayEntry(date: date, items: items, pending: snap.pending, stale: date.timeIntervalSince(snap.updatedAt) > 12 * 3600)
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    private let ink1 = Color(red: 0.925, green: 0.933, blue: 0.945)
    private let ink3 = Color(red: 0.424, green: 0.447, blue: 0.486)
    private let accent = Color(red: 1, green: 0.478, blue: 0.271)

    var body: some View {
        switch family {
        case .accessoryRectangular:
            if let n = entry.items.first {
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.title).font(.headline).lineLimit(1)
                    Group {
                        if n.allDay { Text("All day") } else { Text(n.start, style: .time) }
                    }
                    .font(.caption)
                }
            } else {
                Text("Nothing next").font(.caption)
            }
        case .accessoryInline:
            if let n = entry.items.first { Text("\(n.title) \(n.start.formatted(date: .omitted, time: .shortened))") } else { Text("Nothing next") }
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.date.formatted(.dateTime.weekday(.abbreviated).day())).font(.caption.weight(.bold)).foregroundStyle(accent)
                    Spacer()
                    if entry.pending > 0 {
                        Label("\(entry.pending)", systemImage: "tray.full").font(.caption2.weight(.semibold)).foregroundStyle(accent)
                    }
                }
                if entry.items.isEmpty {
                    Spacer()
                    Text(entry.stale ? "Open Chronos to refresh" : "Nothing else today").font(.caption).foregroundStyle(ink3)
                    Spacer()
                } else {
                    ForEach(entry.items.prefix(family == .systemSmall ? 2 : 4), id: \.id) { i in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 1.5).fill(Color(widgetHex: i.colorHex)).frame(width: 3)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(i.title).font(.caption.weight(.semibold)).foregroundStyle(ink1).lineLimit(1)
                                Group {
                                    if i.allDay { Text("All day") } else { Text(i.start, style: .time) }
                                }
                                .font(.caption2).foregroundStyle(ink3)
                            }
                        }
                        .frame(maxHeight: 30)
                    }
                    Spacer(minLength: 0)
                }
            }
            .widgetURL(URL(string: "chronos://today"))
        }
    }
}

extension Color {
    init(widgetHex hex: String) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0x5b93f8
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ChronosToday", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color(red: 0.039, green: 0.043, blue: 0.051) }
        }
        .configurationDisplayName("Up next")
        .description("Your next events from Chronos.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct ChronosWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
    }
}
