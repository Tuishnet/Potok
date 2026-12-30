import SwiftUI

@main
struct PotokApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        let store = delegate.store

        Window("Поток", id: "main") {
            MainView().environment(store)
        }
        .defaultSize(width: 1080, height: 680)
        .commands { AppCommands(store: store) }

        MenuBarExtra {
            MenuBarView().environment(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(store)
        }
    }
}

/// Отдельный вид, чтобы скорость обновляла только значок, а не все окна и меню приложения.
private struct MenuBarLabel: View {
    let store: Store
    @AppStorage(SettingsKey.menuBarSpeed) private var menuBarSpeed = true

    var body: some View {
        Image(systemName: store.slowMode ? "tortoise.fill" : "arrow.down.circle")
        if menuBarSpeed, store.transfer.dlInfoSpeed > 0 {
            Text(Format.speed(store.transfer.dlInfoSpeed))
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    private var termination: (any DispatchSourceSignal)?

    func applicationDidFinishLaunching(_: Notification) {
        store.launch()
        // `kill` закрывает приложение так же аккуратно, как Cmd+Q
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // Не прямо из обработчика: terminate ждёт остановки движка и занял бы главную очередь.
        source.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { Self.closeAndQuit() } } }
        source.resume()
        termination = source
    }

    /// С открытым окошком поверх главного окна macOS выходить отказывается, поэтому сначала убираем его.
    private static func closeAndQuit() {
        func close(_ window: NSWindow) {
            for sheet in window.sheets {
                close(sheet)
                window.endSheet(sheet)
            }
        }
        NSApp.windows.forEach(close)
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }
    func application(_: NSApplication, open urls: [URL]) { store.open(urls) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // окна убираем сразу, чтобы выход не выглядел зависанием
        NSApp.windows.forEach { $0.orderOut(nil) }
        // при выключении или перезагрузке Mac фоновый движок могли бы оборвать, поэтому ждём его
        let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason)
        Task {
            await store.shutdown(wait: reason != nil)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct AppCommands: Commands {
    let store: Store

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Добавить торрент…", systemImage: "plus") { store.addFromClipboard() }
                .keyboardShortcut("n")
        }
        CommandMenu("Раздачи") {
            Button("Продолжить", systemImage: "play") { store.start(store.selection) }
                .keyboardShortcut("r")
                .disabled(store.selection.isEmpty)
            Button("Пауза", systemImage: "pause") { store.pause(store.selection) }
                .keyboardShortcut(".")
                .disabled(store.selection.isEmpty)
            Divider()
            Button("Продолжить все") { store.startAll() }.keyboardShortcut("r", modifiers: [.command, .option])
            Button("Остановить все") { store.pauseAll() }.keyboardShortcut(".", modifiers: [.command, .option])
            Divider()
            Button(store.isSuspended ? "Возобновить работу движка" : "Приостановить всё до отмены") {
                let path = store.isSuspended ? "transfer/resumeSession" : "transfer/pauseSession"
                store.perform { try await $0.post(path) }
            }
            Divider()
            Button(store.slowMode ? "Снять ограничение скорости" : "Ограничить скорость", systemImage: "tortoise") {
                store.toggleSlowMode()
            }
            .keyboardShortcut("l")
            Picker("Когда всё скачается", selection: Binding { store.whenFinished } set: { store.whenFinished = $0 }) {
                ForEach(FinishAction.allCases) { Text($0.title).tag($0) }
            }
            Divider()
            Button("Статистика…", systemImage: "chart.bar") {
                store.sheet = .stats
                store.activate()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }
    }
}
