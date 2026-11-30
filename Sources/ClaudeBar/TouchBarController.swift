import AppKit

/// What Claude is up to, across all live sessions.
enum Activity: Equatable {
    case noSession
    case ready
    case working(since: Date)
    case needsYou
    case done(at: Date, took: TimeInterval?)

    var mood: PetView.Mood {
        switch self {
        case .noSession, .ready: return .idle
        case .working: return .working
        case .needsYou: return .needsYou
        case .done: return .done
        }
    }

    func text(now: Date = Date()) -> String {
        switch self {
        case .noSession: return "no session"
        case .ready: return "ready"
        case .needsYou: return "needs you"
        case let .working(since): return "working \(Self.elapsed(now.timeIntervalSince(since)))"
        case let .done(at, took):
            let time = DateFormatter.localizedString(from: at, dateStyle: .none, timeStyle: .short)
            return "✓ done \(time)" + (took.map { " · \(Self.elapsed($0))" } ?? "")
        }
    }

    static func elapsed(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(String(format: "%02d", s / 60 % 60))m"
    }
}

/// Owns what's on the Touch Bar:
///
///   tray (always):  a Claude pet next to the Control Strip. Tap it to expand.
///
///   full bar, covering the whole Touch Bar:
///   idle:        [esc] [pet] [status] [limits] [tokens]   [skills…] [board] [⚡ skip perms]
///   permission:  [esc] [pet] [message]          [Allow Once] [Always Allow] [Reject]
///
/// Tapping the pet in the full bar collapses it back to the tray. The
/// physical Esc key disappears while a system-modal bar is up, which is why
/// we always draw our own as the leftmost item.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    enum Mode: Equatable {
        case idle
        case permission(message: String)
    }

    /// Tray pet tapped.
    var onExpand: (() -> Void)?
    /// Full-bar pet tapped.
    var onCollapse: (() -> Void)?
    /// Runs a keystroke action once a terminal is frontmost.
    var withTerminal: (@escaping () -> Void) -> Void = { $0() }

    private let config: Config
    private let usageTracker: UsageTracker
    private let trayPet = PetView(side: 26)
    private let barPet = PetView()
    private var trayItem: NSTouchBarItem?
    private var presentedBar: NSTouchBar?
    private var mode: Mode = .idle
    private var activity: Activity = .noSession
    private var usageLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var limitsLabel: NSTextField?
    private var clock: Timer?

    var isShowing: Bool { presentedBar != nil }

    init(config: Config, usageTracker: UsageTracker) {
        self.config = config
        self.usageTracker = usageTracker
        super.init()
        usageTracker.onUpdate = { [weak self] in
            self?.usageLabel?.stringValue = usageTracker.summary
        }
        trayPet.onTap = { [weak self] in self?.onExpand?() }
        barPet.onTap = { [weak self] in self?.onCollapse?() }
    }

    // MARK: - Presenting

    func installTray() {
        let item = NSCustomTouchBarItem(identifier: .trayPet)
        item.view = trayPet
        SystemModalTouchBar.addTrayItem(item)
        trayItem = item
    }

    func setActivity(_ activity: Activity) {
        self.activity = activity
        trayPet.mood = activity.mood
        barPet.mood = activity.mood
        refreshLabels()
    }

    func show(_ mode: Mode) {
        // Re-presenting an identical bar makes it flicker; skip if unchanged.
        if presentedBar != nil && mode == self.mode { return }
        self.mode = mode
        dismiss()

        let bar = NSTouchBar()
        bar.delegate = self
        switch mode {
        case .idle:
            var ids: [NSTouchBarItem.Identifier] = [.escKey, .pet, .status, .limits]
            if config.showUsage { ids.append(.usage) }
            ids += [.flexibleSpace, .skills, .board]
            if config.offerSkipPermissions { ids.append(.skipPermissions) }
            bar.defaultItemIdentifiers = ids
        case .permission:
            bar.defaultItemIdentifiers = [
                .escKey, .pet, .permissionMessage, .flexibleSpace,
                .allowOnce, .alwaysAllow, .reject,
            ]
        }

        SystemModalTouchBar.present(bar, trayIdentifier: .trayPet)
        presentedBar = bar
        // Ticks the "working 1m 05s" clock and re-reads limits while visible.
        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.refreshLabels()
        }
    }

    func dismiss() {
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

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case .escKey:
            // The one key everyone still needs. Sends a real Escape keypress.
            return button(identifier, title: "esc", action: #selector(pressEscape))

        case .pet:
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = barPet
            return item

        case .status:
            statusLabel = label(activity.text())
            refreshLabels()
            return statusLabel.map { wrap($0, identifier) }

        case .limits:
            limitsLabel = label("")
            refreshLabels()
            return limitsLabel.map { wrap($0, identifier) }

        case .usage:
            usageLabel = label(usageTracker.summary)
            usageLabel?.textColor = .tertiaryLabelColor
            return usageLabel.map { wrap($0, identifier) }

        case .skills:
            // One button per configured skill, side by side.
            let item = NSCustomTouchBarItem(identifier: identifier)
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 8
            for skill in config.skills {
                let b = NSButton(title: skill, target: self, action: #selector(runSkill(_:)))
                b.bezelColor = NSColor.darkGray
                stack.addArrangedSubview(b)
            }
            item.view = stack
            return item

        case .board:
            return button(identifier, title: "▦ board", action: #selector(openBoard))

        case .skipPermissions:
            return button(identifier, title: "⚡ skip perms", action: #selector(startSkipPermissionsSession))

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
    // the matching key in the terminal.

    @objc private func pressEscape() {
        KeySender.tap(KeySender.escape)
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

    @objc private func startSkipPermissionsSession() {
        // Typed, not auto-submitted — a deliberate speed bump so nobody
        // YOLOs into --dangerously-skip-permissions by fat finger.
        withTerminal { KeySender.type("claude --dangerously-skip-permissions") }
    }

    @objc private func allowOnce() {
        withTerminal { KeySender.type("1") }
        show(.idle)
    }

    @objc private func alwaysAllow() {
        withTerminal { KeySender.type("2") }
        show(.idle)
    }

    @objc private func reject() {
        withTerminal { KeySender.tap(KeySender.escape) }
        show(.idle)
    }
}

private extension NSTouchBarItem.Identifier {
    static let trayPet = Self("dev.claudebar.tray-pet")
    static let escKey = Self("dev.claudebar.esc")
    static let pet = Self("dev.claudebar.pet")
    static let status = Self("dev.claudebar.status")
    static let limits = Self("dev.claudebar.limits")
    static let usage = Self("dev.claudebar.usage")
    static let skills = Self("dev.claudebar.skills")
    static let board = Self("dev.claudebar.board")
    static let skipPermissions = Self("dev.claudebar.skip-permissions")
    static let permissionMessage = Self("dev.claudebar.permission.message")
    static let allowOnce = Self("dev.claudebar.permission.allow-once")
    static let alwaysAllow = Self("dev.claudebar.permission.always-allow")
    static let reject = Self("dev.claudebar.permission.reject")
}
