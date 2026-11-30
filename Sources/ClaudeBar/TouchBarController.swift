import AppKit

/// Owns what's on the Touch Bar:
///
///   tray (always):  a Claude pet next to the Control Strip. Tap it to expand.
///
///   full bar, covering the whole Touch Bar:
///   idle:        [pet] [status] [limits] [3 Clawd roaming…] [‹swipe› skills… board reset night ⚡ skip]
///   permission:  [pet] [message]             [Allow Once] [Always Allow] [Reject]
///   sessions:    [pet] [3 Clawd] [‹swipe› ✳ proj-a · editing x · 1m] [✓ proj-b · done 9:41] …
///
/// Tapping the pet in the full bar collapses it back to the tray; tapping
/// Clawd opens and closes the sessions list. Button rows scroll with a swipe. MacBooks with a Touch Bar
/// from 2020 on have a physical Esc key, so the bar draws none.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    enum Mode: Equatable {
        case idle
        case permission(message: String)
        case sessions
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
    private var activity: Activity = .noSession
    private var sessions: [Session] = []
    private var usageLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var limitsLabel: NSTextField?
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
        let mode = requested == .idle && browsingSessions ? .sessions : requested
        // Re-presenting an identical bar makes it flicker; skip if unchanged.
        if presentedBar != nil && mode == self.mode { return }
        self.mode = mode
        dismissBar()

        let bar = NSTouchBar()
        bar.delegate = self
        switch mode {
        case .idle:
            var ids: [NSTouchBarItem.Identifier] = [.pet, .status, .limits]
            if config.showUsage { ids.append(.usage) }
            // Clawd takes whatever space is left and roams it.
            bar.defaultItemIdentifiers = ids + [.clawd, .actions]
        case .permission:
            bar.defaultItemIdentifiers = [.pet, .permissionMessage, .flexibleSpace,
                                          .allowOnce, .alwaysAllow, .reject]
        case .sessions:
            bar.defaultItemIdentifiers = [.pet, .clawd, .sessionList]
        }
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
            status.stringValue = activity.text()
            switch activity {
            case .done: status.textColor = .systemGreen
            case .needsYou: status.textColor = .systemOrange
            case .working: status.textColor = ClaudeLogo.coral
            case .noSession, .ready: status.textColor = .secondaryLabelColor
            }
        }
        if let limits = limitsLabel {
            let reading = Limits.read(path: config.limitsFile)
            limits.stringValue = reading?.text ?? "limits –"
            let worst = reading?.worst ?? 0
            limits.textColor = worst >= 90 ? .systemRed : worst >= 75 ? .systemOrange : .secondaryLabelColor
        }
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
            case .ready, .noSession: break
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
        let scroll = NSScrollView()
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
        switch identifier {
        case .pet:
            return wrap(barPet, identifier)

        case .clawd:
            return wrap(clawd, identifier)

        case .status:
            let field = label(activity.text())
            field.lineBreakMode = .byTruncatingTail
            // Fixed width, so Clawd's patch doesn't twitch as the clock ticks.
            field.widthAnchor.constraint(equalToConstant: 175).isActive = true
            statusLabel = field
            refreshLabels()
            return wrap(field, identifier)

        case .limits:
            limitsLabel = label("")
            refreshLabels()
            return limitsLabel.map { wrap($0, identifier) }

        case .usage:
            usageLabel = label(usageTracker.summary)
            usageLabel?.textColor = .tertiaryLabelColor
            return usageLabel.map { wrap($0, identifier) }

        case .sessionList:
            let stack = row()
            sessionStack = stack
            rebuildSessionButtons()
            return wrap(scrollingRow(stack, maxWidth: nil), identifier)

        case .actions:
            // Skills, then the fixed buttons, in one swipeable row.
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
            return wrap(scrollingRow(stack, maxWidth: 420), identifier)

        case .permissionMessage:
            guard case let .permission(message) = mode else { return nil }
            let field = label(message)
            field.lineBreakMode = .byTruncatingTail
            field.textColor = .labelColor
            return wrap(field, identifier)

        case .allowOnce:
            return button(identifier, title: "Allow Once", action: #selector(allowOnce))

        case .alwaysAllow:
            return button(identifier, title: "Always Allow", action: #selector(alwaysAllow))

        case .reject:
            let item = button(identifier, title: "Reject", action: #selector(reject))
            (item.view as? NSButton)?.bezelColor = NSColor(srgbRed: 0.45, green: 0.15, blue: 0.12, alpha: 1)
            return item

        default:
            return nil
        }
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

    private func button(_ identifier: NSTouchBarItem.Identifier,
                        title: String, action: Selector) -> NSCustomTouchBarItem {
        wrap(NSButton(title: title, target: self, action: action), identifier)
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

    @objc private func useLimitReset() {
        // Claude Code asks "Use a reset?" itself, so nothing is spent until
        // you confirm in the terminal.
        withTerminal { KeySender.type("/limit-reset", pressReturn: true) }
    }

    @objc private func startNightProtocol() {
        let prompt = config.nightPrompt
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
    static let pet = Self("dev.claudebar.pet")
    static let clawd = Self("dev.claudebar.clawd")
    static let status = Self("dev.claudebar.status")
    static let limits = Self("dev.claudebar.limits")
    static let usage = Self("dev.claudebar.usage")
    static let sessionList = Self("dev.claudebar.sessions")
    static let actions = Self("dev.claudebar.actions")
    static let permissionMessage = Self("dev.claudebar.permission.message")
    static let allowOnce = Self("dev.claudebar.permission.allow-once")
    static let alwaysAllow = Self("dev.claudebar.permission.always-allow")
    static let reject = Self("dev.claudebar.permission.reject")
}
