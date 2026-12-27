import SwiftUI
import UniformTypeIdentifiers

struct AddSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let request: AddRequest

    @State private var link = ""
    @State private var metadata: Metadata?
    @State private var nodes: [FileNode] = []
    @State private var selected: Set<Int> = []
    @State private var folder = ""
    @State private var initialFolder = ""
    @State private var start = true
    @State private var sequential = false
    @State private var isSearching = false
    @State private var isAdding = false
    @State private var error: String?
    /// Файл, выбранный уже в этом окне.
    @State private var picked: URL?

    // дополнительные параметры
    @State private var showMore = false
    @State private var category = ""
    @State private var tags = ""
    @State private var rename = ""
    @State private var firstLast = false
    @State private var toQueueTop = false
    @State private var skipCheck = false
    @State private var layout = "Original"
    @State private var stopCondition = "None"
    @State private var downloadLimit = 0
    @State private var uploadLimit = 0

    private var file: URL? {
        if let picked { return picked }
        return if case .file(let url) = request.source { url } else { nil }
    }
    private var isFile: Bool { file != nil }

    /// Плагин поиска нужен, только пока ссылка та же, что пришла из поиска.
    private var plugin: String? {
        if case .link(let text, let plugin) = request.source, text == trimmedLink { plugin } else { nil }
    }

    private var trimmedLink: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            HStack(spacing: 10) {
                if let file {
                    Label { Text(verbatim: file.lastPathComponent).lineLimit(1).truncationMode(.middle).help(file.path) } icon: { Image(systemName: "doc") }
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Другой файл…", action: pickFile)
                } else {
                    TextField("magnet:?… или https://…/файл.torrent", text: $link).textFieldStyle(.roundedBorder)
                    Button("Файл .torrent…", action: pickFile)
                }
            }
            .controlSize(.large)
            .disabled(isAdding)
            files
            options
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Добавить", action: add)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 580)
        .task { await prepare() }
        .task(id: [trimmedLink, file?.path ?? ""]) { await lookUp() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "torrent" }) else { return false }
            picked = url
            return true
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)
            VStack(alignment: .leading, spacing: 2) {
                Text(metadata?.info?.name ?? String(localized: "Новая раздача")).font(.title3.weight(.semibold)).lineLimit(2)
                if let info = metadata?.info {
                    Text(selected.count == info.files.count
                        ? Format.bytes(info.length)
                        : String(localized: "\(Format.bytes(selectedSize)) из \(Format.bytes(info.length))"))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var files: some View {
        if !nodes.isEmpty {
            FileTree(nodes: nodes, selected: selected) { indexes, on in
                if on { selected.formUnion(indexes) } else { selected.subtract(indexes) }
            } trailing: { Text(Format.bytes($0.size)) } menu: { _ in EmptyView() }
                .frame(height: min(260, max(110, CGFloat(nodes.count + (nodes.first?.children?.count ?? 0)) * 30 + 20)))
                .clipShape(.rect(cornerRadius: 12))
        } else if isSearching {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Ищу список файлов… Можно добавить, не дожидаясь.").foregroundStyle(.secondary)
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Сохранить в")
                Text((folder as NSString).abbreviatingWithTildeInPath)
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Другая папка…") {
                    Task {
                        if let url = await Panels.open(folders: true, message: String(localized: "Куда сохранять скачанное?"), button: String(localized: "Сохранять сюда")) { folder = url.path }
                    }
                }
            }
            Toggle("Начать сразу", isOn: $start)
            Toggle("Качать по порядку", isOn: $sequential)
                .help("Удобно для видео: начало загрузится первым.")
            DisclosureGroup("Ещё параметры", isExpanded: $showMore) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 9) {
                    GridRow {
                        Text("Категория")
                        Picker("Категория", selection: $category) {
                            Text("Нет").tag("")
                            ForEach(store.categories) { Text($0.name).tag($0.name) }
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        Text("Метки")
                        TextField("через запятую", text: $tags)
                    }
                    GridRow {
                        Text("Название")
                        TextField("как в торренте", text: $rename)
                    }
                    GridRow {
                        Text("Папка раздачи")
                        Picker("Папка раздачи", selection: $layout) {
                            Text("Как в торренте").tag("Original")
                            Text("Всегда создавать").tag("Subfolder")
                            Text("Не создавать").tag("NoSubfolder")
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        Text("Остановить")
                        Picker("Остановить", selection: $stopCondition) {
                            Text("Не останавливать").tag("None")
                            Text("Когда получены сведения").tag("MetadataReceived")
                            Text("Когда проверены файлы").tag("FilesChecked")
                        }
                        .labelsHidden()
                    }
                    GridRow {
                        Text("Лимиты, КиБ/с")
                        HStack {
                            TextField("загрузка", value: $downloadLimit, format: .number)
                            TextField("отдача", value: $uploadLimit, format: .number)
                            Text("0 — без лимита").foregroundStyle(.secondary)
                        }
                    }
                }
                .textFieldStyle(.roundedBorder)
                .padding(.vertical, 8)
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Сначала первая и последняя части", isOn: $firstLast)
                    Toggle("В начало очереди", isOn: $toQueueTop)
                    Toggle("Файлы уже скачаны, не проверять", isOn: $skipCheck)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var selectedSize: Int64 {
        guard let files = metadata?.info?.files else { return 0 }
        return selected.reduce(0) { $0 + files[$1].length }
    }

    private var canAdd: Bool {
        guard !isAdding, !folder.isEmpty else { return false }
        if metadata?.info != nil { return !selected.isEmpty }
        return !isFile && Store.isLink(trimmedLink)
    }

    // MARK: Действия

    /// Приложение могло открыться по ссылке раньше, чем поднялся движок.
    private func engineAPI() async -> API? {
        for _ in 0..<150 {
            if let api = store.engine.api { return api }
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return nil }
        }
        error = String(localized: "Движок не отвечает.")
        return nil
    }

    private func prepare() async {
        if case .link(let text, _) = request.source { link = text }
        guard let api = await engineAPI() else { return }
        if folder.isEmpty, let settings = try? await api.preferences() {
            folder = settings["save_path"].string
            start = !settings["add_stopped_enabled"].bool
            toQueueTop = settings["add_to_top_of_queue"].bool
            layout = settings["torrent_content_layout"].string
            stopCondition = settings["torrent_stop_condition"].string
        }
        initialFolder = folder
    }

    private func pickFile() {
        Task {
            let type = UTType(filenameExtension: "torrent") ?? .data
            if let url = await Panels.open(files: true, types: [type], message: String(localized: "Выбери файл .torrent")) { picked = url }
        }
    }

    private func lookUp() async {
        metadata = nil
        nodes = []
        selected = []
        error = nil
        isSearching = false
        if let file {
            guard let api = await engineAPI() else { return }
            do {
                let access = file.startAccessingSecurityScopedResource()
                defer { if access { file.stopAccessingSecurityScopedResource() } }
                let found = try await api.parse(torrentFile: Data(contentsOf: file))
                if !Task.isCancelled { show(found) }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            return
        }
        let source = trimmedLink
        guard Store.isLink(source) else { return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, let api = await engineAPI() else { return }
        isSearching = true
        do {
            while !Task.isCancelled {
                let found = try await api.fetchMetadata(source, plugin: plugin)
                if Task.isCancelled { return }
                if found.info != nil {
                    show(found)
                    break
                }
                try await Task.sleep(for: .seconds(1))
            }
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled { return }
            self.error = error.localizedDescription
        }
        isSearching = false
    }

    private func show(_ found: Metadata) {
        guard let info = found.info else { return }
        metadata = found
        nodes = FileNode.tree(info.files.enumerated().map { .init(index: $0.offset, path: $0.element.path, size: $0.element.length) })
        selected = Set(info.files.indices)
    }

    private func add() {
        guard let api = store.engine.api, let source = isFile ? metadata?.magnet : trimmedLink else { return }
        isAdding = true
        error = nil
        var options = [
            "stopped": start ? "false" : "true",
            "sequentialDownload": sequential ? "true" : "false",
            "firstLastPiecePrio": firstLast ? "true" : "false",
            "addToTopOfQueue": toQueueTop ? "true" : "false",
            "seedMode": skipCheck ? "true" : "false",
            "category": category, "tags": tags, "rename": rename,
            "contentLayout": layout, "stopCondition": stopCondition,
            "dlLimit": "\(max(0, downloadLimit) * 1024)", "upLimit": "\(max(0, uploadLimit) * 1024)",
        ]
        // у категории может быть своя папка: не перебиваем её, если папку не меняли
        if category.isEmpty || folder != initialFolder {
            options["savepath"] = folder
            options["autoTMM"] = "false"
        }
        options["downloader"] = metadata?.info == nil ? plugin : nil
        if let files = metadata?.info?.files, selected.count < files.count {
            options["filePriorities"] = files.indices.map { selected.contains($0) ? "1" : "0" }.joined(separator: ",")
        }
        let request = options
        Task {
            do {
                try await api.add(source, options: request)
                await store.refresh()
                dismiss()
            } catch {
                self.error = error.localizedDescription
                isAdding = false
            }
        }
    }
}
