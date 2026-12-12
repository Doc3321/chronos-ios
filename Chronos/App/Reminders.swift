import Foundation
import UserNotifications

/// Local "starting soon" notifications for the next timed events (the phone schedules them; no push server).
/// Re-planned after every refresh; only our own requests (id prefix) are replaced.
enum Reminders {
    static let prefix = "chronos.soon."
    static let maxScheduled = 40

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "reminders.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "reminders.enabled") }
    }
    /// Minutes before the start.
    static var lead: Int {
        get { let v = UserDefaults.standard.integer(forKey: "reminders.lead"); return v > 0 ? v : 10 }
        set { UserDefaults.standard.set(newValue, forKey: "reminders.lead") }
    }

    static func requestPermission() async -> Bool {
        if Config.demo { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func schedule(_ events: [CEvent]) {
        if Config.demo { return }
        let center = UNUserNotificationCenter.current()
        let lead = TimeInterval(Reminders.lead * 60)
        let on = enabled
        center.getPendingNotificationRequests { reqs in
            let ours = reqs.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: ours)
            guard on else { return }
            center.getNotificationSettings { settings in
                guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
                let now = Date()
                for e in events.prefix(maxScheduled) {
                    let fire = e.startDate.addingTimeInterval(-lead)
                    guard fire > now.addingTimeInterval(5) else { continue }
                    let content = UNMutableNotificationContent()
                    content.title = e.title.isEmpty ? L("(No title)") : e.title
                    var body = String(format: L("Starts at %@"), Fmt.time(e.startDate))
                    if let loc = e.location, !loc.isEmpty { body += " · \(loc)" }
                    content.body = body
                    content.sound = .default
                    content.threadIdentifier = "starting-soon"
                    content.userInfo = ["eventId": e.id]
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    center.add(UNNotificationRequest(identifier: prefix + e.id + "." + String(Int(e.startDate.timeIntervalSince1970)), content: content, trigger: trigger))
                }
            }
        }
    }

    static func clearAll() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { reqs in
            center.removePendingNotificationRequests(withIdentifiers: reqs.map(\.identifier).filter { $0.hasPrefix(prefix) })
        }
    }
}
