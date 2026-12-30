import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var item: SidebarItem? = .filter(.all)
    @State private var search = ""
    @State private var showInspector = true
    @State private var isDropTarget = false
    @State private var isImporting = false
    @State private var deleting: Set<String> = []
    @AppStorage(SettingsKey.sort) private var sort = SortOrder.added

    private var current: SidebarItem { item ?? .filter(.all) }

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            Sidebar(selection: $item)
        } detail: {
            switch current {
            case .search: SearchView()
            case .rss: RSSView()
            case .creator: CreatorView()
            case .log: LogView()
            default: torrentList
            }
        }
        .frame(minWidth: 860, minHeight: 500)
        .dropDestination(for: URL.self) { urls, _ in
            store.open(urls)
            return true
        } isTargeted: { isDropTarget = $0 }
        .overlay { if isDropTarget { DropHint() } }
        .animation(.snappy, value: isDropTarget)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [UTType(filenameExtension: "torrent") ?? .data],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { store.open(urls) }
        }
        .sheet(item: $store.addRequest, onDismiss: store.nextRequest) { AddSheet(request: $0) }
        .sheet(item: $store.sheet) { ActionSheetView(sheet: $0) }
        .confirmationDialog(deleteTitle, isPresented: Binding { !deleting.isEmpty } set: { if !$0 { deleting = [] } }) {
            Button("Удалить вместе с файлами", role: .destructive) { store.delete(deleting, files: true) }
            Button("Убрать только из списка") { store.delete(deleting, files: false) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Файлы попадут в Корзину, их можно будет вернуть.")
        }
        .alert("Не получилось", isPresented: Binding { store.errorMessage != nil } set: { if !$0 { store.errorMessage = nil } }) {
            Button("Понятно") {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onAppear { store.showWindow = { openWindow(id: "main") } }
    }

    private var torrentList: some View {
        // не .inspector: он расширяет под «Сведения» всё окно, и при открытии оно дёргается влево
        HSplitView {
            content.frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
            if showInspector {
                InspectorView().frame(minWidth: 320, maxWidth: 460, maxHeight: .infinity)
            }
        }
        .navigationTitle(current.title)
        .modifier(SpeedSubtitle())
        .toolbar { toolbar }
        .searchable(text: $search, placement: .toolbar, prompt: "Найти в списке")
    }

    private var deleteTitle: String {
        if deleting.count == 1, let name = store.torrents.first(where: { deleting.contains($0.hash) })?.name {
            return String(localized: "Удалить «\(name)»?")
        }
        return String(localized: "Удалить раздачи (\(deleting.count))?")
    }

    @ViewBuilder private var content: some View {
        switch store.engine.status {
        case .failed(let message):
            ContentUnavailableView {
                Label("Движок не запустился", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Запустить снова") { Task { await store.engine.start() } }.buttonStyle(.glassProminent)
            }
        case _ where !store.isLoaded:
            ProgressView("Запускаю движок…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            TorrentList(item: current, search: search, sort: sort, deleting: $deleting, isImporting: $isImporting)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            ResumeButton()
            PauseButton()
            Button("Удалить", systemImage: "trash") { deleting = store.selection }
                .disabled(store.selection.isEmpty)
        }
        ToolbarSpacer(.fixed)
        ToolbarItemGroup {
            Toggle("Ограничить скорость", systemImage: "tortoise", isOn: Binding { store.slowMode } set: { _ in store.toggleSlowMode() })
                .help("Включить или снять ограничение скорости. Сами лимиты — в настройках.")
            Menu("Сортировка", systemImage: "arrow.up.arrow.down") {
                Picker("Сортировка", selection: $sort) {
                    ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Menu("Добавить", systemImage: "plus") {
                Button("Ссылка или magnet…", systemImage: "link") { store.addFromClipboard() }
                Button("Торрент-файл…", systemImage: "doc") { isImporting = true }
            } primaryAction: {
                store.addFromClipboard()
            }
            .help("Добавить торрент")
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Сведения", systemImage: "sidebar.trailing") { showInspector.toggle() }
        }
    }
}

// Всё, что меняется каждую секунду, живёт в отдельных видах: иначе вместе с ними пересчитывалось бы всё окно.

private struct SpeedSubtitle: ViewModifier {
    @Environment(Store.self) private var store

    func body(content: Content) -> some View { content.navigationSubtitle(text) }

    private var text: String {
        if store.isSuspended { return String(localized: "Всё приостановлено") }
        return "↓ \(Format.speed(store.transfer.dlInfoSpeed))   ↑ \(Format.speed(store.transfer.upInfoSpeed))"
    }
}

private struct ResumeButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        Button("Продолжить", systemImage: "play.fill") { store.start(store.selection) }
            .disabled(!store.selected.contains { $0.phase.isStopped || $0.phase.isProblem })
    }
}

private struct PauseButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        Button("Пауза", systemImage: "pause.fill") { store.pause(store.selection) }
            .disabled(!store.selected.contains { !$0.phase.isStopped })
    }
}

private struct TorrentList: View {
    @Environment(Store.self) private var store
    let item: SidebarItem
    let search: String
    let sort: SortOrder
    @Binding var deleting: Set<String>
    @Binding var isImporting: Bool

    var body: some View {
        // один раз на обновление: фильтр и сортировка идут по всему списку
        let visible = sort.sort(store.torrents.filter {
            item.matches($0) && (search.isEmpty || $0.name.localizedStandardContains(search))
        })
        if store.torrents.isEmpty {
            ContentUnavailableView {
                Label("Пока пусто", systemImage: "arrow.down.circle")
            } description: {
                Text("Перетащи сюда .torrent\nили добавь magnet-ссылку.")
            } actions: {
                Button("Добавить торрент") { store.addFromClipboard() }.buttonStyle(.glassProminent)
                Button("Выбрать файл…") { isImporting = true }.buttonStyle(.glass)
            }
        } else if !visible.isEmpty {
            list(visible)
        } else if search.isEmpty {
            ContentUnavailableView("Здесь ничего нет", systemImage: "tray")
        } else {
            ContentUnavailableView.search(text: search)
        }
    }

    private func list(_ visible: [Torrent]) -> some View {
        @Bindable var store = store
        return List(visible, selection: $store.selection) { torrent in
            TorrentRow(torrent: torrent)
                .swipeActions(edge: .trailing) {
                    Button("Удалить", systemImage: "trash", role: .destructive) { deleting = [torrent.hash] }
                }
                .swipeActions(edge: .leading) {
                    if torrent.phase.isStopped {
                        Button("Продолжить", systemImage: "play.fill") { store.start([torrent.hash]) }.tint(.green)
                    } else {
                        Button("Пауза", systemImage: "pause.fill") { store.pause([torrent.hash]) }.tint(.orange)
                    }
                }
        }
        .animation(.snappy, value: visible.map(\.hash))
        .contextMenu(forSelectionType: String.self) { hashes in
            if !hashes.isEmpty { TorrentMenu(hashes: hashes) { deleting = hashes } }
        } primaryAction: { hashes in
            if let torrent = store.torrents.first(where: { hashes.contains($0.hash) }) { store.reveal(torrent) }
        }
        .onDeleteCommand { deleting = store.selection }
    }
}

private struct DropHint: View {
    var body: some View {
        Label("Отпусти, чтобы добавить", systemImage: "arrow.down.doc")
            .font(.title2.weight(.medium))
            .padding(28)
            .glassEffect(.regular.tint(.accentColor.opacity(0.3)), in: .rect(cornerRadius: 28))
            .transition(.scale(scale: 0.9).combined(with: .opacity))
            .allowsHitTesting(false)
    }
}

struct SpeedCard: View {
    @Environment(Store.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SpeedChart(samples: store.history)
                .frame(height: 38)
                .accessibilityHidden(true)

            HStack {
                Label(Format.speed(store.transfer.dlInfoSpeed), systemImage: "arrow.down").foregroundStyle(.tint)
                Spacer()
                Label(Format.speed(store.transfer.upInfoSpeed), systemImage: "arrow.up").foregroundStyle(.green)
            }
            .labelIconToTitleSpacing(3)
            .font(.caption.monospacedDigit())

            Label(connection.0, systemImage: "circle.fill")
                .labelIconToTitleSpacing(5)
                .imageScale(.small)
                .font(.caption2)
                .foregroundStyle(connection.1)
                .help(connection.2)
        }
        .padding(12)
        .glassEffect(in: .rect(cornerRadius: 16))
    }

    private var connection: (String, Color, String) {
        switch store.transfer.connectionStatus {
        case "connected": (String(localized: "Подключено"), .green, String(localized: "Другие участники могут подключаться к тебе."))
        case "firewalled": (String(localized: "Только исходящие"), .orange, String(localized: "Качать можно, но сами участники к тебе пока не подключались. Возможно, закрыт порт."))
        default: (String(localized: "Нет соединения"), .secondary, String(localized: "Движок не принимает соединения."))
        }
    }
}

