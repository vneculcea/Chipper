import AppKit
import IOKit.pwr_mgt

/// What one of your open apps is doing at this moment.
struct AppActivity {
    let id: String        // bundle ID
    let name: String
    let memory: Double    // bytes
    let cpu: Double       // percent of one core
    let gpu: Double       // percent
    let inUse: Bool       // in front, visible on a screen, playing, or on a call
}

struct IdleSuggestion: Identifiable, Equatable {
    let id: String
    let name: String
    let memory: Double
    let hours: Int

    var detail: String {
        "Not used for \(hours <= 1 ? "an hour" : "\(hours) hours"), holding \(Format.memory(memory))"
    }
}

/// Decides which apps look forgotten. It only ever suggests; it never quits anything.
final class IdleTracker {
    /// Smaller apps aren't worth interrupting you for.
    static let minimumMemory = 300.0 * 1_048_576
    /// Average use above this, over about ten minutes, counts as doing something.
    static let quietCPU = 2.0, quietGPU = 0.5
    static let snoozeSeconds = 4.0 * 3600

    /// Never suggested: quitting these can lose running work, or messages and calls.
    static let keepOpen: Set<String> = [
        "com.apple.finder", "io.github.vneculcea.chipper",
        // Virtual machines and containers
        "com.utmapp.UTM", "com.parallels.desktop.console", "com.vmware.fusion",
        "org.virtualbox.app.VirtualBox", "com.docker.docker", "dev.kdrag0n.MacVirt",
        // Terminals and tools that run jobs
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "com.anthropic.claudefordesktop", "com.apple.dt.Xcode",
        // Mail, chat, calls and calendars
        "com.apple.mail", "com.microsoft.Outlook", "com.apple.MobileSMS", "com.apple.FaceTime",
        "com.microsoft.teams2", "com.tinyspeck.slackmacgap", "us.zoom.xos", "com.apple.iCal",
        "net.whatsapp.WhatsApp", "com.hnc.Discord",
    ]

    private struct State { var lastUsed: Double; var cpu: Double; var gpu: Double; var seen: Double }
    private var states: [String: State] = [:]
    private var snoozedUntil: [String: Double] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    // MARK: Settings

    var enabled: Bool {
        get { defaults.object(forKey: "idleSuggestions") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "idleSuggestions") }
    }
    var hours: Double {
        get { let saved = defaults.double(forKey: "idleHours"); return saved > 0 ? saved : 2 }
        set { defaults.set(newValue, forKey: "idleHours") }
    }
    /// Apps you chose never to be asked about: bundle ID -> name.
    private(set) var never: [String: String] {
        get { defaults.dictionary(forKey: "neverSuggest") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "neverSuggest") }
    }

    func notNow(_ id: String, now: Double) { snoozedUntil[id] = now + Self.snoozeSeconds }
    func neverSuggest(_ id: String, name: String) { never[id] = name }
    func allowAgain(_ id: String) { never[id] = nil }

    // MARK: Tracking

    /// Call when an app comes to the front, so quick visits between readings count.
    func used(_ id: String, now: Double) {
        states[id]?.lastUsed = now
        snoozedUntil[id] = nil
    }

    /// `now` is in seconds and should not advance while the Mac sleeps.
    func update(_ apps: [AppActivity], now: Double) -> [IdleSuggestion] {
        var next: [String: State] = [:]
        for app in apps {
            // An app's history is unknown before Chipper first sees it, so assume just used.
            var state = states[app.id] ?? State(lastUsed: now, cpu: app.cpu, gpu: app.gpu, seen: now)
            // Running averages that fade over about ten minutes.
            let weight = 1 - exp(-(now - state.seen) / 600)
            state.cpu += (app.cpu - state.cpu) * weight
            state.gpu += (app.gpu - state.gpu) * weight
            state.seen = now
            if app.inUse {
                state.lastUsed = now
                snoozedUntil[app.id] = nil
            }
            next[app.id] = state
        }
        states = next // forgets apps that have quit
        guard enabled else { return [] }

        return apps.compactMap { app -> IdleSuggestion? in
            guard let state = next[app.id] else { return nil }
            let idle = now - state.lastUsed
            guard idle >= hours * 3600, app.memory >= Self.minimumMemory,
                  state.cpu < Self.quietCPU, state.gpu < Self.quietGPU,
                  !Self.keepOpen.contains(app.id), never[app.id] == nil,
                  now >= snoozedUntil[app.id] ?? 0 else { return nil }
            return IdleSuggestion(id: app.id, name: app.name, memory: app.memory, hours: Int(idle / 3600))
        }
        .sorted { $0.memory > $1.memory }
    }
}

/// Finds out which of your apps are in use right now.
enum ActivityReader {
    static func read(_ snapshot: Snapshot) -> [AppActivity] {
        let visible = visibleOwners()
        let awake = processesKeepingMacAwake()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            // Only ordinary apps with a Dock icon, never menu bar tools or helpers.
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  let usage = snapshot.myApps.first(where: { $0.pids.contains(app.processIdentifier) }) else { return nil }
            return AppActivity(id: id, name: usage.name, memory: usage.memory, cpu: usage.cpu, gpu: usage.gpu,
                               inUse: app.isActive || visible.contains(app.processIdentifier)
                                   || !usage.pids.isDisjoint(with: awake))
        }
    }

    /// Apps ask macOS to stay awake while playing media, on a call, exporting and so on.
    private static func processesKeepingMacAwake() -> Set<pid_t> {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
              let byProcess = result?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        var pids = Set(byProcess.keys.map(\.int32Value))
        // The sound system does this on behalf of the app that is playing.
        for assertion in byProcess.values.joined() {
            if let pid = assertion["AssertionOnBehalfOfPID"] as? NSNumber { pids.insert(pid.int32Value) }
        }
        return pids
    }

    private static func visibleOwners() -> Set<pid_t> {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { window -> (pid: pid_t, frame: CGRect)? in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.5,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (pid, frame)
        }
        return visible(windows)
    }

    /// Owners of windows you can see at least a fifth of. `windows` is front to back.
    static func visible(_ windows: [(pid: pid_t, frame: CGRect)]) -> Set<pid_t> {
        var owners = Set<pid_t>()
        let grid = 10
        for (index, window) in windows.enumerated() where !owners.contains(window.pid) {
            let inFront = windows[..<index].map(\.frame)
            var seen = 0
            for row in 0..<grid {
                for column in 0..<grid {
                    let point = CGPoint(x: window.frame.minX + window.frame.width * (CGFloat(column) + 0.5) / CGFloat(grid),
                                        y: window.frame.minY + window.frame.height * (CGFloat(row) + 0.5) / CGFloat(grid))
                    if !inFront.contains(where: { $0.contains(point) }) { seen += 1 }
                }
            }
            if seen >= grid * grid / 5 { owners.insert(window.pid) }
        }
        return owners
    }
}
