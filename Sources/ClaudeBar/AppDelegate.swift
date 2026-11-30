import AppKit
import ServiceManagement
import UserNotifications

/// Wires everything together:
///  - the Claude pet sits next to the Control Strip permanently
///  - hook events arrive over the unix socket and update session state
///  - the full Claude bar covers the Touch Bar when you tap the pet, or
///    while a terminal is frontmost AND a Claude Code session is alive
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
    private var activeSessions: Set<String> = []
    /// Sessions mid-turn, with when you sent the prompt.
    private var workingSince: [String: Date] = [:]
    private var lastDone: (at: Date, took: TimeInterval?)?
    /// The permission prompt we're currently showing buttons for, if any.
    private var pendingPermissionMessage: String?

    private var terminalIsFrontmost = false
    private var lastTerminal: NSRunningApplication?
    /// You tapped the tray pet: show the full bar over any app.
    private var pinned = false
    /// You collapsed the bar: don't auto-expand it again until you switch
    /// apps or start a new session.
    private var userCollapsed = false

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
        touchBarController.withTerminal = { [weak self] action in
            self?.focusTerminal(then: action)
        }
        touchBarController.installTray()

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
        // Any event proves the session is alive, even one that started
        // before ClaudeBar did.
        if event.hookEventName != "SessionEnd" { activeSessions.insert(id) }

        switch event.hookEventName {
        case "SessionStart":
            userCollapsed = false // you just typed `claude`: pop up
            if let transcript = event.transcriptPath {
                usageTracker.watch(transcriptPath: transcript)
            }

        case "SessionEnd":
            activeSessions.remove(id)
            workingSince[id] = nil
            if activeSessions.isEmpty { usageTracker.stop() }
            pendingPermissionMessage = nil

        case "UserPromptSubmit":
            workingSince[id] = Date()
            pendingPermissionMessage = nil

        case "Notification":
            if event.isPermissionRequest {
                pendingPermissionMessage = event.message
            }

        case "Stop":
            let started = workingSince.removeValue(forKey: id)
            let now = Date()
            lastDone = (now, started.map { now.timeIntervalSince($0) })
            pendingPermissionMessage = nil
            if !terminalIsFrontmost {
                notifyDone(took: lastDone?.took, cwd: event.cwd)
            }

        default:
            break
        }

        refreshTouchBar()
    }

    private var activity: Activity {
        if pendingPermissionMessage != nil { return .needsYou }
        if let since = workingSince.values.min() { return .working(since: since) }
        if let done = lastDone { return .done(at: done.at, took: done.took) }
        return activeSessions.isEmpty ? .noSession : .ready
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
        touchBarController.setActivity(activity)
        let auto = !activeSessions.isEmpty && terminalIsFrontmost && !userCollapsed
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
