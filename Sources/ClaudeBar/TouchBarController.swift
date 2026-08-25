import AppKit

/// Owns what's on the Touch Bar. Three layouts:
///
///   idle:        [esc] [✳] [usage] [bars]     [+prompts…] [/skills…] [⚡] [🎤]
///   permission:  [esc] [✳] [project: message]  [Allow Once] [Always Allow] [Reject]
///   question:    [esc] [✳] [project: question?]  [1 …] [2 …] [3 …] [4 …] [⏎]
///
/// Presented system-modally via SystemModalTouchBar (see that file for the
/// fine print). The physical Esc key disappears while a system-modal bar is
/// up, which is why we always draw our own as the leftmost item. The 🎤
/// lives at the far right — right where Siri used to be.
///
/// Prompts carry the asking session's tty, so answers are routed to that
/// pane (via KeyRouter) even when several Claude sessions share a window.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    /// Everything we know about who is asking, so the answer can find
    /// its way home and the label can say which project wants attention.
    struct Prompt: Equatable {
        let sessionId: String
        let message: String
        let tty: String?
        let project: String?
    }

    enum Mode: Equatable {
        case idle
        case permission(Prompt)
        case question(PlanQuestion, Prompt)
    }

    /// Anthropic's signature coral, and the two bezel shades. `systemBezel`
    /// matches the native Touch Bar button color — NSColor.darkGray renders
    /// visibly lighter and is the quickest way to look like a hobby app.
    private static let coral = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    private static let coralBezel = NSColor(srgbRed: 0.29, green: 0.17, blue: 0.13, alpha: 1)
    private static let systemBezel = NSColor(white: 0.216, alpha: 1)

    private let config: Config
    private let usageTracker: UsageTracker
    private let voiceInput = VoiceInput()
    private var presentedBar: NSTouchBar?
    private var mode: Mode = .idle
    private var usageLabel: NSTextField?
    private var usageBarsView: UsageBarsView?
    private var lastBarsSnapshot: UsageHistory.Snapshot?
    private var micButton: NSButton?
    private weak var glyphView: ClaudeGlyphView?
    private var isWorking = false

    /// Called after the user answers a prompt, so the owner can advance
    /// to the next queued one.
    var onPromptHandled: ((String) -> Void)?

    /// Called when the user interrupts from the bar (Reject, or esc).
    /// Claude Code's Stop hook doesn't fire for interrupts, so this is the
    /// only signal that a turn just ended. nil means "whoever is in front".
    var onInterrupt: ((String?) -> Void)?

    /// Which options the user has tapped for the current question. Our
    /// best-effort mirror of the terminal UI — we can't read it back.
    private var selectedOptions: Set<Int> = []
    private var optionButtons: [NSButton] = []

    init(config: Config, usageTracker: UsageTracker) {
        self.config = config
        self.usageTracker = usageTracker
        super.init()
        usageTracker.onUpdate = { [weak self] in
            self?.usageLabel?.stringValue = usageTracker.summary
        }
        voiceInput.onStateChange = { [weak self] listening in
            self?.micButton?.image = Self.micImage(listening: listening)
            self?.micButton?.bezelColor = listening ? Self.coral : nil
        }
    }

    /// The glyph doubles as a status light: breathing while any session
    /// is working, dim and still otherwise.
    func setWorking(_ working: Bool) {
        isWorking = working
        glyphView?.isWorking = working
    }

    func updateUsageBars(_ snapshot: UsageHistory.Snapshot) {
        lastBarsSnapshot = snapshot
        usageBarsView?.update(fiveHour: snapshot.fiveHourFraction,
                              fiveHourRemaining: snapshot.fiveHourRemaining,
                              weekly: snapshot.weeklyFraction)
    }

    // MARK: - Presenting

    func show(_ mode: Mode) {
        // Re-presenting an identical bar makes it flicker; skip if unchanged.
        if presentedBar != nil && mode == self.mode { return }
        self.mode = mode
        // A prompt arriving mid-dictation rebuilds the bar without the ⏹
        // button — cancel rather than leave a hot mic with no way to stop.
        // Also covers a tap still waiting on the authorization callback.
        if mode != .idle {
            voiceInput.cancel()
        }
        dismiss()

        let bar = NSTouchBar()
        bar.delegate = self
        switch mode {
        case .idle:
            var ids: [NSTouchBarItem.Identifier] = [.escKey, .claudeGlyph]
            if config.showUsage { ids.append(.usage) }
            if config.showUsageBars { ids.append(.usageBars) }
            ids.append(.flexibleSpace)
            if !config.prompts.isEmpty { ids.append(.prompts) }
            if !config.skills.isEmpty {
                if !config.prompts.isEmpty { ids.append(.fixedSpaceSmall) }
                ids.append(.skills)
            }
            if config.offerSkipPermissions {
                ids.append(.fixedSpaceSmall)
                ids.append(.skipPermissions)
            }
            if config.showVoiceButton { ids.append(.voice) }
            bar.defaultItemIdentifiers = ids
        case .permission:
            bar.defaultItemIdentifiers = [
                .escKey, .claudeGlyph, .permissionMessage, .flexibleSpace,
                .allowOnce, .alwaysAllow, .reject,
            ]
        case .question:
            selectedOptions = []
            optionButtons = []
            bar.defaultItemIdentifiers = [
                .escKey, .claudeGlyph, .questionText, .flexibleSpace,
                .questionOptions, .questionEnter,
            ]
        }

        SystemModalTouchBar.present(bar)
        presentedBar = bar
    }

    func dismiss() {
        if let bar = presentedBar {
            SystemModalTouchBar.dismiss(bar)
            presentedBar = nil
        }
    }

    /// The session whose prompt is on screen, if any.
    private var currentPrompt: Prompt? {
        switch mode {
        case .idle: return nil
        case .permission(let prompt): return prompt
        case .question(_, let prompt): return prompt
        }
    }

    /// "myproject: Claude needs your permission…" beats guessing which of
    /// your panes is talking — the project name gets the coral highlight.
    /// Width-capped and compressible so a long Bash command line can't
    /// shove the answer buttons off the bar.
    private func promptTextField(_ text: String) -> NSTextField {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let composed = NSMutableAttributedString()
        if let project = currentPrompt?.project, !project.isEmpty {
            composed.append(NSAttributedString(string: "\(project): ", attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                .foregroundColor: Self.coral,
                .paragraphStyle: paragraph,
            ]))
        }
        composed.append(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]))
        let label = NSTextField(labelWithAttributedString: composed)
        label.lineBreakMode = .byTruncatingTail
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case .escKey:
            // The one key everyone still needs. Sends a real Escape keypress.
            let item = button(identifier, title: "esc", action: #selector(pressEscape))
            if let b = item.view as? NSButton {
                b.bezelColor = Self.systemBezel
                // Match the system esc key's footprint.
                b.widthAnchor.constraint(equalToConstant: 64).isActive = true
            }
            return item

        case .claudeGlyph:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let view = ClaudeGlyphView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
            view.isWorking = isWorking
            glyphView = view
            item.view = view
            return item

        case .usage:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let label = NSTextField(labelWithString: usageTracker.summary)
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            label.textColor = .secondaryLabelColor
            usageLabel = label
            item.view = label
            return item

        case .prompts:
            // Coral "+" buttons: paste a prompt keyword, never press Return.
            let item = NSCustomTouchBarItem(identifier: identifier)
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 6
            for (index, keyword) in config.prompts.enumerated() {
                let b = NSButton(title: "+ \(keyword)", target: self, action: #selector(insertPrompt(_:)))
                b.tag = index // index, not title — titles are display-only
                style(b, color: Self.coral, bezel: Self.coralBezel)
                stack.addArrangedSubview(b)
            }
            item.view = stack
            return item

        case .skills:
            // One button per configured skill, side by side. The leading
            // "/" in the title is the affordance: these run immediately.
            let item = NSCustomTouchBarItem(identifier: identifier)
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 6
            for skill in config.skills {
                let b = NSButton(title: skill, target: self, action: #selector(runSkill(_:)))
                style(b, color: .white, bezel: Self.systemBezel)
                stack.addArrangedSubview(b)
            }
            item.view = stack
            return item

        case .usageBars:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let view = UsageBarsView(frame: NSRect(x: 0, y: 0, width: 158, height: 30))
            if let snapshot = lastBarsSnapshot {
                view.update(fiveHour: snapshot.fiveHourFraction,
                            fiveHourRemaining: snapshot.fiveHourRemaining,
                            weekly: snapshot.weeklyFraction)
            }
            usageBarsView = view
            item.view = view
            return item

        case .skipPermissions:
            let item = button(identifier, title: "⚡", action: #selector(startSkipPermissionsSession))
            (item.view as? NSButton)?.bezelColor = Self.systemBezel
            return item

        case .voice:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let b = NSButton(image: Self.micImage(listening: voiceInput.isListening) ?? NSImage(),
                             target: self, action: #selector(toggleVoice))
            b.bezelColor = voiceInput.isListening ? Self.coral : nil
            micButton = b
            item.view = b
            return item

        case .questionText:
            guard case let .question(question, _) = mode else { return nil }
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = promptTextField(question.text)
            return item

        case .questionOptions:
            guard case let .question(question, _) = mode else { return nil }
            let item = NSCustomTouchBarItem(identifier: identifier)
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 6
            // Numbered to match the terminal's list, so "2" here is "2" there.
            for (index, label) in question.options.prefix(4).enumerated() {
                let title = "\(index + 1) · \(Self.shorten(label))"
                let b = NSButton(title: title, target: self, action: #selector(tapOption(_:)))
                b.tag = index
                style(b, color: .white, bezel: Self.systemBezel)
                stack.addArrangedSubview(b)
                optionButtons.append(b)
            }
            item.view = stack
            return item

        case .questionEnter:
            let item = button(identifier, title: "⏎", action: #selector(submitAnswer))
            (item.view as? NSButton)?.bezelColor = .systemBlue
            return item

        case .permissionMessage:
            guard case let .permission(prompt) = mode else { return nil }
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = promptTextField(prompt.message)
            return item

        case .allowOnce:
            let item = button(identifier, title: "Allow Once", action: #selector(allowOnce))
            (item.view as? NSButton)?.bezelColor = Self.systemBezel
            return item

        case .alwaysAllow:
            let item = button(identifier, title: "Always Allow", action: #selector(alwaysAllow))
            (item.view as? NSButton)?.bezelColor = Self.systemBezel
            return item

        case .reject:
            let item = button(identifier, title: "Reject", action: #selector(reject))
            (item.view as? NSButton)?.bezelColor = NSColor(srgbRed: 0.45, green: 0.15, blue: 0.12, alpha: 1)
            return item

        default:
            return nil
        }
    }

    private func button(_ identifier: NSTouchBarItem.Identifier,
                        title: String, action: Selector) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = NSButton(title: title, target: self, action: action)
        return item
    }

    /// 13pt medium instead of the 15pt default — buttons drop ~15% width
    /// and the bar stops feeling cramped.
    private func style(_ button: NSButton, color: NSColor, bezel: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        button.attributedTitle = NSAttributedString(string: button.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
        button.bezelColor = bezel
    }

    private static func micImage(listening: Bool) -> NSImage? {
        NSImage(systemSymbolName: listening ? "stop.fill" : "mic.fill",
                accessibilityDescription: listening ? "Stop dictation" : "Dictate")
    }

    /// Touch Bar real estate is precious — keep option labels short.
    private static func shorten(_ label: String, to limit: Int = 14) -> String {
        label.count <= limit ? label : String(label.prefix(limit - 1)) + "…"
    }

    // MARK: - Button actions
    // Claude Code's prompts are keyboard-driven; KeyRouter makes sure the
    // keys land in the pane that asked, not just whatever is focused.

    @objc private func pressEscape() {
        onInterrupt?(nil)
        KeyRouter.sendToFrontmost(.escape)
    }

    @objc private func runSkill(_ sender: NSButton) {
        KeySender.type(sender.title, pressReturn: true)
    }

    /// Paste a prompt keyword into whatever you're typing — trailing space,
    /// no Return, so taps chain: "ultrathink ultracode fix the auth bug".
    @objc private func insertPrompt(_ sender: NSButton) {
        KeySender.type(config.prompts[sender.tag] + " ")
        // Flash white-on-coral: coral text on a coral bezel would vanish.
        style(sender, color: .white, bezel: Self.coral)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak sender] in
            guard let self = self, let sender = sender else { return }
            self.style(sender, color: Self.coral, bezel: Self.coralBezel)
        }
    }

    @objc private func startSkipPermissionsSession() {
        // Typed, not auto-submitted — a deliberate speed bump so nobody
        // YOLOs into --dangerously-skip-permissions by fat finger.
        KeySender.type("claude --dangerously-skip-permissions")
    }

    @objc private func toggleVoice() {
        voiceInput.toggle()
    }

    /// Tapping an option presses its number in the asking pane. Claude Code
    /// toggles multi-select options on repeat presses, so we mirror that:
    /// single-select keeps one highlighted, multi-select toggles.
    @objc private func tapOption(_ sender: NSButton) {
        let index = sender.tag
        KeyRouter.send(.text("\(index + 1)"), toTTY: currentPrompt?.tty)

        if case let .question(question, _) = mode, question.multiSelect {
            if selectedOptions.contains(index) {
                selectedOptions.remove(index)
            } else {
                selectedOptions.insert(index)
            }
        } else {
            selectedOptions = [index]
        }

        for button in optionButtons {
            button.bezelColor = selectedOptions.contains(button.tag) ? Self.coral : Self.systemBezel
        }
    }

    @objc private func submitAnswer() {
        answer(.enter)
    }

    @objc private func allowOnce() {
        answer(.text("1"))
    }

    @objc private func alwaysAllow() {
        answer(.text("2"))
    }

    @objc private func reject() {
        onInterrupt?(currentPrompt?.sessionId)
        answer(.escape)
    }

    private func answer(_ key: KeyRouter.Key) {
        let prompt = currentPrompt
        KeyRouter.send(key, toTTY: prompt?.tty)
        if let prompt = prompt {
            onPromptHandled?(prompt.sessionId)
        } else {
            show(.idle)
        }
    }
}

private extension NSTouchBarItem.Identifier {
    static let escKey = Self("dev.claudebar.esc")
    static let claudeGlyph = Self("dev.claudebar.glyph")
    static let usage = Self("dev.claudebar.usage")
    static let prompts = Self("dev.claudebar.prompts")
    static let skills = Self("dev.claudebar.skills")
    static let skipPermissions = Self("dev.claudebar.skip-permissions")
    static let usageBars = Self("dev.claudebar.usage-bars")
    static let voice = Self("dev.claudebar.voice")
    static let questionText = Self("dev.claudebar.question.text")
    static let questionOptions = Self("dev.claudebar.question.options")
    static let questionEnter = Self("dev.claudebar.question.enter")
    static let permissionMessage = Self("dev.claudebar.permission.message")
    static let allowOnce = Self("dev.claudebar.permission.allow-once")
    static let alwaysAllow = Self("dev.claudebar.permission.always-allow")
    static let reject = Self("dev.claudebar.permission.reject")
}
