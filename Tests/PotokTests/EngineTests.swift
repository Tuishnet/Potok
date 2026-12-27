import Foundation
import Testing
@testable import Potok

private nonisolated let engineBinary = URL(filePath: #filePath).deletingLastPathComponent()
    .appending(path: "../../engine/out/qbittorrent-nox.app/Contents/MacOS/qbittorrent-nox").standardizedFileURL

/// Проверяет команды приложения на настоящем движке с временными данными.
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: engineBinary.path), "движок не собран"), .timeLimit(.minutes(2)))
@MainActor struct EngineTests {
    private func wait(_ what: String, seconds: Double = 15, _ check: @MainActor () async throws -> Bool) async throws {
        let end = Date.now + seconds
        while .now < end {
            if try await check() { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        Issue.record("Не дождались: \(what)")
    }

    private func withEngine(_ body: @MainActor (API, URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "potok-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let engine = Engine(environment: ["POTOK_PROFILE": folder.appending(path: "p").path, "POTOK_ENGINE": engineBinary.path])
        await engine.start()
        do {
            let api = try #require(engine.api, "\(engine.status)")
            // ничего не отправляем в настоящую сеть
            try await api.setPreferences(["dht": .bool(false), "pex": .bool(false), "lsd": .bool(false), "upnp": .bool(false),
                                          "save_path": .string(folder.appending(path: "d").path)])
            try await body(api, folder)
        } catch { Issue.record(error) }
        await engine.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Создаёт торрент из папки с двумя файлами и сразу раздаёт его.
    private func makeTorrent(_ api: API, _ folder: URL, name: String = "Проба", seed: Bool = true) async throws -> URL {
        let source = folder.appending(path: name)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 300_000).write(to: source.appending(path: "один.bin"))
        try Data(repeating: 2, count: 90_000).write(to: source.appending(path: "два.bin"))
        let file = folder.appending(path: name + ".torrent")
        try await api.post("torrentcreator/addTask", [
            "sourcePath": source.path, "torrentFilePath": file.path, "pieceSize": "16384", "format": "hybrid",
            "startSeeding": seed ? "true" : "false", "comment": "Привет", "trackers": API.urls(["http://127.0.0.1:9/a?x=1&y=%20", "", "http://127.0.0.1:9/b"]),
            "urlSeeds": API.urls(["http://127.0.0.1:9/w/"]),
        ])
        try await wait("создание торрента") {
            let task = try await api.json("torrentcreator/status").array.first { $0["torrentFilePath"].string == file.path }
            #expect(task?["status"].string != "Failed", "\(task?["errorMessage"].string ?? "")")
            return task?["status"].string == "Finished"
        }
        return file
    }

    @Test func torrentCommands() async throws {
        try await withEngine { api, folder in
            _ = try await makeTorrent(api, folder)
            try await wait("раздача") { try await api.torrents().first?.isComplete == true }
            var item = try #require(try await api.torrents().first)
            let hash = item.hash
            @MainActor func reload() async throws { item = try #require(try await api.torrents().first) }
            #expect(item.comment == "Привет")

            // категории и метки
            try await api.post("torrents/createCategory", ["category": "Видео/new_shows", "savePath": folder.path, "downloadPathEnabled": "false", "downloadPath": ""])
            try await api.command("setCategory", [hash], ["category": "Видео/new_shows"])
            try await api.command("addTags", [hash], ["tags": "раз,два"])
            try await api.command("removeTags", [hash], ["tags": "раз"])
            let overview = try await api.overview()
            #expect(overview.categories.first { $0.name == "Видео/new_shows" } == Category(name: "Видео/new_shows", savePath: folder.path, downloadPath: ""))
            #expect(Set(overview.tags) == ["раз", "два"])
            try await reload()
            #expect(item.category == "Видео/new_shows" && item.tagList == ["два"])

            // лимиты
            try await api.command("setDownloadLimit", [hash], ["limit": "10240"])
            try await api.command("setUploadLimit", [hash], ["limit": "20480"])
            try await api.command("setShareLimits", [hash], ["ratioLimit": "2.5", "seedingTimeLimit": "60", "inactiveSeedingTimeLimit": "-1", "shareLimitAction": "Remove", "shareLimitsMode": "MatchAll"])
            try await reload()
            #expect(item.dlLimit == 10240 && item.upLimit == 20480 && item.ratioLimit == 2.5 && item.seedingTimeLimit == 60)
            #expect(item.inactiveSeedingTimeLimit == -1 && item.shareLimitAction == "Remove" && item.shareLimitsMode == "MatchAll")

            // переключатели
            try await api.command("setSuperSeeding", [hash], ["value": "true"])
            try await api.command("setForceStart", [hash], ["value": "true"])
            try await api.command("toggleSequentialDownload", [hash])
            try await api.command("toggleFirstLastPiecePrio", [hash])
            try await api.command("setComment", [hash], ["comment": "Новый"])
            try await wait("переключатели") {
                try await reload()
                return item.superSeeding && item.forceStart && item.seqDl && item.fLPiecePrio && item.comment == "Новый"
            }

            // очередь
            try await api.setPreferences(["queueing_enabled": .bool(true)])
            try await api.command("topPrio", [hash])
            #expect(try await api.overview().serverState.queueing)

            // трекеры и веб-источники
            #expect(try await api.trackers(hash).contains { $0.url == "http://127.0.0.1:9/a?x=1&y=%20" })
            try await api.post("torrents/editTracker", ["hash": hash, "url": "http://127.0.0.1:9/b", "newUrl": "http://127.0.0.1:9/c"])
            try await api.post("torrents/addTrackers", ["hash": hash, "urls": "http://127.0.0.1:9/d"])
            try await api.post("torrents/removeTrackers", ["hash": hash, "urls": API.urls(["http://127.0.0.1:9/a?x=1&y=%20"])])
            #expect(Set(try await api.trackers(hash).filter { !$0.isPseudo }.map(\.url)) == ["http://127.0.0.1:9/c", "http://127.0.0.1:9/d"])
            try await api.command("reannounce", [hash], ["urls": API.urls(["http://127.0.0.1:9/c"])])
            @MainActor func seeds() async throws -> [String] { try await api.json("torrents/webseeds", ["hash": hash]).array.map(\.["url"].string) }
            #expect(try await seeds() == ["http://127.0.0.1:9/w/"])
            try await api.post("torrents/addWebSeeds", ["hash": hash, "urls": API.urls(["http://127.0.0.1:9/x/"])])
            try await wait("новый веб-источник") { try await seeds().count == 2 }
            try await api.post("torrents/editWebSeed", ["hash": hash, "origUrl": API.urls(["http://127.0.0.1:9/x/"]), "newUrl": API.urls(["http://127.0.0.1:9/y/"])])
            try await api.post("torrents/removeWebSeeds", ["hash": hash, "urls": API.urls(["http://127.0.0.1:9/w/"])])
            try await wait("веб-источники") { try await seeds() == ["http://127.0.0.1:9/y/"] }

            // файлы
            #expect(try await api.json("torrents/pieceStates", ["hash": hash]).array.allSatisfy { $0.int == 2 })
            try await api.post("torrents/rename", ["hash": hash, "name": "Имя"])
            try await api.post("torrents/renameFile", ["hash": hash, "oldPath": "Проба/два.bin", "newPath": "Проба/три.bin"])
            try await api.post("torrents/renameFolder", ["hash": hash, "oldPath": "Проба", "newPath": "Папка"])
            try await wait("переименование") {
                try await reload()
                return FileManager.default.fileExists(atPath: folder.appending(path: "Папка/три.bin").path) && item.name == "Имя"
            }
            let target = folder.appending(path: "Новое место")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try await api.command("setLocation", [hash], ["location": target.path])
            try await wait("перенос") { FileManager.default.fileExists(atPath: target.appending(path: "Папка/один.bin").path) }
            #expect(try await api.get("torrents/export", ["hash": hash]).first == UInt8(ascii: "d"))

            // участники, пауза движка, статистика, журнал
            #expect(try await api.json("sync/torrentPeers", ["hash": hash, "rid": "0"])["full_update"].bool)
            try await api.post("transfer/pauseSession")
            #expect(try await api.overview().serverState.sessionState)
            try await api.post("transfer/resumeSession")
            #expect(try await api.json("log/main", ["last_known_id": "-1"]).array.count > 3)
            _ = try await api.json("log/peers", ["last_known_id": "-1"])

            try await api.post("torrents/removeCategories", ["categories": "Видео/new_shows"])
            try await api.post("torrents/deleteTags", ["tags": "раз,два"])
            #expect(try await api.overview().tags.isEmpty)
        }
    }

    @Test func addWithOptions() async throws {
        try await withEngine { api, folder in
            let file = try await makeTorrent(api, folder, seed: false)
            let info = try await api.parse(torrentFile: Data(contentsOf: file))
            #expect(info.info?.files.count == 2)
            try await api.add(try #require(info.magnet), options: [
                "stopped": "true", "category": "Новая", "tags": "x,y", "rename": "Своё имя", "contentLayout": "NoSubfolder", "stopCondition": "None",
                "sequentialDownload": "true", "firstLastPiecePrio": "true", "addToTopOfQueue": "true", "seedMode": "false",
                "dlLimit": "1024", "upLimit": "2048", "savepath": folder.appending(path: "сюда").path, "autoTMM": "false", "filePriorities": "1,0",
            ])
            try await wait("добавление") { try await !api.torrents().isEmpty }
            let item = try #require(try await api.torrents().first)
            #expect(item.name == "Своё имя" && item.category == "Новая" && Set(item.tagList) == ["x", "y"])
            #expect(item.seqDl && item.fLPiecePrio && item.dlLimit == 1024 && item.upLimit == 2048 && item.savePath.hasSuffix("сюда"))
            let files = try await api.files(item.hash)
            #expect(files.map(\.priority).filter { $0 == 0 }.count == 1 && files.allSatisfy { !$0.name.contains("/") || $0.name.hasPrefix(".unwanted/") })
        }
    }

    @Test func feedsRulesAndSearch() async throws {
        try await withEngine { api, folder in
            // сайт на этом же Mac: лента, торрент из неё и плагин поиска
            let port = Int.random(in: 20000...40000)
            let site = folder.appending(path: "site")
            try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
            let file = try await makeTorrent(api, folder, seed: false)
            try FileManager.default.copyItem(at: file, to: site.appending(path: "t.torrent"))
            try """
            <?xml version="1.0"?><rss version="2.0"><channel><title>Л</title>
            <item><title>Show S01E02</title><guid>1</guid><link>http://127.0.0.1:\(port)/page</link><description>&lt;b&gt;Текст&lt;/b&gt;</description>
            <pubDate>Sun, 27 Dec 2026 10:00:00 +0200</pubDate><enclosure url="http://127.0.0.1:\(port)/t.torrent" type="application/x-bittorrent"/></item>
            <item><title>Other</title><guid>2</guid><link>http://127.0.0.1:\(port)/2</link></item></channel></rss>
            """.write(to: site.appending(path: "rss.xml"), atomically: true, encoding: .utf8)
            let server = Process()
            server.executableURL = URL(filePath: "/usr/bin/python3")
            server.arguments = ["-m", "http.server", "\(port)", "--bind", "127.0.0.1", "--directory", site.path]
            server.standardOutput = FileHandle.nullDevice
            server.standardError = FileHandle.nullDevice
            try server.run()
            defer { server.terminate() }
            let feed = "http://127.0.0.1:\(port)/rss.xml"
            try await wait("сайт") { (try? await URLSession.shared.data(from: URL(string: feed)!)) != nil }

            try await api.setPreferences(["rss_processing_enabled": .bool(true), "rss_auto_downloading_enabled": .bool(true)])
            try await api.post("rss/addFolder", ["path": "Папка"])
            try await api.post("rss/addFeed", ["url": feed, "path": "Папка\\Лента"])
            let model = RSSModel()
            try await wait("статьи") {
                await model.load(api)
                return model.articles.count == 2
            }
            let article = try #require(model.articles.first { $0.title == "Show S01E02" })
            #expect(article.text == "Текст" && article.torrentURL.hasSuffix("t.torrent") && article.date != nil)
            try await api.post("rss/markAsRead", ["itemPath": article.feedPath, "articleId": try #require(model.articles.first { $0.title == "Other" }).id])
            await model.load(api)
            #expect(model.items.first?.unread == 1)
            try await api.post("rss/moveItem", ["itemPath": "Папка\\Лента", "destPath": "Сериалы"])
            try await api.post("rss/setFeedRefreshInterval", ["path": "Сериалы", "refreshInterval": "600"])

            let rule = #"{"enabled":true,"mustContain":"Show","affectedFeeds":["\#(feed)"],"torrentParams":{"category":"Сериалы","tags":["rss"],"stopped":true}}"#
            try await api.post("rss/setRule", ["ruleName": "Правило", "ruleDef": rule])
            await model.loadRules(api)
            #expect(model.rules["Правило"]?["mustContain"].string == "Show")
            #expect(try await api.json("rss/matchingArticles", ["ruleName": "Правило"]).object.values.first?.array.map(\.string) == ["Show S01E02"])
            try await wait("автозагрузка", seconds: 12) { try await !api.torrents().isEmpty }
            let added = try #require(try await api.torrents().first)
            #expect(added.category == "Сериалы" && added.tagList == ["rss"])
            // сразу после добавления движок коротко проверяет файлы
            try await wait("пауза") { try await api.torrents().first?.phase.isStopped == true }
            try await api.upload("rss/importRules", try await api.get("rss/exportRules"), name: "rules.json")
            try await api.post("rss/renameRule", ["ruleName": "Правило", "newRuleName": "Б"])
            try await api.post("rss/cloneRule", ["sourceName": "Б", "cloneName": "В"])
            try await api.post("rss/removeRule", ["ruleName": "Б"])
            await model.loadRules(api)
            #expect(Array(model.rules.keys) == ["В"])
            try await api.post("rss/removeItem", ["path": "Сериалы"])

            // ссылка на .torrent, как из RSS и поиска: сначала сведения, потом добавление с выбором файлов
            let link = "http://127.0.0.1:\(port)/t.torrent"
            try await api.delete(try await api.torrents().map(\.hash), files: false)
            try await wait("сведения по ссылке") { try await api.fetchMetadata(link, plugin: nil).info != nil }
            try await api.add(link, options: ["stopped": "true", "filePriorities": "0,1"])
            try await wait("добавление по ссылке") { try await !api.torrents().isEmpty }

            let plugin = folder.appending(path: "proba.py")
            try """
            # VERSION: 1.0
            from novaprinter import prettyPrinter
            class proba(object):
                url = 'http://127.0.0.1:\(port)'
                name = 'Проба'
                supported_categories = {'all': '0', 'movies': '1'}
                def search(self, what, cat='all'):
                    prettyPrinter({'link': self.url + '/t.torrent', 'name': 'Найдено ' + what, 'size': '390000', 'seeds': 5, 'leech': 1, 'engine_url': self.url, 'desc_link': self.url + '/page', 'pub_date': 1700000000})
            """.write(to: plugin, atomically: true, encoding: .utf8)
            try await api.post("search/installPlugin", ["sources": plugin.path])
            let search = SearchModel()
            try await wait("плагин") {
                await search.loadPlugins(api)
                return !search.plugins.isEmpty
            }
            #expect(search.plugins.first?.name == "proba" && search.kinds.map(\.id) == ["movies"])
            let job = try JSONDecoder().decode(JSONValue.self, from: await api.post("search/start", ["pattern": "test", "category": "all", "plugins": "enabled"]))["id"].int
            try await wait("поиск") { try await api.json("search/status", ["id": "\(job)"]).array.first?["status"].string == "Stopped" }
            let hits = try API.decoder.decode([String: [SearchHit]].self, from: JSONEncoder().encode(["results": try await api.json("search/results", ["id": "\(job)", "offset": "0"])["results"]]))["results"] ?? []
            #expect(hits.count == 1 && hits.first?.nbSeeders == 5 && hits.first?.fileName.contains("test") == true, "\(hits)")
            try await api.post("search/enablePlugin", ["names": "proba", "enable": "false"])
            try await api.post("search/uninstallPlugin", ["names": "proba"])
        }
    }

    /// Каждая настройка из окна должна существовать в движке и сохраняться.
    @Test func preferences() async throws {
        try await withEngine { api, folder in
            let source = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
                .appending(path: "../../Sources/Potok/Views/SettingsView.swift").standardizedFileURL, encoding: .utf8)
            let known = try await api.preferences().object
            let used = Set(source.matches(of: /"([a-zA-Z0-9]+(?:_[a-zA-Z0-9]+)+|dht|pex|lsd|encryption|upnp)"/).map { String($0.1) })
            #expect(used.count > 120)
            #expect(used.subtracting(known.keys).subtracting(["max_ratio", "schedule_"]).isEmpty, "\(used.subtracting(known.keys))")

            let watched = folder.appending(path: "watch")
            try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
            let new: [String: JSONValue] = [
                "listen_port": .int(50123), "dl_limit": .int(1_024_000), "alt_up_limit": .int(51200), "scheduler_enabled": .bool(true),
                "schedule_from_hour": .int(9), "schedule_from_min": .int(30), "schedule_to_hour": .int(18), "schedule_to_min": .int(15), "scheduler_days": .int(1),
                "max_ratio_enabled": .bool(true), "max_ratio": .double(1.5), "max_ratio_act": .int(3), "share_limits_mode": "MatchAll",
                "queueing_enabled": .bool(true), "max_active_downloads": .int(-1), "max_connec": .int(-1), "proxy_type": "SOCKS5", "proxy_ip": "127.0.0.1", "proxy_port": .int(9),
                "torrent_content_layout": "Subfolder", "torrent_stop_condition": "FilesChecked", "banned_IPs": "10.1.1.1", "torrent_content_remove_option": "Delete",
                "scan_dirs": .object([watched.path: .int(1)]), "upload_choking_algorithm": .int(2), "bittorrent_protocol": .int(1),
                "current_network_interface": "lo0", "rss_refresh_interval": .int(15), "mail_notification_encryption_type": "STARTTLS",
            ]
            try await api.setPreferences(new)
            let saved = try await api.preferences()
            for (key, value) in new { #expect(saved[key] == value, "\(key)") }
            #expect(try await api.json("app/networkInterfaceList").array.contains { $0["value"].string == "lo0" })
        }
    }
}
