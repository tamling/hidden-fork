import AppKit
import Combine
import ServiceManagement

struct AppRow: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let running: Bool
    let note: String?
}

final class Model: ObservableObject {
    @Published private(set) var hiddenRows: [AppRow] = []
    @Published private(set) var visibleRows: [AppRow] = []
    @Published private(set) var folded = false
    @Published var display: FolderDisplay { didSet { defaults.set(display.rawValue, forKey: "display") } }
    @Published var content: FolderContent { didSet { defaults.set(content.rawValue, forKey: "content") } }
    @Published private(set) var trusted = MenuBarReader.isTrusted
    @Published private(set) var message: String?
    @Published private(set) var startsAtLogin = SMAppService.mainApp.status == .enabled

    /// Mitte des Pfeils und Bildschirmbreite; liefert der AppDelegate.
    var arrow: () -> (x: Double, screen: ClosedRange<Double>)? = { nil }

    private let own = Bundle.main.bundleIdentifier ?? "no.timoamling.klappbar"
    private let defaults = UserDefaults.standard
    private let restriction = Restriction()
    private let mouse = MenuBarMouse()
    private var hidden: Set<String>
    /// Apps, bei denen schon einmal ein Symbol gelesen wurde (nur mit Bedienungshilfen).
    private var known: Set<String>
    private var sides: [String: Side] = [:]
    private var lastAllowed: [String] = []
    /// App, deren Symbol gerade kurz erscheint, damit ihr Menü aufklappen kann.
    private var revealed: String?
    private var revealToken = 0
    private var runningObserver: NSKeyValueObservation?
    private var trustTimer: Timer?
    private var openedClock = false
    private var ignoreClicksUntil = Date.distantPast

