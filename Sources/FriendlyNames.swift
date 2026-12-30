import AppKit
import Darwin

/// What a process is called in plain English, plus the picture shown next to it.
struct Identity: Hashable {
    var name: String
    /// Path of the app whose icon to use, if there is one.
    var appPath: String?
    /// SF Symbol used when there is no app icon.
    var symbol: String = "gearshape.fill"
    /// Part of macOS or a background helper, rather than something you opened.
    var isBackground = true
}

/// Add your own translations here: process name -> (plain name, SF Symbol).
/// Processes that share a plain name are added together.
let friendlyNames: [String: (String, String)] = [
    // Screen and desktop
    "WindowServer": ("Screen & Windows", "macwindow.on.rectangle"),
    "kernel_task": ("macOS Core", "apple.logo"),
    "launchd": ("macOS Core", "apple.logo"),
    "loginwindow": ("Login & Session", "person.crop.circle"),
    "ControlCenter": ("Control Center", "switch.2"),
    "NotificationCenter": ("Notifications", "bell.fill"),
    "WallpaperAgent": ("Wallpaper", "photo"),
    "corebrightnessd": ("Screen Brightness", "sun.max.fill"),
    "screencaptureui": ("Screenshots", "camera.viewfinder"),
    "replayd": ("Screen Recording", "record.circle"),
    // Search
    "mds": ("Spotlight Search", "magnifyingglass"),
    "mds_stores": ("Spotlight Search", "magnifyingglass"),
    "mdworker": ("Spotlight Search", "magnifyingglass"),
    "mdworker_shared": ("Spotlight Search", "magnifyingglass"),
    "mdbulkimport": ("Spotlight Search", "magnifyingglass"),
    "corespotlightd": ("Spotlight Search", "magnifyingglass"),
    "managedcorespotlightd": ("Spotlight Search", "magnifyingglass"),
    "spotlightknowledged": ("Spotlight Search", "magnifyingglass"),
    // Sound, camera, video
    "coreaudiod": ("Sound", "speaker.wave.2.fill"),
    "cameracaptured": ("Camera", "camera.fill"),
    "VTDecoderXPCService": ("Video Playback", "play.rectangle.fill"),
    "VTEncoderXPCService": ("Video Recording", "video.fill"),
    // Security
    "syspolicyd": ("App Safety Checks", "checkmark.shield.fill"),
    "XProtect": ("Malware Scan", "shield.lefthalf.filled"),
    "xprotectd": ("Malware Scan", "shield.lefthalf.filled"),
    "XprotectService": ("Malware Scan", "shield.lefthalf.filled"),
    "trustd": ("Certificate Checks", "checkmark.seal.fill"),
    "securityd": ("Passwords & Keys", "key.fill"),
    "secd": ("Passwords & Keys", "key.fill"),
    "opendirectoryd": ("User Accounts", "person.2.fill"),
    // Files, backup, cloud
    "backupd": ("Time Machine Backup", "clock.arrow.circlepath"),
    "bird": ("iCloud Drive", "icloud.fill"),
    "cloudd": ("iCloud Sync", "icloud.fill"),
    "fileproviderd": ("Cloud File Sync", "arrow.triangle.2.circlepath"),
    "fseventsd": ("File Tracking", "folder.fill"),
    "apfsd": ("Disk Storage", "internaldrive.fill"),
    "photoanalysisd": ("Photo Analysis", "photo.stack"),
    "photolibraryd": ("Photo Library", "photo.stack"),
    "mediaanalysisd": ("Photo Analysis", "photo.stack"),
    // Network and devices
    "mDNSResponder": ("Network Lookup", "network"),
    "nsurlsessiond": ("Downloads", "arrow.down.circle.fill"),
    "airportd": ("Wi-Fi", "wifi"),
    "bluetoothd": ("Bluetooth", "dot.radiowaves.left.and.right"),
    "locationd": ("Location Services", "location.fill"),
    "rapportd": ("Nearby Devices", "laptopcomputer.and.iphone"),
    "sharingd": ("AirDrop & Sharing", "square.and.arrow.up"),
    // Updates and housekeeping
    "softwareupdated": ("Software Update", "arrow.down.app.fill"),
    "mobileassetd": ("macOS Downloads", "arrow.down.app.fill"),
    "installd": ("App Installer", "shippingbox.fill"),
    "logd": ("System Logs", "doc.text.fill"),
    "ReportCrash": ("Crash Reports", "exclamationmark.triangle.fill"),
    "spindump": ("Crash Reports", "exclamationmark.triangle.fill"),
    "powerd": ("Battery & Power", "battery.75percent"),
    "thermalmonitord": ("Temperature Control", "thermometer.medium"),
    "suggestd": ("Siri & Suggestions", "sparkles"),
    "assistantd": ("Siri & Suggestions", "sparkles"),
]

