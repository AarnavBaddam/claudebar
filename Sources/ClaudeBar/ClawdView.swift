import AppKit
import QuartzCore

/// Clawd, the Claude Code mascot, as pixel art straight from the banner
/// `claude` prints at startup:
///
///      ▐▛███▜▌
///     ▝▜█████▛▘
///       ▘▘ ▝▝
///
/// Each block character is 2x2 quadrant pixels, and a terminal cell is
/// twice as tall as it is wide, so each pixel here is 1 wide by 2 tall.
/// He blinks while idle, walks while Claude works, jiggles when Claude
/// needs you and hops when it's done. A count of live sessions sits next
/// to him; tap him to see them.
final class ClawdView: NSView {
    var onTap: (() -> Void)?

    var mood: PetView.Mood = .idle {
        didSet { if mood != oldValue { applyMood() } }
    }

    var count: Int = 0 {
        didSet { countLayer.string = "\(count)" }
    }

    /// Rows top to bottom; "e" marks an eye (a hole the eyelids cover when he
    /// blinks), "a"/"b" the two leg pairs that alternate when he walks.
    private static let grid = [
        "...############...",
        "...##e######e##...",
        ".################.",
        "...############...",
        "....a.b....a.b....",
    ]
    private static let px: CGFloat = 2.5 // pixel width; height is 2x

    private let body = CALayer()
    private let eyelids = CALayer()
    private let legsA = CALayer()
    private let legsB = CALayer()
    private let countLayer = CATextLayer()

    private static var spriteSize: CGSize {
        CGSize(width: CGFloat(grid[0].count) * px, height: CGFloat(grid.count) * px * 2)
    }

    init() {
        let sprite = Self.spriteSize
        super.init(frame: NSRect(x: 0, y: 0, width: sprite.width + 18, height: 30))
        wantsLayer = true

        let y0 = (30 - sprite.height) / 2
        body.frame = CGRect(x: 0, y: y0, width: sprite.width, height: sprite.height)
        for layer in [eyelids, legsA, legsB] {
            layer.frame = body.bounds
            body.addSublayer(layer)
        }
        eyelids.opacity = 0
        // One filled path per part: separate pixel layers leave hairline seams.
        var paths: [Character: CGMutablePath] = [:]
        for (row, line) in Self.grid.enumerated() {
            for (col, ch) in line.enumerated() where ch != "." {
                let path = paths[ch] ?? CGMutablePath()
                paths[ch] = path
                path.addRect(
                    CGRect(x: CGFloat(col) * Self.px, y: CGFloat(Self.grid.count - 1 - row) * Self.px * 2,
                           width: Self.px, height: Self.px * 2))
            }
        }
        for (ch, path) in paths {
            let shape = CAShapeLayer()
            shape.path = path
            shape.fillColor = ClaudeLogo.coral.cgColor
            switch ch {
            case "e": eyelids.addSublayer(shape)
            case "a": legsA.addSublayer(shape)
            case "b": legsB.addSublayer(shape)
            default: body.insertSublayer(shape, at: 0)
            }
        }
        layer?.addSublayer(body)

        countLayer.frame = CGRect(x: sprite.width + 4, y: 6, width: 14, height: 18)
        countLayer.fontSize = 14
        countLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        countLayer.foregroundColor = NSColor.white.cgColor
        countLayer.contentsScale = 2
        countLayer.string = "0"
        layer?.addSublayer(countLayer)

        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)
        applyMood()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.spriteSize.width + 18, height: 30)
    }

    @objc private func tapped() {
        onTap?()
    }

    private func applyMood() {
        for layer in [body, eyelids, legsA, legsB] { layer.removeAllAnimations() }

        // He always blinks, every few seconds.
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [0, 0, 1, 0]
        blink.keyTimes = [0, 0.9, 0.93, 0.97]
        blink.calculationMode = .discrete
        blink.duration = 3.7
        blink.repeatCount = .infinity
        eyelids.add(blink, forKey: "blink")

        switch mood {
        case .idle:
            break
        case .working:
            // Alternate leg pairs, with a little bob in step.
            for (legs, phase) in [(legsA, [Float(1), 0]), (legsB, [Float(0), 1])] {
                let step = CAKeyframeAnimation(keyPath: "opacity")
                step.values = phase
                step.calculationMode = .discrete
                step.duration = 0.4
                step.repeatCount = .infinity
                legs.add(step, forKey: "walk")
            }
            body.add(Self.keyframes("transform.translation.y", [0, 1, 0], duration: 0.2), forKey: "mood")
        case .needsYou:
            body.add(Self.keyframes("transform.translation.x", [0, -2, 2, 0], duration: 0.25), forKey: "mood")
        case .done:
            let hop = Self.keyframes("transform.translation.y", [0, 4, 0, 2, 0], duration: 0.7)
            hop.repeatCount = 3
            body.add(hop, forKey: "mood")
        }
    }

    private static func keyframes(_ keyPath: String, _ values: [CGFloat], duration: Double) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: keyPath)
        a.values = values
        a.duration = duration
        a.repeatCount = .infinity
        return a
    }
}
