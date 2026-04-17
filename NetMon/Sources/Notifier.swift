import Foundation
import UserNotifications
import AppKit

@MainActor
final class Notifier {
    private var authorized = false
    private var soundEnabled = true

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            Task { @MainActor in self?.authorized = granted }
        }
    }

    func setSoundEnabled(_ enabled: Bool) {
        soundEnabled = enabled
    }

    func notifyStatusChange(old: WANStatus, new: WANStatus) {
        // Only alert on WAN loss or restoration.
        let (title, body): (String, String)
        switch (old, new) {
        case (_, .down):
            title = "Internet lost"
            body = "Wi-Fi is still connected but WAN probes are failing."
        case (.down, .up):
            title = "Internet back"
            body = "WAN probes are succeeding again."
        case (.down, .degraded):
            title = "Internet partially back"
            body = "Some probes are succeeding. Connection is flaky."
        case (_, .degraded):
            title = "Internet degraded"
            body = "Packet loss or slow responses detected."
        default:
            return
        }

        if authorized {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if soundEnabled { content.sound = .default }
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        } else {
            // Fallback: beep on down transition so you're not silently dropped.
            if new == .down { NSSound.beep() }
        }
    }
}
