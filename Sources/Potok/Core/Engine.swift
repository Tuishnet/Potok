import Darwin
import Foundation
import Observation

/// Запускает движок (qbittorrent-nox) и следит за ним.
/// Движок слушает только 127.0.0.1 на случайном порту, доступ — по случайному ключу,
/// новому при каждом запуске.
@Observable
final class Engine {
    enum Status: Equatable {
        case stopped, starting, running
        case failed(String)
    }

    private(set) var status: Status = .stopped
    private(set) var api: API?

    let profile: URL
    private let executable: URL
    private var process: Process?
    private var isStopping = false
    private var recentCrashes: [Date] = []
    private var lock: Int32 = -1

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        profile = environment["POTOK_PROFILE"].map { URL(filePath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "Potok/Engine")
        executable = environment["POTOK_ENGINE"].map { URL(filePath: $0) }
            ?? Self.bundledEngine
    }

    private static var bundledEngine: URL {
        let inside = "qbittorrent-nox.app/Contents/MacOS/qbittorrent-nox"
        let bundled = Bundle.main.bundleURL.appending(path: "Contents/Helpers/\(inside)")
        #if DEBUG
        // запуск из Xcode или `swift run`: движок берём прямо из проекта
        if !FileManager.default.fileExists(atPath: bundled.path) {
            return URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../engine/out/\(inside)").standardizedFileURL
        }
        #endif
        return bundled
    }

