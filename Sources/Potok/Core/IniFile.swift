import Foundation

/// Минимальная правка файла настроек движка (формат QSettings INI).
/// Незнакомые строки остаются как есть.
nonisolated struct IniFile {
    private(set) var lines: [String]

    init(text: String) {
        lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        while lines.last?.isEmpty == true { lines.removeLast() }
    }

    var text: String { lines.joined(separator: "\n") + "\n" }

    func value(section: String, key: String) -> String? {
        guard let range = sectionRange(section) else { return nil }
        return lines[range].first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }

    mutating func set(section: String, key: String, value: String) {
        let line = "\(key)=\(value)"
        guard let range = sectionRange(section) else {
            if !lines.isEmpty { lines.append("") }
            lines += ["[\(section)]", line]
            return
        }
        if let index = range.first(where: { lines[$0].hasPrefix(key + "=") }) {
            lines[index] = line
        } else {
            lines.insert(line, at: range.lowerBound)
        }
    }

    mutating func setDefault(section: String, key: String, value: String) {
        if self.value(section: section, key: key) == nil {
            set(section: section, key: key, value: value)
        }
    }

    /// Строки раздела без заголовка.
    private func sectionRange(_ section: String) -> Range<Int>? {
        guard let header = lines.firstIndex(of: "[\(section)]") else { return nil }
        let start = header + 1
        let end = lines[start...].firstIndex { $0.hasPrefix("[") } ?? lines.endIndex
        return start..<end
    }
}
