import Foundation

nonisolated struct RSSArticle: Identifiable, Equatable, Sendable {
    let id: String
    let feedPath: String
    let title: String
    let date: Date?
    let author: String
    let text: String
    let torrentURL: String
    let link: String
    let isRead: Bool

    init(_ json: JSONValue, feedPath: String) {
        id = json["id"].string
        self.feedPath = feedPath
        title = json["title"].string
        date = Self.dates.date(from: json["date"].string)
        author = json["author"].string
        text = Self.plain(json["description"].string)
        torrentURL = json["torrentURL"].string
        link = json["link"].string
        isRead = json["isRead"].bool
    }

    /// Одинаковые номера статей могут встретиться в разных лентах.
    var key: String { feedPath + "\n" + id }

    private static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd MMM yyyy HH:mm:ss Z"
        return formatter
    }()

    /// Описание приходит с чужого сайта в HTML. Оставляем только текст: никаких картинок,
    /// скриптов и ссылок, которые выдали бы адрес пользователя.
    static func plain(_ html: String) -> String {
        var text = html.replacing(/(?is)<(script|style)\b.*?<\/\1\s*>/, with: "")
        text = text.replacing(/(?i)<(br|\/p|\/div|\/li|\/tr|\/h\d)\b[^>]*>/, with: "\n")
        text = text.replacing(/<[^>]*>/, with: "")
        for (code, sign) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&laquo;", "«"), ("&raquo;", "»"), ("&mdash;", "—"), ("&ndash;", "–"), ("&amp;", "&")] {
            text = text.replacing(code, with: sign)
        }
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct RSSItem: Identifiable, Equatable, Sendable {
    /// Путь в дереве, части разделены «\».
    let path: String
    let name: String
    /// `nil` — это папка.
    let url: String?
    let refreshInterval: Int
    let isLoading: Bool
    let hasError: Bool
    let children: [RSSItem]?
    let articles: [RSSArticle]

    var id: String { path }
    var isFeed: Bool { url != nil }
    var unread: Int { articles.count { !$0.isRead } }

    static func tree(_ json: JSONValue, parent: String = "") -> [RSSItem] {
        json.object.map { name, value in
            let path = parent.isEmpty ? name : parent + "\\" + name
            if case .string(let url) = value["url"] {
                return RSSItem(path: path, name: name, url: url, refreshInterval: value["refreshInterval"].int, isLoading: value["isLoading"].bool,
                               hasError: value["hasError"].bool, children: nil,
                               articles: value["articles"].array.map { RSSArticle($0, feedPath: path) })
            }
            let children = tree(value, parent: path)
            return RSSItem(path: path, name: name, url: nil, refreshInterval: 0, isLoading: children.contains(where: \.isLoading),
                           hasError: children.contains(where: \.hasError), children: children, articles: children.flatMap(\.articles))
        }
        .sorted { ($0.isFeed ? 1 : 0, $0.name.lowercased()) < ($1.isFeed ? 1 : 0, $1.name.lowercased()) }
    }

    static func find(_ path: String, in items: [RSSItem]) -> RSSItem? {
        for item in items {
            if item.path == path { return item }
            if let children = item.children, let found = find(path, in: children) { return found }
        }
        return nil
    }

    static func feeds(_ items: [RSSItem]) -> [RSSItem] { items.flatMap { $0.children.map(feeds) ?? [$0] } }
}

@Observable
final class RSSModel {
    private(set) var items: [RSSItem] = []
    private(set) var rules: [String: JSONValue] = [:]
    private(set) var isEnabled = true
    private(set) var isAutoDownloading = true
    private(set) var isLoaded = false

    var articles: [RSSArticle] {
        items.flatMap(\.articles).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    func load(_ api: API?) async {
        guard let api, let json = try? await api.json("rss/items", ["withData": "true"]), let settings = try? await api.preferences() else { return }
        let new = RSSItem.tree(json)
        if new != items { items = new }
        isEnabled = settings["rss_processing_enabled"].bool
        isAutoDownloading = settings["rss_auto_downloading_enabled"].bool
        isLoaded = true
    }

    func loadRules(_ api: API?) async {
        if let json = try? await api?.json("rss/rules"), json.object != rules { rules = json.object }
    }
}