    /// Две копии приложения с одними данными отбирали бы друг у друга движок.
    private func lockProfile() throws -> Bool {
        guard lock < 0 else { return true }
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        // O_CLOEXEC: иначе замок унаследует движок и удержит его после аварии приложения
        lock = open(profile.appending(path: "app.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw POSIXError(.EACCES) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            lock = -1
            return false
        }
        return true
    }

    private var pidFile: URL { profile.appending(path: "engine.pid") }

    func start() async {
        guard status != .starting, status != .running else { return }
        status = .starting
        isStopping = false
        do {
            guard try lockProfile() else {
                status = .failed(String(localized: "«Поток» уже запущен в другом окне. Закрой его и попробуй снова."))
                return
            }
            await stopOrphan()
            let port = try Self.freePort()
            let key = Self.randomKey()
            try prepareConfig(port: port, key: key)

            let process = Process()
            process.executableURL = executable
            process.arguments = ["--profile=\(profile.path)", "--confirm-legal-notice"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [weak self] finished in
                let pid = finished.processIdentifier
                Task { @MainActor in self?.processDidExit(pid: pid) }
            }
            try process.run()
            self.process = process
            try? "\(process.processIdentifier)".write(to: pidFile, atomically: true, encoding: .utf8)

            let api = API(port: port, key: key)
            for _ in 0..<100 {
                if self.process == nil { return }  // уже завершился, статус выставлен
                if (try? await api.version()) != nil {
                    self.api = api
                    status = .running
                    return
                }
                try await Task.sleep(for: .milliseconds(200))
            }
            isStopping = true
            process.terminate()
            status = .failed(String(localized: "Движок не отвечает."))
        } catch {
            status = .failed(String(localized: "Не удалось запустить движок: \(error.localizedDescription)"))
        }
    }

    /// Даёт движку сохранить состояние раздач и ждёт его завершения.
    func stop() async {
        guard let process else { return }
        isStopping = true
        try? await api?.shutdown()
        api = nil
        await Self.waitForExit(process.processIdentifier, seconds: 15) { process.isRunning }
        if process.isRunning {
            process.terminate()
            await Self.waitForExit(process.processIdentifier, seconds: 5) { process.isRunning }
        }
        self.process = nil
        try? FileManager.default.removeItem(at: pidFile)
        status = .stopped
    }

    /// Просит движок завершиться, но не ждёт: он ещё несколько секунд прощается с трекерами.
    /// Следующий запуск увидит пометку в `engine.pid` и дождётся его сам.
    func release() async {
        guard let process else { return }
        isStopping = true
        try? "\(process.processIdentifier) stopping".write(to: pidFile, atomically: true, encoding: .utf8)
        let asked = await withTaskGroup(of: Bool.self) { [api] group in
            group.addTask { if let api { (try? await api.shutdown()) != nil } else { false } }
            group.addTask {
                try? await Task.sleep(for: .seconds(1))
                return false
            }
            defer { group.cancelAll() }
            return await group.next() ?? false
        }
        // движок ещё запускается или не отвечает: SIGTERM он тоже понимает как обычный выход
        if !asked { process.terminate() }
    }

    private func processDidExit(pid: Int32) {
        guard process?.processIdentifier == pid else { return }
        process = nil
        api = nil
        guard !isStopping else { return }

        recentCrashes = recentCrashes.filter { $0.timeIntervalSinceNow > -60 } + [.now]
        if recentCrashes.count >= 3 {
            status = .failed(String(localized: "Движок несколько раз подряд завершился с ошибкой."))
            return
        }
        status = .stopped
        Task {
            try? await Task.sleep(for: .seconds(1))
            await start()
        }
    }

    // MARK: - Подготовка

    private func prepareConfig(port: Int, key: String) throws {
        let folder = profile.appending(path: "qBittorrent/config")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // в настройках лежит ключ доступа, поэтому папку видит только владелец
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profile.path)

        let file = folder.appending(path: "qBittorrent.ini")
        var ini = IniFile(text: (try? String(contentsOf: file, encoding: .utf8)) ?? "")
        Self.configure(&ini, port: port, key: key,
                       downloads: URL.downloadsDirectory.appending(path: "Potok").path,
                       listenPort: Int.random(in: 49160...65000))
        try ini.text.write(to: file, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    nonisolated static func configure(_ ini: inout IniFile, port: Int, key: String, downloads: String, listenPort: Int) {
        // обязательные при каждом запуске
        ini.set(section: "LegalNotice", key: "Accepted", value: "true")
        ini.set(section: "WebUI", key: "Enabled", value: "true")
        ini.set(section: "WebUI", key: "Address", value: "127.0.0.1")
        ini.set(section: "WebUI", key: "Port", value: "\(port)")
        ini.set(section: "WebUI", key: "APIKey", value: key)
        ini.set(section: "WebUI", key: "LocalHostAuth", value: "true")
        ini.set(section: "WebUI", key: "UseUPnP", value: "false")
        // начальные значения, дальше их меняет пользователь
        ini.setDefault(section: "Preferences", key: "General\\Locale", value: Format.isEnglish ? "en" : "ru")
        for (name, value) in [
            ("Port", "\(listenPort)"),
            ("DefaultSavePath", downloads),
            ("TorrentContentRemoveOption", "MoveToTrash"),
            ("QueueingSystemEnabled", "false"),
            ("HashingThreadsCount", "4"),
            // «черепаха», КиБ/с: у движка по умолчанию 10, это почти остановка
            ("AlternativeGlobalDLSpeedLimit", "1024"),
            ("AlternativeGlobalUPSpeedLimit", "256"),
        ] {
            ini.setDefault(section: "BitTorrent", key: "Session\\\(name)", value: value)
        }
    }

    /// Движок прошлого запуска: ещё прощается с трекерами или остался после аварии приложения.
    private func stopOrphan() async {
        guard let parts = try? String(contentsOf: pidFile, encoding: .utf8).split(separator: " "),
              let first = parts.first, let pid = Int32(first), pid > 1 else { return }
        if Self.path(of: pid)?.hasSuffix("/" + executable.lastPathComponent) == true {
            // уже завершается — не торопим: второй сигнал оборвал бы его на полпути
            if parts.count > 1 { await Self.waitForExit(pid, seconds: 15) { kill(pid, 0) == 0 } }
            if kill(pid, 0) == 0 { kill(pid, SIGTERM) }
            await Self.waitForExit(pid, seconds: 15) { kill(pid, 0) == 0 }
        }
        try? FileManager.default.removeItem(at: pidFile)
    }

    private static func waitForExit(_ pid: Int32, seconds: Double, isRunning: () -> Bool) async {
        let deadline = Date.now.addingTimeInterval(seconds)
        while isRunning(), Date.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func path(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    nonisolated static func randomKey() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var generator = SystemRandomNumberGenerator()
        return "qbt_" + String((0..<28).map { _ in alphabet.randomElement(using: &generator)! })
    }

    nonisolated static func freePort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EMFILE) }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                Darwin.bind(descriptor, raw, length) == 0 && getsockname(descriptor, raw, &length) == 0
            }
        }
        guard result else { throw POSIXError(.EADDRNOTAVAIL) }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}
