import AppKit
import Testing
@testable import Potok

private func torrent(_ hash: String = "a", name: String = "x", state: String, progress: Double) -> Torrent {
    try! API.decoder.decode(Torrent.self, from: Data(torrentJSON(hash, name: name, state: state, progress: progress).utf8))
}

private func torrentJSON(_ hash: String, name: String = "x", state: String, progress: Double = 0.5) -> String {
    """
    {"hash":"\(hash)","name":"\(name)","size":100,"progress":\(progress),"dlspeed":0,"upspeed":0,"num_seeds":1,"num_leechs":0,
    "num_complete":1,"num_incomplete":0,"ratio":0.5,"eta":8640000,"state":"\(state)","seq_dl":false,"force_start":false,
    "save_path":"/tmp","content_path":"/tmp/x","added_on":1,"completion_on":-1,"downloaded":0,"uploaded":0,"amount_left":0,
    "completed":0,"dl_limit":0,"up_limit":0,"magnet_uri":"magnet:?","comment":"","has_metadata":true,
    "category":"","tags":"a, b","f_l_piece_prio":false,"super_seeding":false,"auto_tmm":false,"priority":0,"ratio_limit":-2,
    "seeding_time_limit":-2,"inactive_seeding_time_limit":-2,"share_limit_action":"Default","share_limits_mode":"Default",
    "tracker":"https://t.example:1/a","trackers_count":1,"download_path":"","availability":1,"time_active":0,"seeding_time":0,
    "last_activity":0,"seen_complete":0,"reannounce":0,"total_size":100,"total_wasted":0,"connections_count":0,"connections_limit":1,
    "popularity":0,"infohash_v1":"","infohash_v2":"","created_by":"","creation_date":0,"private":null,"pieces_num":1,"piece_size":1,"pieces_have":0}
    """
}

@Suite struct IniTests {
    @Test func keepsForeignLinesAndReplacesOwn() {
        var ini = IniFile(text: "[BitTorrent]\nSession\\Port=1\nOther=x=y\n\n[WebUI]\nPort=5\n")
        ini.set(section: "WebUI", key: "Port", value: "9")
        ini.setDefault(section: "BitTorrent", key: "Session\\Port", value: "2")
        ini.set(section: "New", key: "A", value: "1")
        #expect(ini.value(section: "WebUI", key: "Port") == "9")
        #expect(ini.value(section: "BitTorrent", key: "Session\\Port") == "1")
        #expect(ini.value(section: "BitTorrent", key: "Other") == "x=y")
        #expect(IniFile(text: ini.text).text == ini.text)
        #expect(ini.value(section: "New", key: "A") == "1")
    }

    @Test func webAccessIsLocalAndLocked() {
        var ini = IniFile(text: "[WebUI]\nAddress=*\nLocalHostAuth=false\nUseUPnP=true\n")
        Engine.configure(&ini, port: 1234, key: "k", downloads: "/d", listenPort: 5)
        #expect(ini.value(section: "WebUI", key: "Address") == "127.0.0.1")
        #expect(ini.value(section: "WebUI", key: "LocalHostAuth") == "true")
        #expect(ini.value(section: "WebUI", key: "UseUPnP") == "false")
        #expect(ini.value(section: "BitTorrent", key: "Session\\TorrentContentRemoveOption") == "MoveToTrash")
    }

    @Test func keyHasEngineFormat() {
        let key = Engine.randomKey()
        #expect(key.hasPrefix("qbt_") && key.count == 32)
        #expect(key != Engine.randomKey())
    }
}

@Suite struct ModelTests {
    @Test func finishedOnlyAfterRealDownload() {
        let done = torrent(state: "stalledUP", progress: 1)
        #expect(Store.finished(old: [torrent(state: "downloading", progress: 0.9)], new: [done]).count == 1)
        #expect(Store.finished(old: [torrent(state: "checkingDL", progress: 0.5)], new: [done]).isEmpty)
        #expect(Store.finished(old: [done], new: [done]).isEmpty)
        #expect(Store.finished(old: [], new: [done]).isEmpty)
    }