/// Скорость за последнюю минуту. Рисуем сами: Swift Charts каждую секунду собирал бы график из полутора сотен частей.
private struct SpeedChart: View {
    let samples: [SpeedSample]

    var body: some View {
        Canvas { context, size in
            guard let last = samples.last?.id else { return }
            let samples = filled(to: last - 59)
            let top = Double(max(64_000, samples.map { max($0.download, $0.upload) }.max() ?? 0))
            func points(_ speed: (SpeedSample) -> Int64) -> [CGPoint] {
                samples.map { sample in
                    // линия толщиной 2 не должна обрезаться у краёв
                    CGPoint(x: size.width * (1 - Double(last - sample.id) / 59),
                            y: 1 + (size.height - 2) * (1 - Double(speed(sample)) / top))
                }
            }
            // обе линии лежат на нуле и закрывали бы друг друга
            if samples.allSatisfy({ $0.download == 0 && $0.upload == 0 }) {
                var idle = Path()
                idle.addLines(points(\.download))
                context.stroke(idle, with: .color(.secondary.opacity(0.4)), lineWidth: 2)
                return
            }
            let download = points(\.download)
            var line = Path()
            line.addLines(download)
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: download[0].x, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [.accentColor.opacity(0.45), .accentColor.opacity(0.03)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(.accentColor), lineWidth: 2)
            var upload = Path()
            upload.addLines(points(\.upload))
            context.stroke(upload, with: .color(.green), lineWidth: 2)
        }
    }

    /// Дотягивает линию до левого края: до запуска скорость была нулевой, а короткий пропуск — это редкие замеры без окна.
    private func filled(to start: Int) -> [SpeedSample] {
        guard let first = samples.first, first.id > start else { return samples }
        if first.id - start <= 3 { return [SpeedSample(id: start, download: first.download, upload: first.upload)] + samples }
        return [SpeedSample(id: start, download: 0, upload: 0), SpeedSample(id: first.id - 1, download: 0, upload: 0)] + samples
    }
}
