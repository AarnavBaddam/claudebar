import AppKit

/// Owns what's on the Touch Bar. Three layouts:
///
///   idle:        [esc] [✳] [usage] [bars]     [skills…] [⚡] [🎤]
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

    private let config: Config
    private let usageTracker: UsageTracker
    private let voiceInput = VoiceInput()
    private var presentedBar: NSTouchBar?
    private var mode: Mode = .idle
    private var usageLabel: NSTextField?
    private var usageBarsView: UsageBarsView?
    private var lastBarsSnapshot: UsageHistory.Snapshot?
    private var micButton: NSButton?

    /// Called after the user answers a prompt, so the owner can advance
    /// to the next queued one.
    var onPromptHandled: ((String) -> Void)?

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
            self?.micButton?.title = listening ? "⏹" : "🎤"
        }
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
        dismiss()

        let bar = NSTouchBar()
        bar.delegate = self
        switch mode {
        case .idle:
            var ids: [NSTouchBarItem.Identifier] = [.escKey, .claudeGlyph]
            if config.showUsage { ids.append(.usage) }
            if config.showUsageBars { ids.append(.usageBars) }
            ids.append(.flexibleSpace)
            ids.append(.skills)
            if config.offerSkipPermissions { ids.append(.skipPermissions) }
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

    /// "myproject: Claude needs your permission…" beats guessing which
    /// of your panes is talking.
    private func promptLabel(_ text: String) -> String {
        if let project = currentPrompt?.project, !project.isEmpty {
            return "\(project): \(text)"
        }
        return text
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar,
                  makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case .escKey:
            // The one key everyone still needs. Sends a real Escape keypress.
            return button(identifier, title: "esc", action: #selector(pressEscape))

        case .claudeGlyph:
            let item = NSCustomTouchBarItem(identifier: identifier)
            item.view = ClaudeGlyphView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))
            return item

        case .usage:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let label = NSTextField(labelWithString: usageTracker.summary)
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            label.textColor = .secondaryLabelColor
            usageLabel = label
            item.view = label
            return item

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
            return button(identifier, title: "⚡ skip perms", action: #selector(startSkipPermissionsSession))

        case .voice:
            let item = button(identifier, title: voiceInput.isListening ? "⏹" : "🎤",
                              action: #selector(toggleVoice))
            micButton = item.view as? NSButton
            return item

        case .questionText:
            guard case let .question(question, _) = mode else { return nil }
            let item = NSCustomTouchBarItem(identifier: identifier)
            let label = NSTextField(labelWithString: promptLabel(question.text))
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 13)
            label.preferredMaxLayoutWidth = 320
            item.view = label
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
                b.bezelColor = NSColor.darkGray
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
            let label = NSTextField(labelWithString: promptLabel(prompt.message))
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 13)
            item.view = label
            return item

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

    private func button(_ identifier: NSTouchBarItem.Identifier,
                        title: String, action: Selector) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = NSButton(title: title, target: self, action: action)
        return item
    }

    /// Touch Bar real estate is precious — keep option labels short.
    private static func shorten(_ label: String, to limit: Int = 14) -> String {
        label.count <= limit ? label : String(label.prefix(limit - 1)) + "…"
    }

    // MARK: - Button actions
    // Claude Code's prompts are keyboard-driven; KeyRouter makes sure the
    // keys land in the pane that asked, not just whatever is focused.

    @objc private func pressEscape() {
        KeyRouter.sendToFrontmost(.escape)
    }

    @objc private func runSkill(_ sender: NSButton) {
        KeySender.type(sender.title, pressReturn: true)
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

        let coral = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        for button in optionButtons {
            button.bezelColor = selectedOptions.contains(button.tag) ? coral : NSColor.darkGray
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
