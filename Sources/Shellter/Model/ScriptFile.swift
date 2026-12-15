import Foundation

/// A shell script that Shellter runs in a new tab, like Terminal.app runs a `.command` file.
enum ScriptFile {
    static let extensions: Set<String> = ["command", "sh", "tool"]

    static func isScript(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    /// A file from the internet (it has a quarantine mark) does not run.
    static func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
    }

    /// The folder the tab starts in: the folder of the script's first `cd` line (so that the tab goes into
    /// that project in the sidebar at once), else the folder of the script.
    static func directory(of url: URL) -> String {
        let fallback = url.deletingLastPathComponent().path
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return fallback }
        guard let dir = cdTarget(in: text) else { return fallback }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) && isDir.boolValue ? dir : fallback
    }

    /// The argument of the first `cd` line (`cd dir`, `cd -- 'dir'`, `cd "dir"`), with `~` expanded.
    /// Nil when that argument holds anything a plain path does not (variables, commands).
    static func cdTarget(in text: String) -> String? {
        for raw in text.split(separator: "\n").prefix(50) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("cd ") else { continue }
            var arg = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
            if arg.hasPrefix("-- ") { arg = arg.dropFirst(3).trimmingCharacters(in: .whitespaces) }
            for end in ["&&", ";"] { if let r = arg.range(of: end) { arg = arg[..<r.lowerBound].trimmingCharacters(in: .whitespaces) } }
            return unquote(arg).map { ($0 as NSString).expandingTildeInPath }
        }
        return nil
    }

    private static func unquote(_ s: String) -> String? {
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
            // 'a'\''b' is how a single quote goes into a single-quoted word.
            let inner = String(s.dropFirst().dropLast())
            return inner.replacingOccurrences(of: "'\\''", with: "'")
        }
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            let inner = String(s.dropFirst().dropLast())
            return inner.contains(where: { "$`\\".contains($0) }) ? nil : inner
        }
        return s.isEmpty || s.contains(where: { "$`\\'\" ".contains($0) }) ? nil : s
    }
}
