import SwiftUI

/// "Midnight": near-black surfaces, warm orange accent, quiet hairlines (web/app/globals.css).
enum Theme {
    static let bg0 = Color(hex: "#0a0b0d")
    static let bg1 = Color(hex: "#101216")
    static let bg2 = Color(hex: "#14171c")
    static let bg3 = Color(hex: "#1b1f25")
    static let bg4 = Color(hex: "#232830")
    static let line = Color.white.opacity(0.07)
    static let lineStrong = Color(hex: "#2c323b")
    static let ink1 = Color(hex: "#eceef1")
    static let ink2 = Color(hex: "#a3a9b3")
    static let ink3 = Color(hex: "#6c727c")
    static let ink4 = Color(hex: "#454a52")
    static let accent = Color(hex: "#ff7a45")
    static let accentSoft = Color(hex: "#ff7a45").opacity(0.14)
    static let danger = Color(hex: "#f26262")
    static let warn = Color(hex: "#e8a33d")
    static let success = Color(hex: "#4cc38a")

    /// Event palette (dark theme bar / text).
    static let palette: [String: (bar: String, text: String)] = [
        "blue": ("#5b93f8", "#afcbff"), "cyan": ("#2cc4e0", "#9ee5f3"), "teal": ("#33cfae", "#9debd8"),
        "green": ("#62c26a", "#b6e4b4"), "amber": ("#f0b43c", "#f6d894"), "orange": ("#f98b42", "#ffc6a0"),
        "red": ("#f06468", "#ffb5b5"), "pink": ("#ee6aaa", "#ffb3d7"), "violet": ("#9b80fa", "#cec0ff"),
        "graphite": ("#8f96a0", "#caced4"),
    ]
    /// Light-theme bars, used to map an arbitrary calendar colour to the nearest palette entry (lib/sources.ts).
    private static let barLight: [String: String] = [
        "blue": "#3B7BF6", "cyan": "#0EADCB", "teal": "#16A889", "green": "#4CA64A", "amber": "#DDA00B",
        "orange": "#EE7424", "red": "#E5484D", "pink": "#E0498F", "violet": "#7F5AF0", "graphite": "#8A8F98",
    ]

    static func paletteName(forHex hex: String) -> String {
        if palette[hex.lowercased()] != nil { return hex.lowercased() }
        guard let rgb = Color.rgb(hex) else { return "blue" }
        var best = "blue"; var bestD = Double.infinity
        for (name, h) in barLight {
            guard let p = Color.rgb(h) else { continue }
            let d = pow(rgb.0 - p.0, 2) + pow(rgb.1 - p.1, 2) + pow(rgb.2 - p.2, 2)
            if d < bestD { bestD = d; best = name }
        }
        return best
    }
}

