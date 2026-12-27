import ServiceManagement
import SwiftUI

struct SettingsView: View {
    private enum Page: String, CaseIterable, Identifiable {
        case general = "Основные", downloads = "Загрузки", speed = "Скорость", seeding = "Раздача и очередь", connection = "Соединение"
        case privacy = "Приватность", feeds = "RSS и поиск", automation = "Автоматизация", advanced = "Дополнительно"
        var id: Self { self }
        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .downloads: "arrow.down.circle"
            case .speed: "gauge.with.dots.needle.67percent"
            case .seeding: "arrow.up.circle"
            case .connection: "network"
            case .privacy: "lock.shield"
            case .feeds: "dot.radiowaves.up.forward"
            case .automation: "bolt.badge.automatic"
            case .advanced: "wrench.and.screwdriver"
            }
        }
    }

    @Environment(Store.self) private var store
    @State private var model = PreferencesModel()
    @State private var page = Page.general

    var body: some View {
        // не NavigationSplitView: в окне настроек он не слушается ширины и обрезает названия
        HStack(spacing: 0) {
            List(Page.allCases, selection: $page) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                .listStyle(.sidebar)
                .frame(width: 205)
            Group {
                if page == .general {
                    GeneralSettings()
                } else {
                    Form { content }.formStyle(.grouped).disabled(!model.isLoaded)
                }
            }
            .id(page)
            .navigationTitle(page.rawValue)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 800, height: 620)
        .task {
            // каждое открытие окна — со свежими значениями
            model.reset()
            while !model.isLoaded, !Task.isCancelled {
                await model.load(store.engine.api)
                if !model.isLoaded { try? await Task.sleep(for: .milliseconds(300)) }
            }
        }
        .task(id: model.draft) {
            // сохраняем, когда пользователь закончил печатать
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { model.save(store) }
        }
        .onDisappear { model.save(store) }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .general: EmptyView()
        case .downloads: DownloadSettings(model: model)
        case .speed: SpeedSettings(model: model)
        case .seeding: SeedingSettings(model: model)
        case .connection: ConnectionSettings(model: model)
        case .privacy: PrivacySettings(model: model)
        case .feeds: FeedSettings(model: model)
        case .automation: AutomationSettings(model: model)
        case .advanced: AdvancedSettings(model: model)
        }
    }
}

/// Настройки движка по их собственным именам. Отправляем только то, что поменялось.
@Observable
final class PreferencesModel {
    var draft: [String: JSONValue] = [:]
    private(set) var isLoaded = false
    @ObservationIgnored private var saved: [String: JSONValue] = [:]

    /// Эти настройки движок понимает только вместе.
    private nonisolated static let groups = ["max_ratio", "max_seeding_time", "max_inactive_seeding_time", "schedule_"]

    func reset() { isLoaded = false }

    func load(_ api: API?) async {
        guard let values = try? await api?.preferences().object, !Task.isCancelled else { return }
        var new = values
        // выключенный лимит движок отдаёт как −1
        if new["max_ratio"]?.double ?? 0 < 0 { new["max_ratio"] = .double(1) }
        for key in ["max_seeding_time", "max_inactive_seeding_time"] where new[key]?.int ?? 0 < 0 { new[key] = .int(1440) }
        saved = new
        draft = new
        isLoaded = true
    }

    func save(_ store: Store) {
        guard isLoaded else { return }
        let changes = Self.changes(from: saved, to: draft)
        guard !changes.isEmpty else { return }
        saved = draft
        store.perform { try await $0.setPreferences(changes) }
    }

    nonisolated static func changes(from old: [String: JSONValue], to new: [String: JSONValue]) -> [String: JSONValue] {
        let changed = new.filter { old[$0.key] != $0.value }
        let groups = groups.filter { group in changed.keys.contains { $0.hasPrefix(group) } }
        return new.filter { item in changed[item.key] != nil || groups.contains { item.key.hasPrefix($0) } }
    }

