import SwiftUI
import UniformTypeIdentifiers

struct RSSView: View {
    @Environment(Store.self) private var store
    @State private var feed: String?
    @State private var selection: Set<String> = []
    @State private var onlyUnread = false
    @State private var search = ""
    @State private var showRules = false
    @State private var removing: RSSItem?

    private var articles: [RSSArticle] {
        let all = store.rss.articles
        return all.filter {
            (feed == nil || $0.feedPath == feed || $0.feedPath.hasPrefix(feed! + "\\"))
                && (!onlyUnread || !$0.isRead || selection.contains($0.key))
                && (search.isEmpty || $0.title.localizedStandardContains(search))
        }
    }

    var body: some View {
        let model = store.rss
        VStack(spacing: 0) {
            if model.isLoaded, !model.isEnabled {
                HStack {
                    Label("Обновление лент выключено", systemImage: "pause.circle")
                    Spacer()
                    Button("Включить") { set("rss_processing_enabled", true) }.buttonStyle(.glassProminent)
                }
                .padding(12)
                .background(.orange.opacity(0.12))
            }
            if model.isLoaded, model.items.isEmpty {
                ContentUnavailableView {
                    Label("Лент пока нет", systemImage: "dot.radiowaves.up.forward")
                } description: {
                    Text("Добавь адрес RSS-ленты сайта, и новые раздачи будут появляться здесь сами.")
                } actions: {
                    Button("Добавить ленту", action: addFeed).buttonStyle(.glassProminent)
                }
            } else {
                HSplitView {
                    feeds.frame(minWidth: 160, idealWidth: 200, maxWidth: 300)
                    list.frame(minWidth: 260)
                    detail.frame(minWidth: 270, idealWidth: 320)
                }
            }
        }
        .navigationTitle("RSS")
        .searchable(text: $search, prompt: "Название")
        .toolbar {
            ToolbarItemGroup {
                Button("Обновить", systemImage: "arrow.clockwise") { run("rss/refreshItem", ["itemPath": feed ?? ""]) }.help("Обновить ленты")
                Toggle("Непрочитанные", systemImage: "envelope.badge", isOn: $onlyUnread).help("Только непрочитанные")
            }
            ToolbarSpacer(.fixed)
            ToolbarItemGroup {
                Button("Правила", systemImage: "wand.and.stars") { showRules = true }.help("Правила автозагрузки")
                Menu("Добавить", systemImage: "plus") {
                    Button("Ленту…", action: addFeed)
                    Button("Папку…") {
                        store.sheet = .text(TextPrompt(title: String(localized: "Новая папка")) { name in run("rss/addFolder", ["path": path(name)]) })
                    }
                }
            }
        }
        .sheet(isPresented: $showRules) { RulesView() }
        .confirmationDialog("Удалить «\(removing?.name ?? "")»?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { item in
            Button("Удалить", role: .destructive) {
                run("rss/removeItem", ["path": item.path])
                if feed == item.path { feed = nil }
            }
        } message: { Text($0.isFeed ? "Скачанные раздачи останутся." : "Удалятся и все ленты внутри. Скачанные раздачи останутся.") }
        .poll(every: 3) { await store.rss.load(store.engine.api) }
        .onChange(of: selection) { _, keys in
            guard keys.count == 1, let article = store.rss.articles.first(where: { $0.key == keys.first }), !article.isRead else { return }
            run("rss/markAsRead", ["itemPath": article.feedPath, "articleId": article.id])
        }
    }

    private var feeds: some View {
        List(selection: $feed) {
            Label("Все ленты", systemImage: "tray.full").badge(store.rss.articles.count { !$0.isRead }).tag(String?.none)
            OutlineGroup(store.rss.items, children: \.children) { item in
                Label {
                    Text(verbatim: item.name)
                } icon: {
                    if item.hasError { Image(systemName: "exclamationmark.triangle").foregroundStyle(.red) }
                    else if item.isLoading { ProgressView().controlSize(.mini) }
                    else { Image(systemName: item.isFeed ? "dot.radiowaves.up.forward" : "folder") }
                }
                .badge(item.unread)
                .tag(Optional(item.path))
                .contextMenu { menu(item) }
            }
        }
    }

