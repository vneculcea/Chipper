import AppKit

enum IdleChoice { case notNow, never }

/// An app you asked to quit, waiting for you to confirm inside the panel.
struct QuitRequest: Equatable {
    let id: String   // bundle ID
    let name: String
}

/// Showing and quitting apps.
enum AppActions {
    /// The copies of this app that are open in your own account.
    private static func running(_ entry: Entry) -> [NSRunningApplication] {
        guard !entry.identity.isBackground, let path = entry.identity.appPath else { return [] }
        // Compare by bundle ID, because an app's path can change when it updates.
        if let id = Bundle(path: path)?.bundleIdentifier { return running(id) }
        return NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == path }
    }

    private static func running(_ id: String) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: id)
    }

    /// `askToQuit` is only given in the menu bar panel, which has room to confirm.
    static func menu(for entry: Entry, askToQuit: ((QuitRequest) -> Void)?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let name = entry.identity.name
        if let app = running(entry).first {
            menu.addItem(ActionItem("Show \(name)") { show(app) })
            if let askToQuit, let id = app.bundleIdentifier {
                menu.addItem(ActionItem("Quit \(name)…") { askToQuit(QuitRequest(id: id, name: name)) })
            }
        } else {
            let reason = entry.identity.appPath == nil
                ? "\(name) has no window to show"
                : "\(name) isn’t open as an app in your account"
            let note = NSMenuItem(title: reason, action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem("Open Activity Monitor", openActivityMonitor))
        return menu
    }

    static func show(_ id: String) { running(id).first.map(show) }
    private static func show(_ app: NSRunningApplication) { app.activate(options: [.activateAllWindows]) }

    /// A normal quit, never a forced one, so the app can ask about unsaved work.
    static func quit(_ id: String) { running(id).forEach { $0.terminate() } }

    static func icon(of id: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    static func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, on: Bool = false, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}
