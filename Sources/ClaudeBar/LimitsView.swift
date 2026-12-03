import AppKit

/// Plan limits stacked the way claude-hud shows them, weekly over 5-hour:
///
///     7d ▕██████████▏ 94%
///     5h ▕███████   ▏ 74%
///
/// Bars and numbers turn orange at 75% and red at 90%.
final class LimitsView: NSView {
    var reading: Limits.Reading? {
        didSet { if reading != oldValue { needsDisplay = true } }
    }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
    private static let size = NSSize(width: 112, height: 30)

    override var intrinsicContentSize: NSSize { Self.size }

    static func color(for percent: Double) -> NSColor {
        percent >= 90 ? .systemRed : percent >= 75 ? .systemOrange : .systemGreen
    }

    override func draw(_ dirtyRect: NSRect) {
        drawRow("7d", reading?.sevenDay, baseline: 17)
        drawRow("5h", reading?.fiveHour, baseline: 3)
    }

    private func drawRow(_ label: String, _ percent: Double?, baseline y: CGFloat) {
        let dim: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.secondaryLabelColor]
        (label as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: dim)

        // Track, then the filled share of it.
        let track = NSRect(x: 18, y: y + 3.5, width: 58, height: 5)
        NSColor(white: 1, alpha: 0.15).setFill()
        NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
        guard let percent = percent else {
            ("–" as NSString).draw(at: NSPoint(x: 82, y: y), withAttributes: dim)
            return
        }
        let color = Self.color(for: percent)
        var fill = track
        fill.size.width = track.width * CGFloat(min(max(percent, 0), 100) / 100)
        color.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()

        let text = "\(Int(percent.rounded()))%" as NSString
        text.draw(at: NSPoint(x: 82, y: y), withAttributes: [.font: Self.font, .foregroundColor: color])
    }
}
