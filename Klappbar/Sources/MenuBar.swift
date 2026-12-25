import AppKit
import ApplicationServices

/// Hält die macOS-Sichtbarkeitsliste. Endet der Prozess, zeigt macOS von selbst wieder alles.
final class Restriction {
    // Uhr, Batterie, WLAN usw. immer erlauben; unbekannte Nummern ignoriert macOS.
    private static let systemItems = (0..<64).map { NSNumber(value: $0) }
    private var handle: Any?
    private var generation = 0

    static var isAvailable: Bool { HBNativeVisibilityIsAvailable() }

    func hold(_ allowed: [String], completion: @escaping (Error?) -> Void) {
        generation += 1
        let current = generation
        HBNativeVisibilityActivate(Self.systemItems, allowed) { [weak self] newHandle, error in
            guard let self = self, current == self.generation else {
                if let stale = newHandle { HBNativeVisibilityInvalidate(stale) }
                return
            }
            guard let newHandle = newHandle else {
                self.release()
                completion(error ?? NSError(domain: "Klappbar", code: 1))
                return
            }
            let old = self.handle
            self.handle = newHandle
            if let old = old { HBNativeVisibilityInvalidate(old) }
            completion(nil)
        }
    }

    func release() {
        generation += 1
        if let handle = handle { HBNativeVisibilityInvalidate(handle) }
        handle = nil
    }
}

/// Liest über Bedienungshilfen, welche Apps Symbole haben und wo diese liegen. Nur lesend.
enum MenuBarReader {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func read(completion: @escaping ([(bundle: String, midX: Double)]) -> Void) {
        let own = ProcessInfo.processInfo.processIdentifier
        let apps: [(pid: pid_t, bundle: String)] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundle = app.bundleIdentifier, app.processIdentifier != own,
                  !["xpc", "appex"].contains(app.bundleURL?.pathExtension ?? "") else { return nil }
            return (pid: app.processIdentifier, bundle: bundle)
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [(bundle: String, midX: Double)] = []
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: apps.count) { index in
                let app = apps[index]
                let frames = extras(of: app.pid, timeout: 0.4).compactMap { frame(of: $0) }
                lock.lock()
                frames.forEach { found.append((bundle: app.bundle, midX: Double($0.midX))) }
                lock.unlock()
            }
            DispatchQueue.main.async { completion(found) }
        }
    }

    enum PressResult { case pressed, noItem, refused }

    /// Drückt das Symbol einer App, damit ihr eigenes Menü aufklappt.
    static func press(bundle: String, completion: @escaping (PressResult) -> Void) {
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map { $0.processIdentifier }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        // Ein ausgeblendetes Symbol meldet veraltete Koordinaten außerhalb der Leiste.
        let bars = NSScreen.screens.map { screen in
            CGRect(x: screen.frame.minX, y: primaryTop - screen.frame.maxY, width: screen.frame.width,
                   height: max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness))
        }
        DispatchQueue.global(qos: .userInteractive).async {
            var result = PressResult.noItem
            search: for pid in pids {
                for item in extras(of: pid, timeout: 0.5) {
                    guard let frame = frame(of: item),
                          bars.contains(where: { $0.contains(CGPoint(x: frame.midX, y: frame.midY)) }) else { continue }
                    result = .refused
                    for target in [item] + children(of: item) {
                        let error = AXUIElementPerformAction(target, "AXPress" as CFString)
                        // Ein offenes Menü blockiert die Antwort der App: Das ist ein Erfolg.
                        if error == .success || error == .cannotComplete {
                            result = .pressed
                            break search
                        }
                    }
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Menüs und Popover liegen auf Fensterebene 101 oder höher.
    static func hasOpenMenu(bundle: String) -> Bool {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundle).map { $0.processIdentifier })
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  let layer = window[kCGWindowLayer as String] as? Int else { return false }
            return layer >= 101
        }
    }

    /// Rahmen der Uhr auf allen Bildschirmen (Koordinaten von oben links).
    static func clockFrames() -> [CGRect] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first
        else { return [] }
        return extras(of: agent.processIdentifier, timeout: 0.5).flatMap { group -> [CGRect] in
            ([group] + children(of: group)).compactMap { item -> CGRect? in
                guard value(of: item, "AXIdentifier") as? String == "com.apple.menuextra.clock" else { return nil }
                return frame(of: item)
            }
        }
    }

    private static func extras(of pid: pid_t, timeout: Float) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let bar = value(of: app, "AXExtrasMenuBar") else { return [] }
        return children(of: bar as! AXUIElement)
    }

    private static func value(of element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        value(of: element, "AXChildren") as? [AXUIElement] ?? []
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = value(of: element, "AXPosition"), let size = value(of: element, "AXSize") else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent), extent.width > 0 else { return nil }
        return CGRect(origin: origin, size: extent)
    }
}

/// Beobachtet Mausklicks in der Menüleiste (nur Maus, keine Tastatur; braucht keine Freigabe).
final class MenuBarMouse {
    var onCommandDragEnd: (() -> Void)?
    var onPlainClick: ((CGPoint) -> Void)?
    private var monitors: [Any] = []
    private var dragging = false

    init() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event, isGlobal: true)
        }) { monitors.append(global) }
        // Der eigene Pfeil erzeugt lokale statt globale Ereignisse.
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event, isGlobal: false)
            return event
        }) { monitors.append(local) }
    }

    deinit { monitors.forEach { NSEvent.removeMonitor($0) } }

    private func handle(_ event: NSEvent, isGlobal: Bool) {
        guard let location = event.cgEvent?.location else { return }
        if event.type == .leftMouseDown {
            dragging = event.modifierFlags.contains(.command) && Self.screen(ofMenuBarPoint: location) != nil
        } else if dragging {
            dragging = false
            // macOS ordnet die Leiste erst nach dem Loslassen neu.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.onCommandDragEnd?() }
        } else if isGlobal, Self.screen(ofMenuBarPoint: location) != nil,
                  event.modifierFlags.intersection([.command, .control]).isEmpty {
            onPlainClick?(location)
        }
    }

    /// Bildschirm, in dessen Menüleiste der Punkt liegt.
    static func screen(ofMenuBarPoint point: CGPoint) -> NSScreen? {
        guard let primaryTop = NSScreen.screens.first?.frame.maxY else { return nil }
        return NSScreen.screens.first { screen in
            let top = primaryTop - screen.frame.maxY
            let height = max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
            return point.x >= screen.frame.minX && point.x <= screen.frame.maxX
                && point.y >= top && point.y <= top + height
        }
    }

    static func click(at point: CGPoint) {
        let source = CGEventSource(stateID: .privateState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = []
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.post(tap: .cghidEventTap)
        }
    }
}