    @Test(arguments: [("stoppedDL", Phase.paused), ("stoppedUP", .finished), ("forcedDL", .downloading), ("missingFiles", .missing), ("нечто", .error)])
    func phases(state: String, phase: Phase) { #expect(Phase(state: state) == phase) }

    @Test func sortIsStable() {
        let list = [torrent("b", name: "Серия 10", state: "stoppedDL", progress: 0), torrent("a", name: "Серия 2", state: "stoppedDL", progress: 0)]
        #expect(SortOrder.name.sort(list).map(\.hash) == ["a", "b"])
        #expect(SortOrder.speed.sort(list).map(\.hash) == ["a", "b"])
    }

    @Test func magnetFromMetadata() throws {
        let data = Data(#"{"hash":"h","infohash_v1":"abc","infohash_v2":"","info":{"name":"n","length":3,"files":[{"path":"n/a","length":3}]}}"#.utf8)
        #expect(try API.decoder.decode(Metadata.self, from: data).magnet == "magnet:?xt=urn:btih:abc")
    }

    @Test func treeGroupsFolders() {
        let nodes = FileNode.tree([.init(index: 0, path: "A/b.txt", size: 1), .init(index: 1, path: "A/C/d.txt", size: 2), .init(index: 2, path: "z", size: 4)])
        #expect(nodes.map(\.name) == ["A", "z"])
        #expect(nodes[0].size == 3 && Set(nodes[0].indexes) == [0, 1])
    }

    @Test func treeSkipsSingleRoot() {
        let nodes = FileNode.tree([.init(index: 0, path: "Имя/a", size: 1), .init(index: 1, path: "Имя/b", size: 1)])
        #expect(nodes.map(\.name) == ["a", "b"])
    }
}

@Suite struct TextTests {
    @Test func formEncoding() {
        #expect(API.encode(["a": "x&y=я +", "b": "1"]) == "a=x%26y%3D%D1%8F%20%2B&b=1")
    }

    @Test func links() {
        #expect(Store.isLink("magnet:?xt=urn:btih:abc"))
        #expect(Store.isLink("https://example.org/a.torrent"))
        #expect(!Store.isLink("file:///etc/passwd"))
        #expect(!Store.isLink("просто текст"))
    }

    @Test func almostDoneIsNotDone() {
        #expect(Format.percent(0.99999).hasPrefix("99,9"))
        #expect(Format.percent(1).hasPrefix("100"))
        #expect(Format.eta(8_640_000) == nil)
        #expect(Format.eta(30) == "меньше минуты")
    }
}

@Suite struct FullPortTests {
    @Test func sidebarMatches() {
        let item = torrent(state: "stoppedDL", progress: 0.5)
        #expect(item.tagList == ["a", "b"])
        #expect(SidebarItem.tag("b").matches(item))
        #expect(!SidebarItem.tag("").matches(item))
        #expect(SidebarItem.category("").matches(item))
        #expect(!SidebarItem.category("Видео").matches(item))
        #expect(SidebarItem.tracker("t.example").matches(item))
    }

    /// Числа в боковой панели должны совпадать с тем, что покажет список.
    @Test func countsMatchLists() throws {
        let list = try ["", "Видео", "Видео/Сериалы", "Видео/Сериалы/Новые", "Видеокурсы"].enumerated().map { index, category in
            var json = try JSONDecoder().decode(JSONValue.self, from: Data(torrentJSON("\(index)", state: index == 0 ? "stoppedDL" : "downloading").utf8))
            json["category"] = .string(category)
            json["tags"] = .string(index == 1 ? "" : "a, b")
            return try API.decoder.decode(Torrent.self, from: JSONEncoder().encode(json))
        }
        let counts = ListCounts(list)
        for filter in Filter.allCases { #expect(counts.filters[filter] ?? 0 == list.count(where: filter.matches), "\(filter)") }
        for name in ["", "Видео", "Видео/Сериалы", "Видео/Сериалы/Новые", "Видеокурсы", "Нет"] {
            #expect(counts.categories[name] ?? 0 == list.count(where: SidebarItem.category(name).matches), "\(name)")
        }
        for name in ["", "a", "b"] { #expect(counts.tags[name] ?? 0 == list.count(where: SidebarItem.tag(name).matches), "\(name)") }
        #expect(counts.trackers == ["t.example": 5])
    }

    @Test func articleTextHasNoMarkup() {
        let html = "<style>x{}</style><p>Один &amp;lt;b&gt;</p><img src=\"http://evil/x.png\"><script>alert(1)</script>Два<br/>Три"
        #expect(RSSArticle.plain(html) == "Один &lt;b>\nДва\nТри")
    }

    @Test func feedTree() throws {
        let json = #"{"Папка":{"Лента":{"uid":"1","url":"https://a/rss","isLoading":false,"hasError":true,"articles":[{"id":"7","title":"T","date":"27 Dec 2026 10:00:00 +0200","isRead":false}]}}}"#
        let items = RSSItem.tree(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
        #expect(items.count == 1 && !items[0].isFeed && items[0].unread == 1 && items[0].hasError)
        let feed = try #require(RSSItem.find("Папка\\Лента", in: items))
        #expect(feed.url == "https://a/rss" && feed.articles[0].date != nil)
    }

    @Test func onlyChangedPreferencesAreSent() {
        let old: [String: JSONValue] = ["dht": .bool(true), "listen_port": .int(1), "max_ratio": .double(1), "max_ratio_enabled": .bool(false)]
        var new = old
        #expect(PreferencesModel.changes(from: old, to: new).isEmpty)
        new["listen_port"] = .int(2)
        #expect(PreferencesModel.changes(from: old, to: new) == ["listen_port": .int(2)])
        new["listen_port"] = .int(1)
        new["max_ratio_enabled"] = .bool(true)
        #expect(Set(PreferencesModel.changes(from: old, to: new).keys) == ["max_ratio", "max_ratio_enabled"])
    }

    @Test func urlListsAreEncodedTwice() {
        #expect(API.urls(["http://a/b?c|d", ""]) == "http%3A%2F%2Fa%2Fb%3Fc%7Cd|")
    }
}

@Suite struct SymbolTests {
    /// Опечатка в названии значка даёт пустую кнопку, а компилятор её не видит.
    @Test func allSymbolsExist() throws {
        let words: Set = ["names", "enabled", "limits", "category", "stats"]  // обычные строки рядом со значками
        let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        for file in try FileManager.default.subpathsOfDirectory(atPath: sources.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
            for use in text.matches(of: /(?:systemImage|systemName): [^\n]*|case \.\w+: "[a-z0-9.]+"/) {
                for name in String(use.output).matches(of: /"([a-z0-9]+(?:\.[a-z0-9]+)*)"/) where !words.contains(String(name.1)) {
                    #expect(NSImage(systemSymbolName: String(name.1), accessibilityDescription: nil) != nil, "\(name.1) в \(file)")
                }
            }
        }
    }
}

@Suite struct UpdateTests {
    @Test(arguments: [("release-5.3.3", "v5.3.2", true), ("release-5.3.2", "v5.3.2", false), ("release-5.10.0", "v5.9.9", true),
                      ("v0.2", "0.2.0", false), ("v0.1.9", "0.2.0", false), ("5.4", "5.3.9", true)])
    func compares(new: String, old: String, newer: Bool) { #expect(Updates.isNewer(new, than: old) == newer) }
}

@Suite struct WatchTests {
    @Test func startsWhenBeginningAndEndAreReady() {
        // 100 частей по 1 МБ: нужны первые 20 и последняя
        var states = Array(repeating: 0, count: 110)
        #expect(!Watch.isReady(states: states, range: 5...104, pieceSize: 1_000_000))
        for index in 5..<25 { states[index] = 2 }
        #expect(!Watch.isReady(states: states, range: 5...104, pieceSize: 1_000_000))
        states[104] = 2
        #expect(Watch.isReady(states: states, range: 5...104, pieceSize: 1_000_000))
        states[24] = 1
        #expect(!Watch.isReady(states: states, range: 5...104, pieceSize: 1_000_000))
    }

    @Test func smallFileNeedsAllPieces() {
        #expect(Watch.isReady(states: [2, 2], range: 0...1, pieceSize: 1_000_000))
        #expect(!Watch.isReady(states: [2, 0, 2], range: 0...2, pieceSize: 1_000_000))
        #expect(!Watch.isReady(states: [], range: 0...1, pieceSize: 1_000_000))
    }

    @Test func setsOtherFilesAsideAndRemembersTheirPriority() {
        func file(_ index: Int, _ priority: Int, _ progress: Double = 0) -> TorrentFile {
            TorrentFile(index: index, name: "\(index).mkv", size: 1, progress: progress, priority: priority, pieceRange: nil)
        }
        // 1 — смотрим, 3 — уже скачан, 4 — отключил сам пользователь
        let first = Watch.setAside([file(0, 1), file(1, 1), file(2, 6), file(3, 1, 1), file(4, 0)], for: file(1, 1), earlier: nil)
        #expect(first.files == [0: 1, 2: 6])
        // передумали и смотрим 2: прежние приоритеты не теряются
        let second = Watch.setAside([file(0, 0), file(1, 1), file(2, 0), file(4, 0)], for: file(2, 0), earlier: first)
        #expect(second.files == [0: 1, 1: 1])
    }

    @Test func picksBiggestVideo() {
        let files = [("a/sample.mkv", 10), ("a/Film.MKV", 900), ("a/big.iso", 5000)].enumerated().map {
            TorrentFile(index: $0.offset, name: $0.element.0, size: Int64($0.element.1), progress: 0, priority: 1, pieceRange: [0, 1])
        }
        #expect(Watch.main(files)?.index == 1)
        #expect(Watch.main([files[2]]) == nil)
    }
}

@Suite struct ActionLinkTests {
    @Test func readsOnlyKnownActions() throws {
        #expect(Store.Action(try #require(URL(string: "potok://pause"))) == .pause)
        #expect(Store.Action(try #require(URL(string: "POTOK://Unlimit"))) == .unlimit)
        #expect(Store.Action(try #require(URL(string: "potok://delete"))) == nil)
        #expect(Store.Action(try #require(URL(string: "https://pause"))) == nil)
    }
}
