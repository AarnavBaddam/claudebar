import AppKit
import ServiceManagement
import UserNotifications

/// Wires everything together:
///  - the Claude pet sits next to the Control Strip permanently
///  - hook events arrive over the unix socket and update session state
///  - the full Claude bar covers the Touch Bar when you tap the pet, or
///    while a terminal is frontmost AND a Claude Code session is alive
///  - Clawd lists every live session; tap one to jump to its terminal tab
///  - when Claude finishes a turn the pet hops, and you get a notification
///    if you're not looking at your terminal
///  - a small menu bar item for status and quitting
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let config = Config.load()
    private let usageTracker = UsageTracker()
    private lazy var touchBarController = TouchBarController(config: config, usageTracker: usageTracker)

    private var socketServer: HookSocketServer?
    private var statusItem: NSStatusItem?

    /// Live Claude Code sessions, keyed by session id.
    private var sessions: [String: Session] = [:]
    /// The permission prompt we're currently showing buttons for, if any.
    private var pendingPermissionMessage: String?

    private var terminalIsFrontmost = false
    private var lastTerminal: NSRunningApplication?
    /// You tapped the tray pet: show the full bar over any app.
    private var pinned = false
    /// You collapsed the bar: don't auto-expand it again until you switch
    /// apps or start a new session.
    private var userCollapsed = false
    private var scanTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBarItem()
        KeySender.ensureTrusted()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if #available(macOS 13.0, *) {
            // Launch at login, so the pet is always there.
            try? SMAppService.mainApp.register()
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

        touchBarController.onExpand = { [weak self] in
            self?.pinned = true
            self?.userCollapsed = false
            self?.refreshTouchBar()
        }
        touchBarController.onCollapse = { [weak self] in
            self?.pinned = false
            self?.userCollapsed = true
            self?.refreshTouchBar()
        }
        touchBarController.onJump = { [weak self] id in
            if let session = self?.sessions[id] { Jump.to(session) }
        }
        touchBarController.onAnswered = { [weak self] in
            self?.clearPermission()
            self?.refreshTouchBar()
        }
        touchBarController.withTerminal = { [weak self] action in
            self?.focusTerminal(then: action)
        }
        touchBarController.installTray()
        // Hook events only cover sessions that do something; a process scan
        // finds the idle ones too, and drops sessions whose process is gone.
        scanTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            self?.scanSessions()
        }
        scanSessions()

        // Track which app is frontmost so we only auto-expand while you're
        // actually looking at your terminal.
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self,
                           selector: #selector(frontmostAppChanged(_:)),
                           name: NSWorkspace.didActivateApplicationNotification,
                           object: nil)
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            terminalIsFrontmost = isTerminal(frontmost)
            if terminalIsFrontmost { lastTerminal = frontmost }
        }
        refreshTouchBar()
    }

    // MARK: - Hook events

    private func handleHookPayload(_ data: Data) {
        guard let event = try? JSONDecoder().decode(HookEvent.self, from: data) else {
            return
        }
        let id = event.sessionId ?? "unknown"
        let now = Date()
        // Any event proves the session is alive, even one that started
        // before ClaudeBar did.
        var session = sessions[id] ?? Session(id: id, started: now)
        if let cwd = event.cwd { session.cwd = cwd }
        if let tty = event.tty, !tty.isEmpty { session.tty = tty }
        if let app = event.app, !app.isEmpty { session.app = app }
        // A session found by the process scan now has a real id: merge.
        if let tty = session.tty {
            for (otherID, other) in sessions where otherID != id && other.tty == tty && otherID.hasPrefix("proc-") {
                sessions[otherID] = nil
                session.started = min(session.started, other.started)
                session.cwd = session.cwd ?? other.cwd
                session.app = session.app ?? other.app
            }
        }

        switch event.hookEventName {
        case "SessionStart":
            userCollapsed = false // you just typed `claude`: pop up
            if let transcript = event.transcriptPath {
                usageTracker.watch(transcriptPath: transcript)
            }

        case "UserPromptSubmit":
            session.workingSince = now
            session.tools = 0
            session.action = nil
            if session.needsYou { clearPermission() }
            session.needsYou = false

        case "PreToolUse":
            // Claude moved on, so any permission prompt was answered.
            if session.needsYou { clearPermission() }
            session.needsYou = false
            if session.workingSince == nil { session.workingSince = now }
            session.tools += 1
            session.action = Session.describe(tool: event.toolName ?? "tool", input: event.toolInput)
            session.actionAt = now

        case "Notification":
            if event.isPermissionRequest {
                pendingPermissionMessage = event.message
                session.needsYou = true
            }

        case "Stop":
            session.lastDone = (now, session.workingSince.map { now.timeIntervalSince($0) })
            session.workingSince = nil
            session.action = nil
            if session.needsYou { pendingPermissionMessage = nil }
            session.needsYou = false
            if !terminalIsFrontmost {
                notifyDone(took: session.lastDone?.took, cwd: session.cwd)
            }

        default:
            break
        }

        if event.hookEventName == "SessionEnd" {
            sessions[id] = nil
            if sessions.isEmpty { usageTracker.stop() }
            if session.needsYou { pendingPermissionMessage = nil }
        } else {
            sessions[id] = session
        }
        refreshTouchBar()
    }

    private func scanSessions() {
        DispatchQueue.global(qos: .utility).async {
            let found = SessionScanner.scan()
            DispatchQueue.main.async { self.merge(found) }
        }
    }

    /// Adds sessions the scan found that hooks haven't told us about, and
    /// drops sessions whose process has exited.
    private func merge(_ found: [SessionScanner.Found]) {
        let liveTTYs = Set(found.map(\.tty))
        for (id, session) in sessions {
            let gone = session.tty.map { !liveTTYs.contains($0) } ?? id.hasPrefix("proc-")
            if gone { sessions[id] = nil }
        }
        for f in found where !sessions.values.contains(where: { $0.tty == f.tty }) {
            var session = Session(id: "proc-\(f.pid)")
            session.tty = f.tty
            session.cwd = f.cwd
            session.app = f.app
            sessions[session.id] = session
        }
        refreshTouchBar()
    }

    private func clearPermission() {
        pendingPermissionMessage = nil
        for id in sessions.keys { sessions[id]?.needsYou = false }
    }

    private func notifyDone(took: TimeInterval?, cwd: String?) {
        let content = UNMutableNotificationContent()
        content.title = "Claude finished"
        let project = cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        content.body = [project, took.map { "took \(Activity.elapsed($0))" }]
            .compactMap { $0 }.joined(separator: " · ")
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // MARK: - Frontmost app tracking

    @objc private func frontmostAppChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        terminalIsFrontmost = isTerminal(app)
        if terminalIsFrontmost { lastTerminal = app }
        userCollapsed = false
        refreshTouchBar()
    }

    private func isTerminal(_ app: NSRunningApplication) -> Bool {
        guard let bundleID = app.bundleIdentifier else { return false }
        return config.terminalBundleIDs.contains(bundleID)
    }

    /// Keystroke buttons must land in a terminal. If you tapped one from
    /// another app, bring your last terminal (or Terminal.app) forward first.
    private func focusTerminal(then action: @escaping () -> Void) {
        if terminalIsFrontmost { return action() }
        if let terminal = lastTerminal, !terminal.isTerminated {
            terminal.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: action)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: action)
            }
        }
    }

    // MARK: - Touch Bar state

    private func refreshTouchBar() {
        let list = sessions.values.sorted { $0.started < $1.started }
        touchBarController.update(activity: Activity.overall(list), sessions: list)
        let auto = !sessions.isEmpty && terminalIsFrontmost && !userCollapsed
        guard pinned || auto else {
            touchBarController.dismiss()
            return
        }
        if let message = pendingPermissionMessage {
            touchBarController.show(.permission(message: message))
        } else {
            touchBarController.show(.idle)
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
