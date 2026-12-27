import SwiftUI

struct CreatorView: View {
    @Environment(Store.self) private var store
    @State private var source = ""
    @State private var pieceSize = 0
    @State private var format = "hybrid"
    @State private var isPrivate = false
    @State private var ignoreHidden = true
    @State private var startSeeding = true
    @State private var trackers = ""
    @State private var webSeeds = ""
    @State private var comment = ""
    @State private var origin = ""
    @State private var tasks: [JSONValue] = []

    var body: some View {
        Form {
            Section {
                LabeledContent("Файл или папка") {
                    Text(source.isEmpty ? String(localized: "не выбрано") : (source as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Выбрать…") { Task { if let url = await Panels.open(folders: true, files: true) { source = url.path } } }
                }
                Picker("Размер части", selection: $pieceSize) {
                    Text("Подобрать").tag(0)
                    ForEach(4...17, id: \.self) { power in Text(Format.bytes(Int64(1024) << power)).tag(1024 << power) }
                }
                Picker("Формат", selection: $format) {
                    Text("Совместимый (v1 и v2)").tag("hybrid")
                    Text("Только v1").tag("v1")
                    Text("Только v2").tag("v2")
                }
            }
            Section {
                editor(String(localized: "Трекеры"), $trackers)
                editor(String(localized: "Веб-источники"), $webSeeds)
            } footer: { Text("По одному адресу на строку. Пустая строка между трекерами отделяет запасную группу.") }
            Section {
                TextField("Комментарий", text: $comment)
                TextField("Источник", text: $origin)
                Toggle("Закрытый торрент: участники только от трекера", isOn: $isPrivate)
                Toggle("Пропускать скрытые файлы", isOn: $ignoreHidden)
                Toggle("Сразу начать раздачу", isOn: $startSeeding)
            }
            Section {
                Button("Создать торрент…", action: create).buttonStyle(.glassProminent).controlSize(.large).disabled(source.isEmpty)
            }
            if !tasks.isEmpty {
                Section("Задания") {
                    ForEach(tasks, id: \.["taskID"].string) { row($0) }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Создание торрента")
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            source = url.path
            return true
        }
        .poll(every: 1, load)
    }

    private func editor(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextEditor(text: text).font(.callout.monospaced()).scrollContentBackground(.hidden).frame(height: 60)
                .padding(4).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        }
    }

    private func row(_ task: JSONValue) -> some View {
        let id = task["taskID"].string
        let file = task["torrentFilePath"].string
        return LabeledContent {
            switch task["status"].string {
            case "Running": ProgressView(value: min(max(task["progress"].double, 0), 100), total: 100).frame(width: 140)
            case "Queued": Text("ждёт очереди")
            case "Failed": Text(verbatim: task["errorMessage"].string).foregroundStyle(.red)
            default:
                Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: file)]) }
            }
            Button("Убрать", systemImage: "xmark.circle.fill") {
                store.perform {
                    try await $0.post("torrentcreator/deleteTask", ["taskID": id])
                    await load()
                }
            }
            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        } label: {
            Text(verbatim: (task["sourcePath"].string as NSString).lastPathComponent)
        }
    }

    private func load() async {
        if let list = try? await store.engine.api?.json("torrentcreator/status").array, list != tasks { tasks = list }
    }

    private func create() {
        Task {
            guard let target = await Panels.save(name: (source as NSString).lastPathComponent + ".torrent") else { return }
            let form = [
                "sourcePath": source, "torrentFilePath": target.path, "pieceSize": "\(pieceSize)", "format": format,
                "private": isPrivate ? "true" : "false", "ignoreDotfiles": ignoreHidden ? "true" : "false",
                "startSeeding": startSeeding ? "true" : "false", "comment": comment, "source": origin,
                "trackers": lines(trackers), "urlSeeds": lines(webSeeds),
            ]
            store.perform {
                try await $0.post("torrentcreator/addTask", form)
                await load()
            }
        }
    }

    /// Движок ждёт адреса через «|», пустая часть отделяет группу трекеров.
    private func lines(_ text: String) -> String {
        API.urls(text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) })
    }
}
