import AppKit

/// Two skinny progress bars for the Touch Bar — top is the current 5-hour
/// block (with time until it resets), bottom is the week. Mirrors the bars
/// Claude Code shows in /usage.
final class UsageBarsView: NSView {
    private var fiveHour: Double = 0
    private var weekly: Double = 0
    private var fiveHourRemaining: TimeInterval?

    func update(fiveHour: Double, fiveHourRemaining: TimeInterval?, weekly: Double) {
        self.fiveHour = fiveHour
        self.fiveHourRemaining = fiveHourRemaining
        self.weekly = weekly
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 158, height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        // 5h row: when idle there's no block, so nothing to count down.
        let resetText: String
        if let remaining = fiveHourRemaining {
            let hours = Int(remaining) / 3600
            let minutes = (Int(remaining) % 3600) / 60
            resetText = hours > 0 ? "\(hours)h\(String(format: "%02d", minutes))m" : "\(minutes)m"
        } else {
            resetText = "idle"
        }
        drawBar(label: "5h", fraction: fiveHourRemaining == nil ? 0 : fiveHour,
                trailing: resetText, y: bounds.midY + 3)
        drawBar(label: "7d", fraction: weekly,
                trailing: "\(Int((weekly * 100).rounded()))%", y: bounds.midY - 11)
    }

    private func drawBar(label: String, fraction: Double, trailing: String, y: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        (label as NSString).draw(at: NSPoint(x: 0, y: y - 1), withAttributes: attributes)

        let track = NSRect(x: 18, y: y, width: bounds.width - 64, height: 7)
        NSColor(white: 1, alpha: 0.15).setFill()
        NSBezierPath(roundedRect: track, xRadius: 3.5, yRadius: 3.5).fill()

        if fraction > 0 {
            var fill = track
            fill.size.width = max(7, track.width * CGFloat(min(1, fraction)))
            barColor(for: fraction).setFill()
            NSBezierPath(roundedRect: fill, xRadius: 3.5, yRadius: 3.5).fill()
        }

        (trailing as NSString).draw(at: NSPoint(x: track.maxX + 4, y: y - 1),
                                    withAttributes: attributes)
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
