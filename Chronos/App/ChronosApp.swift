import Combine
import SwiftUI
import UserNotifications

@main
struct ChronosApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

enum AppTab: String, Hashable { case today, calendar, inbox, plan, more }

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = AppTab(rawValue: ProcessInfo.processInfo.environment["CHRONOS_TAB"] ?? "") ?? .today
    @State private var quickAdd = false

    var body: some View {
        Group {
            if store.phase == .signedOut {
                LoginView()
            } else {
                tabs
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronosSignedOut)) { _ in
            store.handleSignedOut()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, store.phase == .signedIn { Task { await store.refreshAll() } }
        }
        .onOpenURL { url in
            // chronos://new opens quick add; chronos://today etc. switch tabs (widget taps).
            if url.host == "new" { quickAdd = true } else if let t = AppTab(rawValue: url.host ?? ""), store.hasServerFeatures || (t != .inbox && t != .plan) { tab = t }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "sun.horizon", value: AppTab.today) { NavigationStack { TodayView(quickAdd: $quickAdd) } }
            Tab("Calendar", systemImage: "calendar", value: AppTab.calendar) { NavigationStack { CalendarScreen(quickAdd: $quickAdd) } }
            // Proposals and the planner come from a Chronos server; on this iPhone they are not shown.
            if store.hasServerFeatures {
                Tab("Inbox", systemImage: "tray", value: AppTab.inbox) { NavigationStack { InboxView() } }
                    .badge(store.pending.count)
                Tab("Plan", systemImage: "wand.and.stars", value: AppTab.plan) { NavigationStack { PlannerView() } }
            }
            Tab("More", systemImage: "ellipsis.circle", value: AppTab.more) { NavigationStack { MoreView() } }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .sheet(isPresented: $quickAdd) { QuickAddView() }
        .onChange(of: store.mode) { _, _ in if !store.hasServerFeatures && (tab == .inbox || tab == .plan) { tab = .today } }
        .overlay(alignment: .bottom) { ToastView().padding(.bottom, 96) }
        .task { await store.refreshAll() }
        .task {
            // Keep the day current while the app is open (the web polls every minute too).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if scenePhase == .active { await store.loadBrief(); await store.loadPending() }
            }
        }
    }
}

struct ToastView: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let t = store.toast {
            HStack(spacing: 14) {
                Text(t.text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink1)
                if let id = t.undoChangeSetId {
                    Button("Undo") { Task { await store.undo(id) } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("toast.undo")
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(t.id)
            .task(id: t.id) {
                try? await Task.sleep(for: .seconds(t.undoChangeSetId == nil ? 3 : 8))
                withAnimation { if store.toast?.id == t.id { store.toast = nil } }
            }
        }
    }
}
