import SwiftUI

struct InspectorView: View {
    private enum Page: String, CaseIterable, Identifiable {
        case info = "Сведения", files = "Файлы", peers = "Участники", trackers = "Трекеры", web = "Веб-источники"
        var id: Self { self }
        var title: String { String(localized: .init(rawValue)) }
        var symbol: String {
            switch self {
            case .info: "info.circle"
            case .files: "doc.on.doc"
            case .peers: "person.2"
            case .trackers: "antenna.radiowaves.left.and.right"
            case .web: "globe"
            }
        }
    }

    @Environment(Store.self) private var store
    @State private var page = Page.info

    var body: some View {
        if let torrent = store.selected.first, store.selection.count == 1 {
            VStack(spacing: 0) {
                Picker("Раздел", selection: $page) {
                    ForEach(Page.allCases) { Image(systemName: $0.symbol).accessibilityLabel($0.title).help($0.title).tag($0) }
                }
                .pickerStyle(.tabs)
                .labelsHidden()
                .padding(12)
                Group {
                    switch page {
                    case .info: InfoPage(torrent: torrent)
                    case .files: FilesPage(torrent: torrent)
                    case .peers: PeersPage(torrent: torrent)
                    case .trackers: TrackersPage(hash: torrent.hash)
                    case .web: WebSeedsPage(hash: torrent.hash)
                    }
                }
                .id(torrent.hash)
            }
        } else {
            ContentUnavailableView(store.selection.isEmpty ? "Раздача не выбрана" : "Выбрано: \(store.selection.count)",
                                   systemImage: "sidebar.trailing")
        }
    }
}

extension View {
    /// Повторяет загрузку, пока вид на экране. Пока окно скрыто, пропускает; первый раз грузит всегда.
    func poll(every seconds: Double, _ action: @escaping () async -> Void) -> some View {
        task {
            await action()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                if !Task.isCancelled, Store.isOnScreen { await action() }
            }
        }
    }
}

/// Нижняя кнопка «добавить» у списков правой панели.
private struct AddBar: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, systemImage: "plus", action: action).buttonStyle(.glass).padding(10)
    }
}

// MARK: - Сведения

private struct InfoPage: View {
    @Environment(Store.self) private var store
    let torrent: Torrent
    @State private var pieces: [Int] = []

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    StatusRing(phase: torrent.phase, progress: torrent.progress, isAnimated: false).scaleEffect(1.7).padding(16)
                    Text(verbatim: torrent.name).font(.headline).multilineTextAlignment(.center).textSelection(.enabled)
                    Text(torrent.phase.title).foregroundStyle(torrent.phase.color)
                    if !pieces.isEmpty { PieceBar(states: pieces).frame(height: 10).padding(.top, 4) }
                    if torrent.hasMetadata { WatchButton(torrent: torrent).buttonStyle(.glass).padding(.top, 4) }
                }
                .frame(maxWidth: .infinity)
            }
            Section("Загрузка") {
                row(String(localized: "Готово"), String(localized: "\(Format.percent(torrent.progress)) из \(Format.bytes(torrent.size))"))
                if torrent.totalSize > torrent.size { row(String(localized: "Полный размер"), Format.bytes(torrent.totalSize)) }
                if let eta = Format.eta(torrent.eta), !torrent.isComplete { row(String(localized: "Осталось"), eta) }
                row(String(localized: "Скачано"), Format.bytes(torrent.downloaded))
                row(String(localized: "Отдано"), Format.bytes(torrent.uploaded))
                row(String(localized: "Рейтинг"), Format.ratio(torrent.ratio))
                if torrent.popularity >= 0 { row(String(localized: "Популярность"), Format.ratio(torrent.popularity)) }
                if torrent.totalWasted > 0 { row(String(localized: "Потеряно"), Format.bytes(torrent.totalWasted)) }
                if torrent.dlLimit > 0 { row(String(localized: "Предел загрузки"), Format.speed(torrent.dlLimit)) }
                if torrent.upLimit > 0 { row(String(localized: "Предел отдачи"), Format.speed(torrent.upLimit)) }
            }
            Section("Участники") {
                row(String(localized: "Раздают"), String(localized: "\(torrent.numSeeds) из \(max(torrent.numComplete, torrent.numSeeds))"))
                row(String(localized: "Качают"), String(localized: "\(torrent.numLeechs) из \(max(torrent.numIncomplete, torrent.numLeechs))"))
                row(String(localized: "Соединений"), String(localized: "\(torrent.connectionsCount) из \(torrent.connectionsLimit)"))
                if torrent.availability >= 0 { row(String(localized: "Полных копий в сети"), Format.ratio(torrent.availability)) }
                if let next = Format.eta(torrent.reannounce) { row(String(localized: "Опрос трекера через"), next) }
            }
            Section("Где и когда") {
                LabeledContent("Папка") {
                    Button((torrent.currentFolder as NSString).abbreviatingWithTildeInPath) { store.reveal(torrent) }
                        .buttonStyle(.link).lineLimit(2)
                }
                if !torrent.category.isEmpty { row(String(localized: "Категория"), torrent.category) }
                if !torrent.tags.isEmpty { row(String(localized: "Метки"), torrent.tags) }
                if let added = Format.date(torrent.addedOn) { row(String(localized: "Добавлено"), added) }
                if torrent.isComplete, let done = Format.date(torrent.completionOn) { row(String(localized: "Завершено"), done) }
                if let active = Format.eta(torrent.timeActive) { row(String(localized: "В работе"), active) }
                if let seeding = Format.eta(torrent.seedingTime) { row(String(localized: "Раздавалось"), seeding) }
                if let last = Format.date(torrent.lastActivity) { row(String(localized: "Последняя активность"), last) }
                if let seen = Format.date(torrent.seenComplete) { row(String(localized: "Полная копия была"), seen) }
            }
            Section("О торренте") {
                if torrent.piecesNum > 0 { row(String(localized: "Частей"), String(localized: "\(torrent.piecesHave) из \(torrent.piecesNum) × \(Format.bytes(torrent.pieceSize))")) }
                if let isPrivate = torrent.private { row(String(localized: "Закрытый"), isPrivate ? String(localized: "да") : String(localized: "нет")) }
                if !torrent.createdBy.isEmpty { row(String(localized: "Создан в"), torrent.createdBy) }
                if let created = Format.date(torrent.creationDate) { row(String(localized: "Создан"), created) }
                if !torrent.infohashV1.isEmpty { row(String(localized: "Хеш v1"), torrent.infohashV1) }
                if !torrent.infohashV2.isEmpty { row(String(localized: "Хеш v2"), torrent.infohashV2) }
                if !torrent.comment.isEmpty { row(String(localized: "Комментарий"), torrent.comment) }
            }
        }
        .formStyle(.grouped)
        .poll(every: 3) {
            if let list = try? await store.engine.api?.json("torrents/pieceStates", ["hash": torrent.hash]).array.map(\.int), list != pieces { pieces = list }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        InfoRow(title: title, value: value)
    }
}

