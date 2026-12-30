// Checks the logic that doesn't need a window. Run with ./test.sh
import Foundation

var failures = 0
func check(_ what: String, _ passed: Bool) {
    print(passed ? "ok    \(what)" : "FAIL  \(what)")
    if !passed { failures += 1 }
}

let gb = 1_073_741_824.0
let app = Entry(identity: Identity(name: "Photos", isBackground: false), value: 13 * gb, processes: [])
func judge(_ pressure: MemoryPressure = .normal, hot: Bool = false, cpu: [Double] = []) -> Health {
    var system = SystemStats()
    system.pressure = pressure
    system.isHot = hot
    return Health.judge(system: system, recentCPU: cpu, topCPU: app, topMemory: app)
}

check("calm Mac is fine", judge(cpu: [10, 20, 30]).level == .fine)
check("one CPU spike is still fine", judge(cpu: [10, 99, 20]).level == .fine)
check("two high readings are not enough", judge(cpu: [99, 99]).level == .fine)
check("steady high CPU is a warning", judge(cpu: [10, 90, 95, 99]).level == .warning)
check("tight memory names the app", judge(.warning).message == "Memory is tight: Photos is using 13.0 GB")
check("full memory outranks heat", judge(.critical, hot: true).message.hasPrefix("Memory is nearly full"))
check("heat is critical", judge(hot: true).level == .critical)

check("reads top's units", Monitor.bytes("13G+") == 13 * gb && Monitor.bytes("781M-") == 781 * 1_048_576)
check("reads a GPU client's process", GPUSampler.pid(from: "pid 426, WindowServer") == 426)
check("ignores odd GPU clients", GPUSampler.pid(from: "WindowServer") == nil)
check("helper belongs to its outer app",
      NameResolver.outermostApp(in: "/Applications/A.app/Contents/Frameworks/A Helper.app/Contents/MacOS/A Helper") == "/Applications/A.app")
check("Dock is background", NameResolver.isBackgroundApp("/System/Library/CoreServices/Dock.app"))
check("Mail is an app", !NameResolver.isBackgroundApp("/System/Applications/Mail.app"))
check("formats small and large values", Format.percent(3.14) == "3.1%" && Format.percent(105) == "105%" && Format.memory(gb / 2) == "512 MB")

// Menu bar
check("menu bar count stops at 9+", MenuBarIcon.count(9) == "9" && MenuBarIcon.count(10) == "9+")
check("menu bar percent", MenuBarIcon.percent(12.4) == "12%" && MenuBarIcon.percent(120) == "100%" && MenuBarIcon.percent(nil) == "–")

// Idle suggestions
let store = UserDefaults(suiteName: "ChipperTests")!
store.removePersistentDomain(forName: "ChipperTests")
let hour = 3600.0
func activity(_ id: String = "preview", mb: Double = 900, cpu: Double = 0, gpu: Double = 0, inUse: Bool = false) -> AppActivity {
    AppActivity(id: id, name: id, memory: mb * 1_048_576, cpu: cpu, gpu: gpu, inUse: inUse)
}
/// Feeds one reading a minute and returns the suggestions at the end.
func run(_ tracker: IdleTracker, _ app: AppActivity, from start: Double = 0, hours: Double) -> [IdleSuggestion] {
    var result: [IdleSuggestion] = []
    for minute in 0...Int(hours * 60) { result = tracker.update([app], now: start + Double(minute) * 60) }
    return result
}
func fresh() -> IdleTracker { IdleTracker(defaults: store) }

check("not suggested before two hours", run(fresh(), activity(), hours: 1.9).isEmpty)
check("suggested after two hours", run(fresh(), activity(), hours: 2).first?.hours == 2)
check("small app is left alone", run(fresh(), activity(mb: 100), hours: 5).isEmpty)
check("visible or playing app is left alone", run(fresh(), activity(inUse: true), hours: 5).isEmpty)
check("app doing background work is left alone", run(fresh(), activity(cpu: 6), hours: 5).isEmpty)
check("app using graphics is left alone", run(fresh(), activity(gpu: 3), hours: 5).isEmpty)
check("virtual machines are never suggested", run(fresh(), activity("com.utmapp.UTM"), hours: 9).isEmpty)
do {
    let tracker = fresh()
    _ = run(tracker, activity(), hours: 3)
    tracker.used("preview", now: 3 * hour)
    check("a quick visit resets the clock", tracker.update([activity()], now: 3 * hour + 60).isEmpty)
}
do {
    let tracker = fresh()
    _ = run(tracker, activity(), hours: 3)
    tracker.notNow("preview", now: 3 * hour)
    check("Not Now hides it for four hours", tracker.update([activity()], now: 6.9 * hour).isEmpty)
    check("then it may come back", !tracker.update([activity()], now: 7.1 * hour).isEmpty)
    tracker.neverSuggest("preview", name: "Preview")
    check("Never sticks, even after a restart", run(fresh(), activity(), hours: 5).isEmpty)
    tracker.allowAgain("preview")
    check("and can be undone", !run(fresh(), activity(), hours: 5).isEmpty)
    tracker.enabled = false
    check("can be turned off", run(fresh(), activity(), hours: 5).isEmpty)
}
store.removePersistentDomain(forName: "ChipperTests")

let screen = CGRect(x: 0, y: 0, width: 1000, height: 1000)
check("fully covered window isn't visible", ActivityReader.visible([(1, screen), (2, screen.insetBy(dx: 50, dy: 50))]) == [1])
check("side-by-side windows are both visible",
      ActivityReader.visible([(1, CGRect(x: 0, y: 0, width: 500, height: 1000)), (2, screen)]) == [1, 2])

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
