import SwiftUI

struct LogView: View {
    private struct Entry: Identifiable, Equatable {
        let id: Int
        let date: Int64
        /// 1 — обычное, 2 — сведения, 4 — предупреждение, 8 — ошибка.
        let level: Int
        let text: String
    }

    @Environment(Store.self) private var store
    @State private var showPeers = false
    @State private var level = 0
    @State private var search = ""
    @State private var entries: [Entry] = []

    private var visible: [Entry] {
        entries.filter { (showPeers || $0.level >= level) && (search.isEmpty || $0.text.localizedStandardContains(search)) }
    }

    var body: some View {
        List(visible.reversed()) { entry in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(Format.date(entry.date) ?? "").foregroundStyle(.secondary).monospacedDigit()
                Text(verbatim: entry.text).foregroundStyle(entry.level >= 8 ? .red : entry.level >= 4 ? .orange : .primary)
                    .textSelection(.enabled)
            }
            .font(.callout)
        }
        .overlay { if visible.isEmpty { ContentUnavailableView("Записей нет", systemImage: "list.bullet.rectangle") } }
        .navigationTitle("Журнал")
        .searchable(text: $search, prompt: "Текст записи")
        .toolbar {
            Picker("Что показать", selection: $showPeers) {
                Text("События").tag(false)
                Text("Блокировки").tag(true)
            }
            .pickerStyle(.segmented)
            Picker("Важность", selection: $level) {
                Text("Все записи").tag(0)
                Text("Предупреждения").tag(4)
                Text("Ошибки").tag(8)
            }
            .disabled(showPeers)
            Button("Скопировать", systemImage: "doc.on.doc") {
                Panels.copy(visible.map { "\(Format.date($0.date) ?? "")  \($0.text)" }.joined(separator: "\n"))
            }
        }
        .task(id: showPeers) {
            entries = []
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private func load() async {
        let peers = showPeers
        let last = entries.last?.id ?? -1
        guard let list = try? await store.engine.api?.json(peers ? "log/peers" : "log/main", ["last_known_id": "\(last)"]).array,
              !Task.isCancelled, !list.isEmpty else { return }
        let new = list.map { item in
            Entry(id: item["id"].int, date: Int64(item["timestamp"].int), level: item["type"].int,
                  text: peers ? "\(item["ip"].string) — \(item["blocked"].bool ? "заблокирован" : "забанен"): \(item["reason"].string)" : item["message"].string)
        }
        // после перезапуска движка номера начинаются заново
        entries = (new.first!.id > last ? entries : []) + new
        entries = entries.suffix(5000)
    }
}