/// Отдельный вид: строки, где ничего не поменялось, SwiftUI не пересчитывает.
private struct InfoRow: View {
    let title: String
    let value: String

    var body: some View {
        // verbatim: название и описание приходят из чужого торрента, разметка не нужна
        LabeledContent(title) { Text(verbatim: value).monospacedDigit().textSelection(.enabled) }
    }
}

/// Карта частей: 0 — нет, 1 — качается, 2 — есть.
struct PieceBar: View {
    let states: [Int]

    var body: some View {
        Canvas { context, size in
            let columns = max(1, min(Int(size.width), states.count))
            let width = size.width / CGFloat(columns)
            for column in 0..<columns {
                let range = states[(column * states.count / columns)..<max(column * states.count / columns + 1, (column + 1) * states.count / columns)]
                let ready = Double(range.count { $0 == 2 }) / Double(range.count)
                let color: Color = range.contains(1) ? .orange : .accentColor.opacity(0.12 + 0.88 * ready)
                context.fill(Path(CGRect(x: CGFloat(column) * width, y: 0, width: width + 0.5, height: size.height)), with: .color(color))
            }
        }
        .clipShape(.capsule)
        .accessibilityLabel("Карта частей")
        .help("Синие части скачаны, оранжевые качаются")
    }
}

// MARK: - Файлы

private struct FilesPage: View {
    @Environment(Store.self) private var store
    let torrent: Torrent
    @State private var files: [TorrentFile] = []
    @State private var nodes: [FileNode] = []

    var body: some View {
        Group {
            if nodes.isEmpty {
                ContentUnavailableView("Список файлов ещё не получен", systemImage: "doc.on.doc")
            } else {
                FileTree(nodes: nodes, selected: Set(files.filter { $0.priority > 0 }.map(\.index))) { indexes, on in
                    setPriority(indexes, on ? 1 : 0)
                } trailing: { node in
                    if let mark = mark(node) { Image(systemName: mark).foregroundStyle(.orange).help("Повышенный приоритет") }
                    Text(Format.percent(progress(node)))
                } menu: { node in
                    let url = URL(filePath: torrent.currentFolder).appending(path: node.path)
                    if node.children == nil {
                        if Watch.isVideo(node.name) { Button("Смотреть") { store.watch(torrent, file: node.indexes[0]) } }
                        Button("Открыть") { if !NSWorkspace.shared.open(url) { store.errorMessage = String(localized: "Файл ещё не скачан.") } }
                    }
                    Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Переименовать…") { rename(node) }
                    Divider()
                    Button("Максимальный приоритет") { setPriority(node.indexes, 7) }
                    Button("Высокий приоритет") { setPriority(node.indexes, 6) }
                    Button("Обычный приоритет") { setPriority(node.indexes, 1) }
                    Button("Не качать") { setPriority(node.indexes, 0) }
                }
            }
        }
        .poll(every: 2, load)
    }

