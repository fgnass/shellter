import Foundation

/// `Shellter --mcp`: a stdio MCP server with one tool that shows HTML as an image in the
/// terminal (see InlineImages). It only offers the tool in a Shellter tab: there zmx sets
/// ZMX_SESSION and ZMX_DIR, and the app listens on its socket. Agents that give their MCP
/// servers only some environment variables (Codex, for example) are no problem: the server
/// then reads the variables of the processes above it.
enum InlineImageMCP {
    static let toolName = "render_inline"

    static let toolDescription = """
    Show a visual (chart, diagram, table, small mockup) inline in the terminal, between the \
    lines of your reply. Use it when a picture explains data or structure better than text.

    Pass a complete, self-contained HTML document: inline <style> and <script>; scripts from \
    a CDN work. The page is rendered once, about 700 px wide (fluid widths), and becomes an \
    image: no interaction, no animations, no transitions. The page already has the terminal's \
    background, so it blends into the terminal: do not set a background on html, body or an \
    outer wrapper, and do not put the visual into a card, box or border. Use the terminal's \
    colors through CSS variables: --foreground, --muted (secondary text), --border (grid \
    lines), --card (only for small elements inside the visual), --accent, --chart-1 to \
    --chart-6 (data series). The page's default font is the terminal's font in the \
    terminal's size (--font-mono, --font-size), so text in the visual matches the text \
    around it: keep it, and size other text relative to it (e.g. 0.85em for axis labels). \
    --font-sans is there for the rare case that a proportional font reads better. Give charts a fixed pixel height. Keep the visual compact, \
    as a rule less than 400 px high.

    The result is a code block. Put it into your reply exactly as you get it, with all its \
    blank lines, on its own lines where the visual should appear. Put it into the final \
    message of your turn (after your last tool call), not into text between tool calls. Do \
    not describe what the visual shows again in text.
    """

    static func run() -> Never {
        while let line = readLine() {
            guard let data = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let id = msg["id"]
            let method = msg["method"] as? String ?? ""
            let params = msg["params"] as? [String: Any] ?? [:]
            guard id != nil else { continue }   // a notification
            switch method {
            case "initialize":
                send(id, result: [
                    "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                    "capabilities": ["tools": [:]],
                    "serverInfo": ["name": "shellter", "version": "1"],
                ])
            case "tools/list":
                send(id, result: ["tools": inShellter ? [tool] : []])
            case "tools/call":
                let args = params["arguments"] as? [String: Any] ?? [:]
                guard params["name"] as? String == toolName, let html = args["html"] as? String else {
                    send(id, result: text("Unknown tool or missing html.", error: true))
                    break
                }
                send(id, result: call(html: html))
            default:
                send(id, result: [:])
            }
        }
        exit(0)
    }

    private static var tool: [String: Any] {
        [
            "name": toolName,
            "description": toolDescription,
            "inputSchema": [
                "type": "object",
                "properties": ["html": ["type": "string", "description": "The HTML document."]],
                "required": ["html"],
            ],
        ]
    }

    private static var inShellter: Bool {
        session != nil && FileManager.default.fileExists(atPath: InlineImages.socketPath)
    }

    /// The zmx session of the Shellter tab that the agent runs in.
    private static let session: String? = {
        var pid = getpid()
        var env = ProcessInfo.processInfo.environment
        for _ in 0..<12 {
            if let session = env["ZMX_SESSION"] {
                return env["ZMX_DIR"] == Zmx.directory ? session : nil
            }
            pid = ProcessTree.parent(of: pid)
            guard pid > 1, let parentEnv = ProcessTree.environment(of: pid) else { return nil }
            env = parentEnv
        }
        return nil
    }()

    private static func call(html: String) -> [String: Any] {
        guard let session else {
            return text("This terminal is not a Shellter tab.", error: true)
        }
        guard let fd = UnixSocket.connect(InlineImages.socketPath) else {
            return text("Shellter does not run.", error: true)
        }
        defer { close(fd) }
        guard var request = try? JSONSerialization.data(withJSONObject: ["session": session, "html": html]) else {
            return text("Could not encode the request.", error: true)
        }
        request.append(0x0A)
        UnixSocket.write(fd, request)
        guard let line = UnixSocket.readLine(fd, limit: 1 << 20),
              let answer = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            return text("Shellter did not answer.", error: true)
        }
        if let error = answer["error"] as? String { return text(error, error: true) }
        guard let block = answer["block"] as? String else { return text("Bad answer.", error: true) }
        return text("Put this block into your reply, exactly as it is:\n\n" + block, error: false)
    }

    private static func text(_ s: String, error: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": s]], "isError": error]
    }

    private static func send(_ id: Any?, result: [String: Any]) {
        let msg: [String: Any] = ["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]
        guard var data = try? JSONSerialization.data(withJSONObject: msg) else { return }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }
}

/// The parent and the environment of the user's own processes, read with sysctl.
enum ProcessTree {
    static func parent(of pid: pid_t) -> pid_t {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }

    /// KERN_PROCARGS2: argc, the executable path, the arguments, then the environment,
    /// all as C strings.
    static func environment(of pid: pid_t) -> [String: String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var i = MemoryLayout<Int32>.size
        func skipString() { while i < size && buffer[i] != 0 { i += 1 } }
        func skipZeros() { while i < size && buffer[i] == 0 { i += 1 } }
        skipString()   // the executable path
        skipZeros()
        for _ in 0..<argc { skipString(); i += 1 }
        var env: [String: String] = [:]
        while i < size && buffer[i] != 0 {
            let start = i
            skipString()
            if let entry = String(bytes: buffer[start..<i], encoding: .utf8),
               let eq = entry.firstIndex(of: "=") {
                env[String(entry[..<eq])] = String(entry[entry.index(after: eq)...])
            }
            i += 1
        }
        return env
    }
}
