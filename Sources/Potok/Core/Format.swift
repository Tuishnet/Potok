import Foundation

nonisolated enum Format {
    /// Язык интерфейса: переводы лежат в самой программе, без них (в тестах) всё по-русски.
    static let isEnglish = Bundle.main.preferredLocalizations.first == "en" && Bundle.main.path(forResource: "en", ofType: "lproj") != nil
    private static let locale = isEnglish ? Locale.current : Locale(identifier: "ru_RU")

    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale))
    }

    static func speed(_ value: Int64) -> String { String(localized: "\(bytes(value))/с") }

    static func percent(_ value: Double) -> String {
        // 99,96 % не должно выглядеть как готовое
        let shown = value < 1 ? min(value, 0.999) : 1
        return shown.formatted(.percent.precision(.fractionLength(0...1)).rounded(rule: .down).locale(locale))
    }

    static func ratio(_ value: Double) -> String {
        value < 0 ? "∞" : value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }

    /// Движок отдаёт 8 640 000 секунд, когда срок неизвестен.
    static func eta(_ seconds: Int64) -> String? {
        guard seconds > 0, seconds < 8_640_000 else { return nil }
        guard seconds >= 60 else { return String(localized: "меньше минуты") }
        return Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2).locale(locale))
    }

    static func day(_ timestamp: Int64) -> String? {
        guard timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timestamp)).formatted(.dateTime.day(.twoDigits).month(.twoDigits).year().locale(locale))
    }

    static func date(_ timestamp: Int64) -> String? {
        guard timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(timestamp))
            .formatted(.dateTime.day().month().year().hour().minute().locale(locale))
    }
}
