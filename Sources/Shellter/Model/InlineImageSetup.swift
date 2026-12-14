import Foundation

/// Registers `Shellter --mcp` (see InlineImageMCP) with the built-in agents, in the user's
/// settings of each agent: then every session of the agent can show inline images in a
/// Shellter tab. Outside of Shellter the server offers no tool.
final class InlineImageSetup: ObservableObject {
    static let shared = InlineImageSetup()

    static let serverName = "shellter"

    /// The agents that Shellter can register the server with.
    static let agents: [Agent] = [.claude, .codex, .opencode, .pi, .antigravity]

    @Published private(set) var registered: Set<Agent> = []
    @Published private(set) var busy = false
    @Published var error: String?

    private var executable: String { Bundle.main.executablePath ?? "Shellter" }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static func file(_ path: String) -> URL { home.appendingPathComponent(path) }

    private static let claudeConfig = file(".claude.json")
    private static let codexConfig = file(".codex/config.toml")
    private static let opencodeConfig = file(".config/opencode/opencode.json")
    private static let piConfig = file(".pi/agent/mcp.json")
    private static let antigravityConfig = file(".gemini/config/mcp_config.json")

    /// The settings with the permission rules of the agents that ask before a tool call.
    private static let claudeSettings = file(".claude/settings.json")
    private static let antigravitySettings = file(".gemini/antigravity-cli/settings.json")

    init() { refresh() }

    func refresh() {
        registered = Set(Self.agents.filter(Self.isRegistered))
    }

    func isOn(_ agent: Agent) -> Bool { registered.contains(agent) }

    func set(_ agent: Agent, _ on: Bool) {
        error = nil
        switch agent {
        case .claude:
            setClaude(on)
            editAllowList(Self.claudeSettings, rule: "mcp__\(Self.serverName)__\(InlineImageMCP.toolName)", on)
        case .codex: setCodex(on)
        case .opencode:
            // OpenCode starts a local server from a command array.
            editJSON(Self.opencodeConfig, table: "mcp", entry: on ? [
                "type": "local",
                "command": [executable, "--mcp"],
                "enabled": true,
            ] : nil, newFile: ["$schema": "https://opencode.ai/config.json"])
        case .pi:
            // Pi hides MCP tools behind its code mode unless their exposure is "direct".
            editJSON(Self.piConfig, table: "mcpServers", entry: on ? [
                "command": executable,
                "args": ["--mcp"],
                "exposure": "direct",
            ] : nil)
        case .antigravity:
            editJSON(Self.antigravityConfig, table: "mcpServers", entry: on ? [
                "command": executable,
                "args": ["--mcp"],
                "disabled": false,
            ] : nil)
            editAllowList(Self.antigravitySettings, rule: "mcp(\(Self.serverName)/\(InlineImageMCP.toolName))", on)
        case .custom: break
        }
        refresh()
    }

    private static func isRegistered(_ agent: Agent) -> Bool {
        switch agent {
        case .claude: return jsonTable(claudeConfig, "mcpServers")?[serverName] != nil
        case .codex: return codexRegistered()
        case .opencode: return jsonTable(opencodeConfig, "mcp")?[serverName] != nil
        case .pi: return jsonTable(piConfig, "mcpServers")?[serverName] != nil
        case .antigravity: return jsonTable(antigravityConfig, "mcpServers")?[serverName] != nil
        case .custom: return false
        }
    }

    // MARK: JSON configs

    private static func readJSON(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        // An empty file (Antigravity creates one) is an empty config.
        if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [:]
        }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func jsonTable(_ url: URL, _ table: String) -> [String: Any]? {
        readJSON(url)?[table] as? [String: Any]
    }

    /// Sets (or with nil removes) our entry in `table` of a JSON config and keeps the rest.
    private func editJSON(_ url: URL, table: String, entry: [String: Any]?,
                          newFile: [String: Any] = [:]) {
        let exists = FileManager.default.fileExists(atPath: url.path)
        if !exists && entry == nil { return }
        var root: [String: Any]
        if exists {
            guard let json = Self.readJSON(url) else {
                // E.g. JSON with comments: better not to touch it.
                error = "Could not read \(url.path). Add the server there yourself: "
                    + "\(executable) --mcp"
                return
            }
            root = json
        } else {
            root = newFile
        }
        var servers = root[table] as? [String: Any] ?? [:]
        servers[Self.serverName] = entry
        root[table] = servers
        write(root, to: url)
    }

