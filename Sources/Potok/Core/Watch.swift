import AppKit
import UniformTypeIdentifiers

/// «Смотреть»: качает видео по порядку и открывает его, когда готово начало.
nonisolated enum Watch {
    private static let extensions: Set = ["mkv", "mp4", "m4v", "mov", "avi", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg", "ogv"]

    static func isVideo(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }

    /// Самое большое видео: обычно это сам фильм, а не отрывок.
    static func main(_ files: [TorrentFile]) -> TorrentFile? { files.filter { isVideo($0.name) }.max { $0.size < $1.size } }

    /// Готово ли начало: 2 % файла, но не меньше 20 МБ, и последняя часть — в ней у многих видео оглавление.
    static func isReady(states: [Int], range: ClosedRange<Int>, pieceSize: Int64) -> Bool {
        guard range.lowerBound >= 0, range.upperBound < states.count, pieceSize > 0 else { return false }
        let head = max(range.count / 50, Int((20_000_000 + pieceSize - 1) / pieceSize))
        return states[range].prefix(head).allSatisfy { $0 == 2 } && states[range.upperBound] == 2
    }

    /// Файлы, отложенные ради видео: номер → прежний приоритет.
    struct SetAside: Codable, Equatable {
        let video: Int
        var files: [Int: Int]
    }

    /// Что отложить, чтобы нужное видео качалось первым. `earlier` — уже отложенное ради другого видео этой раздачи.
    static func setAside(_ files: [TorrentFile], for video: TorrentFile, earlier: SetAside?) -> SetAside {
        var waiting: [Int: Int] = [:]
        for file in files where file.index != video.index && file.progress < 1 {
            let priority = file.priority > 0 ? file.priority : earlier?.files[file.index] ?? 0
            if priority > 0 { waiting[file.index] = priority }
        }
        return SetAside(video: video.index, files: waiting)
    }

    /// Незаконченный файл движок может держать с добавкой `.!qB`; плеер тогда выбираем по настоящему имени.
    @MainActor static func open(_ url: URL) async -> Bool {
        if FileManager.default.fileExists(atPath: url.path) { return NSWorkspace.shared.open(url) }
        let partial = url.appendingPathExtension("!qB")
        guard FileManager.default.fileExists(atPath: partial.path), let type = UTType(filenameExtension: url.pathExtension),
              let player = NSWorkspace.shared.urlForApplication(toOpen: type) else { return false }
        return (try? await NSWorkspace.shared.open([partial], withApplicationAt: player, configuration: .init())) != nil
    }
}

extension Store {
    func watch(_ torrent: Torrent, file index: Int? = nil) {
        let hash = torrent.hash
        perform { [self] api in
            let files = try await api.files(hash)
            guard let file = index.flatMap({ index in files.first { $0.index == index } }) ?? Watch.main(files) else {
                errorMessage = String(localized: "В этой раздаче нет видео.")
                return
            }
            if file.progress < 1 {
                // Максимальный приоритет не годится: такие части движок берёт вразброс. А по порядку он идёт
                // через всю раздачу, поэтому остальные файлы ждут, пока не докачается видео.
                let waiting = Watch.setAside(files, for: file, earlier: setAside[hash])
                // сначала само видео: иначе опрос движка решит, что его отключили, и забудет отложенные файлы
                try await api.setPriority(hash, files: [file.index], priority: 1)
                setAside[hash] = waiting.files.isEmpty ? nil : waiting
                if !waiting.files.isEmpty { try await api.setPriority(hash, files: Array(waiting.files.keys), priority: 0) }
                if !torrent.seqDl { try await api.command("toggleSequentialDownload", [hash]) }
                if !torrent.fLPiecePrio { try await api.command("toggleFirstLastPiecePrio", [hash]) }
                if torrent.phase.isStopped { try await api.start([hash]) }
            }
            watching[hash] = file.index
            Task { await openWhenReady(hash, file) }
        }
    }

    func stopWatching(_ hash: String) {
        watching[hash] = nil
        perform { [self] in try await restore(hash, $0) }
    }

    /// Возвращает отложенные файлы, когда видео докачалось. Вызывается при каждом опросе движка.
    func restoreSetAside(_ api: API) async {
        for (hash, waiting) in setAside {
            guard torrents.contains(where: { $0.hash == hash }) else {
                setAside[hash] = nil
                continue
            }
            guard let video = try? await api.files(hash).first(where: { $0.index == waiting.video }) else { continue }
            if video.progress >= 1 || video.priority == 0 { try? await restore(hash, api) }
        }
    }

    private func restore(_ hash: String, _ api: API) async throws {
        guard let waiting = setAside[hash] else { return }
        // что пользователь за это время включил сам, не трогаем
        let still = Set(try await api.files(hash).filter { $0.priority == 0 }.map(\.index))
        for (priority, files) in Dictionary(grouping: waiting.files.filter { still.contains($0.key) }, by: \.value) {
            try await api.setPriority(hash, files: files.map(\.key), priority: priority)
        }
        setAside[hash] = nil
    }

    private func openWhenReady(_ hash: String, _ file: TorrentFile) async {
        defer { if watching[hash] == file.index { watching[hash] = nil } }
        while watching[hash] == file.index {
            guard let torrent = torrents.first(where: { $0.hash == hash }) else { return }
            var ready = file.progress >= 1 || torrent.isComplete
            if !ready, let range = file.pieceRange, range.count == 2, range[0] <= range[1],
               let states = try? await engine.api?.json("torrents/pieceStates", ["hash": hash]).array.map(\.int) {
                ready = Watch.isReady(states: states, range: range[0]...range[1], pieceSize: torrent.pieceSize)
            }
            if ready, watching[hash] == file.index {
                if await !Watch.open(URL(filePath: torrent.currentFolder).appending(path: file.name)) {
                    errorMessage = String(localized: "Не получилось открыть видео. Проверь, есть ли плеер для таких файлов.")
                }
                return
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}
