import SwiftUI

final class WidgetModel: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var idle: [IdleSuggestion] = []
    /// Set while the panel is asking whether to quit an app.
    @Published var quitting: QuitRequest?
    var chooseIdle: (IdleSuggestion, IdleChoice) -> Void = { _, _ in }
    var confirmQuit: (QuitRequest) -> Void = { _ in }
}

enum Format {
    static func percent(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f%%", value) : String(format: "%.0f%%", value)
    }
    static func memory(_ bytes: Double) -> String {
        let gb = bytes / 1_073_741_824
        return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", bytes / 1_048_576)
    }
}

private let quiet = Color.primary.opacity(0.8)
private let track = Color.primary.opacity(0.2)

struct WidgetView: View {
    @ObservedObject var model: WidgetModel
    var compact = false
    /// In the menu bar panel, which also has suggestions and quitting. The desktop widget only shows.
    var inPanel = false

    private let installed = Double(ProcessInfo.processInfo.physicalMemory)

    var body: some View {
        let now = model.snapshot
        VStack(alignment: .leading, spacing: compact ? 9 : 12) {
            HealthLine(health: now.health)
            if inPanel, !model.idle.isEmpty || model.quitting != nil {
                Suggestions(model: model)
            }
            Section(title: "CPU", symbol: "cpu", tint: .cyan,
                    total: now.system.overallCPU.map { "\(Format.percent($0)) overall" },
                    history: now.cpuHistory, ceiling: 100,
                    usage: now.cpu, ready: now.ready, compact: compact, format: Format.percent) {
                CoreBars(cores: now.system.cores)
            }
            Divider().opacity(0.6)
            Section(title: "Memory", symbol: "memorychip", tint: .purple,
                    total: now.system.usedMemory > 0
                        ? "\(Format.memory(now.system.usedMemory)) of \(Int(installed / 1_073_741_824)) GB" : nil,
                    history: [], ceiling: installed,
                    usage: now.memory, ready: true, compact: compact, format: Format.memory) {
                VStack(spacing: 6) {
                    MemoryBar(title: "CPU memory", bytes: now.system.cpuMemory, installed: installed, tint: .purple)
                        .help("Memory in use by apps and macOS, not counting graphics")
                    MemoryBar(title: "GPU memory", bytes: now.system.gpuMemory, installed: installed, tint: .mint)
                        .help("Memory in use for graphics. Macs with Apple chips share one pool between CPU and GPU.")
                }
            }
            if !compact {
                Divider().opacity(0.6)
                Section(title: "Graphics (GPU)", symbol: "cube.transparent", tint: .mint,
                        total: now.system.gpuLoad.map { "\(Format.percent($0)) overall" },
                        history: [], ceiling: 100,
                        usage: now.gpu, ready: now.ready, compact: false, format: Format.percent) { EmptyView() }
            }
        }
        .padding(compact ? 14 : 18)
        .frame(width: compact ? 400 : 520)
        .fixedSize()
        .environment(\.askToQuit, inPanel ? { model.quitting = $0 } : nil)
    }
}

/// Lets app icons ask to quit, but only where the panel can confirm it.
private struct AskToQuitKey: EnvironmentKey {
    static let defaultValue: ((QuitRequest) -> Void)? = nil
}
private extension EnvironmentValues {
    var askToQuit: ((QuitRequest) -> Void)? {
        get { self[AskToQuitKey.self] }
        set { self[AskToQuitKey.self] = newValue }
    }
}

private struct HealthLine: View {
    let health: Health

    private var look: (symbol: String, color: Color) {
        switch health.level {
        case .checking: return ("hourglass", .secondary)
        case .fine: return ("checkmark.circle.fill", .green)
        case .warning: return ("exclamationmark.triangle.fill", .orange)
        case .critical: return ("exclamationmark.octagon.fill", .red)
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: look.symbol).foregroundStyle(look.color)
            Text(health.message).lineLimit(1).truncationMode(.middle)
        }
        .font(.system(size: 13, weight: .semibold))
        .help(health.message)
        .accessibilityElement(children: .combine)
    }
}

/// The apps that look forgotten, one per line, each with its own buttons.
private struct Suggestions: View {
    @ObservedObject var model: WidgetModel
    private let limit = 4