    private func load() async {
        guard let list = try? await store.engine.api?.files(torrent.hash), !Task.isCancelled else { return }
        if list.map(\.name) != files.map(\.name) {
            nodes = FileNode.tree(list.map { .init(index: $0.index, path: $0.name, size: $0.size) })
        }
        if list != files { files = list }
    }

    private func setPriority(_ indexes: [Int], _ priority: Int) {
        let hash = torrent.hash
        store.perform {
            try await $0.setPriority(hash, files: indexes, priority: priority)
            await load()
        }
    }

    private func rename(_ node: FileNode) {
        let (hash, command) = (torrent.hash, node.children == nil ? "torrents/renameFile" : "torrents/renameFolder")
        store.sheet = .text(TextPrompt(title: node.children == nil ? String(localized: "Имя файла") : String(localized: "Имя папки"), hint: String(localized: "Переименуется и на диске."), text: node.name) { name in
            guard name != node.name, !name.contains("/") else { return }
            let parent = (node.path as NSString).deletingLastPathComponent
            let target = parent.isEmpty ? name : parent + "/" + name
            store.perform {
                try await $0.post(command, ["hash": hash, "oldPath": node.path, "newPath": target])
                await load()
            }
        })
    }

    private func mark(_ node: FileNode) -> String? {
        let inside = files.filter { node.indexes.contains($0.index) }
        return !inside.isEmpty && inside.allSatisfy { $0.priority >= 6 } ? "exclamationmark.circle.fill" : nil
    }

    private func progress(_ node: FileNode) -> Double {
        let inside = Set(node.indexes)
        guard node.size > 0 else { return 1 }
        return files.filter { inside.contains($0.index) }.reduce(0) { $0 + $1.progress * Double($1.size) } / Double(node.size)
    }
}

// MARK: - Участники

private struct PeersPage: View {
    @Environment(Store.self) private var store
    let torrent: Torrent
    @State private var peers: [Peer] = []

    private struct Reply: Decodable { let peers: [String: Peer]? }

    var body: some View {
        List(peers) { peer in
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(peer.flag).help(peer.country ?? "")
                    Text(verbatim: peer.address).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Format.percent(peer.progress)).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Text(verbatim: peer.client.isEmpty ? String(localized: "неизвестно") : peer.client).lineLimit(1)
                    Spacer()
                    if peer.dlSpeed > 0 { Text("↓ " + Format.speed(peer.dlSpeed)).foregroundStyle(.tint) }
                    if peer.upSpeed > 0 { Text("↑ " + Format.speed(peer.upSpeed)).foregroundStyle(.green) }
                }
                .foregroundStyle(.secondary)
            }
            .font(.caption.monospacedDigit())
            .padding(.vertical, 2)
            .help("\(peer.connection), получено \(Format.bytes(peer.downloaded)), отдано \(Format.bytes(peer.uploaded))\n\(peer.flagsDesc)")
            .contextMenu {
                Button("Скопировать адрес") { Panels.copy(peer.address) }
                Button("Заблокировать навсегда", role: .destructive) {
                    store.perform { try await $0.post("transfer/banPeers", ["peers": peer.address]) }
                }
            }
        }
        .overlay { if peers.isEmpty { ContentUnavailableView("Пока никого", systemImage: "person.2") } }
        .safeAreaInset(edge: .bottom) {
            AddBar(title: String(localized: "Добавить участника")) {
                store.sheet = .text(TextPrompt(title: String(localized: "Добавить участников"), hint: String(localized: "По одному на строку: 1.2.3.4:6881 или [адрес IPv6]:6881."), isMultiline: true) { text in
                    let list = text.split(whereSeparator: \.isWhitespace).joined(separator: "|")
                    store.command("addPeers", [torrent.hash], ["peers": list])
                })
            }
        }
        .poll(every: 2) {
            guard let api = store.engine.api,
                  let data = try? await api.get("sync/torrentPeers", ["hash": torrent.hash, "rid": "0"]),
                  let reply = try? API.decoder.decode(Reply.self, from: data) else { return }
            let list = (reply.peers ?? [:]).values.sorted {
                ($0.dlSpeed + $0.upSpeed, $1.address) > ($1.dlSpeed + $1.upSpeed, $0.address)
            }
            if list != peers { peers = list }
        }
    }
}