    subscript(key: String) -> JSONValue { draft[key] ?? .null }
    func bool(_ key: String) -> Binding<Bool> { Binding { self[key].bool } set: { self.draft[key] = .bool($0) } }
    func int(_ key: String) -> Binding<Int> { Binding { self[key].int } set: { self.draft[key] = .int($0) } }
    func double(_ key: String) -> Binding<Double> { Binding { self[key].double } set: { self.draft[key] = .double($0) } }
    func string(_ key: String) -> Binding<String> { Binding { self[key].string } set: { self.draft[key] = .string($0) } }
}

// MARK: - Кирпичики

private struct Switch: View {
    let title: String
    let key: String
    let model: PreferencesModel
    init(_ title: String, _ key: String, _ model: PreferencesModel) { (self.title, self.key, self.model) = (title, key, model) }
    var body: some View { Toggle(title, isOn: model.bool(key)) }
}

private struct Number: View {
    let title: String
    let key: String
    let model: PreferencesModel
    var unit = ""
    init(_ title: String, _ key: String, _ model: PreferencesModel, unit: String = "") {
        (self.title, self.key, self.model, self.unit) = (title, key, model, unit)
    }
    var body: some View {
        LabeledContent(title) {
            TextField(title, value: model.int(key), format: .number.grouping(.never))
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 90)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
    }
}

private struct Line: View {
    let title: String
    let key: String
    let model: PreferencesModel
    var prompt = ""
    var isSecret = false
    init(_ title: String, _ key: String, _ model: PreferencesModel, prompt: String = "", isSecret: Bool = false) {
        (self.title, self.key, self.model, self.prompt, self.isSecret) = (title, key, model, prompt, isSecret)
    }
    var body: some View {
        if isSecret { SecureField(title, text: model.string(key)) }
        else { TextField(title, text: model.string(key), prompt: Text(prompt)) }
    }
}

private struct Lines: View {
    let title: String
    let key: String
    let model: PreferencesModel
    init(_ title: String, _ key: String, _ model: PreferencesModel) { (self.title, self.key, self.model) = (title, key, model) }
    var body: some View {
        VStack(alignment: .leading) {
            Text(title)
            TextEditor(text: model.string(key)).font(.callout.monospaced()).scrollContentBackground(.hidden).frame(height: 80)
                .padding(4).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        }
    }
}

/// Выбор из вариантов, которые движок хранит числом или словом.
private struct Choice: View {
    let title: String
    let key: String
    let model: PreferencesModel
    let options: [(JSONValue, String)]
    init(_ title: String, _ key: String, _ model: PreferencesModel, _ options: [(JSONValue, String)]) {
        (self.title, self.key, self.model, self.options) = (title, key, model, options)
    }
    var body: some View {
        Picker(title, selection: Binding { options.firstIndex { $0.0 == model[key] } ?? 0 } set: { model.draft[key] = options[$0].0 }) {
            ForEach(options.indices, id: \.self) { Text(options[$0].1).tag($0) }
        }
    }
}

/// Предел, где −1 значит «без ограничения».
private struct OptionalNumber: View {
    let title: String
    let key: String
    let model: PreferencesModel
    let initial: Int
    init(_ title: String, _ key: String, _ model: PreferencesModel, initial: Int) {
        (self.title, self.key, self.model, self.initial) = (title, key, model, initial)
    }
    var body: some View {
        LabeledContent(title) {
            if model[key].int > 0 {
                TextField(title, value: model.int(key), format: .number.grouping(.never)).labelsHidden().multilineTextAlignment(.trailing).frame(width: 90)
            } else {
                Text("без ограничения").foregroundStyle(.secondary)
            }
            Toggle(title, isOn: Binding { model[key].int > 0 } set: { model.draft[key] = .int($0 ? initial : -1) }).labelsHidden()
        }
    }
}