extension Color {
    init(hex: String) {
        let (r, g, b) = Color.rgb(hex) ?? (0.5, 0.5, 0.5)
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

/// Where an event came from (badge) and its colour. Mirrors web/lib/sources.ts; unknown projects are
/// shown by their own name, so no app list needs to live here.
enum Sources {
    struct Info { var key: String; var name: String; var glyph: String; var palette: String? }

    private static let known: [String: Info] = [
        "google": Info(key: "google", name: "Google", glyph: "G", palette: nil),
        "forma": Info(key: "forma", name: "FORMA", glyph: "F", palette: "green"),
        "jarvis": Info(key: "jarvis", name: "Jarvis", glyph: "J", palette: "violet"),
        "tactiq": Info(key: "tactiq", name: "TACTIQ", glyph: "T", palette: "cyan"),
        "chronos": Info(key: "chronos", name: "Chronos", glyph: "C", palette: nil),
    ]
    private static let aliases: [String: String] = ["gameshift": "tactiq"]

    static func key(project: String?, origin: String?) -> String {
        if let p = project?.lowercased().trimmingCharacters(in: .whitespaces), !p.isEmpty, p != "web", p != "ios" {
            return aliases[p] ?? p
        }
        if origin == "GOOGLE" { return "google" }
        return "chronos"
    }

    static func info(_ key: String) -> Info {
        if let i = known[key] { return i }
        let name = key.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        let palettes = ["amber", "pink", "teal", "orange", "blue"]
        let idx = abs(key.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }) % palettes.count
        return Info(key: key, name: name, glyph: String(name.prefix(1)).uppercased(), palette: palettes[idx])
    }

    static func name(for key: String) -> String { info(key).name }

    static func originName(_ origin: String?) -> String {
        switch origin {
        case "planner": return L("Planner")
        case "nl", "ui": return "Chronos"
        default: return L("An app")
        }
    }

    static func showsBadge(_ key: String) -> Bool { key != "chronos" }
}

/// Colour of an event: an app's own colour if it has one, else its calendar's.
func eventColors(_ e: CEvent, calendars: [CCalendar]) -> (bar: Color, text: Color, fill: Color) {
    var name = Sources.info(e.sourceKey).palette
    if name == nil, let cal = calendars.first(where: { $0.id == e.calendarId }) { name = Theme.paletteName(forHex: cal.color) }
    let p = Theme.palette[name ?? "blue"] ?? Theme.palette["blue"]!
    let bar = Color(hex: p.bar)
    return (bar, Color(hex: p.text), bar.opacity(e.isGhost ? 0.08 : 0.16))
}

func paletteHex(_ e: CEvent, calendars: [CCalendar]) -> String {
    var name = Sources.info(e.sourceKey).palette
    if name == nil, let cal = calendars.first(where: { $0.id == e.calendarId }) { name = Theme.paletteName(forHex: cal.color) }
    return (Theme.palette[name ?? "blue"] ?? Theme.palette["blue"]!).bar
}

// MARK: shared building blocks

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }
}

struct SectionLabel: View {
    let text: LocalizedStringKey
    var body: some View {
        Text(text).font(.caption.weight(.semibold)).textCase(.uppercase).tracking(0.6).foregroundStyle(Theme.ink3)
    }
}

struct SourceBadge: View {
    let key: String
    var body: some View {
        let i = Sources.info(key)
        let tint = i.palette.flatMap { Theme.palette[$0].map { Color(hex: $0.bar) } } ?? Theme.ink2
        Text(i.glyph)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(tint)
            .frame(width: 16, height: 16)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityLabel(i.name)
    }
}

struct EmptyState: View {
    let icon: String
    let title: LocalizedStringKey
    var detail: LocalizedStringKey? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.ink3)
            Text(title).font(.headline).foregroundStyle(Theme.ink1)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.ink3).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn)
            Text(message).font(.footnote).foregroundStyle(Theme.ink1).frame(maxWidth: .infinity, alignment: .leading)
            if let retry { Button("Retry", action: retry).font(.footnote.weight(.semibold)).buttonStyle(.glass) }
        }
        .padding(12)
        .glassEffect(.regular.tint(Theme.warn.opacity(0.12)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Midnight screen background.
struct MidnightBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(Theme.bg0.ignoresSafeArea())
    }
}

extension View {
    func midnight() -> some View { modifier(MidnightBackground()) }
}

enum Fmt {
    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func range(_ a: Date, _ b: Date) -> String { "\(time(a)) – \(time(b))" }
    static func day(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
    static func longDay(_ d: Date) -> String { d.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
    static func duration(_ minutes: Int) -> String {
        let m = max(0, minutes)
        let f = DateComponentsFormatter()
        f.allowedUnits = m >= 60 ? [.hour, .minute] : [.minute]
        f.unitsStyle = .abbreviated
        return f.string(from: TimeInterval(m * 60)) ?? "\(m)m"
    }
    static func relative(_ d: Date) -> String { d.formatted(.relative(presentation: .named)) }
}

extension Calendar {
    /// Chronos weeks start on Sunday (the owner's week).
    static var chronos: Calendar {
        var c = Calendar.current
        c.firstWeekday = 1
        return c
    }
}
