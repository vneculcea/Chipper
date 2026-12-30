import Foundation

/// A one-line, plain-English verdict on how the Mac is doing.
struct Health: Equatable {
    enum Level { case checking, fine, warning, critical }
    let level: Level
    let message: String

    static let checking = Health(level: .checking, message: "Checking your Mac…")

    static func judge(system: SystemStats, recentCPU: [Double],
                      topCPU: Entry?, topMemory: Entry?) -> Health {
        let memoryUser = topMemory.map { ": \($0.identity.name) is using \(Format.memory($0.value))" } ?? ""
        let cpuUser = topCPU.map { ": \($0.identity.name) is the busiest app" } ?? ""

        if system.pressure == .critical {
            return Health(level: .critical, message: "Memory is nearly full" + memoryUser)
        }
        if system.isHot {
            return Health(level: .critical, message: "Your Mac is running hot" + cpuUser)
        }
        if system.pressure == .warning {
            return Health(level: .warning, message: "Memory is tight" + memoryUser)
        }
        // Three readings in a row, so a brief spike doesn't raise an alarm.
        let recent = recentCPU.suffix(3)
        if recent.count == 3, recent.allSatisfy({ $0 >= 85 }) {
            return Health(level: .warning, message: "Your Mac is working hard" + cpuUser)
        }
        return Health(level: .fine, message: "Your Mac is running fine")
    }
}
