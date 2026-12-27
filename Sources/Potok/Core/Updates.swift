import Foundation
import Observation

/// Раз в неделю узнаёт на GitHub, не вышла ли новая версия «Потока» или движка.
/// Только сообщает: ничего не скачивает и не ставит.
@Observable
final class Updates {
    enum Product: String, CaseIterable, Identifiable {
        case app, engine
        var id: String { rawValue }
        var title: String { self == .app ? String(localized: "Поток") : "qBittorrent" }
        var repository: String { self == .app ? "Tuishnet/Potok" : "qbittorrent/qBittorrent" }
    }

    struct Release: Equatable {
        let product: Product
        let version: String
        let page: URL
    }

    private(set) var found: [Release] = []
    private(set) var isChecking = false
    private(set) var failure: String?
    private(set) var lastCheck = UserDefaults.standard.object(forKey: "updates.lastCheck") as? Date

    /// Что стоит сейчас; версию движка сообщает он сам.
    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var isDue: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.checkUpdates) as? Bool ?? true
            && (lastCheck.map { Date.now.timeIntervalSince($0) > 7 * 86400 } ?? true)
    }

    /// Возвращает версии, о которых ещё не сообщали.
    @discardableResult
    func check(engineVersion: String) async -> [Release] {
        guard !isChecking else { return [] }
        isChecking = true
        failure = nil
        defer { isChecking = false }
        var releases: [Release] = []
        do {
            for (product, current) in [(Product.app, Self.appVersion), (.engine, engineVersion)] where !current.isEmpty {
                if let latest = try await Self.latest(product), Self.isNewer(latest.version, than: current) { releases.append(latest) }
            }
        } catch {
            failure = error.localizedDescription
            return []
        }
        found = releases
        lastCheck = .now
        let defaults = UserDefaults.standard
        defaults.set(lastCheck, forKey: "updates.lastCheck")
        return releases.filter { release in
            let key = "updates.told.\(release.product.rawValue)"
            defer { defaults.set(release.version, forKey: key) }
            return defaults.string(forKey: key) != release.version
        }
    }

    private nonisolated struct Reply: Decodable { let tag_name: String }

    private static func latest(_ product: Product) async throws -> Release? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(product.repository)/releases/latest")!, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }  // выпусков ещё нет
        guard status == 200 else { throw APIError(status: status, message: String(localized: "GitHub ответил ошибкой \(status).")) }
        let tag = try JSONDecoder().decode(Reply.self, from: data).tag_name
        let version = numbers(tag).map(String.init).joined(separator: ".")
        // адрес собираем сами, а не берём из ответа
        guard !version.isEmpty, let page = URL(string: "https://github.com/\(product.repository)/releases/tag/\(API.encode(tag))") else { return nil }
        return Release(product: product, version: version, page: page)
    }

    nonisolated static func numbers(_ version: String) -> [Int] { version.matches(of: /\d+/).compactMap { Int($0.output) } }

    nonisolated static func isNewer(_ new: String, than old: String) -> Bool {
        let (a, b) = (numbers(new), numbers(old))
        for index in 0..<max(a.count, b.count) {
            let (x, y) = (index < a.count ? a[index] : 0, index < b.count ? b[index] : 0)
            if x != y { return x > y }
        }
        return false
    }
}
