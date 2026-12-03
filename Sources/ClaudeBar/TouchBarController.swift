import AppKit

/// Owns what's on the Touch Bar:
///
///   tray (always):  a Claude pet next to the Control Strip. Tap it to expand.
///
///   full bar, covering the whole Touch Bar:
///   idle:        [pet] [status] [limits] [3 Clawd roaming…] [‹swipe› skills… board reset night ⚡ skip]
///   permission:  [pet] [message…]            [Allow Once] [Always Allow] [Reject]
///   reset:       [pet] [Use a limit reset?]  [Use Reset] [Cancel]
///   sessions:    [pet] [3 Clawd] [‹swipe› ✳ proj-a · editing x · 1m] [✓ proj-b · done 9:41] …
///
/// Each layout is one Touch Bar item holding our own row (see fullBar).
///
/// Tapping the pet in the full bar collapses it back to the tray; tapping
/// Clawd opens and closes the sessions list. Button rows scroll with a swipe. MacBooks with a Touch Bar
/// from 2020 on have a physical Esc key, so the bar draws none.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    enum Mode: Equatable {
        case idle
        case permission(message: String)
        case sessions
        case confirmReset
    }

    /// Tray pet tapped.
    var onExpand: (() -> Void)?
    /// Full-bar pet tapped.
    var onCollapse: (() -> Void)?
    /// A session in the list was tapped.
    var onJump: ((String) -> Void)?
    /// Allow / Always Allow / Reject was tapped.
    var onAnswered: (() -> Void)?
    /// Runs a keystroke action once a terminal is frontmost.
    var withTerminal: (@escaping () -> Void) -> Void = { $0() }

    private let config: Config
    private let usageTracker: UsageTracker
    private let trayPet = PetView(side: 26)
    private let barPet = PetView()
    private let clawd = ClawdView()
    private var trayItem: NSTouchBarItem?
    private var presentedBar: NSTouchBar?
    private var mode: Mode = .idle
    /// You opened the sessions list; hook events don't kick you out of it.
    private var browsingSessions = false
    /// You tapped ↺ reset; the bar holds the confirm step until you answer.
    private var confirmingReset = false
    private var activity: Activity = .noSession
    private var sessions: [Session] = []
    private var usageLabel: NSTextField?
    private var statusLabel: NSTextField?
    private let limitsView = LimitsView()
    private var sessionStack: NSStackView?
    private var clock: Timer?

    init(config: Config, usageTracker: UsageTracker) {
        self.config = config
        self.usageTracker = usageTracker
        super.init()
        usageTracker.onUpdate = { [weak self] in
            self?.usageLabel?.stringValue = usageTracker.summary
        }
        trayPet.onTap = { [weak self] in self?.onExpand?() }
        barPet.onTap = { [weak self] in self?.onCollapse?() }
        clawd.onTap = { [weak self] in
            guard let self = self else { return }
            self.confirmingReset = false
            self.browsingSessions = self.mode != .sessions
            self.show(self.browsingSessions ? .sessions : .idle)
        }
    }

    // MARK: - Presenting

    func installTray() {
        let item = NSCustomTouchBarItem(identifier: .trayPet)
        item.view = trayPet
        SystemModalTouchBar.addTrayItem(item)
        trayItem = item
    }

    func update(activity: Activity, sessions: [Session]) {
        self.activity = activity
        self.sessions = sessions
        trayPet.mood = activity.mood
        barPet.mood = activity.mood
        clawd.mood = activity.mood
        clawd.count = sessions.count
        refreshLabels()
        rebuildSessionButtons()
    }

    func show(_ requested: Mode) {
        let mode = requested != .idle ? requested
            : confirmingReset ? .confirmReset : browsingSessions ? .sessions : .idle
        // Re-presenting an identical bar makes it flicker; skip if unchanged.
        if presentedBar != nil && mode == self.mode { return }
        self.mode = mode
        dismissBar()

        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [.main]
        clawd.roams = mode == .idle

        SystemModalTouchBar.present(bar, trayIdentifier: .trayPet)
        presentedBar = bar
        // Ticks the "working 1m 05s" clock and re-reads limits while visible.
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.refreshLabels()
            self?.refreshSessionTitles()
        }
    }

    func dismiss() {
        browsingSessions = false
        confirmingReset = false
        dismissBar()
    }

    private func dismissBar() {
        clawd.roams = false
        clock?.invalidate()
        clock = nil
        if let bar = presentedBar {
            SystemModalTouchBar.dismiss(bar)
            SystemModalTouchBar.showTrayItem(.trayPet)
            presentedBar = nil
        }
    }

    private func refreshLabels() {
        if let status = statusLabel {
            let color: NSColor
            switch activity {
            case .done: color = .systemGreen
            case .needsYou: color = .systemOrange
            case .working: color = ClaudeLogo.coral
            case .noSession, .ready: color = .secondaryLabelColor
            }
            let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
            let (top, bottom) = activity.lines()
            let tight = NSMutableParagraphStyle()
            tight.maximumLineHeight = 13
            let text = NSMutableAttributedString(string: top, attributes: [.font: font, .foregroundColor: color])
            if let bottom = bottom {
                text.append(NSAttributedString(string: "\n" + bottom,
                                               attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
            }
            text.addAttribute(.paragraphStyle, value: tight, range: NSRange(location: 0, length: text.length))
            status.attributedStringValue = text
        }
        limitsView.reading = Limits.read(path: config.limitsFile)
    }

    private func rebuildSessionButtons() {
        guard let stack = sessionStack else { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if sessions.isEmpty {
            stack.addArrangedSubview(label("no Claude sessions"))
        }
        for (index, session) in sessions.enumerated() {
            let b = NSButton(title: session.summary(), target: self, action: #selector(jump(_:)))
            b.tag = index
            switch session.activity {
            case .working: b.bezelColor = ClaudeLogo.coral.withAlphaComponent(0.55)
            case .needsYou: b.bezelColor = NSColor.systemOrange.withAlphaComponent(0.6)
            case .done: b.bezelColor = NSColor.systemGreen.withAlphaComponent(0.45)
            case .ready, .noSession: b.bezelColor = ClaudeLogo.coral.withAlphaComponent(0.55)
            }
            stack.addArrangedSubview(b)
        }
    }

    /// Ticks each working session's clock without rebuilding the buttons.
    private func refreshSessionTitles() {
        guard let stack = sessionStack else { return }
        for case let b as NSButton in stack.arrangedSubviews where sessions.indices.contains(b.tag) {
            b.title = sessions[b.tag].summary()
        }
    }

    /// A horizontal row of buttons you can swipe through. The row sizes
    /// itself with Auto Layout once it's on the bar: Touch Bar buttons are
    /// wider than the same buttons measured off-screen.
    private func scrollingRow(_ stack: NSStackView, maxWidth: CGFloat?) -> NSScrollView {
        let scroll = FadingScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .allowed
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        let clip = scroll.contentView
        var constraints = [
            stack.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            stack.topAnchor.constraint(equalTo: clip.topAnchor),
            stack.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
            // Never wider than the buttons themselves.
            scroll.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
        ]
        if let maxWidth = maxWidth {
            // Show what fits; swipe for the rest.
            constraints.append(scroll.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth))
            let preferred = scroll.widthAnchor.constraint(equalToConstant: maxWidth)
            preferred.priority = .defaultHigh
            constraints.append(preferred)
        } else {
            scroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        NSLayoutConstraint.activate(constraints)
        return scroll
    }

    private func row() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        return stack
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == .main else { return nil }
        return wrap(fullBar(for: mode), identifier)
    }

    /// The whole bar is one item holding our own row, so every width and
    /// gap is ours: fixed, even, and nothing shifts as text changes.
    private func fullBar(for mode: Mode) -> NSView {
        statusLabel = nil
        usageLabel = nil
        sessionStack = nil
        var views: [NSView] = [barPet]

        switch mode {
        case .idle:
            let status = fixed(label(""), width: 54)
            status.maximumNumberOfLines = 2
            // Two lines must stay inside the 30pt bar, or the bar drops the item.
            status.heightAnchor.constraint(equalToConstant: 28).isActive = true
            statusLabel = status
            views.append(status)
            views.append(limitsView)
            if config.showUsage {
                let usage = fixed(label(usageTracker.summary), width: 96)
                usage.textColor = .tertiaryLabelColor
                usageLabel = usage
                views.append(usage)
            }
            views.append(clawd) // takes the space left over, and roams it
            views.append(scrollingRow(actionButtons(), maxWidth: 420))
            refreshLabels()

        case let .permission(message):
            let field = label(message)
            field.lineBreakMode = .byTruncatingTail
            field.textColor = .labelColor
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            views.append(field)
            views.append(NSButton(title: "Allow Once", target: self, action: #selector(allowOnce)))
            views.append(NSButton(title: "Always Allow", target: self, action: #selector(alwaysAllow)))
            let reject = NSButton(title: "Reject", target: self, action: #selector(reject))
            reject.bezelColor = NSColor(srgbRed: 0.45, green: 0.15, blue: 0.12, alpha: 1)
            views.append(reject)

        case .confirmReset:
            let field = label("Use a limit reset?")
            field.textColor = .labelColor
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            views.append(field)
            let use = NSButton(title: "Use Reset", target: self, action: #selector(confirmLimitReset))
            use.bezelColor = ClaudeLogo.coral.withAlphaComponent(0.7)
            views.append(use)
            views.append(NSButton(title: "Cancel", target: self, action: #selector(cancelLimitReset)))

        case .sessions:
            views.append(clawd)
            let stack = row()
            sessionStack = stack
            rebuildSessionButtons()
            views.append(scrollingRow(stack, maxWidth: nil))
        }

        let bar = NSStackView(views: views)
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.distribution = .fill
        // Tight left cluster (logo, status, limits, Clawd); a wider gap
        // before the buttons.
        bar.spacing = 6
        // Only when Clawd is in this bar: AppKit throws for a view the stack doesn't hold.
        if views.contains(where: { $0 === clawd }) {
            bar.setCustomSpacing(12, after: clawd)
        }
        bar.detachesHiddenViews = false
        // Exactly one view soaks up spare space; everything else keeps its width.
        let flexible: NSView? = mode == .sessions ? views.last : mode == .idle ? clawd : views.dropFirst().first
        for view in views where view !== flexible {
            view.setContentHuggingPriority(.required, for: .horizontal)
        }
        flexible?.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // shortcut: the system centers this item in a ~954pt region on the
        // 2008px Touch Bar; 936 starts it near the left edge. Measure again
        // if a model ever differs.
        bar.widthAnchor.constraint(equalToConstant: Self.barWidth).isActive = true
        bar.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return bar
    }

    private static let barWidth: CGFloat = 936

    private func fixed(_ field: NSTextField, width: CGFloat) -> NSTextField {
        field.lineBreakMode = .byTruncatingTail
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    /// Skills, then the fixed buttons, in one swipeable row.
    private func actionButtons() -> NSStackView {
        let stack = row()
        for skill in config.skills {
            let b = NSButton(title: skill, target: self, action: #selector(runSkill(_:)))
            b.bezelColor = NSColor.darkGray
            stack.addArrangedSubview(b)
        }
        stack.addArrangedSubview(NSButton(title: "▦ board", target: self, action: #selector(openBoard)))
        stack.addArrangedSubview(NSButton(title: "↺ reset", target: self, action: #selector(useLimitReset)))
        let night = NSButton(title: "☾ night", target: self, action: #selector(startNightProtocol))
        night.bezelColor = NSColor(srgbRed: 0.18, green: 0.2, blue: 0.42, alpha: 1)
        stack.addArrangedSubview(night)
        if config.offerSkipPermissions {
            stack.addArrangedSubview(NSButton(title: "⚡ skip", target: self,
                                              action: #selector(startSkipPermissionsSession)))
        }
        return stack
    }

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.textColor = .secondaryLabelColor
        return field
    }

    private func wrap(_ view: NSView, _ identifier: NSTouchBarItem.Identifier) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = view
        return item
    }

    // MARK: - Button actions
    // Claude Code's prompts are keyboard-driven, so each button just presses
    // the matching keys in the terminal.

    @objc private func jump(_ sender: NSButton) {
        guard sessions.indices.contains(sender.tag) else { return }
        browsingSessions = false
        onJump?(sessions[sender.tag].id)
        show(.idle)
    }

    @objc private func runSkill(_ sender: NSButton) {
        let skill = sender.title
        withTerminal { KeySender.type(skill, pressReturn: true) }
    }

    @objc private func openBoard() {
        // Rebuilds and opens the ponytail band task board (see hooks/claudebar-board.sh).
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/bin/bash")
        script.arguments = [Config.directory.appendingPathComponent("claudebar-board.sh").path]
        try? script.run()
    }

    /// ↺ reset only asks; nothing is typed until you tap Use Reset.
    @objc private func useLimitReset() {
        confirmingReset = true
        browsingSessions = false
        show(.idle)
    }

    @objc private func confirmLimitReset() {
        confirmingReset = false
        show(.idle)
        // Claude Code asks "Use a reset?" too, so it's confirmed twice.
        withTerminal { KeySender.type("/limit-reset", pressReturn: true) }
    }

    @objc private func cancelLimitReset() {
        confirmingReset = false
        show(.idle)
    }

    @objc private func startNightProtocol() {
        let prompt = config.nightPrompt
        NSLog("ClaudeBar: night button tapped")
        withTerminal { KeySender.type(prompt, pressReturn: true) }
    }

    @objc private func startSkipPermissionsSession() {
        // Typed, not auto-submitted — a deliberate speed bump so nobody
        // YOLOs into --dangerously-skip-permissions by fat finger.
        withTerminal { KeySender.type("claude --dangerously-skip-permissions") }
    }

    @objc private func allowOnce() {
        withTerminal { KeySender.type("1") }
        onAnswered?()
    }

    @objc private func alwaysAllow() {
        withTerminal { KeySender.type("2") }
        onAnswered?()
    }

    @objc private func reject() {
        withTerminal { KeySender.tap(KeySender.escape) }
        onAnswered?()
    }
}

private extension NSTouchBarItem.Identifier {
    static let trayPet = Self("dev.claudebar.tray-pet")
    static let main = Self("dev.claudebar.main")
}