    var body: some View {
        let hidden = model.idle.count - limit
        VStack(alignment: .leading, spacing: 6) {
            // Quitting an app from the top five asks here too.
            if let request = model.quitting, !model.idle.prefix(limit).contains(where: { $0.id == request.id }) {
                row(id: request.id) { confirm(request) }
            }
            ForEach(model.idle.prefix(limit)) { app in
                row(id: app.id) {
                    if model.quitting?.id == app.id {
                        confirm(QuitRequest(id: app.id, name: app.name))
                    } else {
                        choices(app)
                    }
                }
            }
            if hidden > 0 {
                Text("\(hidden) more will show once you’ve dealt with these")
                    .font(.system(size: 11)).foregroundStyle(quiet)
            }
        }
    }

    private func row<Content: View>(id: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            if let icon = AppActions.icon(of: id) {
                Image(nsImage: icon).resizable().frame(width: 26, height: 26)
            }
            content()
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 42)
        .background(track.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private func choices(_ app: IdleSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(app.name).font(.system(size: 12, weight: .semibold))
            Text(app.detail).font(.system(size: 11)).foregroundStyle(quiet)
        }
        .lineLimit(1)
        Spacer(minLength: 4)
        Button("Show") { AppActions.show(app.id) }
            .accessibilityLabel("Show \(app.name)")
        Button("Not Now") { model.chooseIdle(app, .notNow) }
            .help("Hide this for four hours")
            .accessibilityLabel("Not now for \(app.name)")
        Button("Never") { model.chooseIdle(app, .never) }
            .help("Never suggest \(app.name). You can undo this from the right-click menu.")
            .accessibilityLabel("Never suggest \(app.name)")
        Button("Quit") { model.quitting = QuitRequest(id: app.id, name: app.name) }
            .accessibilityLabel("Quit \(app.name)")
    }

    @ViewBuilder private func confirm(_ request: QuitRequest) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Quit \(request.name)?").font(.system(size: 12, weight: .semibold))
            Text("It can still ask about unsaved work.").font(.system(size: 11)).foregroundStyle(quiet)
        }
        .lineLimit(1)
        Spacer(minLength: 4)
        Button("Cancel") { model.quitting = nil }
        Button("Quit \(request.name)") { model.confirmQuit(request) }
            .buttonStyle(.borderedProminent)
    }
}

private struct Section<Detail: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let total: String?
    let history: [Double]
    let ceiling: Double
    let usage: Usage
    let ready: Bool
    let compact: Bool
    let format: (Double) -> String
    @ViewBuilder let detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title)
                if let total { Text(total).monospacedDigit().fontWeight(.regular) }
                Spacer()
                if history.count > 1 {
                    Sparkline(values: history, ceiling: ceiling, tint: tint)
                        .frame(width: compact ? 80 : 130, height: 24)
                        .help("Last 5 minutes: lowest \(format(history.min()!)), highest \(format(history.max()!))")
                        .accessibilityLabel("Last 5 minutes, from \(format(history.min()!)) to \(format(history.max()!))")
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .frame(height: 24)

            if !compact { detail }

            HStack(alignment: .top, spacing: 8) {
                if usage.apps.isEmpty {
                    Text(ready ? "No apps are using this right now" : "Measuring…")
                        .font(.system(size: 12))
                        .foregroundStyle(quiet)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(usage.apps) { entry in
                        Cell(entry: entry, value: format(entry.value), tint: tint, compact: compact)
                    }
                    // Keep the columns lined up when fewer than five apps are listed.
                    ForEach(usage.apps.count..<5, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: compact ? 56 : 68, alignment: .top)

            if !compact { background }
        }
    }

    private var background: some View {
        HStack(spacing: 5) {
            Image(systemName: "apple.logo")
            Text("macOS and background helpers")
            Spacer()
            Text(ready ? format(usage.backgroundTotal) : "–").monospacedDigit().fontWeight(.semibold)
        }
        .font(.system(size: 11))
        .foregroundStyle(quiet)
        .contentShape(Rectangle())
        .help(usage.background.map { "\($0.identity.name): \(format($0.value))" }.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
    }
}

/// The last five minutes as a thin line. The newest reading is the dot on the right.
private struct Sparkline: View {
    let values: [Double]
    let ceiling: Double
    let tint: Color

    var body: some View {
        GeometryReader { area in
            let inset: CGFloat = 3
            let step = (area.size.width - inset * 2) / CGFloat(Monitor.historyLength - 1)
            let points = values.enumerated().map { index, value in
                CGPoint(x: area.size.width - inset - CGFloat(values.count - 1 - index) * step,
                        y: inset + (area.size.height - inset * 2) * (1 - min(1, max(0, value / ceiling))))
            }
            Path { path in
                path.move(to: CGPoint(x: 0, y: area.size.height - 0.5))
                path.addLine(to: CGPoint(x: area.size.width, y: area.size.height - 0.5))
            }
            .stroke(track, lineWidth: 1)
            Path { $0.addLines(points) }
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = points.last {
                Circle().fill(tint).frame(width: 6, height: 6).position(last)
            }
        }
        .contentShape(Rectangle())
    }
}

/// One small upright bar per core, with its percentage underneath.
private struct CoreBars: View {
    let cores: [Double]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(cores.enumerated()), id: \.offset) { index, load in
                VStack(spacing: 2) {
                    ZStack(alignment: .bottom) {
                        Capsule().fill(track)
                        Capsule().fill(Color.cyan.gradient).frame(height: max(3, 28 * load / 100))
                    }
                    .frame(maxWidth: 10)
                    .frame(height: 28)
                    Text("\(Int(load.rounded()))")
                        .font(.system(size: 9)).monospacedDigit()
                        .foregroundStyle(quiet)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .help("Core \(index + 1): \(Int(load.rounded()))% busy")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Core \(index + 1), \(Int(load.rounded())) percent")
            }
        }
        .frame(height: 42)
        .animation(.easeOut(duration: 0.4), value: cores)
    }
}