    @ViewBuilder private func menu(_ item: RSSItem) -> some View {
        Button("Обновить") { run("rss/refreshItem", ["itemPath": item.path]) }
        Button("Отметить прочитанным") { run("rss/markAsRead", ["itemPath": item.path]) }
        Divider()
        Button("Переименовать…") {
            store.sheet = .text(TextPrompt(title: String(localized: "Название"), text: item.name) { name in
                let parent = item.path.split(separator: "\\").dropLast().joined(separator: "\\")
                run("rss/moveItem", ["itemPath": item.path, "destPath": parent.isEmpty ? name : parent + "\\" + name])
            })
        }
        Menu("Переместить в") {
            Button("Верхний уровень") { run("rss/moveItem", ["itemPath": item.path, "destPath": item.name]) }
            ForEach(folders(store.rss.items).filter { $0 != item.path && !$0.hasPrefix(item.path + "\\") }, id: \.self) { folder in
                Button(folder.replacing("\\", with: " / ")) { run("rss/moveItem", ["itemPath": item.path, "destPath": folder + "\\" + item.name]) }
            }
        }
        if let url = item.url {
            Button("Изменить адрес…") {
                store.sheet = .text(TextPrompt(title: String(localized: "Адрес ленты"), text: url) { new in run("rss/setFeedURL", ["path": item.path, "url": new]) })
            }
            Button("Как часто обновлять…") {
                store.sheet = .text(TextPrompt(title: String(localized: "Обновлять каждые, секунд"), hint: String(localized: "0 — как в общих настройках."), text: "\(item.refreshInterval)") { text in
                    run("rss/setFeedRefreshInterval", ["path": item.path, "refreshInterval": "\(max(0, Int(text) ?? 0))"])
                })
            }
            Button("Скопировать адрес") { Panels.copy(url) }
        }
        Divider()
        Button("Удалить…", role: .destructive) { removing = item }
    }

    private var list: some View {
        List(articles, id: \.key, selection: $selection) { article in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(article.isRead ? .clear : .accentColor).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: article.title).lineLimit(2).fontWeight(article.isRead ? .regular : .medium)
                    if let date = article.date { Text(Format.date(Int64(date.timeIntervalSince1970)) ?? "").font(.caption).foregroundStyle(.secondary) }
                }
            }
            .padding(.vertical, 2)
        }
        .contextMenu(forSelectionType: String.self) { keys in
            if !keys.isEmpty {
                Button("Скачать", systemImage: "arrow.down.circle") { download(keys) }
                Button("Открыть страницу", systemImage: "safari") { chosen(keys).forEach { Panels.openWeb($0.link) } }
            }
        } primaryAction: { download($0) }
        .overlay { if articles.isEmpty { ContentUnavailableView("Статей нет", systemImage: "newspaper") } }
    }

    @ViewBuilder private var detail: some View {
        if let article = chosen(selection).first, selection.count == 1 {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: article.title).font(.title3.weight(.semibold))
                    if !article.author.isEmpty { Text(verbatim: article.author).foregroundStyle(.secondary) }
                    HStack {
                        Button("Скачать", systemImage: "arrow.down.circle") { download(selection) }.buttonStyle(.glassProminent)
                        if !article.link.isEmpty { Button("Страница", systemImage: "safari") { Panels.openWeb(article.link) }.buttonStyle(.glass) }
                    }
                    Text(verbatim: article.text)
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        } else {
            ContentUnavailableView(selection.isEmpty ? "Выбери статью" : "Выбрано: \(selection.count)", systemImage: "newspaper")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func chosen(_ keys: Set<String>) -> [RSSArticle] { store.rss.articles.filter { keys.contains($0.key) } }

    private func download(_ keys: Set<String>) {
        let links = chosen(keys).map(\.torrentURL).filter(Store.isLink)
        if links.isEmpty { store.errorMessage = String(localized: "В статье нет ссылки на торрент. Открой страницу и посмотри там.") }
        store.enqueue(links.map { AddRequest(source: .link($0)) })
    }

    private func addFeed() {
        store.sheet = .text(TextPrompt(title: String(localized: "Адрес RSS-ленты"), hint: String(localized: "Например, https://example.org/rss")) { url in
            guard ["http", "https"].contains(URL(string: url)?.scheme?.lowercased()) else {
                store.errorMessage = String(localized: "Адрес ленты должен начинаться с http:// или https://")
                return
            }
            let host = URL(string: url)?.host() ?? url
            let taken = Set(store.rss.items.map(\.name))
            let name = taken.contains(host) ? (2...).lazy.map { "\(host) \($0)" }.first { !taken.contains($0) }! : host
            store.perform {
                try await $0.post("rss/addFeed", ["url": url, "path": path(name)])
                // первая лента: без этого движок её не читал бы
                try await $0.setPreferences(["rss_processing_enabled": .bool(true)])
                await store.rss.load($0)
            }
        })
    }

    /// Новое кладём в выбранную папку.
    private func path(_ name: String) -> String {
        let name = name.replacing("\\", with: "/")
        guard let feed, let item = RSSItem.find(feed, in: store.rss.items), !item.isFeed else { return name }
        return feed + "\\" + name
    }

    private func folders(_ items: [RSSItem]) -> [String] {
        items.filter { !$0.isFeed }.flatMap { [$0.path] + folders($0.children ?? []) }
    }

    private func set(_ key: String, _ on: Bool) {
        store.perform {
            try await $0.setPreferences([key: .bool(on)])
            await store.rss.load($0)
        }
    }

    private func run(_ command: String, _ form: [String: String]) {
        store.perform {
            try await $0.post(command, form)
            await store.rss.load($0)
        }
    }
}

