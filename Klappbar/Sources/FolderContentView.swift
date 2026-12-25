import AppKit
import SwiftUI

/// Maße der drei Ansichten; daraus ergibt sich die Größe des Fensters.
struct FolderLayout {
    static let margin: CGFloat = 14
    let content: FolderContent
    let count: Int

    var columns: Int { count > 4 ? min(count, 4) : min(max(count, 1), 2) }

    var size: CGSize {
        switch content {
        case .grid:
            let lines = (count + columns - 1) / columns
            return CGSize(width: CGFloat(columns) * 92 + 16, height: CGFloat(lines) * 92 + 16)
        case .list:
            return CGSize(width: 240, height: CGFloat(count) * 36 + 12)
        case .fan, .automatic:
            return CGSize(width: 280, height: CGFloat(count) * 56)
        }
    }

    /// Stelle im Fenster, die genau unter dem Ordner-Symbol liegen soll.
    var anchorX: CGFloat {
        content == .fan ? size.width + Self.margin - 29 : size.width / 2 + Self.margin
    }
}

struct FolderContentView: View {
    let rows: [AppRow]
    let layout: FolderLayout
    let height: CGFloat
    let open: (String) -> Void

    var body: some View {
        framed
            .frame(width: layout.size.width, height: height)
            .padding(FolderLayout.margin)
    }

    @ViewBuilder
    private var framed: some View {
        if layout.content == .fan {
            scroll
        } else {
            scroll
                .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: Color.black.opacity(0.35), radius: 8, x: 0, y: 4)
        }
    }

    private var scroll: some View {
        ScrollView(.vertical, showsIndicators: false) { items }
    }

    @ViewBuilder
    private var items: some View {
        switch layout.content {
        case .grid:
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(92), spacing: 0), count: layout.columns), spacing: 0) {
                ForEach(rows) { row in FolderItem(row: row, content: .grid, open: open) }
            }
            .padding(8)
        case .list:
            VStack(spacing: 0) {
                ForEach(rows) { row in FolderItem(row: row, content: .list, open: open) }
            }
            .padding(6)
        case .fan, .automatic:
            VStack(spacing: 0) {
                ForEach(rows) { row in FolderItem(row: row, content: .fan, open: open) }
            }
        }
    }
}

private struct FolderItem: View {
    let row: AppRow
    let content: FolderContent
    let open: (String) -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: { open(row.id) }) { label }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help(row.name)
    }

    @ViewBuilder
    private var label: some View {
        switch content {
        case .grid:
            VStack(spacing: 6) {
                icon(48)
                Text(row.name).font(.system(size: 11)).lineLimit(1)
            }
            .foregroundColor(hovered ? .white : .primary)
            .frame(width: 88, height: 88)
            .background(highlight)
        case .list:
            HStack(spacing: 10) {
                icon(22)
                Text(row.name).font(.system(size: 13)).lineLimit(1)
                Spacer()
            }
            .foregroundColor(hovered ? .white : .primary)
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(highlight)
        case .fan, .automatic:
            HStack(spacing: 10) {
                Spacer()
                Text(row.name).font(.system(size: 13)).lineLimit(1)
                    .foregroundColor(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(hovered ? Color.accentColor : Color.black.opacity(0.75)))
                icon(46)
            }
            .padding(.trailing, 6)
            .frame(height: 56)
        }
    }

    private func icon(_ side: CGFloat) -> some View {
        Image(nsImage: row.icon).resizable()
            .frame(width: side, height: side)
            .opacity(row.running ? 1 : 0.45)
            .contentShape(Rectangle())
    }

    private var highlight: some View {
        RoundedRectangle(cornerRadius: 8).fill(hovered ? Color.accentColor : Color.black.opacity(0.001))
    }
}

/// Rahmenloses, durchsichtiges Fenster unter dem Ordner-Symbol.
final class FolderPanel: NSPanel {
    var onClose: (() -> Void)?

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { onClose?() }

    static func make() -> FolderPanel {
        let panel = FolderPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}
