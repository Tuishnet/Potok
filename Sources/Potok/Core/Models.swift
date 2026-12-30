import Foundation

nonisolated struct Torrent: Decodable, Identifiable, Equatable, Sendable {
    let hash: String
    let name: String
    let size: Int64
    let progress: Double
    let dlspeed: Int64
    let upspeed: Int64
    let numSeeds: Int
    let numLeechs: Int
    let numComplete: Int
    let numIncomplete: Int
    let ratio: Double
    let eta: Int64
    let state: String
    let seqDl: Bool
    let forceStart: Bool
    let savePath: String
    let contentPath: String
    let addedOn: Int64
    let completionOn: Int64
    let downloaded: Int64
    let uploaded: Int64
    let amountLeft: Int64
    let completed: Int64
    let dlLimit: Int64
    let upLimit: Int64
    let magnetUri: String
    let comment: String
    let hasMetadata: Bool
    let category: String
    let tags: String
    let fLPiecePrio: Bool
    let superSeeding: Bool
    let autoTmm: Bool
    /// Место в очереди, 0 — вне очереди.
    let priority: Int
    let ratioLimit: Double
    let seedingTimeLimit: Int
    let inactiveSeedingTimeLimit: Int
    let shareLimitAction: String
    let shareLimitsMode: String
    let tracker: String
    let trackersCount: Int
    let downloadPath: String
    let availability: Double
    let timeActive: Int64
    let seedingTime: Int64
    let lastActivity: Int64
    let seenComplete: Int64
    let reannounce: Int64
    let totalSize: Int64
    let totalWasted: Int64
    let connectionsCount: Int
    let connectionsLimit: Int
    let popularity: Double
    let infohashV1: String
    let infohashV2: String
    let createdBy: String
    let creationDate: Int64
    let `private`: Bool?
    let piecesNum: Int
    let pieceSize: Int64
    let piecesHave: Int

    var id: String { hash }
    var phase: Phase { Phase(state: state) }
    var isComplete: Bool { hasMetadata && progress >= 1 }
    var tagList: [String] { tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
    var trackerHost: String { URL(string: tracker)?.host() ?? "" }
    /// Где файлы лежат сейчас: пока раздача не докачана, это может быть папка для незаконченных.
    var currentFolder: String { !isComplete && !downloadPath.isEmpty ? downloadPath : savePath }
}

nonisolated enum Phase: Equatable, Sendable {
    case downloading, metadata, seeding, paused, finished, waiting, checking, moving, missing, error

    init(state: String) {
        self = switch state {
        case "downloading", "forcedDL": .downloading
        case "metaDL", "forcedMetaDL": .metadata
        case "uploading", "forcedUP", "stalledUP": .seeding
        case "stoppedDL": .paused
        case "stoppedUP": .finished
        case "stalledDL", "queuedDL", "queuedUP": .waiting
        case "checkingDL", "checkingUP", "checkingResumeData": .checking
        case "moving": .moving
        case "missingFiles": .missing
        default: .error
        }
    }

    var title: String {
        switch self {
        case .downloading: String(localized: "Загружается")
        case .metadata: String(localized: "Получает сведения")
        case .seeding: String(localized: "Раздаётся")
        case .paused: String(localized: "На паузе")
        case .finished: String(localized: "Готово")
        case .waiting: String(localized: "Ждёт источников")
        case .checking: String(localized: "Проверяется")
        case .moving: String(localized: "Перемещается")
        case .missing: String(localized: "Файлы не найдены")
        case .error: String(localized: "Ошибка")
        }
    }

    var isStopped: Bool { self == .paused || self == .finished }
    var isProblem: Bool { self == .missing || self == .error }
}

nonisolated enum Filter: String, CaseIterable, Identifiable, Sendable {
    case all, downloading, seeding, active, waiting, checking, paused, completed, problems

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: String(localized: "Все")
        case .downloading: String(localized: "Загружаются")
        case .seeding: String(localized: "Раздаются")
        case .active: String(localized: "Активные")
        case .waiting: String(localized: "Ждут источников")
        case .checking: String(localized: "Проверяются")
        case .paused: String(localized: "На паузе")
        case .completed: String(localized: "Завершённые")
        case .problems: String(localized: "С ошибками")
        }
    }

    var symbol: String {
        switch self {
        case .all: "tray.full"
        case .downloading: "arrow.down.circle"
        case .seeding: "arrow.up.circle"
        case .active: "bolt.circle"
        case .waiting: "hourglass.circle"
        case .checking: "arrow.triangle.2.circlepath.circle"
        case .paused: "pause.circle"
        case .completed: "checkmark.circle"
        case .problems: "exclamationmark.triangle"
        }
    }

    func matches(_ torrent: Torrent) -> Bool {
        switch self {
        case .all: true
        case .downloading: !torrent.isComplete && !torrent.phase.isStopped && !torrent.phase.isProblem
        case .seeding: torrent.phase == .seeding
        case .active: torrent.dlspeed > 0 || torrent.upspeed > 0
        case .waiting: torrent.phase == .waiting
        case .checking: torrent.phase == .checking || torrent.phase == .moving
        case .paused: torrent.phase == .paused
        case .completed: torrent.isComplete
        case .problems: torrent.phase.isProblem
        }
    }
}

