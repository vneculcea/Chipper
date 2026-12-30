import AppKit
import ServiceManagement
import SwiftUI

/// Lets the widget be dragged from anywhere and shows a right-click menu.
final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    var makeMenu: (() -> NSMenu)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) }
        else { window?.performDrag(with: event) }
    }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = makeMenu?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let model = WidgetModel()
    private let demo = CommandLine.arguments.contains("--demo")
    private var panel: WidgetPanel!
    private var content: DraggableHostingView<WidgetView>!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let idleTracker = IdleTracker()
    /// Seconds the Mac has been awake, so a night asleep doesn't make every app look idle.
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private lazy var monitor = Monitor { [weak self] in self?.show($0) }

    private var compact: Bool {
        get { demo ? CommandLine.arguments.contains("--compact") : UserDefaults.standard.bool(forKey: "compact") }
        set { UserDefaults.standard.set(newValue, forKey: "compact"); resizePanel() }
    }
    private var percentInMenuBar: Bool {
        get { UserDefaults.standard.object(forKey: "percentInMenuBar") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "percentInMenuBar"); updateMenuBarIcon() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildPanel()
        buildMenuBarIcon()
        if demo { show(.demo); showBackdrop() } else { monitor.start() }
        model.confirmQuit = { [weak self] in self?.quit($0) }
        model.chooseIdle = { [weak self] in self?.chose($1, for: $0) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let id = app.bundleIdentifier else { return }
            self.idleTracker.used(id, now: self.now)
            self.showIdle(self.model.idle.filter { $0.id != id })
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(moveOnScreenIfNeeded),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !demo { monitor.stop() }
    }

    private func show(_ snapshot: Snapshot) {
        model.snapshot = snapshot
        updateMenuBarIcon()
        if demo {
            showIdle([("com.apple.Notes", "Notes", 410.0, 3), ("com.apple.Preview", "Preview", 380, 5),
                      ("com.apple.freeform", "Freeform", 350, 2)].map {
                IdleSuggestion(id: $0.0, name: $0.1, memory: $0.2 * 1_048_576, hours: $0.3)
            })
        } else if snapshot.ready {
            showIdle(idleTracker.update(ActivityReader.read(snapshot), now: now))
        }
    }

    private func showIdle(_ idle: [IdleSuggestion]) {
        guard idle != model.idle else { return }
        model.idle = idle
        updateMenuBarIcon()
    }

    private func chose(_ choice: IdleChoice, for app: IdleSuggestion) {
        switch choice {
        case .notNow: idleTracker.notNow(app.id, now: now)
        case .never: idleTracker.neverSuggest(app.id, name: app.name)
        }
        showIdle(model.idle.filter { $0.id != app.id })
    }

    private func quit(_ request: QuitRequest) {
        model.quitting = nil
        if !demo { AppActions.quit(request.id) }
        showIdle(model.idle.filter { $0.id != request.id })
    }

    private func idleMenu() -> NSMenuItem {
        let item = NSMenuItem(title: "Idle App Suggestions", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let tracker = idleTracker
        menu.addItem(ActionItem("Off", on: !tracker.enabled) { [weak self] in
            tracker.enabled = false
            self?.showIdle([])
        })
        for hours in [1.0, 2, 4, 8] {
            let title = hours == 1 ? "After 1 Hour" : "After \(Int(hours)) Hours"
            menu.addItem(ActionItem(title, on: tracker.enabled && tracker.hours == hours) {
                tracker.enabled = true
                tracker.hours = hours
            })
        }
        let never = tracker.never.sorted { $0.value < $1.value }
        if !never.isEmpty {
            menu.addItem(.separator())
            for (id, name) in never {
                menu.addItem(ActionItem("Suggest \(name) Again") { tracker.allowAgain(id) })
            }
        }
        item.submenu = menu
        return item
    }

    private func buildPanel() {
        content = DraggableHostingView(rootView: WidgetView(model: model, compact: compact))
        content.makeMenu = { [weak self] in self?.menu() ?? NSMenu() }
        let size = content.fittingSize
        let bounds = NSRect(origin: .zero, size: size)
        content.frame = bounds
        content.autoresizingMask = [.width, .height]

        let background = Self.glass(around: content, frame: bounds, radius: 26)

        panel = WidgetPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.title = "Chipper"
        panel.contentView = background
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.allowsToolTipsWhenApplicationIsInactive = true
        // Just above the desktop icons, so every app window, full screen or not, covers it.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        if !panel.setFrameUsingName("widget") { moveToCorner() }
        resize(to: size)
        panel.setFrameAutosaveName("widget")
        panel.orderFrontRegardless()
    }

    private func resizePanel() {
        content.rootView = WidgetView(model: model, compact: compact)
        resize(to: NSHostingView(rootView: WidgetView(model: model, compact: compact)).fittingSize)
    }

    /// Changes the size while keeping the top-left corner where it is.
    private func resize(to fitting: NSSize) {
        let size = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        let top = panel.frame.maxY
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height),
                       display: true)
        moveOnScreenIfNeeded()
    }

    /// Apple's Liquid Glass on macOS 26 and later, frosted glass before that.
    private static func glass(around content: NSView, frame: NSRect, radius: CGFloat) -> NSView {
        // Looked up by name so the project also builds with older command line tools.
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init(frame: frame)
            let needed = ["setContentView:", "setCornerRadius:", "setStyle:"]
            if needed.allSatisfy({ glass.responds(to: NSSelectorFromString($0)) }) {
                glass.setValue(radius, forKey: "cornerRadius")
                glass.setValue(1, forKey: "style") // 1 = clear, the more see-through kind
                glass.setValue(content, forKey: "contentView")
                return glass
            }
        }
        let frosted = NSVisualEffectView(frame: frame)
        frosted.material = .popover
        frosted.blendingMode = .behindWindow
        frosted.state = .active
        frosted.maskImage = roundedMask(radius: radius)
        frosted.addSubview(content)
        return frosted
    }

    // MARK: Menu bar icon

    private func buildMenuBarIcon() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(menuBarIconClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateMenuBarIcon()
        popover.behavior = .transient // closes when you click elsewhere
        popover.delegate = self
        let controller = NSHostingController(rootView: WidgetView(model: model, inPanel: true))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
    }

    /// The chip turns orange or red when the Mac is struggling.
    private func updateMenuBarIcon() {
        guard let button = statusItem?.button else { return }
        let snapshot = model.snapshot
        var alert: NSColor?
        switch snapshot.health.level {
        case .warning: alert = .systemOrange
        case .critical: alert = .systemRed
        case .checking, .fine: break
        }
        let used = snapshot.system.usedMemory / Double(ProcessInfo.processInfo.physicalMemory) * 100
        let memory = used > 0 ? used : nil
        let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        MainActor.assumeIsolated { // always called on the main thread
            button.image = MenuBarIcon.image(suggestions: model.idle.count, cpu: snapshot.system.overallCPU,
                                             memory: memory, showNumbers: percentInMenuBar,
                                             alert: alert, darkMenuBar: dark)
        }
        let count = model.idle.count
        let summary = "\(snapshot.health.message)\nCPU \(MenuBarIcon.percent(snapshot.system.overallCPU)), "
            + "memory \(MenuBarIcon.percent(memory))"
            + (count > 0 ? "\n\(count) idle app suggestion\(count == 1 ? "" : "s")" : "")
        button.toolTip = summary
        button.setAccessibilityLabel("Chipper: \(summary)")
    }

    func popoverDidClose(_ notification: Notification) {
        model.quitting = nil // an unanswered question doesn't linger
    }

    @objc func menuBarIconClicked() {
        guard let button = statusItem.button else { return }
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// For screenshots: puts a colorful picture behind the glass, in the same window.
    private func showBackdrop() {
        guard let glass = panel.contentView else { return }
        let margin: CGFloat = 40
        let size = NSSize(width: glass.frame.width + margin * 2, height: glass.frame.height + margin * 2)
        let backdrop = NSHostingView(rootView: ZStack {
            LinearGradient(colors: [.indigo, .blue, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(.orange.gradient).frame(width: 240).offset(x: -210, y: 110)
            Circle().fill(.pink.gradient).frame(width: 200).offset(x: 220, y: -130)
        }.clipped())
        backdrop.frame = NSRect(origin: .zero, size: size)
        let container = NSView(frame: backdrop.frame)
        panel.setFrameAutosaveName("") // don't overwrite the real widget's position
        panel.contentView = container
        panel.setContentSize(size)
        glass.autoresizingMask = []
        glass.frame.origin = NSPoint(x: margin, y: margin)
        container.addSubview(backdrop)
        container.addSubview(glass)
        moveOnScreenIfNeeded()
    }

    private func moveToCorner() {
        guard let area = NSScreen.main?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: area.maxX - panel.frame.width - 20,
                                     y: area.maxY - panel.frame.height - 20))
    }

    @objc private func moveOnScreenIfNeeded() {
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        guard let area = NSScreen.screens.first(where: { $0.frame.contains(center) })?.visibleFrame else {
            return moveToCorner()
        }
        panel.setFrameOrigin(NSPoint(
            x: max(area.minX, min(panel.frame.minX, area.maxX - panel.frame.width)),
            y: max(area.minY, min(panel.frame.minY, area.maxY - panel.frame.height))))
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: Right-click menu

    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionItem("Compact Size", on: compact) { [unowned self] in compact.toggle() })
        menu.addItem(ActionItem("Show CPU and Memory in Menu Bar", on: percentInMenuBar) { [unowned self] in percentInMenuBar.toggle() })
        menu.addItem(idleMenu())
        menu.addItem(ActionItem("Open at Login", on: SMAppService.mainApp.status == .enabled) { Self.toggleLogin() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Open Activity Monitor") { AppActions.openActivityMonitor() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit Chipper") { NSApp.terminate(nil) })
        return menu
    }

    private static func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert(error: error)
            NSApp.activate(ignoringOtherApps: true)
            alert.window.level = .statusBar // Chipper isn't usually the active app
            alert.runModal()
        }
    }
}

