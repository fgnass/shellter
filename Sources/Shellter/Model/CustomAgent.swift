import AppKit
import Combine

/// A coding agent that the user adds in Settings → Agents. Shellter finds it by the name
/// of its program, shows it like a built-in agent and starts it again after a reboot.
/// The agent can report its status with OSC 7501.
struct CustomAgent: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name = ""
    /// The names of the agent's program, separated by spaces or commas (e.g. "qwen").
    var programs = ""
    /// The command that starts a fresh session. Empty: the first program name.
    var command = ""
    /// The command that continues the last session in the same folder. Empty: `command`.
    var resume = ""
    /// The icon color, as #RRGGBB.
    var color = "#8E8E93"

    var programNames: [String] {
        programs.split(whereSeparator: { $0 == " " || $0 == "," })
            .map { $0.lowercased() }
    }

    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? (programNames.first ?? "Agent") : n
    }

    var startCommand: String {
        let c = command.trimmingCharacters(in: .whitespaces)
        return c.isEmpty ? (programNames.first ?? "") : c
    }

    var resumeCommand: String {
        let r = resume.trimmingCharacters(in: .whitespaces)
        return r.isEmpty ? startCommand : r
    }

    /// True if the executable or one of the first two arguments has one of the program names.
    /// Agents often run as `node <script>`, so the script counts too.
    func matches(path: String, args: [String]) -> Bool {
        let names = Set(programNames)
        guard !names.isEmpty else { return false }
        return ([path] + args.prefix(2)).contains { w in
            let base = (w.lowercased() as NSString).lastPathComponent
            return names.contains(base) || names.contains((base as NSString).deletingPathExtension)
        }
    }

    var nsColor: NSColor { Self.color(hex: color) ?? .systemGray }

    static func color(hex: String) -> NSColor? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    static func hex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "#8E8E93" }
        func byte(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    /// Colors for new agents, one after the other.
    static let palette = ["#E5484D", "#30A46C", "#8E4EC6", "#F76B15", "#0091FF", "#D6409F", "#12A594"]

    /// The first letter of the name, cut out of a filled circle: a template image to tint.
    var icon: NSImage {
        let letter = String(displayName.prefix(1)).uppercased()
        if let cached = Self.icons[letter] { return cached }
        let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let font = NSFont.systemFont(ofSize: 20, weight: .bold)
            let text = NSAttributedString(string: letter, attributes: [.font: font, .foregroundColor: NSColor.black])
            let size = text.size()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        }
        image.isTemplate = true
        Self.icons[letter] = image
        return image
    }

    private static var icons: [String: NSImage] = [:]
}

/// The custom agents, saved in the user defaults.
final class CustomAgents: ObservableObject {
    static let shared = CustomAgents()
    private static let key = "CustomAgents"

    @Published var list: [CustomAgent] {
        didSet {
            guard list != oldValue else { return }
            Self.store(list)
            if let data = try? JSONEncoder().encode(list) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
        }
    }

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        list = data.flatMap { try? JSONDecoder().decode([CustomAgent].self, from: $0) } ?? []
        Self.store(list)
    }

    func add() {
        let color = CustomAgent.palette[list.count % CustomAgent.palette.count]
        list.append(CustomAgent(color: color))
    }

    func remove(id: String) {
        list.removeAll { $0.id == id }
    }

    // A copy for the poll queue, which detects agents off the main thread.
    private static let lock = NSLock()
    private static var stored: [CustomAgent] = []

    private static func store(_ list: [CustomAgent]) {
        lock.lock()
        stored = list
        lock.unlock()
    }

    /// The custom agents. Thread-safe.
    static var current: [CustomAgent] {
        _ = shared   // loads the list
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
