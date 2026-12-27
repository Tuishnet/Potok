import Foundation

nonisolated struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? {
        if !message.isEmpty { return message }
        return status == 409 ? String(localized: "Такой торрент уже есть в списке или его нельзя добавить.") : String(localized: "Движок ответил ошибкой \(status).")
    }
}

/// Локальный веб-доступ движка.
nonisolated final class API: Sendable {
    private let base: URL
    private let session: URLSession

    init(port: Int, key: String) {
        base = URL(string: "http://127.0.0.1:\(port)/api/v2/")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["Authorization": "Bearer \(key)"]
        configuration.timeoutIntervalForRequest = 10
        configuration.connectionProxyDictionary = [:]  // системный прокси для локального адреса не нужен
        session = URLSession(configuration: configuration)
    }

    // MARK: Команды

    func version() async throws -> String {
        String(decoding: try await get("app/version"), as: UTF8.self)
    }

    func shutdown() async throws { try await post("app/shutdown") }

    func torrents() async throws -> [Torrent] { try decode(await get("torrents/info")) }
    /// Общее состояние движка. `rid=0` — всегда полный ответ, без накопления изменений.
    func overview() async throws -> Overview { try decode(await get("sync/maindata", ["rid": "0"])) }
    func files(_ hash: String) async throws -> [TorrentFile] { try decode(await get("torrents/files", ["hash": hash])) }
    func trackers(_ hash: String) async throws -> [Tracker] { try decode(await get("torrents/trackers", ["hash": hash])) }

    func start(_ hashes: [String]) async throws { try await post("torrents/start", ["hashes": hashes.joined(separator: "|")]) }
    func stop(_ hashes: [String]) async throws { try await post("torrents/stop", ["hashes": hashes.joined(separator: "|")]) }
    func delete(_ hashes: [String], files: Bool) async throws {
        try await post("torrents/delete", ["hashes": hashes.joined(separator: "|"), "deleteFiles": files ? "true" : "false"])
    }

    func setPriority(_ hash: String, files: [Int], priority: Int) async throws {
        try await post("torrents/filePrio", [
            "hash": hash, "id": files.map(String.init).joined(separator: "|"), "priority": "\(priority)",
        ])
    }

    func setSlowMode(_ on: Bool) async throws { try await post("transfer/setSpeedLimitsMode", ["mode": on ? "1" : "0"]) }

    func preferences() async throws -> JSONValue { try await json("app/preferences") }

    func setPreferences(_ changes: [String: JSONValue]) async throws {
        try await post("app/setPreferences", ["json": String(decoding: try JSONEncoder().encode(changes), as: UTF8.self)])
    }

    /// Команда над раздачами: `hashes` и остальные параметры.
    func command(_ name: String, _ hashes: [String], _ parameters: [String: String] = [:]) async throws {
        try await post("torrents/" + name, parameters.merging(["hashes": hashes.joined(separator: "|")]) { a, _ in a })
    }

    // MARK: Добавление

    func parse(torrentFile data: Data) async throws -> Metadata {
        let list: [Metadata] = try decode(await upload("torrents/parseMetadata", data, name: "file.torrent"))
        guard let first = list.first else { throw APIError(status: 0, message: String(localized: "Это не похоже на торрент-файл.")) }
        return first
    }

    /// Возвращает сведения сразу, если они есть; иначе движок начинает их искать, и `info` пока пуст.
    func fetchMetadata(_ source: String, plugin: String?) async throws -> Metadata {
        var form = ["source": source]
        form["downloader"] = plugin
        return try decode(await post("torrents/fetchMetadata", form))
    }

    func add(_ source: String, options: [String: String]) async throws {
        try await post("torrents/add", options.merging(["urls": source]) { _, new in new })
    }

    // MARK: Транспорт

    func get(_ path: String, _ query: [String: String] = [:]) async throws -> Data {
        try await send(query.isEmpty ? path : path + "?" + Self.encode(query), method: "GET")
    }

    @discardableResult
    func post(_ path: String, _ form: [String: String] = [:]) async throws -> Data {
        try await send(path, method: "POST", body: Data(Self.encode(form).utf8), type: "application/x-www-form-urlencoded")
    }

    /// Список адресов: движок делит его по «|» и раскодирует каждый ещё раз.
    static func urls(_ list: [String]) -> String { list.map { encode($0) }.joined(separator: "|") }

    /// Ответ как произвольный JSON, имена полей — как у движка.
    func json(_ path: String, _ query: [String: String] = [:]) async throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: await get(path, query))
    }

    @discardableResult
    func upload(_ path: String, _ data: Data, name: String) async throws -> Data {
        let boundary = UUID().uuidString
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        body += data
        body += Data("\r\n--\(boundary)--\r\n".utf8)
        return try await send(path, method: "POST", body: body, type: "multipart/form-data; boundary=\(boundary)")
    }

    private func send(_ path: String, method: String, body: Data? = nil, type: String? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: path, relativeTo: base)!)
        request.httpMethod = method
        request.httpBody = body
        if let type { request.setValue(type, forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw APIError(status: status, message: String(decoding: data.prefix(500), as: UTF8.self))
        }
        return data
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T { try Self.decoder.decode(T.self, from: data) }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func encode(_ form: [String: String]) -> String {
        form.sorted { $0.key < $1.key }.map { "\($0.key)=\(encode($0.value))" }.joined(separator: "&")
    }

    static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed)!
    }
}
