import Foundation

/// User-editable settings, loaded from ~/.claudebar/config.json.
/// Everything has a sensible default so the file is optional.
struct Config: Decodable {
    /// Prompt keywords inserted into your input (no Return pressed) so you
    /// can combine them with your own prompt text. Shown as coral "+"
    /// buttons; taps chain: "+ ultrathink" "+ ultracode" then type away.
    var prompts: [String] = ["ultrathink", "ultracode"]

    /// Slash commands to expose as one-tap buttons. These type the command
    /// and press Return — they run immediately.
    var skills: [String] = ["/code-review", "/simplify"]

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
    var weeklyTokenBudget: Int = 85_000_000

    /// Show the 🎤 button (sits where Siri used to). Tap to listen, tap
    /// again to stop — the transcription is typed into your terminal.
    var showVoiceButton: Bool = true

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
        case prompts, skills, terminalBundleIDs, showUsage, offerSkipPermissions
        case showUsageBars, fiveHourTokenBudget, weeklyTokenBudget
        case showVoiceButton
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Config()
        prompts = try c.decodeIfPresent([String].self, forKey: .prompts) ?? defaults.prompts
        skills = try c.decodeIfPresent([String].self, forKey: .skills) ?? defaults.skills
        terminalBundleIDs = try c.decodeIfPresent([String].self, forKey: .terminalBundleIDs) ?? defaults.terminalBundleIDs
        showUsage = try c.decodeIfPresent(Bool.self, forKey: .showUsage) ?? defaults.showUsage
        offerSkipPermissions = try c.decodeIfPresent(Bool.self, forKey: .offerSkipPermissions) ?? defaults.offerSkipPermissions
        showUsageBars = try c.decodeIfPresent(Bool.self, forKey: .showUsageBars) ?? defaults.showUsageBars
        fiveHourTokenBudget = try c.decodeIfPresent(Int.self, forKey: .fiveHourTokenBudget) ?? defaults.fiveHourTokenBudget
        weeklyTokenBudget = try c.decodeIfPresent(Int.self, forKey: .weeklyTokenBudget) ?? defaults.weeklyTokenBudget
        showVoiceButton = try c.decodeIfPresent(Bool.self, forKey: .showVoiceButton) ?? defaults.showVoiceButton
    }
}
