import Darwin
import Foundation
import IOKit

/// Whole-Mac figures, as opposed to per-app ones.
struct SystemStats {
    var overallCPU: Double?          // 0-100, all cores together
    var cores: [Double] = []         // 0-100 for each core
    var usedMemory: Double = 0       // bytes, counted the way Activity Monitor does
    var gpuMemory: Double?           // bytes, nil if the graphics chip doesn't report it
    var gpuLoad: Double?             // 0-100, how busy the graphics chip is
    var pressure = MemoryPressure.normal
    var isHot = false
    /// Everything in use that isn't graphics memory.
    var cpuMemory: Double { max(0, usedMemory - (gpuMemory ?? 0)) }
}

/// macOS's own verdict on memory. High use alone is normal; pressure is what slows a Mac.
enum MemoryPressure: Int { case normal = 1, warning = 2, critical = 4 }

final class SystemSampler {
    private struct Ticks { var busy: UInt32; var idle: UInt32 }
    private var previous: [Ticks] = []

    init() { previous = Self.coreTicks() }

    func sample() -> SystemStats {
        var stats = SystemStats()
        let current = Self.coreTicks()
        if !current.isEmpty, current.count == previous.count {
            var allBusy = 0.0, all = 0.0
            for (now, before) in zip(current, previous) {
                // &- because these counters wrap around.
                let busy = Double(now.busy &- before.busy)
                let total = busy + Double(now.idle &- before.idle)
                stats.cores.append(total > 0 ? busy / total * 100 : 0)
                allBusy += busy
                all += total
            }
            if all > 0 { stats.overallCPU = allBusy / all * 100 } else { stats.cores = [] }
        }
        previous = current
        stats.usedMemory = Self.usedMemory()
        (stats.gpuLoad, stats.gpuMemory) = Self.gpu()
        stats.pressure = Self.memoryPressure()
        let heat = ProcessInfo.processInfo.thermalState
        stats.isHot = heat == .serious || heat == .critical
        return stats
    }

    private static func coreTicks() -> [Ticks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                  &count, &info, &infoCount) == KERN_SUCCESS, let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(count)).map { core in
            func tick(_ state: Int32) -> UInt32 {
                UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)])
            }
            return Ticks(busy: tick(CPU_STATE_USER) &+ tick(CPU_STATE_SYSTEM) &+ tick(CPU_STATE_NICE),
                         idle: tick(CPU_STATE_IDLE))
        }
    }

    /// App memory + wired + compressed, as in Activity Monitor's "Memory Used".
    private static func usedMemory() -> Double {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pages = Double(info.internal_page_count) - Double(info.purgeable_count)
            + Double(info.wire_count) + Double(info.compressor_page_count)
        return pages * Double(vm_kernel_page_size)
    }

    private static func memoryPressure() -> MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return MemoryPressure(rawValue: Int(level)) ?? .normal
    }

    /// What the graphics driver reports for the whole Mac.
    private static func gpu() -> (load: Double?, memory: Double?) {
        var load: Double?, memory: Double?
        Registry.forEachGPU { accelerator in
            let stats = Registry.property(accelerator, "PerformanceStatistics") as? [String: Any]
            if let used = stats?["In use system memory"] as? NSNumber {
                memory = (memory ?? 0) + used.doubleValue
            }
            if let busy = stats?["Device Utilization %"] as? NSNumber {
                load = max(load ?? 0, busy.doubleValue)
            }
        }
        return (load, memory)
    }
}

/// How much of the graphics chip's time each process used since the last call.
final class GPUSampler {
    private var previous: [UInt64: Double] = [:] // connection -> nanoseconds
    private var previousTime: UInt64 = 0

    func sample() -> [pid_t: Double] {
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = Double(now - previousTime)
        var current: [UInt64: Double] = [:]
        var percent: [pid_t: Double] = [:]

        Registry.forEachGPU { accelerator in
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(children) }
            while case let client = IOIteratorNext(children), client != 0 {
                defer { IOObjectRelease(client) }
                var id: UInt64 = 0
                guard let creator = Registry.property(client, "IOUserClientCreator") as? String,
                      let pid = Self.pid(from: creator),
                      let usage = Registry.property(client, "AppUsage") as? [[String: Any]],
                      IORegistryEntryGetRegistryEntryID(client, &id) == KERN_SUCCESS else { continue }
                let time = usage.reduce(0.0) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.doubleValue ?? 0) }
                current[id] = time
                if let before = previous[id], time > before, elapsed > 0 {
                    percent[pid, default: 0] += (time - before) / elapsed * 100
                }
            }
        }
        previous = current
        previousTime = now
        return percent
    }

    /// "pid 426, WindowServer" -> 426
    static func pid(from creator: String) -> pid_t? {
        guard creator.hasPrefix("pid ") else { return nil }
        return pid_t(creator.dropFirst(4).prefix { $0.isNumber })
    }
}

/// Small helpers for reading macOS's hardware registry.
private enum Registry {
    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func forEachGPU(_ body: (io_object_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"),
                                           &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            body(service)
            IOObjectRelease(service)
        }
    }
}
