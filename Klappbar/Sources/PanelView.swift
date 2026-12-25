import AppKit
import SwiftUI

/// Ordnerform wie im Finder: abgerundete Fläche mit Reiter oben links.
struct FolderShape: Shape {
    var tabWidth: CGFloat = 132
    var tabHeight: CGFloat = 28
    var radius: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let left = rect.minX, right = rect.maxX, top = rect.minY, bottom = rect.maxY
        let edge = top + tabHeight
        var path = Path()
        path.move(to: CGPoint(x: left, y: top + radius))
        path.addQuadCurve(to: CGPoint(x: left + radius, y: top), control: CGPoint(x: left, y: top))
        path.addLine(to: CGPoint(x: left + tabWidth - 12, y: top))
        path.addCurve(to: CGPoint(x: left + tabWidth + 16, y: edge),
                      control1: CGPoint(x: left + tabWidth + 4, y: top),
                      control2: CGPoint(x: left + tabWidth, y: edge))
        path.addLine(to: CGPoint(x: right - radius, y: edge))
        path.addQuadCurve(to: CGPoint(x: right, y: edge + radius), control: CGPoint(x: right, y: edge))
        path.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.addQuadCurve(to: CGPoint(x: right - radius, y: bottom), control: CGPoint(x: right, y: bottom))
        path.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.addQuadCurve(to: CGPoint(x: left, y: bottom - radius), control: CGPoint(x: left, y: bottom))
        path.closeSubpath()
        return path
    }
}

struct FolderView: View {
    let title: String
    let rows: [AppRow]
    let visible: Bool
    let setVisible: (Bool, String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 74, maximum: 90), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text("\(rows.count)").font(.system(size: 11)).opacity(0.8)
            }
            .padding(.leading, 14)
            .frame(height: 28)

            if rows.isEmpty {
                Text("Keine Apps").font(.system(size: 12)).opacity(0.8)
                    .frame(maxWidth: .infinity, minHeight: 70)
            } else {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(rows) { row in tile(row) }
                }
                .padding(12)
            }
        }
        .foregroundColor(visible ? .primary : .white)
        .background(FolderShape().fill(fill))
    }

    private var fill: LinearGradient {
        let colors: [Color] = visible
            ? [Color.primary.opacity(0.11), Color.primary.opacity(0.06)]
            : [Color(red: 0.16, green: 0.45, blue: 0.86), Color(red: 0.09, green: 0.34, blue: 0.72)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }

    private func tile(_ row: AppRow) -> some View {
        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: row.icon).resizable()
                    .frame(width: 44, height: 44)
                    .opacity(row.running ? 1 : 0.45)
                    .shadow(color: Color.black.opacity(0.25), radius: 2, x: 0, y: 1)
                if row.running && row.note != nil {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundColor(.orange)
                }
            }
            Text(row.name).font(.system(size: 11)).lineLimit(1)
            Toggle(row.name, isOn: Binding(get: { visible }, set: { setVisible($0, row.id) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
        }
        .frame(maxWidth: .infinity)
        .help(row.note.map { "\(row.name): \($0)" } ?? row.name)
    }
}

struct PanelView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Klappbar").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(model.folded ? "Ausklappen" : "Einklappen") { model.toggle() }
                    .disabled(!model.folded && !model.hasHiddenApps)
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(spacing: 14) {
                    FolderView(title: "Ausgeblendet", rows: model.hiddenRows, visible: false,
                               setVisible: model.setVisible)
                    FolderView(title: "Sichtbar", rows: model.visibleRows, visible: true,
                               setVisible: model.setVisible)
                }
                .animation(.easeInOut(duration: 0.25), value: model.hiddenRows.map { $0.id })
            }
            if !model.trusted {
                Button("⌘-Ziehen erlauben …") { model.requestTrust() }
                    .help("Öffnet die Freigabe „Bedienungshilfen“")
            }
            HStack {
                Toggle("Bei Anmeldung starten", isOn: Binding(
                    get: { model.startsAtLogin }, set: { model.setStartsAtLogin($0) }))
                    .toggleStyle(.checkbox)
                Spacer()
                Button("Beenden") { model.quit() }
            }
        }
        .padding(16)
        .frame(width: 380, height: 540)
    }
}
