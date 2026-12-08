import AppKit

/// A coding agent (harness) that runs in a tab: a built-in one or one from Settings → Agents.
enum Agent: Hashable {
    case claude, codex, opencode, pi, antigravity
    case custom(CustomAgent)

    static let builtins: [Agent] = [.claude, .codex, .opencode, .pi, .antigravity]

    /// The built-in agents and the custom agents.
    static var all: [Agent] { builtins + CustomAgents.current.map(Agent.custom) }

    /// The ID in the saved state: the built-in agent's name, or "custom:<id>".
    var id: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .opencode: return "opencode"
        case .pi: return "pi"
        case .antigravity: return "antigravity"
        case .custom(let c): return "custom:\(c.id)"
        }
    }

    /// The agent with the ID `id`, or nil (e.g. a custom agent that the user removed).
    init?(id: String, custom: [CustomAgent] = CustomAgents.current) {
        if let agent = Self.builtins.first(where: { $0.id == id }) {
            self = agent
        } else if id.hasPrefix("custom:"), let c = custom.first(where: { "custom:\($0.id)" == id }) {
            self = .custom(c)
        } else {
            return nil
        }
    }

    var name: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .opencode: return "OpenCode"
        case .pi: return "Pi"
        case .antigravity: return "Antigravity"
        case .custom(let c): return c.displayName
        }
    }

    /// The command that starts a fresh session.
    var command: String {
        switch self {
        case .claude: return "claude"
        case .codex: return "codex"
        case .opencode: return "opencode"
        case .pi: return "pi"
        case .antigravity: return "agy"
        case .custom(let c): return c.startCommand
        }
    }

    /// The agent's logo (lobe-icons, see Resources/AgentIcons), as a template image to tint.
    /// A custom agent has the first letter of its name.
    var icon: NSImage? {
        if case .custom(let c) = self { return c.icon }
        return Self.icons[id] ?? nil
    }

    private static let icons: [String: NSImage?] = Dictionary(uniqueKeysWithValues: builtins.map { agent in
        let file = agent == .claude ? "claudecode" : agent.id
        let url = Bundle.main.resourceURL?.appendingPathComponent("AgentIcons/\(file).svg")
        let image = url.flatMap { NSImage(contentsOf: $0) }
        image?.isTemplate = true
        return (agent.id, image)
    })

    /// Color of the agent icon.
    var color: NSColor {
        switch self {
        case .claude: return NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
        case .codex: return NSColor(srgbRed: 0.06, green: 0.60, blue: 0.47, alpha: 1)
        case .opencode: return NSColor(srgbRed: 0.93, green: 0.64, blue: 0.10, alpha: 1)
        case .pi: return NSColor(srgbRed: 0.40, green: 0.42, blue: 0.95, alpha: 1)
        case .antigravity: return NSColor(srgbRed: 0.19, green: 0.53, blue: 1.00, alpha: 1)
        case .custom(let c): return c.nsColor
        }
    }

    /// The agent a process belongs to, from its executable path and arguments.
    /// Agents often run as `node <script>`, so the first two arguments count too.
    /// The built-in agents come first.
    static func detect(path: String, args: [String], custom: [CustomAgent] = CustomAgents.current) -> Agent? {
        let words = [path] + args.prefix(2)
        for w in words {
            let lower = w.lowercased()
            let base = (lower as NSString).lastPathComponent
            if base == "claude" || lower.contains("/claude/versions/") || lower.contains("@anthropic-ai/claude-code") {
                return .claude
            }
            if base == "codex" || base == "codex.js" || lower.contains("@openai/codex") { return .codex }
            if base == "opencode" || lower.contains("opencode-ai") || lower.contains("/opencode/") { return .opencode }
            if base == "pi" || lower.contains("pi-coding-agent") || lower.contains("/.pi/agent/") { return .pi }
            if base == "agy" { return .antigravity }
        }
        return custom.first { $0.matches(path: path, args: args) }.map(Agent.custom)
    }
}
