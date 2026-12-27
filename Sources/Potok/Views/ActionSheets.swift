import SwiftUI

/// Окошки, которые открываются поверх главного окна.
enum ActionSheet: Identifiable {
    case text(TextPrompt)
    case limits([Torrent])
    /// Новая или существующая категория; новую сразу назначаем раздачам `assign`.
    case category(Category, isNew: Bool, assign: Set<String>)
    case stats

    var id: String {
        switch self {
        case .text(let prompt): "text-" + prompt.id.uuidString
        case .limits: "limits"
        case .category: "category"
        case .stats: "stats"
        }
    }
}

struct TextPrompt: Identifiable {
    let id = UUID()
    let title: String
    var hint = ""
    var text = ""
    var isMultiline = false
    var allowsEmpty = false
    let action: (String) -> Void
}

struct ActionSheetView: View {
    let sheet: ActionSheet

    var body: some View {
        switch sheet {
        case .text(let prompt): TextPromptView(prompt: prompt)
        case .limits(let torrents): LimitsView(torrents: torrents)
        case .category(let category, let isNew, let assign): CategoryView(category: category, isNew: isNew, assign: assign)
        case .stats: StatsView()
        }
    }
}

/// Общий низ окошка: «Отмена» и главное действие.
struct SheetButtons: View {
    @Environment(\.dismiss) private var dismiss
    var title = String(localized: "Готово")
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer()
            Button("Отмена", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(title) {
                action()
                dismiss()
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isDisabled)
        }
        .controlSize(.large)
    }
}

private struct TextPromptView: View {
    let prompt: TextPrompt
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: prompt.title).font(.title3.weight(.semibold))
            if prompt.isMultiline {
                TextEditor(text: $text)
                    .font(.body.monospaced())
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .frame(height: 130)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            } else {
                TextField(prompt.title, text: $text).labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large)
            }
            if !prompt.hint.isEmpty { Text(prompt.hint).font(.callout).foregroundStyle(.secondary) }
            SheetButtons(isDisabled: !prompt.allowsEmpty && trimmed.isEmpty) { prompt.action(trimmed) }
        }
        .padding(22)
        .frame(width: 480)
        .onAppear { text = prompt.text }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Лимиты раздачи

/// Предел раздачи: общий, выключенный или свой.
private enum LimitKind: Hashable { case common, none, own }

private struct LimitsView: View {
    @Environment(Store.self) private var store
    let torrents: [Torrent]

    @State private var download = 0
    @State private var upload = 0
    @State private var kind = LimitKind.common
    @State private var useRatio = false
    @State private var ratio = 1.0
    @State private var useTime = false
    @State private var minutes = 1440
    @State private var useInactive = false
    @State private var inactiveMinutes = 1440
    @State private var action = "Default"
    @State private var mode = "Default"

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    SpeedField(title: String(localized: "Загрузка"), bytes: $download)
                    SpeedField(title: String(localized: "Отдача"), bytes: $upload)
                } header: { Text("Скорость") } footer: { Text("0 — без ограничения.") }
                Section("Когда прекращать раздачу") {
                    Picker("Правило", selection: $kind) {
                        Text("Как в настройках").tag(LimitKind.common)
                        Text("Раздавать всегда").tag(LimitKind.none)
                        Text("Своё").tag(LimitKind.own)
                    }
                    if kind == .own {
                        Toggle("По рейтингу", isOn: $useRatio)
                        if useRatio { TextField("Рейтинг", value: $ratio, format: .number.precision(.fractionLength(0...2))) }
                        Toggle("По времени раздачи", isOn: $useTime)
                        if useTime { TextField("Минут", value: $minutes, format: .number) }
                        Toggle("Если никто не качает", isOn: $useInactive)
                        if useInactive { TextField("Минут простоя", value: $inactiveMinutes, format: .number) }
                        Picker("Условия", selection: $mode) {
                            Text("Как в настройках").tag("Default")
                            Text("Хватит любого").tag("MatchAny")
                            Text("Нужны все").tag("MatchAll")
                        }
                    }
                    if kind != .none { ShareActionPicker(selection: $action, showsDefault: true) }
                }
            }
            .formStyle(.grouped)
            SheetButtons(action: save).padding([.horizontal, .bottom], 20)
        }
        .frame(width: 460, height: 520)
        .onAppear(perform: load)
    }

    private func load() {
        guard let first = torrents.first else { return }
        download = Int(max(0, first.dlLimit))
        upload = Int(max(0, first.upLimit))
        action = first.shareLimitAction
        mode = first.shareLimitsMode
        let values = [first.ratioLimit, Double(first.seedingTimeLimit), Double(first.inactiveSeedingTimeLimit)]
        // движок: −2 — как в настройках, −1 — без предела
        kind = values.allSatisfy { $0 == -2 } ? .common : values.allSatisfy { $0 == -1 } ? .none : .own
        if first.ratioLimit >= 0 { (useRatio, ratio) = (true, first.ratioLimit) }
        if first.seedingTimeLimit >= 0 { (useTime, minutes) = (true, first.seedingTimeLimit) }
        if first.inactiveSeedingTimeLimit >= 0 { (useInactive, inactiveMinutes) = (true, first.inactiveSeedingTimeLimit) }
    }

    private func save() {
        let hashes = torrents.map(\.hash)
        let (download, upload) = (max(0, download), max(0, upload))
        let off = kind == .common ? "-2" : "-1"
        let share = [
            "ratioLimit": kind == .own && useRatio ? "\(max(0, ratio))" : off,
            "seedingTimeLimit": kind == .own && useTime ? "\(max(0, minutes))" : off,
            "inactiveSeedingTimeLimit": kind == .own && useInactive ? "\(max(0, inactiveMinutes))" : off,
            "shareLimitAction": action, "shareLimitsMode": kind == .own ? mode : "Default",
        ]
        store.perform {
            try await $0.command("setDownloadLimit", hashes, ["limit": "\(download)"])
            try await $0.command("setUploadLimit", hashes, ["limit": "\(upload)"])
            try await $0.command("setShareLimits", hashes, share)
        }
    }
}