private struct MemoryBar: View {
    let title: String
    let bytes: Double?
    let installed: Double
    let tint: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 76, alignment: .leading)
            GeometryReader { area in
                ZStack(alignment: .leading) {
                    Capsule().fill(track)
                    if let bytes, bytes > 0 {
                        Capsule().fill(tint.gradient)
                            .frame(width: max(6, area.size.width * min(1, bytes / installed)))
                    }
                }
            }
            .frame(height: 6)
            Text(bytes.map(Format.memory) ?? "Not reported")
                .monospacedDigit().fontWeight(.semibold)
                .frame(width: 74, alignment: .trailing)
        }
        .font(.system(size: 11))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct Cell: View {
    @Environment(\.askToQuit) private var askToQuit
    let entry: Entry
    let value: String
    let tint: Color
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 1 : 3) {
            icon.frame(width: compact ? 26 : 32, height: compact ? 26 : 32)
            Text(value)
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .monospacedDigit()
            Text(entry.identity.name)
                .font(.system(size: compact ? 10 : 11))
                .foregroundStyle(quiet)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .overlay(ClickArea(tooltip: details) { AppActions.menu(for: entry, askToQuit: askToQuit) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.identity.name), \(value)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            AppActions.menu(for: entry, askToQuit: askToQuit).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    @ViewBuilder private var icon: some View {
        if let path = entry.identity.appPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.gradient)
                .overlay(Image(systemName: entry.identity.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.black.opacity(0.75)))
                .padding(3)
        }
    }

    /// The technical names, for anyone who wants to find them in Activity Monitor.
    private var details: String {
        var seen = Set<String>()
        let unique = entry.processes.filter { seen.insert($0).inserted }
        let count = entry.processes.count
        let more = unique.count > 6 ? ", …" : ""
        return "\(entry.identity.name): \(count) process\(count == 1 ? "" : "es")\n"
            + unique.prefix(6).joined(separator: ", ") + more + "\nClick for options"
    }
}

/// The desktop widget's own window, as opposed to the menu bar panel.
final class WidgetPanel: NSPanel {}

/// Sits over something clickable: a click opens its menu, a drag moves the widget.
private struct ClickArea: NSViewRepresentable {
    let tooltip: String
    let makeMenu: () -> NSMenu

    func makeNSView(context: Context) -> ClickView { ClickView() }
    func updateNSView(_ view: ClickView, context: Context) {
        view.makeMenu = makeMenu
        if view.toolTip != tooltip { view.toolTip = tooltip }
    }
}

final class ClickView: NSView {
    var makeMenu: (() -> NSMenu)?
    private var pressed: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        pressed = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, window is WidgetPanel else { return }
        let from = start.locationInWindow, to = event.locationInWindow
        if hypot(to.x - from.x, to.y - from.y) > 3 {
            pressed = nil
            window?.performDrag(with: start)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard pressed != nil else { return }
        pressed = nil
        guard let makeMenu, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        NSMenu.popUpContextMenu(makeMenu(), with: event, for: self)
    }
}