// MARK: - Правила автозагрузки

private struct RulesView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var prompt: TextPrompt?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Правила автозагрузки").font(.title3.weight(.semibold))
                Spacer()
                Toggle("Скачивать автоматически", isOn: Binding { store.rss.isAutoDownloading } set: { on in
                    store.perform {
                        try await $0.setPreferences(["rss_auto_downloading_enabled": .bool(on)])
                        await store.rss.load($0)
                    }
                })
                .toggleStyle(.switch)
            }
            .padding(18)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(store.rss.rules.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self, selection: $selected) { name in
                        Label(name, systemImage: store.rss.rules[name]?["enabled"].bool == true ? "checkmark.circle.fill" : "circle")
                            .contextMenu {
                                Button("Переименовать…") {
                                    prompt = TextPrompt(title: String(localized: "Название правила"), text: name) { new in
                                        run("rss/renameRule", ["ruleName": name, "newRuleName": new], then: new)
                                    }
                                }
                                Button("Сделать копию") {
                                    let copy = name + String(localized: " (копия)")
                                    run("rss/cloneRule", ["sourceName": name, "cloneName": copy], then: copy)
                                }
                                Button("Забыть скачанные серии") {
                                    guard var rule = store.rss.rules[name] else { return }
                                    rule["previouslyMatchedEpisodes"] = .array([])
                                    save(rule, name)
                                }
                                Divider()
                                Button("Удалить", role: .destructive) { run("rss/removeRule", ["ruleName": name], then: nil) }
                            }
                    }
                    HStack {
                        Button("Новое", systemImage: "plus") {
                            prompt = TextPrompt(title: String(localized: "Название правила")) { name in
                                guard store.rss.rules[name] == nil else { return selected = name }
                                save(.object(["enabled": .bool(false)]), name)
                            }
                        }
                        Spacer()
                        Menu("Файл", systemImage: "square.and.arrow.up") {
                            Button("Сохранить правила…", action: exportRules)
                            Button("Загрузить правила…", action: importRules)
                        }
                        .labelStyle(.iconOnly).fixedSize()
                    }
                    .padding(10)
                }
                .frame(width: 220)
                Divider()
                if let selected, let rule = store.rss.rules[selected] {
                    RuleEditor(name: selected, rule: rule) { save($0, selected) }.id(selected)
                } else {
                    ContentUnavailableView("Выбери или создай правило", systemImage: "wand.and.stars",
                                           description: Text("Правило скачивает новые статьи, если их название подходит под условия."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Готово") { dismiss() }.buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 820, height: 640)
        .sheet(item: $prompt) { ActionSheetView(sheet: .text($0)) }
        .task {
            await store.rss.load(store.engine.api)
            await store.rss.loadRules(store.engine.api)
        }
    }

    private func save(_ rule: JSONValue, _ name: String) {
        store.perform {
            let text = String(decoding: try JSONEncoder().encode(rule), as: UTF8.self)
            try await $0.post("rss/setRule", ["ruleName": name, "ruleDef": text])
            await store.rss.loadRules($0)
            selected = name
        }
    }

    private func run(_ command: String, _ form: [String: String], then name: String?) {
        store.perform {
            try await $0.post(command, form)
            await store.rss.loadRules($0)
            selected = name
        }
    }

    private func exportRules() {
        store.perform { api in
            let data = try await api.get("rss/exportRules")
            if let url = await Panels.save(name: String(localized: "Правила RSS.json")) { try data.write(to: url) }
        }
    }

    private func importRules() {
        store.perform { api in
            guard let url = await Panels.open(files: true, types: [.json]) else { return }
            try await api.upload("rss/importRules", Data(contentsOf: url), name: "rules.json")
            await store.rss.loadRules(api)
        }
    }
}

private struct RuleEditor: View {
    @Environment(Store.self) private var store
    let name: String
    let rule: JSONValue
    let save: (JSONValue) -> Void
    @State private var draft: JSONValue = .null
    /// Последнее, что отправили. С `rule` сравнивать нельзя: движок сам дописывает туда скачанные серии.
    @State private var sent: JSONValue = .null
    @State private var matches: [(feed: String, titles: [String])] = []

    var body: some View {
        Form {
            Section {
                Toggle("Включено", isOn: bool("enabled"))
                TextField("Содержит", text: string("mustContain"), prompt: Text("слова через пробел, | — или"))
                TextField("Не содержит", text: string("mustNotContain"))
                Toggle("Это регулярные выражения", isOn: bool("useRegex"))
                TextField("Серии", text: string("episodeFilter"), prompt: Text("1x2;8-15;30-;"))
                Toggle("Не качать серию дважды", isOn: bool("smartFilter"))
                TextField("Пауза после совпадения, дней", value: int("ignoreDays"), format: .number)
                TextField("Очерёдность правила", value: int("priority"), format: .number)
            } header: { Text("Условия") } footer: { Text("Серии: «1x2;8-15;30-;» — первый сезон, серия 2, с 8 по 15 и с 30 дальше.") }
            Section("Ленты") {
                let feeds = RSSItem.feeds(store.rss.items)
                if feeds.isEmpty { Text("Лент пока нет").foregroundStyle(.secondary) }
                ForEach(feeds) { feed in
                    Toggle(feed.path.replacing("\\", with: " / "), isOn: Binding {
                        draft["affectedFeeds"].array.contains(.string(feed.url!))
                    } set: { on in
                        var list = draft["affectedFeeds"].array.filter { $0 != .string(feed.url!) }
                        if on { list.append(.string(feed.url!)) }
                        draft["affectedFeeds"] = .array(list)
                    })
                }
            }
            Section("Что делать с раздачей") {
                Picker("Категория", selection: params("category")) {
                    Text("Нет").tag("")
                    ForEach(store.categories) { Text($0.name).tag($0.name) }
                }
                TextField("Метки", text: Binding {
                    draft["torrentParams"]["tags"].array.map(\.string).joined(separator: ", ")
                } set: { text in
                    draft["torrentParams"]["tags"] = .array(text.split(separator: ",").map { .string($0.trimmingCharacters(in: .whitespaces)) })
                })
                FolderField(title: String(localized: "Папка"), path: Binding { draft["torrentParams"]["save_path"].string } set: { path in
                    draft["torrentParams"]["save_path"] = .string(path)
                    if path.isEmpty {
                        var params = draft["torrentParams"].object
                        params["use_auto_tmm"] = nil
                        draft["torrentParams"] = .object(params)
                    } else {
                        draft["torrentParams"]["use_auto_tmm"] = .bool(false)
                    }
                }, placeholder: String(localized: "как обычно"))
                Toggle("Добавлять на паузе", isOn: Binding { draft["torrentParams"]["stopped"].bool } set: { draft["torrentParams"]["stopped"] = .bool($0) })
            }
            Section("Подходит сейчас") {
                if matches.isEmpty { Text("Ни одной статьи").foregroundStyle(.secondary) }
                ForEach(matches, id: \.feed) { match in
                    DisclosureGroup("\(match.feed): \(match.titles.count)") {
                        ForEach(Array(match.titles.prefix(50).enumerated()), id: \.offset) { Text(verbatim: $0.element).font(.callout) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { (draft, sent) = (rule, rule) }
        .task(id: draft) {
            guard draft != .null else { return }
            if draft != sent {
                try? await Task.sleep(for: .milliseconds(600))
                if Task.isCancelled { return }
                commit()
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            await loadMatches()
        }
        .onDisappear(perform: commit)
    }

    private func commit() {
        guard draft != sent else { return }
        // скачанные серии и дату совпадения берём свежие, их ведёт движок
        for key in ["previouslyMatchedEpisodes", "lastMatch"] where rule[key] != .null { draft[key] = rule[key] }
        sent = draft
        save(draft)
    }

    private func loadMatches() async {
        guard let json = try? await store.engine.api?.json("rss/matchingArticles", ["ruleName": name]) else { return }
        matches = json.object.sorted { $0.key < $1.key }.map { ($0.key, $0.value.array.map(\.string)) }
    }

    private func string(_ key: String) -> Binding<String> { Binding { draft[key].string } set: { draft[key] = .string($0) } }
    private func bool(_ key: String) -> Binding<Bool> { Binding { draft[key].bool } set: { draft[key] = .bool($0) } }
    private func int(_ key: String) -> Binding<Int> { Binding { draft[key].int } set: { draft[key] = .int($0) } }
    private func params(_ key: String) -> Binding<String> {
        Binding { draft["torrentParams"][key].string } set: { draft["torrentParams"][key] = .string($0) }
    }
}
