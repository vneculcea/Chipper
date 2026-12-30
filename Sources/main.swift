import AppKit

if CommandLine.arguments.contains("--print") {
    // Print one reading as text and exit. Handy for testing.
    let monitor = Monitor { snapshot in
        guard snapshot.ready else { return }
        let system = snapshot.system
        func percent(_ value: Double?) -> String { value.map(Format.percent) ?? "?" }
        print(snapshot.health.message)
        print("CPU \(percent(system.overallCPU)), GPU \(percent(system.gpuLoad)), memory pressure: \(system.pressure)")
        print("Cores: " + system.cores.map { String(format: "%.0f", $0) }.joined(separator: " "))
        print("Memory: \(Format.memory(system.usedMemory)) used, \(system.gpuMemory.map(Format.memory) ?? "?") of it GPU")
        for (title, usage, format) in [("CPU", snapshot.cpu, Format.percent),
                                       ("Memory", snapshot.memory, Format.memory),
                                       ("GPU", snapshot.gpu, Format.percent)] {
            print("\(title) apps")
            usage.apps.forEach { print("  \(format($0.value))\t\($0.identity.name)") }
            print("  \(format(usage.backgroundTotal))\tmacOS and background helpers: "
                + usage.background.map(\.identity.name).joined(separator: ", "))
        }
        exit(0)
    }
    monitor.start()
    RunLoop.main.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
