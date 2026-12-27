import SwiftUI

nonisolated struct SearchPlugin: Decodable, Identifiable, Equatable, Sendable {
    struct Kind: Decodable, Equatable, Hashable, Sendable { let id: String; let name: String }
    let name: String
    let fullName: String
    let version: String
    let url: String
    let enabled: Bool
    let supportedCategories: [Kind]
    var id: String { name }
}

nonisolated struct SearchHit: Decodable, Identifiable, Equatable, Sendable {
    let fileName: String
    let fileUrl: String
    let fileSize: Int64
    let nbSeeders: Int
    let nbLeechers: Int
    let engineName: String
    let siteUrl: String
    let descrLink: String
    let pubDate: Int64
    var id: String { engineName + "\n" + fileUrl + "\n" + fileName }
}

/// Поиск живёт отдельно от окна: результаты не пропадают, когда уходишь к раздачам.
@Observable
final class SearchModel {
    var text = ""
    var category = "all"
    var plugin = "enabled"
    private(set) var plugins: [SearchPlugin] = []
    private(set) var hits: [SearchHit] = []
    private(set) var isRunning = false
    private(set) var hasSearched = false

    @ObservationIgnored private var job: Int?
    @ObservationIgnored private var task: Task<Void, Never>?

    private struct Page: Decodable { let status: String; let results: [SearchHit]; let total: Int }

    var kinds: [SearchPlugin.Kind] {
        let used = plugins.filter { plugin == "enabled" ? $0.enabled : plugin == "all" || $0.name == plugin }
        let all = Set(used.flatMap(\.supportedCategories)).filter { $0.id != "all" }
        return all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func loadPlugins(_ api: API?) async {
        if let data = try? await api?.get("search/plugins"), let list = try? API.decoder.decode([SearchPlugin].self, from: data), list != plugins {
            plugins = list.sorted { $0.fullName.localizedStandardCompare($1.fullName) == .orderedAscending }
        }
    }

    func start(_ store: Store) {
        let pattern = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty, let api = store.engine.api else { return }
        let old = job
        task?.cancel()
        job = nil
        hits = []
        isRunning = true
        hasSearched = true
        task = Task {
            defer { if !Task.isCancelled { isRunning = false } }
            do {
                if let old { _ = try? await api.post("search/delete", ["id": "\(old)"]) }
                let reply = try await api.post("search/start", ["pattern": pattern, "category": category, "plugins": plugin])
                let id = try JSONDecoder().decode(JSONValue.self, from: reply)["id"].int
                if Task.isCancelled {
                    _ = try? await api.post("search/delete", ["id": "\(id)"])
                    return
                }
                job = id
                var offset = 0
                var seen = Set<String>()
                while !Task.isCancelled {
                    let page = try API.decoder.decode(Page.self, from: await api.get("search/results", ["id": "\(id)", "offset": "\(offset)"]))
                    if Task.isCancelled { return }
                    offset += page.results.count
                    hits += page.results.filter { seen.insert($0.id).inserted }
                    if page.status != "Running", offset >= page.total { break }
                    try await Task.sleep(for: .milliseconds(700))
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { store.errorMessage = error.localizedDescription }
            }
        }
    }

    func stop(_ store: Store) {
        guard let job else { return }
        store.perform { try await $0.post("search/stop", ["id": "\(job)"]) }
    }
}

struct SearchView: View {
    @Environment(Store.self) private var store
    @State private var order = [KeyPathComparator(\SearchHit.nbSeeders, order: .reverse)]
    @State private var selection: Set<String> = []
    @State private var filter = ""
    @State private var minimumSeeds = 0
    @State private var showPlugins = false

    private var rows: [SearchHit] {
        store.search.hits
            .filter { $0.nbSeeders >= minimumSeeds && (filter.isEmpty || $0.fileName.localizedStandardContains(filter)) }
            .sorted(using: order)
    }

    var body: some View {
        @Bindable var model = store.search
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Что ищем?", text: $model.text)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .onSubmit { model.start(store) }
                Picker("Раздел", selection: $model.category) {
                    Text("Всё").tag("all")
                    ForEach(model.kinds, id: \.id) { Text($0.name).tag($0.id) }
                }
                .labelsHidden().fixedSize()
                Picker("Где искать", selection: $model.plugin) {
                    Text("Включённые").tag("enabled")
                    Text("Все плагины").tag("all")
                    ForEach(model.plugins) { Text($0.fullName).tag($0.name) }
                }
                .labelsHidden().fixedSize()
                if model.isRunning {
                    Button("Остановить") { model.stop(store) }.buttonStyle(.glass)
                } else {
                    Button("Найти") { model.start(store) }.buttonStyle(.glassProminent).disabled(model.text.isEmpty || model.plugins.isEmpty)
                }
            }
            .controlSize(.large)
            .padding(14)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !model.hits.isEmpty {
                HStack(spacing: 14) {
                    TextField("Отобрать по названию", text: $filter).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                    Stepper("Раздают от \(minimumSeeds)", value: $minimumSeeds, in: 0...1000)
                    Spacer()
                    if model.isRunning { ProgressView().controlSize(.small) }
                    Text("Показано \(rows.count) из \(model.hits.count)").foregroundStyle(.secondary)
                    Button("Скачать", systemImage: "arrow.down.circle") { download(selection) }
                        .buttonStyle(.glassProminent).disabled(selection.isEmpty)
                }
                .padding(12)
            }
        }
        .navigationTitle("Поиск")
        .toolbar {
            Button("Плагины", systemImage: "puzzlepiece.extension") { showPlugins = true }.help("Плагины поиска")
        }
        .sheet(isPresented: $showPlugins) { PluginsView() }
        .poll(every: 5) { await store.search.loadPlugins(store.engine.api) }
        .onChange(of: model.plugin) { if model.category != "all", !model.kinds.contains(where: { $0.id == model.category }) { model.category = "all" } }
    }

