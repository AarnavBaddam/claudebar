import AppKit
import QuartzCore

/// The Claude pet: the Claude spark living on the Touch Bar, with a mood.
///
///   idle      breathes slowly
///   working   spins, like Claude Code's own spinner
///   needsYou  wiggles, amber badge: Claude is waiting on a permission prompt
///   done      hops a few times, green badge: Claude finished its turn
///
/// Animations are Core Animation, so they run in the render server and
/// cost no redraws, which matters for a view that is on screen all day.
final class PetView: NSView {
    enum Mood: Equatable { case idle, working, needsYou, done }

    var onTap: (() -> Void)?

    var mood: Mood = .idle {
        didSet { if mood != oldValue { applyMood() } }
    }

    private let side: CGFloat
    private let logo = CALayer()
    private let badge = CALayer()

    init(side: CGFloat = 30) {
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side * 0.8 + 4, height: 30))
        wantsLayer = true
        logo.contents = ClaudeLogo.cgImage(points: side)
        logo.contentsScale = 2
        logo.contentsGravity = .resizeAspect
        badge.cornerRadius = 3.5
        badge.isHidden = true
        layer?.addSublayer(logo)
        layer?.addSublayer(badge)

        let tap = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        tap.allowedTouchTypes = .direct // Touch Bar touches, not the trackpad
        addGestureRecognizer(tap)
        applyMood()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: side * 0.8 + 4, height: 30) // the logo plus a hair of room for the badge
    }

    override func layout() {
        super.layout()
        let s = min(side, bounds.height) * 0.8
        CATransaction.begin()
        CATransaction.setDisableActions(true) // no implicit slide on first layout
        defer { CATransaction.commit() }
        logo.frame = CGRect(x: (bounds.width - s) / 2, y: (bounds.height - s) / 2, width: s, height: s)
        badge.frame = CGRect(x: bounds.maxX - 8, y: 2, width: 7, height: 7)
    }

    @objc private func tapped() {
        onTap?()
    }

    private func applyMood() {
        logo.removeAllAnimations()
        switch mood {
        case .idle:
            badge.isHidden = true
            logo.add(Self.loop("transform.scale", from: 0.88, to: 1.0, duration: 1.8), forKey: "mood")
        case .working:
            badge.isHidden = true
            let spin = Self.loop("transform.rotation.z", from: 0, to: -2 * Double.pi, duration: 2.4)
            spin.autoreverses = false
            spin.timingFunction = CAMediaTimingFunction(name: .linear)
            logo.add(spin, forKey: "mood")
        case .needsYou:
            showBadge(.systemOrange)
            logo.add(Self.loop("transform.rotation.z", from: -0.25, to: 0.25, duration: 0.18), forKey: "mood")
        case .done:
            showBadge(.systemGreen)
            let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hop.values = [0, 5, 0, 3, 0]
            hop.duration = 0.7
            hop.repeatCount = 3
            logo.add(hop, forKey: "mood")
        }
    }

    private func showBadge(_ color: NSColor) {
        badge.backgroundColor = color.cgColor
        badge.isHidden = false
    }

    private static func loop(_ keyPath: String, from: Double, to: Double, duration: Double) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: keyPath)
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return a
    }
}