extension Snapshot {
    /// Made-up numbers for screenshots (`Chipper --demo`, with `--compact` for the small size).
    static var demo: Snapshot {
        func app(_ name: String, _ value: Double) -> Entry {
            Entry(identity: Identity(name: name, appPath: "/System/Applications/\(name).app", isBackground: false),
                  value: value, processes: [name])
        }
        let gb = 1_073_741_824.0
        let wave = (0..<Monitor.historyLength).map { index -> Double in
            let t = Double(index)
            return 20.0 + 9.0 * sin(t / 4.0) + 7.0 * sin(t / 1.7)
        }
        var demo = Snapshot()
        demo.ready = true
        demo.cpu = Usage(apps: [app("Photos", 84), app("Music", 12), app("Mail", 8.4), app("Maps", 5.2), app("Notes", 1.3)],
                         backgroundTotal: 38)
        demo.memory = Usage(apps: [app("Photos", 3.2 * gb), app("Mail", 1.6 * gb), app("Maps", 0.8 * gb),
                                   app("Music", 0.5 * gb), app("Notes", 0.4 * gb)], backgroundTotal: 3.4 * gb)
        demo.gpu = Usage(apps: [app("Photos", 14), app("Maps", 6.1), app("Music", 0.8)], backgroundTotal: 5.5)
        demo.system = SystemStats(overallCPU: wave.last, cores: [71, 58, 44, 36, 22, 15, 9, 6, 3, 2],
                                  usedMemory: 11.4 * gb, gpuMemory: 1.9 * gb, gpuLoad: 26)
        demo.health = Health(level: .fine, message: "Your Mac is running fine")
        demo.cpuHistory = wave
        return demo
    }
}
