import SwiftUI

enum SidebarItem: Hashable {
    case filter(Filter)
    case category(String), tag(String), tracker(String)
    case search, rss, creator, log

    var isList: Bool {
        switch self {
        case .search, .rss, .creator, .log: false
        default: true
        }
    }

    var title: String {
        switch self {
        case .filter(let filter): filter.title
        case .category(let name): name.isEmpty ? String(localized: "Без категории") : name
        case .tag(let name): name.isEmpty ? String(localized: "Без меток") : name
        case .tracker(let host): host.isEmpty ? String(localized: "Без трекера") : host
        case .search: String(localized: "Поиск")
        case .rss: "RSS"
        case .creator: String(localized: "Создание торрента")
        case .log: String(localized: "Журнал")
        }
    }

    func matches(_ torrent: Torrent) -> Bool {
        switch self {
        case .filter(let filter): filter.matches(torrent)
        // категория включает вложенные: «Видео» показывает и «Видео/Сериалы»
        case .category(let name): torrent.category == name || (!name.isEmpty && torrent.category.hasPrefix(name + "/"))
        case .tag(let name): name.isEmpty ? torrent.tagList.isEmpty : torrent.tagList.contains(name)
        case .tracker(let host): torrent.trackerHost == host
        default: false
        }
    }
}

struct Sidebar: View {
    @Environment(Store.self) private var store
    @Binding var selection: SidebarItem?
    @AppStorage("sidebar.categories") private var showCategories = true
    @AppStorage("sidebar.tags") private var showTags = true
    @AppStorage("sidebar.trackers") private var showTrackers = false

    var body: some View {
        // карточка под списком, а не поверх: сквозь щели вокруг неё были видны обрывки строк
        VStack(spacing: 0) {
            List(selection: $selection) {
                Section("Раздачи") {
                    ForEach(Filter.allCases) { row(.filter($0), $0.symbol) }
                }
                Section("Инструменты") {
                    Label("Поиск", systemImage: "magnifyingglass").tag(SidebarItem.search)
                    Label("RSS", systemImage: "dot.radiowaves.up.forward").tag(SidebarItem.rss)
                    Label("Создание торрента", systemImage: "doc.badge.plus").tag(SidebarItem.creator)
                    Label("Журнал", systemImage: "list.bullet.rectangle").tag(SidebarItem.log)
                }
                Section("Категории", isExpanded: $showCategories) {
                    ForEach(store.categories) { category in
                        row(.category(category.name), "square.grid.2x2").contextMenu {
                            Button("Изменить…") { store.sheet = .category(category, isNew: false, assign: []) }
                            Button("Удалить категорию", role: .destructive) {
                                store.perform { try await $0.post("torrents/removeCategories", ["categories": category.name]) }
                            }
                        }
                    }
                    row(.category(""), "square.dashed")
                    Button("Новая категория…", systemImage: "plus") { store.sheet = .category(Category(), isNew: true, assign: []) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Section("Метки", isExpanded: $showTags) {
                    ForEach(store.tags, id: \.self) { tag in
                        row(.tag(tag), "tag").contextMenu {
                            Button("Удалить метку", role: .destructive) {
                                store.perform { try await $0.post("torrents/deleteTags", ["tags": tag]) }
                            }
                        }
                    }
                    row(.tag(""), "tag.slash")
                    Button("Новая метка…", systemImage: "plus") {
                        store.sheet = .text(TextPrompt(title: String(localized: "Новая метка")) { tags in
                            store.perform { try await $0.post("torrents/createTags", ["tags": tags]) }
                        })
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Section("Трекеры", isExpanded: $showTrackers) {
                    ForEach(store.counts.trackers.keys.sorted(), id: \.self) { row(.tracker($0), "antenna.radiowaves.left.and.right") }
                }
            }
            SpeedCard().padding(10)
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 225, max: 300)
    }

    private func row(_ item: SidebarItem, _ symbol: String) -> some View {
        Label(item.title, systemImage: symbol)
            .badge(count(item))
            .tag(item)
    }

    private func count(_ item: SidebarItem) -> Int {
        let counts = store.counts
        return switch item {
        case .filter(let filter): counts.filters[filter] ?? 0
        case .category(let name): counts.categories[name] ?? 0
        case .tag(let name): counts.tags[name] ?? 0
        case .tracker(let host): counts.trackers[host] ?? 0
        case .search, .rss, .creator, .log: 0
        }
    }
}