    /// The tool only shows an image, so the agent need not ask before it calls it. Adds (or
    /// removes) the rule in `permissions.allow` and keeps the rest of the settings.
    private func editAllowList(_ url: URL, rule: String, _ on: Bool) {
        let exists = FileManager.default.fileExists(atPath: url.path)
        if !exists && !on { return }
        guard var root = exists ? Self.readJSON(url) : [:] else { return }
        var permissions = root["permissions"] as? [String: Any] ?? [:]
        var allow = permissions["allow"] as? [String] ?? []
        guard allow.contains(rule) != on else { return }
        if on { allow.append(rule) } else { allow.removeAll { $0 == rule } }
        permissions["allow"] = allow
        root["permissions"] = permissions
        write(root, to: url)
    }

    private func write(_ root: [String: Any], to url: URL) {
        do {
            let data = try JSONSerialization.data(
                withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            self.error = "Could not change \(url.path): \(error.localizedDescription)"
        }
    }

    // MARK: Claude Code

    /// `claude mcp add --scope user` writes the server into ~/.claude.json. Claude Code
    /// writes that file all the time, so Shellter lets the CLI change it.
    private func setClaude(_ on: Bool) {
        let remove = "claude mcp remove --scope user \(Self.serverName) >/dev/null 2>&1"
        let add = "claude mcp add --scope user \(Self.serverName) -- \(Shell.quote(executable)) --mcp"
        // Remove first, so that a new path of the app replaces the old one.
        run(on ? "\(remove); \(add)" : remove, check: on)
    }

    // MARK: Codex

    private static func codexRegistered() -> Bool {
        guard let text = try? String(contentsOf: codexConfig, encoding: .utf8) else { return false }
        return text.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.\(serverName)]" }
    }

    /// The tool only shows an image, so it needs no approval. `env_vars` passes on the tab's
    /// variables (the server also finds them without, see InlineImageMCP).
    private func setCodex(_ on: Bool) {
        do {
            var text = (try? String(contentsOf: Self.codexConfig, encoding: .utf8)) ?? ""
            text = Self.removingCodexServer(from: text)
            if on {
                if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
                if !text.isEmpty { text += "\n" }
                text += """
                [mcp_servers.\(Self.serverName)]
                command = \(Self.tomlString(executable))
                args = ["--mcp"]
                env_vars = ["ZMX_SESSION", "ZMX_DIR"]

                [mcp_servers.\(Self.serverName).tools.\(InlineImageMCP.toolName)]
                approval_mode = "approve"

                """
            }
            try FileManager.default.createDirectory(at: Self.codexConfig.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try text.write(to: Self.codexConfig, atomically: true, encoding: .utf8)
        } catch {
            self.error = "Could not change \(Self.codexConfig.path): \(error.localizedDescription)"
        }
    }

    /// The config without the tables of our server ([mcp_servers.shellter] and its sub-tables).
    static func removingCodexServer(from text: String) -> String {
        var out: [Substring] = []
        var skipping = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") {
                skipping = t == "[mcp_servers.\(serverName)]" || t.hasPrefix("[mcp_servers.\(serverName).")
            }
            if !skipping { out.append(line) }
        }
        // Drop the blank lines that our tables leave at the end.
        while let last = out.last, last.trimmingCharacters(in: .whitespaces).isEmpty, out.count > 1,
              out[out.count - 2].trimmingCharacters(in: .whitespaces).isEmpty {
            out.removeLast()
        }
        return out.joined(separator: "\n")
    }

    private static func tomlString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: Running the agent's CLI

    /// Runs a command in the user's login shell (it knows the PATH of the agent's CLI).
    private func run(_ command: String, check: Bool) {
        busy = true
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-l", "-i", "-c", command]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.standardInput = FileHandle.nullDevice
            var output = ""
            var status: Int32 = -1
            do {
                try p.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                output = String(data: data, encoding: .utf8) ?? ""
                status = p.terminationStatus
            } catch {
                output = error.localizedDescription
            }
            DispatchQueue.main.async {
                self.busy = false
                if check && status != 0 {
                    let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.error = "The command failed: \(command)" + (detail.isEmpty ? "" : "\n\(detail)")
                }
                self.refresh()
            }
        }
    }
}
