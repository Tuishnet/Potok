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
        content.title = String(localized: "Загрузка завершена")
        content.body = torrent.name
        content.sound = .default
        content.userInfo = ["hash": torrent.hash]
        center?.add(UNNotificationRequest(identifier: torrent.hash, content: content, trigger: nil))
    }

    func released(_ release: Updates.Release) {
        let content = UNMutableNotificationContent()
        content.title = release.product == .app
            ? String(localized: "Вышел «Поток» \(release.version)") : String(localized: "Вышел qBittorrent \(release.version)")
        content.body = release.product == .app
            ? String(localized: "Нажми, чтобы открыть страницу загрузки.") : String(localized: "На нём работает движок «Потока». В новой версии могут быть исправления безопасности.")
        content.userInfo = ["page": release.page.absoluteString]
        center?.add(UNNotificationRequest(identifier: "release.\(release.product.rawValue)", content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let page = response.notification.request.content.userInfo["page"] as? String {
            await MainActor.run { Panels.openWeb(page) }
            return
        }
        guard let hash = response.notification.request.content.userInfo["hash"] as? String else { return }
        await MainActor.run { onOpen?(hash) }
    }
}