/// Числа для боковой панели: считаются один раз на опрос, а не отдельно в каждой строке.
nonisolated struct ListCounts: Equatable, Sendable {
    private(set) var filters: [Filter: Int] = [:]
    /// Вложенные входят и в родителя: «Видео/Сериалы» считается и в «Видео». Пустое имя — без категории.
    private(set) var categories: [String: Int] = [:]
    private(set) var tags: [String: Int] = [:]
    private(set) var trackers: [String: Int] = [:]

    init(_ torrents: [Torrent] = []) {
        for torrent in torrents {
            for filter in Filter.allCases where filter.matches(torrent) { filters[filter, default: 0] += 1 }
            var category = torrent.category
            categories[category, default: 0] += 1
            while let slash = category.lastIndex(of: "/"), slash > category.startIndex {
                category = String(category[..<slash])
                categories[category, default: 0] += 1
            }
            let list = torrent.tagList
            for tag in list.isEmpty ? [""] : list { tags[tag, default: 0] += 1 }
            trackers[torrent.trackerHost, default: 0] += 1
        }
    }
}

nonisolated enum SortOrder: String, CaseIterable, Identifiable, Sendable {
    case added, name, progress, size, speed, queue

    var id: String { rawValue }

    var title: String {
        switch self {
        case .added: String(localized: "По дате добавления")
        case .name: String(localized: "По названию")
        case .progress: String(localized: "По прогрессу")
        case .size: String(localized: "По размеру")
        case .speed: String(localized: "По скорости")
        case .queue: String(localized: "По очереди")
        }
    }

    func sort(_ torrents: [Torrent]) -> [Torrent] {
        torrents.sorted { a, b in
            func descending<T: Comparable>(_ x: T, _ y: T) -> Bool { x == y ? a.hash < b.hash : x > y }
            switch self {
            case .added: return descending(a.addedOn, b.addedOn)
            case .progress: return descending(a.progress, b.progress)
            case .size: return descending(a.size, b.size)
            case .speed: return descending(a.dlspeed + a.upspeed, b.dlspeed + b.upspeed)
            case .queue:
                let (x, y) = (a.priority > 0 ? a.priority : .max, b.priority > 0 ? b.priority : .max)
                return x == y ? a.hash < b.hash : x < y
            case .name:
                let order = a.name.localizedStandardCompare(b.name)
                return order == .orderedSame ? a.hash < b.hash : order == .orderedAscending
            }
        }
    }
}

