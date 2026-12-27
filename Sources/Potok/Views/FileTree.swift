import SwiftUI

/// Дерево файлов с галочками. `trailing` рисует правый край строки.
struct FileTree<Trailing: View, MenuItems: View>: View {
    let nodes: [FileNode]
    let selected: Set<Int>
    let onChange: ([Int], Bool) -> Void
    @ViewBuilder let trailing: (FileNode) -> Trailing
    @ViewBuilder let menu: (FileNode) -> MenuItems

    var body: some View {
        List(nodes, children: \.children) { node in
            HStack(spacing: 8) {
                Button {
                    onChange(node.indexes, state(node) != .on)
                } label: {
                    Image(systemName: state(node).symbol)
                        .foregroundStyle(state(node) == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                        .font(.body)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Скачивать \(node.name)")
                .accessibilityValue(state(node).title)
                Image(nsImage: NSWorkspace.shared.icon(for: node.children == nil ? .init(filenameExtension: (node.name as NSString).pathExtension) ?? .data : .folder))
                    .resizable()
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(node.name).lineLimit(1).truncationMode(.middle).help(node.name)
                Spacer(minLength: 8)
                trailing(node)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .contextMenu { menu(node) }
        }
    }

    private enum Check {
        case on, off, mixed
        var symbol: String {
            switch self {
            case .on: "checkmark.square.fill"
            case .off: "square"
            case .mixed: "minus.square.fill"
            }
        }
        var title: String {
            switch self {
            case .on: String(localized: "да")
            case .off: String(localized: "нет")
            case .mixed: String(localized: "частично")
            }
        }
    }

    private func state(_ node: FileNode) -> Check {
        let count = node.indexes.count(where: selected.contains)
        return count == 0 ? .off : count == node.indexes.count ? .on : .mixed
    }
}
