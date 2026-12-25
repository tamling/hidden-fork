import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = Model()
    private let popover = NSPopover()
    private let panel = FolderPanel.make()
    private var item: NSStatusItem!
    private var modelObserver: AnyCancellable?
    private var clickMonitors: [Any] = []
    private var closedByClickAt = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "KlappbarPfeil"
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item.button?.toolTip = "Klappbar"
        updateIcon()

        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: PanelView(model: model))
        panel.onClose = { [weak self] in self?.closeFolder() }

        model.arrow = { [weak self] in
            guard let window = self?.item.button?.window, let screen = window.screen else { return nil }
            return (x: Double(window.frame.midX), screen: Double(screen.frame.minX)...Double(screen.frame.maxX))
        }
        // Die Nachricht kommt vor der Änderung, darum erst im nächsten Durchlauf zeichnen.
        modelObserver = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.model.refresh()
            if self.model.hasHiddenApps { self.model.setFolded(true) } else { self.showSelection() }
        }
    }

    // MARK: Symbol

    private func updateIcon() {
        let icons = model.hiddenRows.prefix(3).map { $0.icon }
        if model.display == .stack, !icons.isEmpty {
            item.button?.image = Self.stackImage(Array(icons))
        } else {
            item.button?.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Klappbar")
        }
    }

    private static func stackImage(_ icons: [NSImage]) -> NSImage {
        let side: CGFloat = 18
        let step: CGFloat = 4
        let size = NSSize(width: side + step * CGFloat(icons.count - 1), height: side)
        return NSImage(size: size, flipped: false) { _ in
            // Das erste Symbol liegt vorn.
            for (index, icon) in icons.enumerated().reversed() {
                icon.draw(in: NSRect(x: CGFloat(index) * step, y: 0, width: side, height: side))
            }
            return true
        }
    }

    // MARK: Klicks

    @objc private func clicked() {
        let event = NSApp.currentEvent
        let wasOpen = panel.isVisible || Date().timeIntervalSince(closedByClickAt) < 0.5
        closeFolder()
        if popover.isShown {
            popover.performClose(nil)
        } else if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if !wasOpen {
            if model.hasHiddenApps { showFolder() } else { showSelection() }
        }
    }

    // MARK: Ordnerinhalt

    private func showFolder() {
        guard let window = item.button?.window, let screen = window.screen ?? NSScreen.main else { return }
        model.refresh()
        let rows = model.hiddenRows
        let layout = FolderLayout(content: Logic.resolve(model.content, count: rows.count), count: rows.count)
        let margin = FolderLayout.margin
        let top = window.frame.minY + margin - 4
        let height = min(layout.size.height, top - screen.visibleFrame.minY - 2 * margin)
        let size = NSSize(width: layout.size.width + 2 * margin, height: height + 2 * margin)
        let x = min(max(window.frame.midX - layout.anchorX, screen.frame.minX), screen.frame.maxX - size.width)

        panel.contentView = NSHostingView(rootView: FolderContentView(rows: rows, layout: layout, height: height) {
            [weak self] bundle in
            self?.closeFolder()
            self?.model.open(bundle)
        })
        panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
        watchClicksOutside()
    }

    private func closeFolder() {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors = []
        panel.orderOut(nil)
    }

    private func watchClicksOutside() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.closedByClickAt = Date()
            self?.closeFolder()
        }) { clickMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if let self = self, event.window !== self.panel, event.window !== self.item.button?.window {
                self.closeFolder()
            }
            return event
        }) { clickMonitors.append(local) }
    }

    // MARK: Menü und Auswahl

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem.sectionHeader(title: "Anzeigen als"))
        for display in FolderDisplay.allCases {
            add(display.title, #selector(chooseDisplay(_:)), to: menu, value: display.rawValue, on: model.display == display)
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem.sectionHeader(title: "Inhalt anzeigen als"))
        for content in FolderContent.allCases {
            add(content.title, #selector(chooseContent(_:)), to: menu, value: content.rawValue, on: model.content == content)
        }
        menu.addItem(NSMenuItem.separator())
        add("Apps auswählen …", #selector(chooseApps), to: menu)
        if model.hasHiddenApps {
            add(model.folded ? "Symbole ausklappen" : "Symbole einklappen", #selector(toggleFold), to: menu)
        }
        // Nur für diesen Klick anhängen, sonst öffnete auch der Linksklick das Menü.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func add(_ title: String, _ action: Selector, to menu: NSMenu, value: String? = nil, on: Bool = false) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.representedObject = value
        entry.state = on ? .on : .off
        menu.addItem(entry)
    }

    @objc private func chooseDisplay(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let display = FolderDisplay(rawValue: value) else { return }
        model.display = display
    }

    @objc private func chooseContent(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let content = FolderContent(rawValue: value) else { return }
        model.content = content
    }

    @objc private func toggleFold() { model.toggle() }

    @objc private func chooseApps() {
        // Erst wenn das Menü ganz zu ist, sonst schließt sich das Fenster sofort wieder.
        DispatchQueue.main.async { [weak self] in self?.showSelection() }
    }

    private func showSelection() {
        guard let button = item.button else { return }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
