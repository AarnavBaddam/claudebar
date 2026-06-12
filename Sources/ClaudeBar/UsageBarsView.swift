import AppKit

/// Two skinny progress bars for the Touch Bar — top is the rolling 5-hour
/// window, bottom is the week. Mirrors the bars Claude Code shows in /usage.
final class UsageBarsView: NSView {
    private var fiveHour: Double = 0
    private var weekly: Double = 0

    func setFractions(fiveHour: Double, weekly: Double) {
        self.fiveHour = fiveHour
        self.weekly = weekly
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 116, height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBar(label: "5h", fraction: fiveHour, y: bounds.midY + 3)
        drawBar(label: "7d", fraction: weekly, y: bounds.midY - 11)
    }

    private func drawBar(label: String, fraction: Double, y: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        (label as NSString).draw(at: NSPoint(x: 0, y: y - 1), withAttributes: attributes)

        let track = NSRect(x: 18, y: y, width: bounds.width - 20, height: 7)
        NSColor(white: 1, alpha: 0.15).setFill()
        NSBezierPath(roundedRect: track, xRadius: 3.5, yRadius: 3.5).fill()

        guard fraction > 0 else { return }
        var fill = track
        fill.size.width = max(7, track.width * CGFloat(min(1, fraction)))
        barColor(for: fraction).setFill()
        NSBezierPath(roundedRect: fill, xRadius: 3.5, yRadius: 3.5).fill()
    }

    /// Coral while you're fine, amber when it's getting warm, red when
    /// you're about to hit the wall.
    private func barColor(for fraction: Double) -> NSColor {
        switch fraction {
        case ..<0.7: return NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        case ..<0.9: return .systemOrange
        default: return .systemRed
        }
    }
}
