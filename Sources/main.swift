import AppKit
import ServiceManagement
import SwiftUI

if CommandLine.arguments.contains("--capture") {
    captureStatusline()
    exit(0)
}

/// Adds the app to the login items, or takes it out.
func setLaunchAtLogin(_ on: Bool) throws {
    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
}

// Used by install.sh and uninstall.sh.
if let i = CommandLine.arguments.firstIndex(of: "--launch-at-login"), i + 1 < CommandLine.arguments.count {
    do { try setLaunchAtLogin(CommandLine.arguments[i + 1] == "on") } catch {
        FileHandle.standardError.write(Data("Launch at login: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
    exit(0)
}

final class FloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar // in front of the menu bar, which may be right above the window
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    // Keep AppKit from pushing the pet out of the menu bar strip.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class App: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private let petPanel = FloatingPanel(size: PetView.size)
    private let pet = PetView(frame: NSRect(origin: .zero, size: PetView.size))
    private let infoPanel = FloatingPanel(size: NSSize(width: PanelView.width, height: 120))
    private let model = PanelModel()
    private lazy var hosting = NSHostingView(rootView: PanelView(model: model))
    private var windowFrame: NSRect?
    private var lastInside = Date()
    private var hoverTimer: Timer?
    private let loader = DispatchQueue(label: "details", qos: .userInitiated)

    /// Where the user dragged the pet to, from the window's left edge. Until then
    /// it picks a free spot right of the notch.
    private var customX: CGFloat? {
        get { UserDefaults.standard.object(forKey: "x") as? CGFloat }
        set { UserDefaults.standard.set(newValue, forKey: "x") }
    }
    private var barItems: [NSRect] = []

    /// What to sit on: "terminals", "any", or the bundle id of one app.
    private var sitOn: String {
        get { UserDefaults.standard.string(forKey: "sitOn") ?? "terminals" }
        set { UserDefaults.standard.set(newValue, forKey: "sitOn") }
    }
    private let sitOnMenu = NSMenu()
    private var apps: [pid_t: String] = [:] // bundle ids of the normal apps seen so far

    func applicationDidFinishLaunching(_ notification: Notification) {
        pruneReports()
        petPanel.contentView = pet
        infoPanel.contentView = hosting
        pet.setAccessibilityLabel("Clawd Buddy, Claude session info")
        pet.onHover = { [weak self] in self?.showInfo() }
        pet.onMove = { [weak self] in self?.drag(to: $0) }
        pet.onDrop = { [weak self] in self?.follow() }
        model.open = { [weak self] in self?.jump(to: $0) }

        let menu = NSMenu()
        menu.addItem(withTitle: "Sit on", action: nil, keyEquivalent: "").submenu = sitOnMenu
        sitOnMenu.delegate = self
        menu.addItem(withTitle: "Reset position", action: #selector(resetPosition), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Preview the !", action: #selector(previewWaiting), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Launch at login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "").target = self
        menu.addItem(.separator())
        model.resized = { [weak self] in DispatchQueue.main.async { self?.layoutInfo() } }
        menu.addItem(withTitle: "Quit Clawd Buddy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        pet.menu = menu

        if CommandLine.arguments.contains("--preview-waiting") { previewWaiting() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in self?.apps = [:] }
        every(0.25) { [weak self] in self?.follow() }
        every(0.5) { [weak self] in if self?.petPanel.isVisible == true { self?.pet.tick() } }
        every(2) { [weak self] in self?.refresh() }
        refresh()
        follow()
    }

    @discardableResult
    private func every(_ seconds: TimeInterval, _ action: @escaping () -> Void) -> Timer {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in action() }
        timer.tolerance = seconds / 5
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    // MARK: Following a window

    /// The screen showing a good part of the window. AeroSpace hides windows by
    /// parking them with a pixel or so left on screen; those don't count.
    private func screen(for frame: NSRect) -> NSScreen? {
        NSScreen.screens.first {
            let part = $0.frame.intersection(frame)
            return part.width > 100 && part.height > 100
        }
    }

    /// Feet on the window's top edge, or as high as the screen allows.
    private func petOrigin(in frame: NSRect, on screen: NSScreen) -> NSPoint {
        let size = PetView.size
        let y = min(frame.maxY, screen.frame.maxY - size.height + pet.overhang)
        var x: CGFloat
        if let customX {
            x = frame.minX + customX
        } else {
            // Step past any sketchybar items in the way.
            x = (screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX) + 12
            for item in barItems.sorted(by: { $0.minX < $1.minX })
            where item.intersects(NSRect(x: x - 6, y: y, width: size.width + 12, height: size.height)) {
                x = item.maxX + 10
            }
        }
        return NSPoint(x: min(max(x, frame.minX), frame.maxX - size.width), y: y)
    }

    private func isWanted(_ pid: pid_t) -> Bool {
        if apps[pid] == nil {
            let app = NSRunningApplication(processIdentifier: pid)
            guard let app, app.activationPolicy == .regular else { return false }
            apps[pid] = app.bundleIdentifier ?? ""
        }
        guard let id = apps[pid] else { return false }
        return sitOn == "any" || (sitOn == "terminals" ? terminals.contains(id) : id == sitOn)
    }

    /// The frontmost wanted window whose edge below the pet is not covered by another one.
    private func visibleWindow() -> (frame: NSRect, origin: NSPoint)? {
        guard let primary = NSScreen.screens.first?.frame.height,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [JSON]
        else { return nil }
        let windows = list.compactMap { window -> (owner: String, pid: pid_t, layer: Int, frame: NSRect)? in
            guard let dict = window["kCGWindowBounds"] as? NSDictionary, let cg = CGRect(dictionaryRepresentation: dict),
                  number(window["kCGWindowAlpha"]) != 0 else { return nil }
            return (window["kCGWindowOwnerName"] as? String ?? "", window["kCGWindowOwnerPID"] as? pid_t ?? 0, window["kCGWindowLayer"] as? Int ?? 0,
                    NSRect(x: cg.minX, y: primary - cg.maxY, width: cg.width, height: cg.height))
        }
        // Items only: not the bar itself, nor the hidden 1px and off-screen windows.
        barItems = windows.filter { $0.owner == "sketchybar" && $0.layer < 0 && (2..<600).contains($0.frame.width) }.map(\.frame)
        var above: [NSRect] = []
        for window in windows where window.layer == 0 {
            let frame = window.frame
            if frame.width > 200, frame.height > 120, isWanted(window.pid), let screen = screen(for: frame) {
                let origin = petOrigin(in: frame, on: screen)
                let x = origin.x + PetView.size.width / 2
                let spots = [NSPoint(x: x, y: frame.maxY - 6), NSPoint(x: x, y: origin.y + PetView.size.height / 2)]
                if !above.contains(where: { spots.contains(where: $0.contains) }) { return (frame, origin) }
            }
            if window.owner.lowercased() != "borders" { above.append(frame) } // JankyBorders only draws outlines
        }
        return nil
    }

    private func follow() {
        guard !pet.isDragging else { return }
        guard let (frame, origin) = visibleWindow() else {
            petPanel.orderOut(nil)
            hideInfo()
            return
        }
        windowFrame = frame
        if petPanel.frame.origin != origin { petPanel.setFrameOrigin(origin) }
        if !petPanel.isVisible { petPanel.orderFrontRegardless() }
    }

    private func drag(to origin: NSPoint) {
        guard let frame = windowFrame else { return }
        hideInfo()
        customX = min(max(origin.x - frame.minX, 0), frame.width - PetView.size.width)
        petPanel.setFrameOrigin(NSPoint(x: frame.minX + customX!, y: petPanel.frame.minY))
    }

    @objc private func resetPosition() { UserDefaults.standard.removeObject(forKey: "x"); follow() }

    /// Fills the "Sit on" menu each time it opens: the two general choices, then the running apps.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === sitOnMenu else { return }
        menu.removeAllItems()
        func add(_ title: String, _ value: String, _ icon: NSImage? = nil) {
            let item = menu.addItem(withTitle: title, action: #selector(chooseSitOn), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = sitOn == value ? .on : .off
            if let icon = icon?.copy() as? NSImage { icon.size = NSSize(width: 16, height: 16); item.image = icon }
        }
        add("Any terminal", "terminals")
        add("Any app", "any")
        menu.addItem(.separator())
        var found: [String: (name: String, icon: NSImage?)] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let id = app.bundleIdentifier { found[id] = (app.localizedName ?? id, app.icon) }
        }
        // The chosen app stays in the list while it is not running.
        if !["terminals", "any"].contains(sitOn), found[sitOn] == nil {
            let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: sitOn)?.path
            found[sitOn] = (path.map { FileManager.default.displayName(atPath: $0) } ?? sitOn,
                            path.map { NSWorkspace.shared.icon(forFile: $0) })
        }
        for (id, app) in found.sorted(by: { $0.value.name.localizedCaseInsensitiveCompare($1.value.name) == .orderedAscending }) {
            add(app.name, id, app.icon)
        }
    }

    @objc private func chooseSitOn(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String else { return }
        sitOn = value
        follow()
    }

    @objc private func toggleLaunchAtLogin() {
        do { try setLaunchAtLogin(SMAppService.mainApp.status != .enabled) } catch { NSSound.beep() }
        // Turned off in System Settings before: only the user can allow it again, there.
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleLaunchAtLogin) { item.state = SMAppService.mainApp.status == .enabled ? .on : .off }
        return true
    }

    // MARK: Data

    /// Until then, a made-up waiting session is added to the real ones.
    private var previewUntil = Date.distantPast

    @objc private func previewWaiting() {
        previewUntil = Date().addingTimeInterval(15)
        refresh()
    }

    private var previewSessions: [Session] {
        guard previewUntil > Date() else { return [] }
        return [Session(id: "preview", name: "preview", project: "preview", state: "waiting",
                        since: previewUntil.addingTimeInterval(-15), pane: nil, isBackground: false)]
    }

    private func refresh() {
        let sessions = previewSessions + loadSessions()
        if sessions.contains(where: { $0.state == "waiting" }) { pet.mood = .waiting }
        else if sessions.contains(where: { $0.state == "busy" }) { pet.mood = .busy }
        else if sessions.contains(where: { $0.since.timeIntervalSinceNow > -600 }) { pet.mood = .calm }
        else { pet.mood = .asleep }
        if infoPanel.isVisible { loadInfo() }
    }

    private func loadInfo(then done: (() -> Void)? = nil) {
        let preview = previewSessions
        loader.async {
            let sessions = preview + loadSessions().map(addDetails)
            let limits = loadLimits()
            DispatchQueue.main.async {
                self.model.sessions = sessions
                self.model.limits = limits
                self.layoutInfo()
                done?()
            }
        }
    }

    // MARK: Info panel

    private func showInfo() {
        guard hoverTimer == nil, !pet.isDragging else { return }
        lastInside = Date()
        hoverTimer = every(0.1) { [weak self] in self?.checkHover() }
        loadInfo { [weak self] in
            guard let self, self.hoverTimer != nil else { return }
            self.infoPanel.orderFrontRegardless()
            blurBackground(of: self.infoPanel, radius: 20)
        }
    }

    private func layoutInfo() {
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let anchor = petPanel.frame
        let screen = (NSScreen.screens.first { $0.frame.intersects(anchor) } ?? NSScreen.main)?.visibleFrame ?? anchor
        let x = min(max(anchor.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        let y = max(anchor.minY - size.height - 2, screen.minY + 8)
        infoPanel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    /// Stays open while the mouse is on the pet, the panel or the gap between them.
    private func checkHover() {
        let mouse = NSEvent.mouseLocation
        var inside = petPanel.frame.insetBy(dx: -4, dy: -8).contains(mouse)
        if infoPanel.isVisible { inside = inside || infoPanel.frame.insetBy(dx: -4, dy: -4).contains(mouse) }
        if inside { lastInside = Date() } else if lastInside.timeIntervalSinceNow < -0.3 { hideInfo() }
    }

    private func hideInfo() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        infoPanel.orderOut(nil)
        if model.expanded { model.expanded = false }
    }

    /// Shows the session's tmux pane, if it has one, and brings its terminal to the front.
    private func jump(to session: Session) {
        hideInfo()
        loader.async {
            var app = session.app
            if let pane = session.pane {
                guard let client = TmuxClient.latest() else { return }
                TmuxClient.run(["switch-client", "-c", client.name, "-t", pane])
                app = hostApp(of: client.pid)
            }
            guard let url = app?.bundleURL else { return }
            // Unlike activate(), this also works while another app is in front.
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Renders the pet's moods and the panel to PNGs, to check the look.
    func snapshot(to dir: URL) {
        func save(_ view: NSView, _ name: String) {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name))
        }
        for (mood, name) in [(Mood.asleep, "asleep"), (.calm, "calm"), (.busy, "busy"), (.waiting, "waiting")] {
            pet.mood = mood
            save(pet, "pet-\(name).png")
        }
        model.sessions = loadSessions().map(addDetails)
        model.limits = loadLimits()
        func savePanel(_ name: String) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            save(hosting, name)
        }
        savePanel("bubble.png")
        model.expanded = true
        savePanel("bubble-open.png")
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = App()
if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
    delegate.snapshot(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}
app.delegate = delegate
app.run()
