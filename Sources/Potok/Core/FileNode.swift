import Foundation

/// Дерево папок и файлов торрента.
nonisolated struct FileNode: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// Полный путь внутри раздачи.
    let path: String
    /// Номера всех файлов внутри (у файла — один свой).
    let indexes: [Int]
    let size: Int64
    let children: [FileNode]?

    struct Item: Sendable {
        let index: Int
        let path: String
        let size: Int64
    }

    /// Единственную общую папку не показываем: её имя и так совпадает с названием раздачи.
    static func tree(_ items: [Item]) -> [FileNode] {
        let nodes = build(items.map { ($0.path.split(separator: "/").map(String.init), $0) }, prefix: "")
        if nodes.count == 1, let children = nodes[0].children { return children }
        return nodes
    }

    private static func build(_ entries: [([String], Item)], prefix: String) -> [FileNode] {
        var order: [String] = []
        var folders: [String: [([String], Item)]] = [:]
        var files: [FileNode] = []
        for (parts, item) in entries {
            if parts.count <= 1 {
                files.append(FileNode(id: "\(item.index)", name: parts.first ?? item.path, path: item.path, indexes: [item.index], size: item.size, children: nil))
            } else {
                if folders[parts[0]] == nil { order.append(parts[0]) }
                folders[parts[0], default: []].append((Array(parts.dropFirst()), item))
            }
        }
        let nodes = order.map { name in
            let path = prefix + name + "/"
            let children = build(folders[name]!, prefix: path)
            return FileNode(id: path, name: name, path: String(path.dropLast()), indexes: children.flatMap(\.indexes),
                            size: children.reduce(0) { $0 + $1.size }, children: children)
        }
        return (nodes + files).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
