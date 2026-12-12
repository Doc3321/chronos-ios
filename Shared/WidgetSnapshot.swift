import Foundation

/// What the Today widget shows. The app writes it to the shared app group after each refresh; the widget
/// never talks to the server (it has no session), so it only reads this file.
struct WidgetSnapshot: Codable, Sendable {
    struct Item: Codable, Sendable, Hashable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var allDay: Bool
        var colorHex: String
    }

    var updatedAt: Date
    var items: [Item]
    var pending: Int

    static let appGroup = "group.com.doc3321.chronos"
    static let key = "widget.snapshot.v1"

    static func load() -> WidgetSnapshot? {
        guard let d = UserDefaults(suiteName: appGroup)?.data(forKey: key) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(WidgetSnapshot.self, from: d)
    }

    func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(self) else { return }
        UserDefaults(suiteName: WidgetSnapshot.appGroup)?.set(d, forKey: WidgetSnapshot.key)
    }

    static func clear() {
        UserDefaults(suiteName: appGroup)?.removeObject(forKey: key)
    }
}
