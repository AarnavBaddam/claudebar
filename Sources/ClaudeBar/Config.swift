import Foundation

/// User-editable settings, loaded from ~/.claudebar/config.json.
/// Everything has a sensible default so the file is optional.
struct Config: Decodable {
    /// Slash commands (or any text) to expose as one-tap shortcut buttons.
    var skills: [String] = ["/ponytail-audit"]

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
        "com.microsoft.VSCode",
    ]

    /// Show the running token counter for the active session.
    var showUsage: Bool = false

    /// Show the "skip permissions" shortcut button. It types
    /// `claude --dangerously-skip-permissions` into your terminal —
    /// handy, but you should know what that flag does before using it.
    var offerSkipPermissions: Bool = true

    /// JSON file holding your plan's rate-limit usage, shaped like
    /// {"five_hour": 13, "seven_day": 87, "at": "<ISO date>"}. Claude Code
    /// only hands rate limits to the status line, so a status line script
    /// has to write this file (see README).
    var limitsFile: String = "~/.claude/plugins/claude-hud/weekly-usage.json"

    /// What the ☾ night button sends to Claude.
    var nightPrompt: String = "I'm going to sleep. Start the overnight run protocol from my CLAUDE.md for the work we just planned."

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
        case skills, terminalBundleIDs, showUsage, offerSkipPermissions, limitsFile, nightPrompt
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Config()
        skills = try c.decodeIfPresent([String].self, forKey: .skills) ?? defaults.skills
        terminalBundleIDs = try c.decodeIfPresent([String].self, forKey: .terminalBundleIDs) ?? defaults.terminalBundleIDs
        showUsage = try c.decodeIfPresent(Bool.self, forKey: .showUsage) ?? defaults.showUsage
        offerSkipPermissions = try c.decodeIfPresent(Bool.self, forKey: .offerSkipPermissions) ?? defaults.offerSkipPermissions
        limitsFile = try c.decodeIfPresent(String.self, forKey: .limitsFile) ?? defaults.limitsFile
        nightPrompt = try c.decodeIfPresent(String.self, forKey: .nightPrompt) ?? defaults.nightPrompt
    }
}
