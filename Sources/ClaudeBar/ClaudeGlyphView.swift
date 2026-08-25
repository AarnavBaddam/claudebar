import AppKit

/// The easter egg, grown into a status light: a tiny Claude starburst
/// that breathes while Claude is working and sits dim and still while
/// idle. Drawn by hand so we don't need any image assets.
final class ClaudeGlyphView: NSView {
    /// Anthropic's signature coral.
    private let coral = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    private var phase: CGFloat = 0
    private var timer: Timer?

    /// Working: animated. Idle: drawn once, dimmed — and the animation
    /// timer stops burning battery.
    var isWorking = false {
        didSet {
            guard isWorking != oldValue else { return }
            if isWorking {
                startTimer()
            } else {
                timer?.invalidate()
                timer = nil
            }
            needsDisplay = true
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    private func startTimer() {
        // ~12fps is plenty for a gentle pulse and easy on the battery.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.phase += 0.08
            self.needsDisplay = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 30, height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        // Breathe between 80% and 100% size while working; full size still.
        let breathe = isWorking ? 0.9 + 0.1 * sin(phase) : 1.0
        let rayLength = min(bounds.width, bounds.height) * 0.42 * breathe

        let path = NSBezierPath()
        path.lineWidth = 2
        path.lineCapStyle = .round

        // Claude's starburst: rays fanning out from the center.
        let rayCount = 9
        for i in 0..<rayCount {
            let angle = (CGFloat(i) / CGFloat(rayCount)) * 2 * .pi + phase * 0.15
            path.move(to: CGPoint(x: center.x + cos(angle) * rayLength * 0.35,
                                  y: center.y + sin(angle) * rayLength * 0.35))
            path.line(to: CGPoint(x: center.x + cos(angle) * rayLength,
                                  y: center.y + sin(angle) * rayLength))
        }

        (isWorking ? coral : coral.withAlphaComponent(0.55)).setStroke()
        path.stroke()
    }

    deinit {
        timer?.invalidate()
    }
}
