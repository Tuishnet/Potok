import AppKit
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((String) -> Void)?
    /// Вне .app (например, в тестах) центр уведомлений недоступен.
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    func activate() {
        center?.delegate = self
        Task { _ = try? await center?.requestAuthorization(options: [.alert, .sound]) }
    }

    func finished(_ torrent: Torrent) {
        let content = UNMutableNotificationContent()
        content.title = "Загрузка завершена"
        content.body = torrent.name
        content.sound = .default
        content.userInfo = ["hash": torrent.hash]
        center?.add(UNNotificationRequest(identifier: torrent.hash, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let hash = response.notification.request.content.userInfo["hash"] as? String else { return }
        await MainActor.run { onOpen?(hash) }
    }
}