// MARK: - Страницы

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.menuBarSpeed) private var menuBarSpeed = true
    @AppStorage(SettingsKey.preventSleep) private var preventSleep = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var message: String?

    var body: some View {
        Form {
            Toggle("Открывать при входе в систему", isOn: $openAtLogin)
                .onChange(of: openAtLogin) { _, on in
                    guard on != (SMAppService.mainApp.status == .enabled) else { return }
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        message = error.localizedDescription
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            Toggle("Скорость в строке меню", isOn: $menuBarSpeed)
            Toggle("Не давать Mac заснуть, пока идёт загрузка", isOn: $preventSleep)
            LabeledContent("Magnet-ссылки и .torrent") {
                Button("Открывать в «Потоке»") { Task { await makeDefault() } }
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }

    private func makeDefault() async {
        let app = Bundle.main.bundleURL
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "magnet")
            try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: .init(importedAs: "org.bittorrent.torrent"))
            message = "Готово: ссылки и файлы открываются в «Потоке»."
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct DownloadSettings: View {
    let model: PreferencesModel

    var body: some View {
        Section("Папки") {
            FolderField(title: "Папка загрузок", path: model.string("save_path"))
            Switch("Незаконченные держать отдельно", "temp_path_enabled", model)
            if model["temp_path_enabled"].bool { FolderField(title: "Незаконченные", path: model.string("temp_path")) }
            Switch("Раскладывать по папкам категорий", "auto_tmm_enabled", model)
            Switch("Папка категории и без автоматической раскладки", "use_category_paths_in_manual_mode", model)
        }
        Section("Переносить файлы, когда меняется") {
            Switch("Категория раздачи", "torrent_changed_tmm_enabled", model)
            Switch("Папка загрузок", "save_path_changed_tmm_enabled", model)
            Switch("Папка категории", "category_changed_tmm_enabled", model)
        }
        Section("Новые раздачи") {
            Switch("Добавлять на паузе", "add_stopped_enabled", model)
            Switch("Ставить в начало очереди", "add_to_top_of_queue", model)
            Choice("Папка раздачи", "torrent_content_layout", model, [("Original", "Как в торренте"), ("Subfolder", "Всегда создавать"), ("NoSubfolder", "Не создавать")])
            Choice("Останавливать", "torrent_stop_condition", model, [("None", "Не останавливать"), ("MetadataReceived", "Когда получены сведения"), ("FilesChecked", "Когда проверены файлы")])
            Switch("Повтор: добавить новые трекеры к раздаче", "merge_trackers", model)
        }
        Section("Файлы") {
            Switch("Сразу занимать место на диске", "preallocate_all", model)
            Switch("Дописывать .!qB к незаконченным", "incomplete_files_ext", model)
            Switch("Ненужные файлы держать в папке .unwanted", "use_unwanted_folder", model)
            Switch("Не качать файлы по списку имён", "excluded_file_names_enabled", model)
            if model["excluded_file_names_enabled"].bool { Lines("Имена, по одному на строку (*.exe)", "excluded_file_names", model) }
            Choice("Удалённые файлы", "torrent_content_remove_option", model, [("MoveToTrash", "В Корзину"), ("Delete", "Стирать сразу")])
        }
        Section("Копии .torrent") {
            Switch("Сохранять копии", "torrent_files_backup_enabled", model)
            if model["torrent_files_backup_enabled"].bool { FolderField(title: "Куда", path: model.string("torrent_files_backup_dir")) }
            Switch("Копии завершённых", "torrent_files_finished_backup_dir_enabled", model)
            if model["torrent_files_finished_backup_dir_enabled"].bool { FolderField(title: "Куда", path: model.string("torrent_files_finished_backup_dir")) }
        }
    }
}

private struct SpeedSettings: View {
    let model: PreferencesModel

    var body: some View {
        Section {
            SpeedField(title: "Загрузка", bytes: model.int("dl_limit"))
            SpeedField(title: "Отдача", bytes: model.int("up_limit"))
        } header: { Text("Обычная скорость") } footer: { Text("0 — без ограничения.") }
        Section("Когда включена «черепаха»") {
            SpeedField(title: "Загрузка", bytes: model.int("alt_dl_limit"))
            SpeedField(title: "Отдача", bytes: model.int("alt_up_limit"))
        }
        Section("Расписание «черепахи»") {
            Switch("Включать по расписанию", "scheduler_enabled", model)
            if model["scheduler_enabled"].bool {
                time("С", "schedule_from_hour", "schedule_from_min")
                time("До", "schedule_to_hour", "schedule_to_min")
                Choice("Дни", "scheduler_days", model, ["Каждый день", "Будни", "Выходные", "Понедельник", "Вторник", "Среда", "Четверг", "Пятница", "Суббота", "Воскресенье"].enumerated().map { (.int($0.offset), $0.element) })
            }
        }
        Section("На что действуют пределы") {
            Switch("Соединения µTP", "limit_utp_rate", model)
            Switch("Служебные данные", "limit_tcp_overhead", model)
            Switch("Локальная сеть", "limit_lan_peers", model)
        }
    }

    private func time(_ title: String, _ hour: String, _ minute: String) -> some View {
        DatePicker(title, selection: Binding {
            Calendar.current.date(bySettingHour: model[hour].int, minute: model[minute].int, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            model.draft[hour] = .int(parts.hour ?? 0)
            model.draft[minute] = .int(parts.minute ?? 0)
        }, displayedComponents: .hourAndMinute)
    }
}

private struct SeedingSettings: View {
    let model: PreferencesModel

    var body: some View {
        Section {
            Switch("По рейтингу", "max_ratio_enabled", model)
            if model["max_ratio_enabled"].bool { TextField("Рейтинг", value: model.double("max_ratio"), format: .number.precision(.fractionLength(0...2))) }
            Switch("По времени раздачи", "max_seeding_time_enabled", model)
            if model["max_seeding_time_enabled"].bool { Number("Время", "max_seeding_time", model, unit: "мин") }
            Switch("Если никто не качает", "max_inactive_seeding_time_enabled", model)
            if model["max_inactive_seeding_time_enabled"].bool { Number("Простой", "max_inactive_seeding_time", model, unit: "мин") }
            Choice("Условия", "share_limits_mode", model, [("MatchAny", "Хватит любого"), ("MatchAll", "Нужны все")])
            Choice("Затем", "max_ratio_act", model, [(.int(0), "Остановить"), (.int(1), "Убрать из списка"), (.int(3), "Удалить с файлами"), (.int(2), "Включить супер-раздачу")])
        } header: { Text("Когда прекращать раздачу") } footer: { Text("Рейтинг 1 означает, что отдано столько же, сколько скачано.") }
        Section("Очередь") {
            Switch("Качать по очереди", "queueing_enabled", model)
            if model["queueing_enabled"].bool {
                OptionalNumber("Загрузок сразу", "max_active_downloads", model, initial: 3)
                OptionalNumber("Раздач сразу", "max_active_uploads", model, initial: 3)
                OptionalNumber("Всего сразу", "max_active_torrents", model, initial: 5)
                Switch("Не считать медленные", "dont_count_slow_torrents", model)
                if model["dont_count_slow_torrents"].bool {
                    Number("Медленная загрузка: меньше", "slow_torrent_dl_rate_threshold", model, unit: "КиБ/с")
                    Number("Медленная отдача: меньше", "slow_torrent_ul_rate_threshold", model, unit: "КиБ/с")
                    Number("В течение", "slow_torrent_inactive_timer", model, unit: "с")
                }
            }
            Number("Проверять файлы сразу у", "max_active_checking_torrents", model, unit: "раздач")
        }
        Section {
            Choice("Кому отдавать", "upload_choking_algorithm", model, [(.int(0), "Всем по очереди"), (.int(1), "Самым быстрым"), (.int(2), "Анти-лич")])
            Choice("Места для отдачи", "upload_slots_behavior", model, [(.int(0), "Постоянное число"), (.int(1), "По скорости отдачи")])
        }
        Section("Трекеры для новых раздач") {
            Switch("Добавлять свои", "add_trackers_enabled", model)
            if model["add_trackers_enabled"].bool { Lines("Адреса, по одному на строку", "add_trackers", model) }
            Switch("Брать список по ссылке", "add_trackers_from_url_enabled", model)
            if model["add_trackers_from_url_enabled"].bool { Line("Ссылка", "add_trackers_url", model, prompt: "https://…") }
        }
    }
}

private struct ConnectionSettings: View {
    @Environment(Store.self) private var store
    let model: PreferencesModel
    @State private var interfaces: [(name: String, value: String)] = []
    @State private var addresses: [String] = []

    var body: some View {
        Section {
            Number("Порт", "listen_port", model)
            Switch("Открывать порт на роутере (UPnP)", "upnp", model)
            Choice("Протокол", "bittorrent_protocol", model, [(.int(0), "TCP и µTP"), (.int(1), "Только TCP"), (.int(2), "Только µTP")])
        }
        Section {
            Picker("Сеть", selection: Binding { model["current_network_interface"].string } set: {
                model.draft["current_network_interface"] = .string($0)
                model.draft["current_interface_address"] = .string("")
            }) {
                Text("Любая").tag("")
                ForEach(interfaces, id: \.value) { Text($0.name == $0.value ? $0.name : "\($0.name) (\($0.value))").tag($0.value) }
                let current = model["current_network_interface"].string
                if !current.isEmpty, !interfaces.contains(where: { $0.value == current }) { Text("\(current) (сейчас нет)").tag(current) }
            }
            Picker("Адрес", selection: model.string("current_interface_address")) {
                Text("Все").tag("")
                Text("Все IPv4").tag("0.0.0.0")
                Text("Все IPv6").tag("::")
                ForEach(addresses, id: \.self) { Text($0).tag($0) }
            }
        } footer: { Text("Если выбрать сеть VPN, без неё «Поток» качать не будет.") }
        .task(id: model["current_network_interface"]) {
            guard let api = store.engine.api else { return }
            if let list = try? await api.json("app/networkInterfaceList").array { interfaces = list.map { ($0["name"].string, $0["value"].string) } }
            if let list = try? await api.json("app/networkInterfaceAddressList", ["iface": model["current_network_interface"].string]).array {
                addresses = list.map(\.string).filter { $0 != "0.0.0.0" && $0 != "::" }
            }
        }
        Section("Пределы соединений") {
            OptionalNumber("Всего", "max_connec", model, initial: 500)
            OptionalNumber("На раздачу", "max_connec_per_torrent", model, initial: 100)
            OptionalNumber("Мест для отдачи всего", "max_uploads", model, initial: 20)
            OptionalNumber("Мест для отдачи на раздачу", "max_uploads_per_torrent", model, initial: 4)
        }
        Section("Прокси") {
            Choice("Вид", "proxy_type", model, [("None", "Нет"), ("SOCKS5", "SOCKS5"), ("SOCKS4", "SOCKS4"), ("HTTP", "HTTP")])
            if model["proxy_type"].string != "None" {
                Line("Адрес", "proxy_ip", model)
                Number("Порт", "proxy_port", model)
                if model["proxy_type"].string != "SOCKS4" {
                    Switch("Нужен вход", "proxy_auth_enabled", model)
                    if model["proxy_auth_enabled"].bool {
                        Line("Имя", "proxy_username", model)
                        Line("Пароль", "proxy_password", model, isSecret: true)
                    }
                }
                Switch("Имена сайтов узнавать через прокси", "proxy_hostname_lookup", model)
                Switch("Для торрентов", "proxy_bittorrent", model)
                Switch("Для соединений с участниками", "proxy_peer_connections", model)
                Switch("Для RSS", "proxy_rss", model)
                Switch("Для поиска и остального", "proxy_misc", model)
            }
        }
        Section("I2P") {
            Switch("Использовать I2P", "i2p_enabled", model)
            if model["i2p_enabled"].bool {
                Line("Адрес", "i2p_address", model)
                Number("Порт", "i2p_port", model)
                Switch("Смешивать с обычной сетью (раскрывает адрес)", "i2p_mixed_mode", model)
                Switch("Обмен участниками внутри I2P", "i2p_pex_enabled", model)
            }
        }
    }
}

private struct PrivacySettings: View {
    let model: PreferencesModel

    var body: some View {
        Section("Поиск участников") {
            Switch("DHT", "dht", model)
            Switch("Обмен участниками (PeX)", "pex", model)
            Switch("В локальной сети", "lsd", model)
        }
        Section {
            Choice("Шифрование", "encryption", model, [(.int(0), "Предпочитать"), (.int(1), "Требовать"), (.int(2), "Выключить")])
            Switch("Анонимный режим", "anonymous_mode", model)
        } footer: { Text("Анонимный режим скрывает название программы, но не твой IP-адрес.") }
        Section("Блокировка адресов") {
            Switch("Фильтр из файла", "ip_filter_enabled", model)
            if model["ip_filter_enabled"].bool {
                LabeledContent("Файл .dat, .p2p или .p2b") {
                    Text((model["ip_filter_path"].string as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Выбрать…") { Task { if let url = await Panels.open(files: true) { model.draft["ip_filter_path"] = .string(url.path) } } }
                }
                Switch("Применять и к трекерам", "ip_filter_trackers", model)
            }
            Lines("Заблокированные адреса, по одному на строку", "banned_IPs", model)
        }
        Section("Проверки") {
            Switch("Проверять сертификаты трекеров", "validate_https_tracker_certificate", model)
            Switch("Не пускать торренты к адресам домашней сети", "ssrf_mitigation", model)
            Switch("Не соединяться со служебными портами", "block_peers_on_privileged_ports", model)
            Switch("Помечать файлы как скачанные из интернета", "mark_of_the_web", model)
        }
    }
}

private struct FeedSettings: View {
    let model: PreferencesModel

    var body: some View {
        Section("RSS") {
            Switch("Обновлять ленты", "rss_processing_enabled", model)
            Number("Каждые", "rss_refresh_interval", model, unit: "мин")
            Number("Пауза между запросами к одному сайту", "rss_fetch_delay", model, unit: "с")
            Number("Хранить статей в ленте", "rss_max_articles_per_feed", model)
        }
        Section("Автозагрузка") {
            Switch("Скачивать по правилам", "rss_auto_downloading_enabled", model)
            Switch("Скачивать исправленные серии (REPACK, PROPER)", "rss_download_repack_proper_episodes", model)
            Lines("Как узнавать номер серии (регулярные выражения)", "rss_smart_episode_filters", model)
        }
        Section {
            LabeledContent("Python") {
                Text(model["python_executable_path"].string.isEmpty ? "найти самому" : model["python_executable_path"].string).foregroundStyle(.secondary)
                Button("Выбрать…") { Task { if let url = await Panels.open(files: true) { model.draft["python_executable_path"] = .string(url.path) } } }
                if !model["python_executable_path"].string.isEmpty { Button("Сбросить") { model.draft["python_executable_path"] = "" } }
            }
        } header: { Text("Поиск") } footer: { Text("Плагины поиска написаны на Python.") }
    }
}

private struct AutomationSettings: View {
    @Environment(Store.self) private var store
    let model: PreferencesModel

    var body: some View {
        Section {
            ForEach(model["scan_dirs"].object.keys.sorted(), id: \.self) { folder in
                LabeledContent((folder as NSString).abbreviatingWithTildeInPath) {
                    Picker("Куда качать", selection: Binding {
                        let value = model["scan_dirs"][folder]
                        return if case .string = value { 2 } else { value.int }
                    } set: { choice in
                        if choice < 2 { model.draft["scan_dirs"]?[folder] = .int(choice) }
                        else { Task { if let url = await Panels.open(folders: true) { model.draft["scan_dirs"]?[folder] = .string(url.path) } } }
                    }) {
                        Text("В папку загрузок").tag(1)
                        Text("Туда же").tag(0)
                        if case .string(let path) = model["scan_dirs"][folder] { Text((path as NSString).abbreviatingWithTildeInPath).tag(2) }
                        else { Text("Другая папка…").tag(2) }
                    }
                    .labelsHidden().fixedSize()
                    Button("Убрать", systemImage: "xmark.circle.fill") {
                        var folders = model["scan_dirs"].object
                        folders[folder] = nil
                        model.draft["scan_dirs"] = .object(folders)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            Button("Добавить папку…", systemImage: "plus") {
                Task {
                    guard let url = await Panels.open(folders: true) else { return }
                    var folders = model["scan_dirs"].object
                    folders[url.path] = .int(1)
                    model.draft["scan_dirs"] = .object(folders)
                }
            }
        } header: { Text("Следить за папками") } footer: { Text("Новые .torrent из этих папок добавятся сами.") }
        Section {
            Switch("Когда раздача добавлена", "autorun_on_torrent_added_enabled", model)
            if model["autorun_on_torrent_added_enabled"].bool { Line("Команда", "autorun_on_torrent_added_program", model) }
            Switch("Когда загрузка завершена", "autorun_enabled", model)
            if model["autorun_enabled"].bool { Line("Команда", "autorun_program", model) }
        } header: { Text("Запускать программу") } footer: {
            Text("Подставится само: %N — название, %L — категория, %G — метки, %F — путь к содержимому, %D — папка, %C — число файлов, %Z — размер, %T — трекер, %I — хеш v1.")
        }
        Section("Письмо о завершении") {
            Switch("Присылать", "mail_notification_enabled", model)
            if model["mail_notification_enabled"].bool {
                Line("Кому", "mail_notification_email", model)
                Line("От кого", "mail_notification_sender", model)
                Line("Сервер SMTP", "mail_notification_smtp", model)
                Choice("Защита", "mail_notification_encryption_type", model, [("SMTPS", "SMTPS"), ("STARTTLS", "STARTTLS"), ("None", "Нет")])
                Switch("Нужен вход", "mail_notification_auth_enabled", model)
                if model["mail_notification_auth_enabled"].bool {
                    Line("Имя", "mail_notification_username", model)
                    Line("Пароль", "mail_notification_password", model, isSecret: true)
                }
                Button("Отправить пробное письмо") {
                    model.save(store)
                    store.perform {
                        try await Task.sleep(for: .milliseconds(500))
                        try await $0.post("app/sendTestEmail")
                    }
                }
            }
        }
    }
}

private struct AdvancedSettings: View {
    let model: PreferencesModel

    var body: some View {
        Section {
            Text("Обычно здесь ничего менять не нужно.").foregroundStyle(.secondary)
            Switch("Перепроверять раздачу после загрузки", "recheck_completed_torrents", model)
            Switch("Определять страны участников", "resolve_peer_countries", model)
            Switch("Определять имена компьютеров участников", "resolve_peer_host_names", model)
            Switch("Запускаться с паузой", "start_paused", model)
            Number("Сохранять состояние каждые", "save_resume_data_interval", model, unit: "мин")
            Number("Наибольший размер .torrent", "torrent_file_size_limit", model, unit: "Б")
            Choice("Хранить состояние", "resume_data_storage_type", model, [("Legacy", "В файлах"), ("SQLite", "В базе SQLite")])
        } footer: { Text("Способ хранения и вид доступа к диску меняются после перезапуска.") }
        Section("Диск") {
            Number("Потоков чтения и записи", "async_io_threads", model)
            Number("Потоков проверки", "hashing_threads", model)
            Number("Открытых файлов", "file_pool_size", model)
            Number("Память на проверку", "checking_memory_use", model, unit: "МиБ")
            Number("Очередь на запись", "disk_queue_size", model, unit: "Б")
            Choice("Доступ к диску", "disk_io_type", model, [(.int(0), "Обычный"), (.int(1), "Отображение в память"), (.int(2), "POSIX"), (.int(3), "Простой pread/pwrite"), (.int(4), "pread/pwrite")])
            Choice("Кэш чтения", "disk_io_read_mode", model, [(.int(1), "Системный"), (.int(0), "Выключен")])
            Choice("Кэш записи", "disk_io_write_mode", model, [(.int(1), "Системный"), (.int(0), "Выключен"), (.int(2), "Сквозная запись")])
            Switch("Держать соседние части вместе", "enable_piece_extent_affinity", model)
            Switch("Подсказывать участникам части из памяти", "enable_upload_suggestions", model)
        }
        Section("Сеть") {
            Number("Новых соединений в секунду", "connection_speed", model)
            Number("Буфер отдачи", "send_buffer_watermark", model, unit: "КиБ")
            Number("Нижняя граница буфера", "send_buffer_low_watermark", model, unit: "КиБ")
            Number("Множитель буфера", "send_buffer_watermark_factor", model, unit: "%")
            Number("Буфер сокета на отправку", "socket_send_buffer_size", model, unit: "Б")
            Number("Буфер сокета на приём", "socket_receive_buffer_size", model, unit: "Б")
            Number("Очередь входящих", "socket_backlog_size", model)
            Number("Исходящие порты с", "outgoing_ports_min", model)
            Number("Исходящие порты до", "outgoing_ports_max", model)
            Number("Срок аренды UPnP", "upnp_lease_duration", model, unit: "с")
            Number("Метка трафика (DSCP)", "peer_tos", model)
            Choice("TCP и µTP вместе", "utp_tcp_mixed_mode", model, [(.int(0), "Предпочитать TCP"), (.int(1), "Поровну по участникам")])
            Switch("Несколько соединений с одного адреса", "enable_multi_connections_from_same_ip", model)
            Switch("Соединяться и во время раздачи", "seeding_outgoing_connections", model)
            Switch("Адреса с национальными буквами", "idn_support_enabled", model)
        }
        Section("Трекеры") {
            Switch("Сообщать всем трекерам группы", "announce_to_all_trackers", model)
            Switch("Сообщать всем группам", "announce_to_all_tiers", model)
            Switch("Сообщать заново при смене адреса", "reannounce_when_address_changed", model)
            Line("Сообщать адрес", "announce_ip", model, prompt: "определять самому")
            Number("Сообщать порт", "announce_port", model)
            Number("Одновременных запросов", "max_concurrent_http_announces", model)
            Number("Ждать при выходе", "stop_tracker_timeout", model, unit: "с")
            Switch("Свой трекер", "enable_embedded_tracker", model)
            if model["enable_embedded_tracker"].bool { Number("Порт трекера", "embedded_tracker_port", model) }
        }
        Section("Участники") {
            Number("Отключать при смене участников", "peer_turnover", model, unit: "%")
            Number("Начинать при заполнении", "peer_turnover_cutoff", model, unit: "%")
            Number("Менять каждые", "peer_turnover_interval", model, unit: "с")
            Number("Запросов в очереди у участника", "request_queue_size", model)
            Number("Запрошенных блоков на участника", "max_outstanding_block_requests", model)
            Line("Стартовые узлы DHT", "dht_bootstrap_nodes", model)
        }
    }
}