    init() {
        hidden = Set(defaults.stringArray(forKey: "hidden") ?? [])
        known = Set(defaults.stringArray(forKey: "known") ?? [])
        display = FolderDisplay(rawValue: defaults.string(forKey: "display") ?? "") ?? .folder
        content = FolderContent(rawValue: defaults.string(forKey: "content") ?? "") ?? .fan
        mouse.onCommandDragEnd = { [weak self] in self?.commandDragEnded() }
        mouse.onPlainClick = { [weak self] point in self?.menuBarClicked(at: point) }
        runningObserver = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { self?.runningAppsChanged() }
        }
        rebuildRows()
    }

    var hasHiddenApps: Bool { !hidden.isEmpty }

    // MARK: Ein- und Ausklappen

    func setFolded(_ fold: Bool, completion: @escaping () -> Void = {}) {
        guard fold, !hidden.isEmpty else {
            revealed = nil
            restriction.release()
            folded = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.readIcons() }
            return
        }
        guard Restriction.isAvailable else {
            message = "Diese macOS-Version bietet die Funktion zum Ausblenden nicht an. Klappbar braucht macOS 27."
            return
        }
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else {
            message = "Klappbar muss in /Applications liegen, sonst blendet macOS auch den Ordner aus."
            return
        }
        lastAllowed = currentAllowList()
        restriction.hold(lastAllowed) { [weak self] error in
            guard let self = self else { return }
            self.folded = error == nil
            self.message = error.map { "macOS hat das Ausblenden abgelehnt: \($0.localizedDescription)" }
            completion()
        }
    }

    func toggle() { setFolded(!folded) }

    func setVisible(_ visible: Bool, _ bundle: String) {
        if visible { hidden.remove(bundle) } else { hidden.insert(bundle) }
        saveHidden()
        // Sofort anwenden, damit der Schalter direkt sichtbar wirkt.
        if folded || !visible { setFolded(true) }
    }

    func quit() {
        restriction.release()
        NSApp.terminate(nil)
    }

    func setStartsAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            message = "Anmeldeobjekt: \(error.localizedDescription)"
        }
        startsAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: App aus dem Ordner öffnen

    /// Läuft die App und ist die Freigabe da, klappt ihr eigenes Menü auf. Sonst wird sie geöffnet.
    func open(_ bundle: String) {
        guard runningBundles().contains(bundle), MenuBarReader.isTrusted else { return launch(bundle) }
        revealToken += 1
        let token = revealToken
        guard folded else { return pressIcon(bundle, token: token, attempts: 1) }
        revealed = bundle
        setFolded(true) { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.pressIcon(bundle, token: token, attempts: 12) }
        }
    }

    private func launch(_ bundle: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    private func pressIcon(_ bundle: String, token: Int, attempts: Int) {
        guard token == revealToken else { return }
        MenuBarReader.press(bundle: bundle) { [weak self] result in
            guard let self = self, token == self.revealToken else { return }
            switch result {
            case .pressed:
                self.watchMenu(of: bundle, token: token, started: Date(), menuSeen: false)
            case .noItem where attempts > 1:
                // macOS baut die Leiste nach der Freigabe erst neu auf.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self.pressIcon(bundle, token: token, attempts: attempts - 1)
                }
            case .noItem, .refused:
                self.launch(bundle)
                self.conceal()
            }
        }
    }

    /// Wartet, bis das Menü (oder das Fenster der App) zu ist, und blendet das Symbol dann wieder aus.
    private func watchMenu(of bundle: String, token: Int, started: Date, menuSeen: Bool) {
        guard token == revealToken, revealed == bundle else { return }
        let isOpen = MenuBarReader.hasOpenMenu(bundle: bundle)
        let age = Date().timeIntervalSince(started)
        let isActive = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains { $0.isActive }
        guard Logic.keepsRevealed(menuOpen: isOpen, menuSeen: menuSeen, appActive: isActive, age: age) else {
            return conceal()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.watchMenu(of: bundle, token: token, started: started, menuSeen: menuSeen || isOpen)
        }
    }

    private func conceal() {
        guard revealed != nil else { return }
        revealed = nil
        if folded { setFolded(true) }
    }

    // MARK: Liste

    func refresh() {
        trusted = MenuBarReader.isTrusted
        startsAtLogin = SMAppService.mainApp.status == .enabled
        rebuildRows()
        readIcons()
    }

    func requestTrust() {
        MenuBarReader.requestTrust()
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard MenuBarReader.isTrusted else { return }
            timer.invalidate()
            self?.refresh()
        }
    }

    private func readIcons() {
        guard MenuBarReader.isTrusted else { return }
        MenuBarReader.read { [weak self] items in
            guard let self = self else { return }
            self.remember(items)
            self.sides.merge(self.currentSides(items)) { _, new in new }
        }
    }

    private func remember(_ items: [(bundle: String, midX: Double)]) {
        let found = Set(items.map { $0.bundle }).filter { Logic.isManageable($0, own: own) }
        if !found.isSubset(of: known) {
            known.formUnion(found)
            defaults.set(known.sorted(), forKey: "known")
        }
        rebuildRows()
    }

    private func currentSides(_ items: [(bundle: String, midX: Double)]) -> [String: Side] {
        guard let arrow = arrow() else { return [:] }
        return Logic.sides(items: items.filter { Logic.isManageable($0.bundle, own: own) },
                           arrowX: arrow.x, screen: arrow.screen)
    }

    private func currentAllowList() -> [String] {
        Logic.allowList(running: runningBundles(), hidden: hidden.subtracting([revealed].compactMap { $0 }), own: own)
    }

    private func runningBundles() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
    }

    private func runningAppsChanged() {
        rebuildRows()
        // Neue Apps bleiben sichtbar: Die gehaltene Liste muss sie dafür kennen.
        guard folded, currentAllowList() != lastAllowed else { return }
        setFolded(true)
    }

    private func saveHidden() {
        defaults.set(hidden.sorted(), forKey: "hidden")
        rebuildRows()
    }

    private func rebuildRows() {
        var rows: [String: AppRow] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let bundle = app.bundleIdentifier, rows[bundle] == nil, Logic.isManageable(bundle, own: own),
                  let url = app.bundleURL, url.pathExtension == "app" else { continue }
            // Mit Bedienungshilfen nur Apps mit echtem Symbol, sonst alle laufenden Apps.
            guard hidden.contains(bundle)
                    || (trusted ? known.contains(bundle) : app.activationPolicy != .prohibited) else { continue }
            let path = url.resolvingSymlinksInPath().path
            rows[bundle] = AppRow(id: bundle, name: app.localizedName ?? bundle,
                                  icon: NSWorkspace.shared.icon(forFile: url.path), running: true,
                                  note: Logic.staysVisible(path: path) ? nil
                                      : "Läuft nicht aus /Applications: macOS blendet sie eingeklappt immer aus")
        }
        for bundle in hidden where rows[bundle] == nil {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
            rows[bundle] = AppRow(id: bundle, name: url?.deletingPathExtension().lastPathComponent ?? bundle,
                                  icon: NSWorkspace.shared.icon(forFile: url?.path ?? "/Applications"), running: false,
                                  note: "Läuft gerade nicht")
        }
        let sorted = rows.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        hiddenRows = sorted.filter { hidden.contains($0.id) }
        visibleRows = sorted.filter { !hidden.contains($0.id) }
    }

    // MARK: Maus

    private func commandDragEnded() {
        guard MenuBarReader.isTrusted else { return }
        MenuBarReader.read { [weak self] items in
            guard let self = self else { return }
            let now = self.currentSides(items)
            let updated = Logic.applyDrag(before: self.sides, after: now, hidden: self.hidden)
            self.sides.merge(now) { _, new in new }
            self.remember(items)
            guard updated != self.hidden else { return }
            self.hidden = updated
            self.saveHidden()
            if self.folded { self.setFolded(true) }
        }
    }

    /// Solange Symbole ausgeblendet sind, ignoriert macOS Klicks auf die Uhr.
    /// Darum kurz aufheben und den Klick wiederholen (oder, ohne Freigabe, nur ausklappen).
    private func menuBarClicked(at point: CGPoint) {
        guard folded, Date() > ignoreClicksUntil else { return }
        guard MenuBarReader.isTrusted else {
            if let screen = MenuBarMouse.screen(ofMenuBarPoint: point), point.x > screen.frame.maxX - 80 {
                setFolded(false)
            }
            return
        }
        guard MenuBarReader.clockFrames().contains(where: { point.x >= $0.minX - 6 && point.x <= $0.maxX + 24 })
        else { return }
        // Offene Mitteilungszentrale: Der Klick schließt sie bereits selbst.
        if openedClock, notificationCenterIsOpen() {
            openedClock = false
            return
        }
        openedClock = true
        ignoreClicksUntil = Date().addingTimeInterval(1)
        restriction.release()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { MenuBarMouse.click(at: point) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self, self.folded else { return }
            self.setFolded(true)
        }
    }

    private func notificationCenterIsOpen() -> Bool {
        let owners = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui")
            .map { $0.processIdentifier })
        let minimum = (NSScreen.screens.map { $0.frame.height }.min() ?? 0) / 2
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, owners.contains(pid),
                  let layer = window[kCGWindowLayer as String] as? Int, layer >= 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            return frame.height >= minimum
        }
    }
}
