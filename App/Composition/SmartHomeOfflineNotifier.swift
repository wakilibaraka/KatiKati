import Combine
import Foundation
import OSLog
import UserNotifications

/// Posts a local notification when a configured provider drops or recovers. It starts when a smart
/// home surface opens, because that is when the store polls; with no surface open there is no poll
/// and therefore no event. The switch is opt-in, so a silent home stays silent.
@MainActor
final class SmartHomeOfflineNotifier {
    static let shared = SmartHomeOfflineNotifier()

    private let log = Logger(subsystem: "com.katikati.app", category: "smartHomeOffline")
    private var watch = SmartHomeConnectionWatch()
    private var cancellable: AnyCancellable?

    /// Idempotent. Safe to call from every surface that draws the home.
    func start(store: SmartHomeStore = .shared) {
        guard cancellable == nil else { return }
        cancellable = store.$connections
            .receive(on: RunLoop.main)
            .sink { [weak self] connections in
                self?.handle(connections)
            }
    }

    func stop() {
        cancellable = nil
    }

    private func handle(_ connections: [SmartHomeProviderID: SmartHomeConnectionState]) {
        let changes = watch.observe(connections)
        guard SmartHomeOfflineAlertPreferences.isEnabled(), !changes.isEmpty else { return }
        for change in changes { post(change) }
    }

    private func post(_ change: SmartHomeConnectionChange) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Smart Home")
        switch change.kind {
        case .offline:
            let detail = change.message ?? String(localized: "Not connected")
            content.body = "\(change.provider.title) — \(detail)"
        case .recovered:
            content.body = "\(change.provider.title) — \(String(localized: "Connected"))"
        }
        let request = UNNotificationRequest(
            identifier: "com.katikati.smartHome.\(change.provider.rawValue)",
            content: content,
            trigger: nil
        )
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { [log] granted, _ in
            guard granted else { return }
            center.add(request) { error in
                if let error { log.warning("Smart home alert failed: \(error.localizedDescription)") }
            }
        }
    }
}
