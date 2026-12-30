import Foundation

struct Entry: Identifiable {
    let identity: Identity
    let value: Double        // percent for CPU, bytes for memory
    let processes: [String]  // technical names, for the hover text
    var id: String { identity.name }
}

/// The top five apps, plus everything macOS and helpers use in one figure.
struct Usage {
    var apps: [Entry] = []
    var background: [Entry] = []   // the largest few, for the hover text
    var backgroundTotal: Double = 0
}

/// An app running in your own account, with all its helpers added in.
struct MyApp {
    let name: String
    var memory = 0.0, cpu = 0.0, gpu = 0.0
    var pids: Set<pid_t> = []
}

struct Snapshot {
    var myApps: [MyApp] = []
    var ready = false                 // false until CPU use has been measured
    var cpu = Usage()
    var memory = Usage()
    var gpu = Usage()
    var system = SystemStats()
    var health = Health.checking
    var cpuHistory: [Double] = []     // percent, oldest first
}

/// Streams readings from macOS's own `top`, which reports the same CPU and
/// memory figures as Activity Monitor and can see every process.
final class Monitor {
    static let refreshSeconds = 5
    static let historyLength = 5 * 60 / refreshSeconds // five minutes

    private struct Row { let pid: pid_t; let cpu: Double; let memory: Double; let command: String; var gpu = 0.0 }

    private let names = NameResolver()
    private let sampler = SystemSampler()
    private let gpuSampler = GPUSampler()
    private var cpuHistory: [Double] = []
    private let queue = DispatchQueue(label: "Chipper.monitor")
    private let onUpdate: (Snapshot) -> Void
    private var process: Process?
    private var stopped = false

    private var pending = Data()
    private var expectedRows = 0
    private var inTable = false
    private var rows: [Row] = []
    private var samples = 0

    /// `onUpdate` is called on the main thread.
    init(onUpdate: @escaping (Snapshot) -> Void) { self.onUpdate = onUpdate }

    func start() { queue.async { self.launch() } }

    func stop() {
        queue.sync {
            stopped = true
            process?.terminate()
        }
    }

    private func launch() {
        guard !stopped else { return }
        pending = Data(); rows = []; inTable = false; samples = 0

        let top = Process()
        top.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        top.arguments = ["-l", "0", "-s", "\(Self.refreshSeconds)", "-stats", "pid,cpu,mem,command"]
        top.environment = ["LC_ALL": "C"]
        let output = Pipe()
        top.standardOutput = output
        top.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.queue.async { self?.receive(data) }
        }
        // If `top` ever stops, start it again.
        top.terminationHandler = { [weak self] _ in
            self?.queue.asyncAfter(deadline: .now() + 5) { self?.launch() }
        }
        do {
            try top.run()
            process = top
        } catch {
            NSLog("Chipper: could not start top: \(error)")
            queue.asyncAfter(deadline: .now() + 30) { self.launch() }
        }
    }

    private func receive(_ data: Data) {
        pending.append(data)
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
            pending.removeSubrange(pending.startIndex...newline)
            handle(line)
        }
    }

    private func handle(_ line: String) {
        if line.hasPrefix("Processes:") {
            expectedRows = line.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
            rows = []
            inTable = false
        } else if line.hasPrefix("PID") {
            inTable = true
        } else if inTable, let row = Self.parse(line) {
            rows.append(row)
            if rows.count == expectedRows {
                inTable = false
                publish()
            }
        }
    }

    /// Parses e.g. "20502  40.2  13G+  QEMULauncher".
    private static func parse(_ line: String) -> Row? {
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count == 4,
              let pid = pid_t(parts[0].trimmingCharacters(in: CharacterSet(charactersIn: "*+-"))),
              let cpu = Double(parts[1]) else { return nil }
        return Row(pid: pid, cpu: cpu, memory: bytes(parts[2]),
                   command: parts[3].trimmingCharacters(in: .whitespaces))
    }

    static func bytes(_ text: Substring) -> Double {
        let number = Double(text.prefix { $0.isNumber || $0 == "." }) ?? 0
        let unit = text.first { $0.isLetter }
        let scale: [Character: Double] = ["K": 1024, "M": 1_048_576, "G": 1_073_741_824, "T": 1_099_511_627_776]
        return number * (unit.flatMap { scale[$0] } ?? 1)
    }

    private func publish() {
        samples += 1
        let gpu = gpuSampler.sample()
        for index in rows.indices { rows[index].gpu = gpu[rows[index].pid] ?? 0 }
        names.keepOnly(Set(rows.map(\.pid)))

        var groups: [String: (identity: Identity, rows: [Row])] = [:]
        var mine: [String: MyApp] = [:] // by app path
        let ownTop = process?.processIdentifier
        for row in rows {
            // This widget, and the `top` it runs, count as background.
            let identity = row.pid == ownTop || row.pid == getpid()
                ? Identity(name: "Chipper (this widget)")
                : names.identity(pid: row.pid, command: row.command)
            groups[identity.name, default: (identity, [])].rows.append(row)
            if let app = identity.appPath, !identity.isBackground, Self.isMine(row.pid) {
                var entry = mine[app] ?? MyApp(name: identity.name)
                entry.memory += row.memory
                entry.cpu += row.cpu
                entry.gpu += row.gpu
                entry.pids.insert(row.pid)
                mine[app] = entry
            }
            if groups[identity.name]?.identity.appPath == nil, identity.appPath != nil {
                groups[identity.name]?.identity = identity
            }
        }

        func usage(_ value: (Row) -> Double) -> Usage {
            let entries = groups.values.map { group in
                let largestFirst = group.rows.sorted { value($0) > value($1) }
                return Entry(identity: group.identity,
                             value: group.rows.reduce(0) { $0 + value($1) },
                             processes: largestFirst.map(\.command))
            }
            .filter { $0.value >= 0.05 } // smaller would show as 0.0%
            .sorted { ($0.value, $1.identity.name) > ($1.value, $0.identity.name) }
            let background = entries.filter(\.identity.isBackground)
            return Usage(apps: Array(entries.filter { !$0.identity.isBackground }.prefix(5)),
                         background: Array(background.prefix(6)),
                         backgroundTotal: background.reduce(0) { $0 + $1.value })
        }

        var snapshot = Snapshot()
        snapshot.system = sampler.sample()
        snapshot.memory = usage(\.memory)
        // CPU and GPU use are measured between two readings, so the first has none.
        if samples > 1 {
            snapshot.ready = true
            snapshot.myApps = Array(mine.values)
            snapshot.cpu = usage(\.cpu)
            snapshot.gpu = usage(\.gpu)
            // The driver's own figure is a split-second reading. Adding up every process
            // covers the same five seconds as the apps, so the numbers agree.
            if !gpu.isEmpty { snapshot.system.gpuLoad = min(100, gpu.values.reduce(0, +)) }
            if let load = snapshot.system.overallCPU { Self.remember(load, in: &cpuHistory) }
            snapshot.health = Health.judge(system: snapshot.system, recentCPU: cpuHistory,
                                           topCPU: snapshot.cpu.apps.first, topMemory: snapshot.memory.apps.first)
        }
        snapshot.cpuHistory = cpuHistory
        DispatchQueue.main.async { self.onUpdate(snapshot) }
    }

    /// Whether a process belongs to the account Chipper runs in.
    private static func isMine(_ pid: pid_t) -> Bool {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size && info.pbsi_uid == getuid()
    }

    private static func remember(_ value: Double, in history: inout [Double]) {
        history.append(value)
        history.removeFirst(max(0, history.count - historyLength))
    }
}