/// Scripts and tools people start themselves. These count as apps.
let friendlyTools: [String: (String, String)] = [
    "Python": ("Python Script", "chevron.left.forwardslash.chevron.right"),
    "python": ("Python Script", "chevron.left.forwardslash.chevron.right"),
    "python3": ("Python Script", "chevron.left.forwardslash.chevron.right"),
    "node": ("Node.js Script", "chevron.left.forwardslash.chevron.right"),
    "ruby": ("Ruby Script", "chevron.left.forwardslash.chevron.right"),
    "java": ("Java Program", "chevron.left.forwardslash.chevron.right"),
    "zsh": ("Terminal Session", "terminal.fill"),
    "bash": ("Terminal Session", "terminal.fill"),
    "git": ("Git", "arrow.triangle.branch"),
]

/// Turns process IDs into plain-English identities, remembering past answers.
final class NameResolver {
    private struct Key: Hashable { let pid: pid_t; let command: String }
    private var cache: [Key: Identity] = [:]
    private var appNames: [String: String] = [:]

    func identity(pid: pid_t, command: String) -> Identity {
        let key = Key(pid: pid, command: command)
        if let hit = cache[key] { return hit }
        let result = resolve(pid: pid, command: command)
        cache[key] = result
        return result
    }

    /// Forget processes that have quit, so reused IDs are looked up again.
    func keepOnly(_ pids: Set<pid_t>) {
        cache = cache.filter { pids.contains($0.key.pid) }
    }

    private func resolve(pid: pid_t, command: String) -> Identity {
        let path = Self.path(of: pid)
        let executable = path.map { ($0 as NSString).lastPathComponent } ?? command

        if let (name, symbol) = friendlyNames[executable] {
            return Identity(name: name, symbol: symbol)
        }
        if let (name, symbol) = friendlyTools[executable] {
            return Identity(name: name, symbol: symbol, isBackground: false)
        }
        // Safari and many other apps hand web pages to shared WebKit helpers.
        if executable.hasPrefix("com.apple.WebKit") {
            return owner(of: pid) ?? Identity(name: "Web Pages", symbol: "globe")
        }
        if let path, let app = Self.outermostApp(in: path) {
            return identity(ofApp: app)
        }
        if let owner = owner(of: pid) { return owner }
        if let app = installedApp(matching: command) {
            return identity(ofApp: app)
        }
        if let path, Self.isPartOfMacOS(path) {
            return Identity(name: "Other macOS Tasks", symbol: "apple.logo")
        }
        // Nothing known: keep the real name so unrelated helpers stay separate.
        return Identity(name: "Background Helper (\(executable))")
    }

    /// "Claude Helper (R" -> "/Applications/Claude.app", if that app exists.
    /// Used when macOS won't reveal where a process lives.
    private func installedApp(matching command: String) -> String? {
        let base = command.components(separatedBy: " Helper")[0]
        guard !base.isEmpty, !base.contains("/") else { return nil }
        return ["/Applications", NSHomeDirectory() + "/Applications"]
            .map { "\($0)/\(base).app" }
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    /// The app macOS holds responsible for a helper process.
    private func owner(of pid: pid_t) -> Identity? {
        guard let ownerPID = Self.responsiblePID(for: pid), ownerPID != pid,
              let path = Self.path(of: ownerPID),
              let app = Self.outermostApp(in: path) else { return nil }
        return identity(ofApp: app)
    }

    private func identity(ofApp app: String) -> Identity {
        Identity(name: appName(app), appPath: app, isBackground: Self.isBackgroundApp(app))
    }

    /// Apps that live in system folders (Dock, Control Center, driver helpers…).
    static func isBackgroundApp(_ path: String) -> Bool {
        ["/System/Library/", "/Library/", "/usr/"].contains { path.hasPrefix($0) }
    }

    private func appName(_ appPath: String) -> String {
        if let known = appNames[appPath] { return known }
        let info = Bundle(path: appPath)?.infoDictionary
        let candidates = [info?["CFBundleDisplayName"], info?["CFBundleName"]]
        let name = candidates.compactMap { $0 as? String }.first { !$0.isEmpty }
            ?? ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
        appNames[appPath] = name
        return name
    }

    // MARK: Looking things up in macOS

    static func path(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 { return String(cString: buffer) }
        return launchPath(of: pid)
    }

    /// The path a process was started from. Still works when an app has been
    /// updated or moved while running, but only for the current user's processes.
    private static func launchPath(of pid: pid_t) -> String? {
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
        // Layout: argument count (4 bytes), then the path, ending in a zero byte.
        let path = String(decoding: buffer[4..<size].prefix { $0 != 0 }, as: UTF8.self)
        return path.hasPrefix("/") ? path : nil
    }

    /// "/Applications/A.app/…/A Helper.app/…" -> "/Applications/A.app"
    static func outermostApp(in path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    static func isPartOfMacOS(_ path: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"]
            .contains { path.hasPrefix($0) }
    }

    // Undocumented, so it is looked up at run time and simply skipped if missing.
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: ResponsibleFn? = {
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let symbol = dlsym(anyLibrary, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsibleFn.self)
    }()

    static func responsiblePID(for pid: pid_t) -> pid_t? {
        guard let result = responsibleFn?(pid), result > 0 else { return nil }
        return result
    }
}
