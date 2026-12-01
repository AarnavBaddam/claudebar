import AppKit

/// A swipeable row whose clipped ends fade out instead of cutting a button
/// in half. Each end fades only while there's more to swipe to that way.
final class FadingScrollView: NSScrollView {
    private let fade: CGFloat = 28
    private let gradient = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Called on every scroll and whenever the row's width changes.
    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        updateFade()
    }

    override func layout() {
        super.layout()
        updateFade()
    }

    private func updateFade() {
        let width = bounds.width
        guard width > 0, let layer = layer else { return }
        let x = contentView.bounds.minX
        let content = documentView?.frame.width ?? 0
        let left = x > 1 ? min(fade, width / 2) : 0
        let right = x + width < content - 1 ? min(fade, width / 2) : 0
        let clear = NSColor.clear.cgColor, solid = NSColor.black.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        gradient.colors = [left > 0 ? clear : solid, solid, solid, right > 0 ? clear : solid]
        gradient.locations = [0, left / width, 1 - right / width, 1].map { NSNumber(value: Double($0)) }
        if layer.mask !== gradient { layer.mask = gradient }
        CATransaction.commit()
    }
}
