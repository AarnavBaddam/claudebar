import AppKit

/// Wires everything together:
///  - hook events arrive over the unix socket and update session state
///  - the Touch Bar takes over only while a terminal is frontmost AND
///    at least one Claude Code session is alive ("Claude mode")
///  - prompts queue up per session and are answered in the right pane
///  - a small menu bar item for status and quitting
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// What we know about one live Claude Code session.
    private struct Session {
        var tty: String?
        var cwd: String?
        var transcriptPath: String?

        var project: String? {
            cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        }
    }

    /// A permission request or plan-mode question waiting for the user.
    private struct PendingPrompt {
        let sessionId: String
        let message: String
        let question: PlanQuestion?
    }

    private let config = Config.load()
    private let usageTracker = UsageTracker()
    private lazy var usageHistory = UsageHistory(config: config)
    private lazy var touchBarController = TouchBarController(config: config, usageTracker: usageTracker)

    private var socketServer: HookSocketServer?
    private var statusItem: NSStatusItem?

    private var sessions: [String: Session] = [:]
    /// Prompts queue in arrival order; the bar shows the first, and
    /// answering (or the session moving on) advances the queue.
    private var pendingPrompts: [PendingPrompt] = []
    private var terminalIsFrontmost = false
    /// Sessions currently mid-turn — drives the glyph's working/idle state.
    private var workingSessions: Set<String> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBarItem()
        KeySender.ensureTrusted()

        if config.showUsageBars {
            usageHistory.onUpdate = { [weak self] snapshot in
                self?.touchBarController.updateUsageBars(snapshot)
            }
            usageHistory.start()
        }

        touchBarController.onPromptHandled = { [weak self] sessionId in
            self?.popPrompt(forSession: sessionId)
        }

        // An interrupt ends the turn without a Stop hook, so the glyph would
        // otherwise stay lit forever. A bare esc doesn't say which session it
        // hit; clearing all just means the light re-arms on the next tool use.
        touchBarController.onInterrupt = { [weak self] sessionId in
            if let id = sessionId {
                self?.workingSessions.remove(id)
            } else {
                self?.workingSessions.removeAll()
            }
            self?.refreshTouchBar()
        }

        try? FileManager.default.createDirectory(at: Config.directory,
                                                 withIntermediateDirectories: true)
        let server = HookSocketServer(path: Config.socketPath) { [weak self] data in
            DispatchQueue.main.async { self?.handleHookPayload(data) }
        }
        do {
            try server.start()
            socketServer = server
        } catch {
            NSLog("ClaudeBar: could not open hook socket — \(error.localizedDescription)")
        }

        // Track which app is frontmost so we only own the Touch Bar
        // while you're actually looking at your terminal.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self,
                           selector: #selector(frontmostAppChanged(_:)),
                           name: NSWorkspace.didActivateApplicationNotification,
                           object: nil)
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            terminalIsFrontmost = isTerminal(frontmost)
        }

        // Sessions that were already running never get to introduce
        // themselves via SessionStart — go find them. And every couple of
        // minutes, drop sessions whose terminal has quietly gone away.
        discoverExistingSessions()
        Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            self?.pruneDeadSessions()
        }
    }

    private func discoverExistingSessions() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = SessionDiscovery.discover()
            DispatchQueue.main.async {
                guard let self = self else { return }
                for session in found where self.sessions[session.sessionId] == nil {
                    self.sessions[session.sessionId] = Session(tty: session.tty,
                                                               cwd: session.cwd,
                                                               transcriptPath: session.transcriptPath)
                    self.usageTracker.watch(sessionId: session.sessionId,
                                            transcriptPath: session.transcriptPath)
                }
                self.refreshTouchBar()
            }
        }
    }

    private func pruneDeadSessions() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let live = SessionDiscovery.liveTTYs()
            DispatchQueue.main.async {
                guard let self = self else { return }
                // Only tty-backed sessions can be checked this way; the
                // desktop app's sessions rely on SessionEnd as before.
                let dead = self.sessions.filter { $0.value.tty != nil && !live.contains($0.value.tty!) }
                for (id, _) in dead {
                    self.sessions.removeValue(forKey: id)
                    self.usageTracker.unwatch(sessionId: id)
                    self.pendingPrompts.removeAll { $0.sessionId == id }
                    self.workingSessions.remove(id)
                }
                if !dead.isEmpty {
                    self.refreshTouchBar()
                }
            }
        }
    }

    // MARK: - Hook events

    private func handleHookPayload(_ data: Data) {
        guard let event = try? JSONDecoder().decode(HookEvent.self, from: data) else {
            return
        }

        // Every event refreshes what we know about its session — the tty
        // tag is what lets answers find the right pane later.
        if let id = event.sessionId, event.hookEventName != "SessionEnd" {
            var session = sessions[id] ?? Session()
            session.tty = event.claudebarTty ?? session.tty
            session.cwd = event.cwd ?? session.cwd
            session.transcriptPath = event.transcriptPath ?? session.transcriptPath
            sessions[id] = session
        }

        switch event.hookEventName {
        case "SessionStart":
            if let id = event.sessionId, let transcript = event.transcriptPath {
                usageTracker.watch(sessionId: id, transcriptPath: transcript)
            }

        case "SessionEnd":
            if let id = event.sessionId {
                sessions.removeValue(forKey: id)
                usageTracker.unwatch(sessionId: id)
                pendingPrompts.removeAll { $0.sessionId == id }
                workingSessions.remove(id)
            }

        case "Notification":
            if event.isPermissionRequest, let id = event.sessionId, let message = event.message {
                enqueue(PendingPrompt(sessionId: id, message: message, question: nil))
            }

        case "PreToolUse":
            if let id = event.sessionId {
                workingSessions.insert(id)
            }
            // Claude is asking the user something. Only surface buttons in
            // plan mode, as the options there are stable multiple-choice.
            // (Older Claude Code versions don't send permission_mode; give
            // them the benefit of the doubt.)
            if event.toolName == "AskUserQuestion",
               event.permissionMode == nil || event.permissionMode == "plan",
               let id = event.sessionId,
               let question = PlanQuestion.parse(fromHookPayload: data) {
                enqueue(PendingPrompt(sessionId: id, message: question.text, question: question))
            }

        case "PostToolUse":
            if event.toolName == "AskUserQuestion", let id = event.sessionId {
                pendingPrompts.removeAll { $0.sessionId == id && $0.question != nil }
            }

        case "Stop":
            // That session finished its turn — whatever it was asking is
            // moot now. Other sessions' prompts stay queued.
            if let id = event.sessionId {
                pendingPrompts.removeAll { $0.sessionId == id }
                workingSessions.remove(id)
            }

        case "UserPromptSubmit":
            // The session got its answer and is off working again.
            if let id = event.sessionId {
                pendingPrompts.removeAll { $0.sessionId == id }
                workingSessions.insert(id)
            }

        default:
            break
        }

        refreshTouchBar()
    }

    private func enqueue(_ prompt: PendingPrompt) {
        let duplicate = pendingPrompts.contains {
            $0.sessionId == prompt.sessionId && $0.message == prompt.message
        }
        if !duplicate {
            pendingPrompts.append(prompt)
        }
    }

    private func popPrompt(forSession sessionId: String) {
        if let index = pendingPrompts.firstIndex(where: { $0.sessionId == sessionId }) {
            pendingPrompts.remove(at: index)
        }
        refreshTouchBar()
    }

    // MARK: - Frontmost app tracking

    @objc private func frontmostAppChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        terminalIsFrontmost = isTerminal(app)
        refreshTouchBar()
    }

    private func isTerminal(_ app: NSRunningApplication) -> Bool {
        guard let bundleID = app.bundleIdentifier else { return false }
        return config.terminalBundleIDs.contains(bundleID)
    }

    // MARK: - Touch Bar state

    private func refreshTouchBar() {
        touchBarController.setWorking(!workingSessions.isEmpty)
        let claudeMode = !sessions.isEmpty && terminalIsFrontmost
        guard claudeMode else {
            touchBarController.dismiss()
            return
        }
        guard let pending = pendingPrompts.first else {
            touchBarController.show(.idle)
            return
        }
        let session = sessions[pending.sessionId]
        let prompt = TouchBarController.Prompt(sessionId: pending.sessionId,
                                               message: pending.message,
                                               tty: session?.tty,
                                               project: session?.project)
        if let question = pending.question {
            touchBarController.show(.question(question, prompt))
        } else {
            touchBarController.show(.permission(prompt))
        }
    }

    // MARK: - Menu bar

    private func setUpMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.title = "✳"

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "ClaudeBar is watching for Claude Code sessions",
                                action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        let configItem = NSMenuItem(title: "Open Config Folder",
                                    action: #selector(openConfigFolder), keyEquivalent: "")
        configItem.target = self
        menu.addItem(configItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit ClaudeBar",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func openConfigFolder() {
        NSWorkspace.shared.open(Config.directory)
    }
}
