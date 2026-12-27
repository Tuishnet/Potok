import SwiftUI

struct MenuBarView: View {
    @Environment(Store.self) private var store
    @Environment(\.openSettings) private var openSettings

    private var active: [Torrent] {
        Array(SortOrder.speed.sort(store.torrents.filter { $0.phase == .downloading || $0.phase == .metadata }).prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SpeedCard()
            if active.isEmpty {
                Text("Сейчас ничего не загружается").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            ForEach(active) { torrent in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: torrent.name).font(.callout).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: min(max(torrent.progress, 0), 1))
                    HStack {
                        Text(Format.percent(torrent.progress))
                        Spacer()
                        if let eta = Format.eta(torrent.eta) { Text(eta) }
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Toggle("Ограничить скорость", systemImage: "tortoise", isOn: Binding { store.slowMode } set: { _ in store.toggleSlowMode() })
                .toggleStyle(.switch)
                .controlSize(.small)
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button("Открыть", systemImage: "macwindow") { store.activate() }
                    Button("Добавить", systemImage: "plus") { store.addFromClipboard() }
                    Spacer()
                    Menu("Ещё", systemImage: "ellipsis") {
                        Button("Продолжить все") { store.startAll() }
                        Button("Остановить все") { store.pauseAll() }
                        Divider()
                        Button("Настройки…") {
                            NSApp.activate()
                            openSettings()
                        }
                        Button("Завершить «Поток»") { NSApp.terminate(nil) }
                    }
                    .labelStyle(.iconOnly)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                .buttonStyle(.glass)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
