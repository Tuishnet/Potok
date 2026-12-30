import AppKit
import SwiftUI

extension Phase {
    var color: Color {
        switch self {
        case .downloading, .metadata: .accentColor
        case .seeding, .finished: .green
        case .paused, .waiting: .secondary
        case .checking, .moving: .orange
        case .missing, .error: .red
        }
    }

    var symbol: String {
        switch self {
        case .downloading: "arrow.down"
        case .metadata: "magnifyingglass"
        case .seeding: "arrow.up"
        case .finished: "checkmark"
        case .paused: "pause.fill"
        case .waiting: "hourglass"
        case .checking: "arrow.triangle.2.circlepath"
        case .moving: "folder"
        case .missing, .error: "exclamationmark"
        }
    }
}

struct TorrentRow: View {
    @Environment(Store.self) private var store
    let torrent: Torrent

    var body: some View {
        HStack(spacing: 14) {
            StatusRing(phase: torrent.phase, progress: torrent.progress)
            VStack(alignment: .leading, spacing: 5) {
                Text(torrent.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !torrent.isComplete {
                    ProgressView(value: min(max(torrent.progress, 0), 1))
                        .progressViewStyle(.linear)
                        .tint(torrent.phase.color)
                }
                Text(details)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(torrent.phase.isProblem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                if torrent.dlspeed > 0 { speed(torrent.dlspeed, "arrow.down", .accentColor) }
                if torrent.upspeed > 0 { speed(torrent.upspeed, "arrow.up", .green) }
            }
            .frame(width: 96, alignment: .trailing)
        }
        .padding(.vertical, 6)
        // иначе разделитель начинается от подписи скорости справа
        .alignmentGuide(.listRowSeparatorLeading) { _ in 48 }
        .accessibilityElement(children: .combine)
    }

    private func speed(_ value: Int64, _ symbol: String, _ color: Color) -> some View {
        Label(Format.speed(value), systemImage: symbol)
            .labelIconToTitleSpacing(3)
            .font(.caption.monospacedDigit())
            .foregroundStyle(color)
            .contentTransition(.numericText())
    }

    private var details: String {
        var parts = [torrent.phase.title]
        if !torrent.hasMetadata { return parts[0] }
        if store.watching[torrent.hash] != nil { parts[0] = String(localized: "Скоро можно смотреть") }
        if torrent.priority > 0, !torrent.isComplete { parts[0] += " (\(Format.isEnglish ? "#" : "№")\(torrent.priority))" }
        if torrent.isComplete {
            parts += [Format.bytes(torrent.size), String(localized: "рейтинг \(Format.ratio(torrent.ratio))")]
        } else {
            parts += [String(localized: "\(Format.bytes(torrent.completed)) из \(Format.bytes(torrent.size))"), Format.percent(torrent.progress)]
            if torrent.phase == .downloading, let eta = Format.eta(torrent.eta) { parts.append(String(localized: "ещё \(eta)")) }
        }
        if !torrent.category.isEmpty { parts.append(torrent.category) }
        parts += torrent.tagList.map { "#" + $0 }
        return parts.joined(separator: " · ")
    }
}

struct StatusRing: View {
    let phase: Phase
    let progress: Double
    /// Внутри `Form` анимацию надо выключать: на каждом её кадре форма пересчитывает раскладку всех строк.
    var isAnimated = true

    var body: some View {
        ZStack {
            Circle().fill(phase.color.opacity(0.12))
            Circle().stroke(phase.color.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(phase.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // только на целых процентах: иначе кольцо анимировалось бы без остановки
                .animation(isAnimated ? .smooth : nil, value: Int(progress * 100))
            Image(systemName: phase.symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(phase.color)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }
}

/// Для раздачи целиком: видео выбирается само.
struct WatchButton: View {
    @Environment(Store.self) private var store
    let torrent: Torrent

    var body: some View {
        if store.watching[torrent.hash] != nil {
            Button("Не ждать просмотра", systemImage: "xmark.circle") { store.stopWatching(torrent.hash) }
        } else {
            Button("Смотреть", systemImage: "play.rectangle") { store.watch(torrent) }
                .disabled(!torrent.hasMetadata)
                .help("Скачать видео по порядку и открыть, как только будет готово начало")
        }
    }
}

struct TorrentMenu: View {
    @Environment(Store.self) private var store
    let hashes: Set<String>
    let onDelete: () -> Void

    var body: some View {
        let torrents = store.torrents.filter { hashes.contains($0.hash) }
        let only = torrents.count == 1 ? torrents.first : nil

        if torrents.contains(where: { $0.phase.isStopped || $0.phase.isProblem }) {
            Button("Продолжить", systemImage: "play") { store.start(hashes) }
        }
        if torrents.contains(where: { !$0.phase.isStopped }) {
            Button("Пауза", systemImage: "pause") { store.pause(hashes) }
        }
        flag(String(localized: "Качать без очереди и лимитов"), "forward", torrents, \.forceStart, "setForceStart")
        Divider()
        if let only {
            WatchButton(torrent: only)
            Button("Показать в Finder", systemImage: "folder") { store.reveal(only) }
            Button("Переименовать…", systemImage: "pencil") {
                store.sheet = .text(TextPrompt(title: String(localized: "Название раздачи"), hint: String(localized: "Файлы на диске не переименуются."), text: only.name) { name in
                    store.perform { try await $0.post("torrents/rename", ["hash": only.hash, "name": name]) }
                })
            }
        }
        Button("Переместить файлы…", systemImage: "folder.badge.gearshape") {
            Task {
                if let url = await Panels.open(folders: true) { store.command("setLocation", hashes, ["location": url.path]) }
            }
        }
        Menu("Категория", systemImage: "square.grid.2x2") {
            Button("Новая…") { store.sheet = .category(Category(), isNew: true, assign: hashes) }
            Button("Без категории") { store.command("setCategory", hashes, ["category": ""]) }
            Divider()
            ForEach(store.categories) { category in
                Toggle(category.name, isOn: Binding { torrents.allSatisfy { $0.category == category.name } } set: { _ in
                    store.command("setCategory", hashes, ["category": category.name])
                })
            }
        }
        Menu("Метки", systemImage: "tag") {
            Button("Новая…") {
                store.sheet = .text(TextPrompt(title: String(localized: "Новая метка"), hint: String(localized: "Несколько меток можно перечислить через запятую.")) { tags in
                    store.command("addTags", hashes, ["tags": tags])
                })
            }
            if torrents.contains(where: { !$0.tags.isEmpty }) {
                Button("Снять все") { store.command("removeTags", hashes) }
            }
            Divider()
            ForEach(store.tags, id: \.self) { tag in
                let isOn = torrents.allSatisfy { $0.tagList.contains(tag) }
                Toggle(tag, isOn: Binding { isOn } set: { _ in store.command(isOn ? "removeTags" : "addTags", hashes, ["tags": tag]) })
            }
        }
        Button("Лимиты…", systemImage: "gauge.with.dots.needle.33percent") { store.sheet = .limits(torrents) }
        if store.transfer.queueing {
            Menu("Очередь", systemImage: "list.number") {
                Button("В самое начало") { store.command("topPrio", hashes) }
                Button("Выше") { store.command("increasePrio", hashes) }
                Button("Ниже") { store.command("decreasePrio", hashes) }
                Button("В самый конец") { store.command("bottomPrio", hashes) }
            }
        }
        Divider()
        Menu("Ещё", systemImage: "ellipsis.circle") {
            toggle(String(localized: "Качать по порядку"), torrents, \.seqDl, "toggleSequentialDownload")
            toggle(String(localized: "Сначала первая и последняя части"), torrents, \.fLPiecePrio, "toggleFirstLastPiecePrio")
            flag(String(localized: "Супер-раздача"), nil, torrents, \.superSeeding, "setSuperSeeding")
            flag(String(localized: "Папка по категории"), nil, torrents, \.autoTmm, "setAutoManagement", parameter: "enable")
            Divider()
            Button("Перепроверить файлы") { store.command("recheck", hashes) }
            Button("Обновить источники") { store.command("reannounce", hashes) }
            Button("Комментарий…") {
                store.sheet = .text(TextPrompt(title: String(localized: "Комментарий"), text: only?.comment ?? "", isMultiline: true, allowsEmpty: true) { text in
                    store.command("setComment", hashes, ["comment": text])
                })
            }
            if let only {
                Button("Сохранить .torrent…") { export(only) }.disabled(!only.hasMetadata)
            }
        }
        Menu("Скопировать", systemImage: "doc.on.doc") {
            copy(String(localized: "Magnet-ссылку"), torrents, \.magnetUri)
            copy(String(localized: "Название"), torrents, \.name)
            copy(String(localized: "Путь к файлам"), torrents, \.contentPath)
            copy(String(localized: "Хеш v1"), torrents, \.infohashV1)
            copy(String(localized: "Хеш v2"), torrents, \.infohashV2)
            copy(String(localized: "Комментарий"), torrents, \.comment)
        }
        Divider()
        Button("Удалить…", systemImage: "trash", role: .destructive, action: onDelete)
    }

    /// Команда, которая сама переключает состояние.
    private func toggle(_ title: String, _ torrents: [Torrent], _ value: KeyPath<Torrent, Bool>, _ command: String) -> some View {
        let isOn = torrents.allSatisfy { $0[keyPath: value] }
        return Toggle(title, isOn: Binding { isOn } set: { _ in
            // у раздач может быть разное состояние: трогаем только те, где его нужно поменять
            store.command(command, Set(torrents.filter { $0[keyPath: value] == isOn }.map(\.hash)))
        })
    }

    private func flag(_ title: String, _ symbol: String?, _ torrents: [Torrent], _ value: KeyPath<Torrent, Bool>, _ command: String, parameter: String = "value") -> some View {
        let isOn = torrents.allSatisfy { $0[keyPath: value] }
        return Toggle(isOn: Binding { isOn } set: { _ in store.command(command, hashes, [parameter: isOn ? "false" : "true"]) }) {
            if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        }
    }

    @ViewBuilder private func copy(_ title: String, _ torrents: [Torrent], _ value: KeyPath<Torrent, String>) -> some View {
        let text = torrents.map { $0[keyPath: value] }.filter { !$0.isEmpty }.joined(separator: "\n")
        if !text.isEmpty { Button(title) { Panels.copy(text) } }
    }

    private func export(_ torrent: Torrent) {
        store.perform { api in
            let data = try await api.get("torrents/export", ["hash": torrent.hash])
            if let url = await Panels.save(name: torrent.name + ".torrent") { try data.write(to: url) }
        }
    }
}
