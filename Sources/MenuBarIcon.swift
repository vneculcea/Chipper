import AppKit
import SwiftUI

/// The menu bar picture: a chip with the number of suggestions inside,
/// and CPU above memory next to it.
struct MenuBarIcon: View {
    let suggestions: Int
    let cpu: Double?       // percent
    let memory: Double?    // percent
    let showNumbers: Bool
    let chip: Color
    let ink: Color

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Pins().stroke(chip, style: StrokeStyle(lineWidth: 1.3, lineCap: .round)).padding(0.7)
                RoundedRectangle(cornerRadius: 3.2).stroke(chip, lineWidth: 1.5).padding(3)
                if suggestions > 0 {
                    Text(Self.count(suggestions))
                        .font(.system(size: suggestions > 9 ? 6.5 : 10, weight: .bold, design: .rounded))
                        .foregroundStyle(chip)
                        .fixedSize()
                } else {
                    RoundedRectangle(cornerRadius: 1.2).fill(chip).frame(width: 5, height: 5)
                }
            }
            .frame(width: 19, height: 19)

            if showNumbers {
                VStack(alignment: .trailing, spacing: -1.5) {
                    Text(Self.percent(cpu))
                    Text(Self.percent(memory))
                }
                .font(.system(size: 9, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ink)
                .fixedSize()
                .frame(width: 25, alignment: .trailing) // steady width, so neighbors don't jump
            }
        }
        .frame(height: 22)
    }

    static func count(_ number: Int) -> String { number > 9 ? "9+" : "\(number)" }
    static func percent(_ value: Double?) -> String {
        value.map { String(format: "%.0f%%", min(100, max(0, $0))) } ?? "–"
    }

    /// `alert` is the warning color, or nil to follow the menu bar's own color.
    @MainActor
    static func image(suggestions: Int, cpu: Double?, memory: Double?, showNumbers: Bool,
                      alert: NSColor?, darkMenuBar: Bool) -> NSImage? {
        // A template image is recolored by macOS. A colored one isn't, so pick the ink ourselves.
        let ink: Color = alert != nil && darkMenuBar ? .white : .black
        let view = MenuBarIcon(suggestions: suggestions, cpu: cpu, memory: memory, showNumbers: showNumbers,
                               chip: alert.map { Color(nsColor: $0) } ?? ink, ink: ink)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = renderer.nsImage
        image?.isTemplate = alert == nil
        return image
    }

    private struct Pins: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            func line(_ a: CGPoint, _ b: CGPoint) { path.move(to: a); path.addLine(to: b) }
            for part in [0.3, 0.5, 0.7] {
                let x = rect.minX + rect.width * part, y = rect.minY + rect.height * part
                line(CGPoint(x: x, y: rect.minY), CGPoint(x: x, y: rect.minY + 2.3))
                line(CGPoint(x: x, y: rect.maxY - 2.3), CGPoint(x: x, y: rect.maxY))
                line(CGPoint(x: rect.minX, y: y), CGPoint(x: rect.minX + 2.3, y: y))
                line(CGPoint(x: rect.maxX - 2.3, y: y), CGPoint(x: rect.maxX, y: y))
            }
            return path
        }
    }
}
