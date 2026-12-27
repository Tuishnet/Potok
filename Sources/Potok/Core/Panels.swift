import AppKit
import UniformTypeIdentifiers

enum Panels {
    static func open(folders: Bool = false, files: Bool = false, types: [UTType] = [], message: String = "", button: String = "") async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folders
        panel.canChooseFiles = files
        panel.canCreateDirectories = folders
        panel.allowedContentTypes = types
        panel.message = message
        if !button.isEmpty { panel.prompt = button }
        return await panel.begin() == .OK ? panel.url : nil
    }

    static func save(name: String) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacing("/", with: "_")
        return await panel.begin() == .OK ? panel.url : nil
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Ссылки приходят с чужих сайтов, поэтому открываем только обычные веб-адреса.
    static func openWeb(_ text: String) {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        NSWorkspace.shared.open(url)
    }
}
