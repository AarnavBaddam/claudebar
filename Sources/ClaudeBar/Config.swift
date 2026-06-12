import Foundation

/// User-editable settings, loaded from ~/.claudebar/config.json.
/// Everything has a sensible default so the file is optional.
struct Config: Decodable {
    /// Slash commands (or any text) to expose as one-tap shortcut buttons.
    var skills: [String] = ["/code-review", "/simplify", "/init"]

    /// Apps that count as "a terminal running Claude Code". The Touch Bar
    /// only takes over while one of these is frontmost.
    var terminalBundleIDs: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "org.alacritty",
        "co.zeit.hyper",
        "com.anthropic.claudefordesktop", // the Claude desktop app
        "com.anthropic.claude-code",
    ]

    /// Show the running token counter for the active session.
    var showUsage: Bool = true

    /// Show the 5-hour / weekly usage bars (like Claude Code's /usage).
    var showUsageBars: Bool = true

    /// What the bars measure against. Anthropic doesn't publish the real
    /// limit math, so tune these until 100% lines up with your plan —
    /// run /usage in Claude Code and compare.
    var fiveHourTokenBudget: Int = 4_000_000
    var weeklyTokenBudget: Int = 60_000_000

    /// Show the 🎤 button (sits where Siri used to). Tapping it fires the
    /// dictation shortcut key twice — set macOS dictation to "Press Fn
    /// twice" (default) or change this keycode to match your shortcut
    /// (63 = Fn, 59 = Control).
    var showVoiceButton: Bool = true
    var voiceKeyCode: Int = 63

    /// Show the "skip permissions" shortcut button. It types
    /// `claude --dangerously-skip-permissions` into your terminal —
    /// handy, but you should know what that flag does before using it.
    var offerSkipPermissions: Bool = true

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claudebar", isDirectory: true)
    }

    static var socketPath: String {
        directory.appendingPathComponent("claudebar.sock").path
    }

    static func load() -> Config {
        let url = directory.appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(Config.self, from: data)
        else {
            return Config()
        }
        return config
    }

    // Let people omit keys they don't care about in config.json.
    private enum CodingKeys: String, CodingKey {
        case skills, terminalBundleIDs, showUsage, offerSkipPermissions
        case showUsageBars, fiveHourTokenBudget, weeklyTokenBudget
        case showVoiceButton, voiceKeyCode
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Config()
        skills = try c.decodeIfPresent([String].self, forKey: .skills) ?? defaults.skills
        terminalBundleIDs = try c.decodeIfPresent([String].self, forKey: .terminalBundleIDs) ?? defaults.terminalBundleIDs
        showUsage = try c.decodeIfPresent(Bool.self, forKey: .showUsage) ?? defaults.showUsage
        offerSkipPermissions = try c.decodeIfPresent(Bool.self, forKey: .offerSkipPermissions) ?? defaults.offerSkipPermissions
        showUsageBars = try c.decodeIfPresent(Bool.self, forKey: .showUsageBars) ?? defaults.showUsageBars
        fiveHourTokenBudget = try c.decodeIfPresent(Int.self, forKey: .fiveHourTokenBudget) ?? defaults.fiveHourTokenBudget
        weeklyTokenBudget = try c.decodeIfPresent(Int.self, forKey: .weeklyTokenBudget) ?? defaults.weeklyTokenBudget
        showVoiceButton = try c.decodeIfPresent(Bool.self, forKey: .showVoiceButton) ?? defaults.showVoiceButton
        voiceKeyCode = try c.decodeIfPresent(Int.self, forKey: .voiceKeyCode) ?? defaults.voiceKeyCode
    }
}