nonisolated struct TransferInfo: Decodable, Equatable, Sendable {
    var dlInfoSpeed: Int64 = 0
    var upInfoSpeed: Int64 = 0
    var dlInfoData: Int64 = 0
    var upInfoData: Int64 = 0
    var connectionStatus = "disconnected"
    var dhtNodes = 0
    var freeSpaceOnDisk: Int64 = 0
    var lastExternalAddressV4 = ""
    var lastExternalAddressV6 = ""
    var queueing = false
    var useAltSpeedLimits = false
    /// Вся работа движка приостановлена.
    var sessionState = false
    var alltimeDl: Int64 = 0
    var alltimeUl: Int64 = 0
    var globalRatio = ""
    var totalWastedSession: Int64 = 0
    var totalPeerConnections = 0
    var readCacheHits = ""
    var totalBuffersSize: Int64 = 0
    var writeCacheOverload = ""
    var readCacheOverload = ""
    var queuedIoJobs = 0
    var averageTimeQueue = 0
    var totalQueuedSize: Int64 = 0
}

nonisolated struct Category: Equatable, Sendable, Identifiable {
    var name = ""
    var savePath = ""
    /// `nil` — как в общих настройках, пустая строка — не использовать отдельную папку.
    var downloadPath: String?
    var id: String { name }
}

nonisolated struct Overview: Decodable, Sendable {
    let serverState: TransferInfo
    let categories: [Category]
    let tags: [String]

    private enum Key: CodingKey { case serverState, categories, tags }

    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        serverState = try box.decode(TransferInfo.self, forKey: .serverState)
        tags = try (box.decodeIfPresent([String].self, forKey: .tags) ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // Значения без имён: `convertFromSnakeCase` испортил бы названия категорий, поэтому берём `name`.
        let raw = try box.decodeIfPresent([String: JSONValue].self, forKey: .categories) ?? [:]
        categories = raw.map { key, value in
            let options = value.object
            let path: JSONValue = options["download_path"] ?? options["downloadPath"] ?? .null
            let download: String? = switch path {
            case .string(let text): text
            case .bool(false): ""
            default: nil
            }
            return Category(name: options["name"]?.string ?? key, savePath: options["savePath"]?.string ?? options["save_path"]?.string ?? "", downloadPath: download)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

nonisolated struct Peer: Decodable, Equatable, Identifiable, Sendable {
    let ip: String?
    let port: Int?
    let i2pDest: String?
    let client: String
    let connection: String
    let country: String?
    let countryCode: String?
    let hostName: String?
    let flags: String
    let flagsDesc: String
    let progress: Double
    let dlSpeed: Int64
    let upSpeed: Int64
    let downloaded: Int64
    let uploaded: Int64

    var id: String { address }
    var address: String {
        guard let ip, let port else { return i2pDest ?? "" }
        return ip.contains(":") ? "[\(ip)]:\(port)" : "\(ip):\(port)"
    }
    var flag: String {
        guard let code = countryCode?.uppercased(), code.count == 2 else { return "🌐" }
        return String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) }))
    }
}

nonisolated struct TorrentFile: Decodable, Equatable, Sendable {
    let index: Int
    let name: String
    let size: Int64
    let progress: Double
    let priority: Int
    /// Первая и последняя части, в которых лежит файл.
    let pieceRange: [Int]?
}

nonisolated struct Tracker: Decodable, Equatable, Identifiable, Sendable {
    let url: String
    let status: Int
    let msg: String
    let numSeeds: Int
    let numLeeches: Int

    var id: String { url }
    /// DHT, PeX и LSD движок отдаёт в том же списке как `** [DHT] **`.
    var isPseudo: Bool { url.hasPrefix("** [") }
}

/// Сведения о торренте до добавления.
nonisolated struct Metadata: Decodable, Equatable, Sendable {
    struct Info: Decodable, Equatable, Sendable {
        struct File: Decodable, Equatable, Sendable {
            let path: String
            let length: Int64
        }
        let name: String
        let length: Int64
        let files: [File]
    }

    let hash: String?
    let infohashV1: String?
    let infohashV2: String?
    let info: Info?

    /// Ссылка, по которой движок найдёт уже разобранный им торрент.
    var magnet: String? {
        var topics: [String] = []
        if let v1 = infohashV1, !v1.isEmpty { topics.append("xt=urn:btih:\(v1)") }
        if let v2 = infohashV2, !v2.isEmpty { topics.append("xt=urn:btmh:1220\(v2)") }
        return topics.isEmpty ? nil : "magnet:?" + topics.joined(separator: "&")
    }
}