struct ShareActionPicker: View {
    @Binding var selection: String
    var showsDefault = false

    var body: some View {
        Picker("Затем", selection: $selection) {
            if showsDefault { Text("Как в настройках").tag("Default") }
            Text("Остановить").tag("Stop")
            Text("Убрать из списка").tag("Remove")
            Text("Удалить с файлами в Корзину").tag("RemoveWithContent")
            Text("Включить супер-раздачу").tag("EnableSuperSeeding")
        }
    }
}

/// Скорость в КиБ/с поверх значения в байтах.
struct SpeedField: View {
    let title: String
    @Binding var bytes: Int

    var body: some View {
        LabeledContent(title) {
            TextField(title, value: Binding { bytes / 1024 } set: { bytes = min(max(0, $0), 2_000_000) * 1024 }, format: .number)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
            Text("КиБ/с").foregroundStyle(.secondary)
        }
    }
}

struct FolderField: View {
    let title: String
    @Binding var path: String
    var placeholder = String(localized: "не задана")

    var body: some View {
        LabeledContent(title) {
            Text(path.isEmpty ? placeholder : (path as NSString).abbreviatingWithTildeInPath)
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(path)
            Button("Выбрать…") { Task { if let url = await Panels.open(folders: true) { path = url.path } } }
            if !path.isEmpty {
                Button("Очистить", systemImage: "xmark.circle.fill") { path = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Категория

private struct CategoryView: View {
    @Environment(Store.self) private var store
    @State var category: Category
    let isNew: Bool
    let assign: Set<String>

    private var name: String { category.name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Название", text: $category.name).disabled(!isNew)
                } footer: { if isNew { Text("Вложенная категория пишется через «/»: Видео/Сериалы.") } }
                Section {
                    FolderField(title: String(localized: "Папка"), path: $category.savePath, placeholder: String(localized: "как в настройках"))
                    Picker("Незаконченные", selection: Binding {
                        category.downloadPath == nil ? 0 : category.downloadPath!.isEmpty ? 1 : 2
                    } set: { choice in
                        switch choice {
                        case 0: category.downloadPath = nil
                        case 1: category.downloadPath = ""
                        default: Task { if let url = await Panels.open(folders: true) { category.downloadPath = url.path } }
                        }
                    }) {
                        Text("Как в настройках").tag(0)
                        Text("Сразу в папку категории").tag(1)
                        Text(category.downloadPath.flatMap { $0.isEmpty ? nil : ($0 as NSString).abbreviatingWithTildeInPath } ?? String(localized: "Другая папка…")).tag(2)
                    }
                }
            }
            .formStyle(.grouped)
            SheetButtons(isDisabled: name.isEmpty, action: save).padding([.horizontal, .bottom], 20)
        }
        .frame(width: 460, height: 330)
    }

    private func save() {
        var form = ["category": name, "savePath": category.savePath]
        if let path = category.downloadPath {
            form["downloadPathEnabled"] = path.isEmpty ? "false" : "true"
            form["downloadPath"] = path
        }
        let (request, hashes, isNew) = (form, Array(assign), isNew)
        store.perform {
            try await $0.post(isNew ? "torrents/createCategory" : "torrents/editCategory", request)
            if !hashes.isEmpty { try await $0.command("setCategory", hashes, ["category": request["category"]!]) }
        }
    }
}

// MARK: - Статистика

struct StatsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let state = store.transfer
        VStack(spacing: 0) {
            Form {
                Section("За всё время") {
                    row(String(localized: "Скачано"), Format.bytes(state.alltimeDl))
                    row(String(localized: "Отдано"), Format.bytes(state.alltimeUl))
                    row(String(localized: "Рейтинг"), state.globalRatio)
                }
                Section("С запуска") {
                    row(String(localized: "Скачано"), Format.bytes(state.dlInfoData))
                    row(String(localized: "Отдано"), Format.bytes(state.upInfoData))
                    row(String(localized: "Потеряно"), Format.bytes(state.totalWastedSession))
                    row(String(localized: "Подключено участников"), "\(state.totalPeerConnections)")
                    row(String(localized: "Узлов DHT"), "\(state.dhtNodes)")
                }
                Section("Диск и память") {
                    row(String(localized: "Свободно на диске"), Format.bytes(state.freeSpaceOnDisk))
                    row(String(localized: "Память под буферы"), Format.bytes(state.totalBuffersSize))
                    row(String(localized: "Заданий в очереди"), "\(state.queuedIoJobs)")
                    row(String(localized: "Ждёт записи"), Format.bytes(state.totalQueuedSize))
                    row(String(localized: "Среднее ожидание"), String(localized: "\(state.averageTimeQueue) мс"))
                }
                if !state.lastExternalAddressV4.isEmpty || !state.lastExternalAddressV6.isEmpty {
                    Section("Внешний адрес") {
                        if !state.lastExternalAddressV4.isEmpty { row("IPv4", state.lastExternalAddressV4) }
                        if !state.lastExternalAddressV6.isEmpty { row("IPv6", state.lastExternalAddressV6) }
                    }
                }
            }
            .formStyle(.grouped)
            Button("Закрыть") { dismiss() }.keyboardShortcut(.defaultAction).controlSize(.large).padding(.bottom, 18)
        }
        .frame(width: 420, height: 600)
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).monospacedDigit().textSelection(.enabled) }
    }
}