// MARK: - Трекеры

private struct TrackersPage: View {
    @Environment(Store.self) private var store
    let hash: String
    @State private var trackers: [Tracker] = []

    var body: some View {
        List(trackers) { tracker in
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name(tracker)).lineLimit(1).truncationMode(.middle).help(tracker.url)
                HStack {
                    Text(status(tracker.status)).foregroundStyle(tracker.status >= 4 ? .red : .secondary)
                    Spacer()
                    if tracker.numSeeds >= 0 { Text("раздают \(tracker.numSeeds), качают \(max(0, tracker.numLeeches))").foregroundStyle(.secondary) }
                }
                .font(.caption)
                if !tracker.msg.isEmpty { Text(verbatim: tracker.msg).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 3)
            .contextMenu {
                if !tracker.isPseudo {
                    Button("Опросить сейчас") { store.command("reannounce", [hash], ["urls": API.urls([tracker.url])]) }
                    Button("Изменить…") {
                        store.sheet = .text(TextPrompt(title: String(localized: "Адрес трекера"), text: tracker.url) { url in
                            edit("torrents/editTracker", ["url": tracker.url, "newUrl": url])
                        })
                    }
                    Button("Скопировать") { Panels.copy(tracker.url) }
                    Divider()
                    Button("Удалить", role: .destructive) { edit("torrents/removeTrackers", ["urls": API.urls([tracker.url])]) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            AddBar(title: String(localized: "Добавить трекеры")) {
                store.sheet = .text(TextPrompt(title: String(localized: "Добавить трекеры"), hint: String(localized: "По одному адресу на строку. Пустая строка отделяет запасную группу."), isMultiline: true) { text in
                    edit("torrents/addTrackers", ["urls": text])
                })
            }
        }
        .poll(every: 3, load)
    }

    private func load() async {
        if let list = try? await store.engine.api?.trackers(hash), list != trackers { trackers = list }
    }

    private func edit(_ path: String, _ form: [String: String]) {
        store.perform {
            try await $0.post(path, form.merging(["hash": hash]) { a, _ in a })
            await load()
        }
    }

    private func name(_ tracker: Tracker) -> String {
        tracker.isPseudo ? tracker.url.trimmingCharacters(in: CharacterSet(charactersIn: "* []")) : tracker.url
    }

    private func status(_ code: Int) -> String {
        switch code {
        case 0: String(localized: "выключен")
        case 1: String(localized: "ещё не опрошен")
        case 2: String(localized: "работает")
        case 3: String(localized: "обновляется")
        default: String(localized: "не отвечает")
        }
    }
}

// MARK: - Веб-источники

private struct WebSeedsPage: View {
    @Environment(Store.self) private var store
    let hash: String
    @State private var urls: [String] = []

    var body: some View {
        List(urls, id: \.self) { url in
            Text(verbatim: url).lineLimit(1).truncationMode(.middle).help(url)
                .contextMenu {
                    Button("Изменить…") {
                        store.sheet = .text(TextPrompt(title: String(localized: "Адрес источника"), text: url) { new in
                            edit("torrents/editWebSeed", ["origUrl": API.urls([url]), "newUrl": API.urls([new])])
                        })
                    }
                    Button("Скопировать") { Panels.copy(url) }
                    Button("Удалить", role: .destructive) { edit("torrents/removeWebSeeds", ["urls": API.urls([url])]) }
                }
        }
        .overlay {
            if urls.isEmpty {
                ContentUnavailableView("Нет веб-источников", systemImage: "globe", description: Text("Это обычные сайты, с которых тоже можно качать файлы раздачи."))
            }
        }
        .safeAreaInset(edge: .bottom) {
            AddBar(title: String(localized: "Добавить источник")) {
                store.sheet = .text(TextPrompt(title: String(localized: "Добавить веб-источники"), hint: String(localized: "По одному адресу на строку."), isMultiline: true) { text in
                    edit("torrents/addWebSeeds", ["urls": API.urls(text.split(whereSeparator: \.isWhitespace).map(String.init))])
                })
            }
        }
        .poll(every: 5, load)
    }

    private func load() async {
        if let list = try? await store.engine.api?.json("torrents/webseeds", ["hash": hash]).array.map(\.["url"].string), list != urls { urls = list }
    }

    private func edit(_ path: String, _ form: [String: String]) {
        store.perform {
            try await $0.post(path, form.merging(["hash": hash]) { a, _ in a })
            await load()
        }
    }
}
