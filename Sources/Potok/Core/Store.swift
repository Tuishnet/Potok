import AppKit
import Observation

struct AddRequest: Identifiable {
    enum Source {
        case empty
        /// `plugin` — плагин поиска, который умеет скачать торрент со своего сайта.
        case link(String, plugin: String? = nil)
        case file(URL)
    }
    let id = UUID()
    let source: Source
}

struct SpeedSample: Identifiable, Equatable {
    let id: Int
    let download: Int64
    let upload: Int64
}

/// Состояние приложения: список раздач, скорость и действия над ними.
@Observable
final class Store {
    let engine: Engine
    let search = SearchModel()
    let rss = RSSModel()
    private let notifier = Notifier()

    private(set) var torrents: [Torrent] = []
    private(set) var transfer = TransferInfo()
    private(set) var history: [SpeedSample] = []
    private(set) var isLoaded = false
    private(set) var categories: [Category] = []
    private(set) var tags: [String] = []
    var slowMode: Bool { transfer.useAltSpeedLimits }

    var selection: Set<String> = []
    var addRequest: AddRequest?
    var sheet: ActionSheet?
    var errorMessage: String?
    /// Открывает главное окно; действие даёт SwiftUI.
    @ObservationIgnored var showWindow: (() -> Void)?

    @ObservationIgnored private var queue: [AddRequest] = []
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private var sampleID = 0

    init(engine: Engine = Engine()) {
        self.engine = engine
    }

    var selected: [Torrent] { torrents.filter { selection.contains($0.hash) } }

    func count(_ filter: Filter) -> Int { torrents.count(where: filter.matches) }

    // MARK: Жизненный цикл

    func launch() {
        guard polling == nil else { return }
        notifier.onOpen = { [weak self] hash in
            self?.selection = [hash]
            self?.activate()
        }
        notifier.activate()
        polling = Task {
            await engine.start()
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// `wait` — дождаться полной остановки движка, а не оставлять его заканчивать в фоне.
    func shutdown(wait: Bool) async {
        polling?.cancel()
        if wait { await engine.stop() } else { await engine.release() }
    }

    func activate() {
        showWindow?()
        NSApp.activate()
    }

    func refresh() async {
        guard let api = engine.api else { return }
        do {
            async let list = api.torrents()
            async let state = api.overview()
            let (newList, overview) = try await (list, state)
            let newTransfer = overview.serverState

            if isLoaded {
                let done = Self.finished(old: torrents, new: newList)
                done.forEach(notifier.finished)
                if !done.isEmpty, newList.allSatisfy({ $0.isComplete || $0.phase.isStopped }) { allFinished() }
            }
            if torrents != newList { torrents = newList }
            if transfer != newTransfer { transfer = newTransfer }
            if categories != overview.categories { categories = overview.categories }
            if tags != overview.tags { tags = overview.tags }
            isLoaded = true
            selection.formIntersection(newList.map(\.hash))
            sampleID += 1
            history = history.suffix(59) + [SpeedSample(id: sampleID, download: newTransfer.dlInfoSpeed, upload: newTransfer.upInfoSpeed)]
            updateSleepPrevention()
        } catch {
            // движок перезапускается или занят — следующий опрос через секунду
        }
    }

    /// Раздачи, которые докачались между двумя опросами. Перепроверка готовых файлов не считается.
    nonisolated static func finished(old: [Torrent], new: [Torrent]) -> [Torrent] {
        let before = Dictionary(old.map { ($0.hash, $0) }, uniquingKeysWith: { a, _ in a })
        return new.filter { torrent in
            guard torrent.isComplete, torrent.phase != .checking, let was = before[torrent.hash] else { return false }
            return !was.isComplete && was.phase != .checking
        }
    }

    private func updateSleepPrevention() {
        let wanted = UserDefaults.standard.bool(forKey: SettingsKey.preventSleep)
            && torrents.contains { $0.phase == .downloading }
        if wanted, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "Идёт загрузка")
        } else if !wanted, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }

    /// Что сделать, когда всё скачается. Действует один раз, до выхода из приложения.
    var whenFinished = FinishAction.nothing

    private func allFinished() {
        let action = whenFinished
        whenFinished = .nothing
        switch action {
        case .nothing: break
        case .quit: NSApp.terminate(nil)
        case .sleep:
            do { try Process.run(URL(filePath: "/usr/bin/pmset"), arguments: ["sleepnow"]) } catch { errorMessage = error.localizedDescription }
        }
    }

    // MARK: Действия

    func command(_ name: String, _ hashes: Set<String>, _ parameters: [String: String] = [:]) {
        perform { try await $0.command(name, Array(hashes), parameters) }
    }

    func perform(_ action: @escaping (API) async throws -> Void) {
        Task {
            guard let api = engine.api else {
                errorMessage = "Движок ещё не запущен."
                return
            }
            do {
                try await action(api)
                await refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func start(_ hashes: Set<String>) { perform { try await $0.start(Array(hashes)) } }
    func pause(_ hashes: Set<String>) { perform { try await $0.stop(Array(hashes)) } }
    func startAll() { perform { try await $0.start(["all"]) } }
    func pauseAll() { perform { try await $0.stop(["all"]) } }
    func toggleSlowMode() {
        let on = !slowMode
        perform { try await $0.setSlowMode(on) }
    }

    func delete(_ hashes: Set<String>, files: Bool) {
        selection.subtract(hashes)
        perform { try await $0.delete(Array(hashes), files: files) }
    }

    func reveal(_ torrent: Torrent) {
        let content = URL(filePath: torrent.contentPath)
        if !torrent.contentPath.isEmpty, FileManager.default.fileExists(atPath: content.path) {
            NSWorkspace.shared.activateFileViewerSelecting([content])
        } else if !NSWorkspace.shared.open(URL(filePath: torrent.currentFolder)) {
            errorMessage = "Папки пока нет: загрузка ещё не началась."
        }
    }

    // MARK: Добавление

    func open(_ urls: [URL]) {
        let requests: [AddRequest] = urls.compactMap { url in
            if url.isFileURL {
                return url.pathExtension.lowercased() == "torrent" ? AddRequest(source: .file(url)) : nil
            }
            return url.scheme?.lowercased() == "magnet" ? AddRequest(source: .link(url.absoluteString)) : nil
        }
        guard !requests.isEmpty else { return }
        enqueue(requests)
        activate()
    }

    func addFromClipboard() {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        enqueue([AddRequest(source: Self.isLink(text) ? .link(text) : .empty)])
        activate()
    }

    func enqueue(_ requests: [AddRequest]) {
        queue += requests
        if addRequest == nil { nextRequest() }
    }

    func nextRequest() {
        addRequest = queue.isEmpty ? nil : queue.removeFirst()
    }

    nonisolated static func isLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let scheme = URL(string: text)?.scheme?.lowercased() else { return false }
        return switch scheme {
        case "magnet": text.contains("xt=urn:bt")
        case "http", "https": true
        default: false
        }
    }
}

nonisolated enum FinishAction: String, CaseIterable, Identifiable, Sendable {
    case nothing, quit, sleep
    var id: String { rawValue }
    var title: String {
        switch self {
        case .nothing: "Ничего не делать"
        case .quit: "Закрыть «Поток»"
        case .sleep: "Усыпить Mac"
        }
    }
}

nonisolated enum SettingsKey {
    static let preventSleep = "preventSleep"
    static let menuBarSpeed = "menuBarSpeed"
    static let sort = "sort"
}