    @ViewBuilder private var content: some View {
        let model = store.search
        if model.plugins.isEmpty {
            ContentUnavailableView {
                Label("Нужны плагины", systemImage: "puzzlepiece.extension")
            } description: {
                Text("Каждый плагин умеет искать на одном сайте. Сам «Поток» никаких сайтов не добавляет.")
            } actions: {
                Button("Настроить плагины") { showPlugins = true }.buttonStyle(.glassProminent)
            }
        } else if model.hits.isEmpty {
            if model.isRunning {
                ProgressView("Ищу…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(model.hasSearched ? "Ничего не нашлось" : "Введи запрос", systemImage: "magnifyingglass")
            }
        } else {
            Table(rows, selection: $selection, sortOrder: $order) {
                TableColumn("Название", value: \.fileName) { Text(verbatim: $0.fileName).help($0.fileName) }.width(min: 200, ideal: 380)
                TableColumn("Размер", value: \.fileSize) { Text($0.fileSize > 0 ? Format.bytes($0.fileSize) : "—").monospacedDigit() }.width(80)
                TableColumn("Раздают", value: \.nbSeeders) { Text($0.nbSeeders >= 0 ? "\($0.nbSeeders)" : "—").monospacedDigit().foregroundStyle(.green) }.width(70)
                TableColumn("Качают", value: \.nbLeechers) { Text($0.nbLeechers >= 0 ? "\($0.nbLeechers)" : "—").monospacedDigit() }.width(65)
                TableColumn("Где", value: \.engineName) { Text(verbatim: $0.engineName) }.width(min: 70, ideal: 100)
                TableColumn("Дата", value: \.pubDate) { Text(Format.day($0.pubDate) ?? "—") }.width(90)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if !ids.isEmpty {
                    Button("Скачать", systemImage: "arrow.down.circle") { download(ids) }
                    Button("Открыть страницу", systemImage: "safari") { chosen(ids).forEach { Panels.openWeb($0.descrLink) } }
                    Divider()
                    Button("Скопировать ссылку") { Panels.copy(chosen(ids).map(\.fileUrl).joined(separator: "\n")) }
                    Button("Скопировать название") { Panels.copy(chosen(ids).map(\.fileName).joined(separator: "\n")) }
                }
            } primaryAction: { download($0) }
        }
    }

    private func chosen(_ ids: Set<String>) -> [SearchHit] { rows.filter { ids.contains($0.id) } }

    private func download(_ ids: Set<String>) {
        let hits = chosen(ids).filter { Store.isLink($0.fileUrl) }
        guard !hits.isEmpty else {
            store.errorMessage = String(localized: "Плагин отдал ссылку, которую нельзя открыть.")
            return
        }
        store.enqueue(hits.map { hit in
            // сайт может требовать вход или особую загрузку, это умеет только его плагин
            let plugin = hit.fileUrl.lowercased().hasPrefix("magnet:") ? nil : store.search.plugins.first { $0.name == hit.engineName || $0.fullName == hit.engineName }?.name
            return AddRequest(source: .link(hit.fileUrl, plugin: plugin))
        })
    }
}

private struct PluginsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Плагины поиска").font(.title3.weight(.semibold))
            List(store.search.plugins) { plugin in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(plugin.fullName) \(plugin.version)")
                        Text(verbatim: plugin.url).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Включён", isOn: Binding { plugin.enabled } set: { on in
                        run("search/enablePlugin", ["names": plugin.name, "enable": on ? "true" : "false"])
                    })
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    Button("Удалить", systemImage: "trash") { run("search/uninstallPlugin", ["names": plugin.name]) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            .frame(height: 240)
            .clipShape(.rect(cornerRadius: 12))
            .overlay { if store.search.plugins.isEmpty { ContentUnavailableView("Пока ни одного", systemImage: "puzzlepiece.extension") } }
            HStack {
                TextField("https://…/plugin.py", text: $address).textFieldStyle(.roundedBorder)
                Button("Установить") {
                    run("search/installPlugin", ["sources": address.trimmingCharacters(in: .whitespaces)])
                    address = ""
                }
                .disabled(URL(string: address.trimmingCharacters(in: .whitespaces))?.scheme?.lowercased() != "https")
                Button("Из файла…") {
                    Task { if let url = await Panels.open(files: true) { run("search/installPlugin", ["sources": url.path]) } }
                }
            }
            Label("Плагин — это программа на Python, она выполняется на твоём Mac. Ставь только те, которым доверяешь.", systemImage: "exclamationmark.shield")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Список плагинов") { Panels.openWeb("https://github.com/qbittorrent/search-plugins/wiki/Unofficial-search-plugins") }
                Button("Обновить все") { run("search/updatePlugins", [:]) }.disabled(store.search.plugins.isEmpty)
                Spacer()
                Button("Готово") { dismiss() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 600)
        .poll(every: 1.5) { await store.search.loadPlugins(store.engine.api) }
    }

    private func run(_ path: String, _ form: [String: String]) {
        store.perform {
            try await $0.post(path, form)
            await store.search.loadPlugins($0)
        }
    }
}
