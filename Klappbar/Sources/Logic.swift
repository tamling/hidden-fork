import Foundation

/// Reine Entscheidungslogik ohne AppKit, damit sie sich einzeln testen lässt.
enum FolderDisplay: String, CaseIterable {
    case folder, stack
    var title: String { self == .folder ? "Ordner" : "Stapel" }
}

enum FolderContent: String, CaseIterable {
    case fan, grid, list, automatic
    var title: String {
        switch self {
        case .fan: return "Fächer"
        case .grid: return "Gitter"
        case .list: return "Liste"
        case .automatic: return "Automatisch"
        }
    }
}

enum Side: Equatable { case left, right }

enum Logic {
    /// macOS' eigene Elemente (Uhr, WLAN, Kontrollzentrum) lassen sich nicht pro App ausblenden.
    static func isManageable(_ bundle: String, own: String) -> Bool {
        bundle != own && !bundle.hasPrefix("com.apple.")
    }

    /// Alle laufenden Apps außer den abgeschalteten. Klappbar selbst muss immer dabei sein,
    /// sonst verschwindet der Pfeil.
    static func allowList(running: Set<String>, hidden: Set<String>, own: String) -> [String] {
        running.subtracting(hidden).union([own]).sorted()
    }

    /// Eine App gilt nur dann als "links vom Pfeil", wenn alle ihre Symbole links liegen.
    /// Symbole auf anderen Bildschirmen zählen nicht.
    static func sides(items: [(bundle: String, midX: Double)], arrowX: Double,
                      screen: ClosedRange<Double>) -> [String: Side] {
        var result: [String: Side] = [:]
        for item in items where screen.contains(item.midX) {
            if item.midX > arrowX {
                result[item.bundle] = .right
            } else if result[item.bundle] == nil {
                result[item.bundle] = .left
            }
        }
        return result
    }

    /// Ändert nur Apps, deren Symbol beim Ziehen den Pfeil überquert hat.
    /// So überschreibt ein Zug nie die Schalter der übrigen Apps.
    static func applyDrag(before: [String: Side], after: [String: Side], hidden: Set<String>) -> Set<String> {
        var hidden = hidden
        for (bundle, side) in after {
            guard let old = before[bundle], old != side else { continue }
            if side == .left { hidden.insert(bundle) } else { hidden.remove(bundle) }
        }
        return hidden
    }

    /// Ob das kurz gezeigte Symbol noch stehen bleibt: Solange das Menü offen ist, sonst höchstens
    /// kurz bzw. bis zu 15 Sekunden, falls die App statt eines Menüs ein Fenster zeigt.
    static func keepsRevealed(menuOpen: Bool, menuSeen: Bool, appActive: Bool, age: Double) -> Bool {
        if menuOpen { return age < 600 }
        if menuSeen { return false }
        return age < 2 || (appActive && age < 15)
    }

    /// "Automatisch": Wenige Apps als Fächer, sonst als Gitter.
    static func resolve(_ content: FolderContent, count: Int) -> FolderContent {
        content == .automatic ? (count <= 5 ? .fan : .grid) : content
    }

    /// macOS 27 behält beim Einklappen nur Apps sichtbar, die aus /Applications laufen.
    static func staysVisible(path: String) -> Bool {
        ["/Applications/", "/System/", "/usr/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }
}
