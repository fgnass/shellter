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

    /// The argument of the first `cd` line (`cd dir`, `cd -- 'dir' || exit 1`, `cd "dir"; …`), with `~`
    /// expanded. Nil when that argument holds anything a plain path does not (variables, commands).
    static func cdTarget(in text: String) -> String? {
        for raw in text.split(separator: "\n").prefix(50) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("cd ") else { continue }
            var rest = Substring(line.dropFirst(3)).drop { $0 == " " }
            if rest.hasPrefix("-- ") { rest = rest.dropFirst(3).drop { $0 == " " } }
            return firstWord(rest).map { ($0 as NSString).expandingTildeInPath }
        }
        return nil
    }

    /// The first shell word: quoted parts joined, up to a space or an operator. Nil for `$`, `` ` `` or `\`
    /// outside single quotes.
    private static func firstWord(_ s: Substring) -> String? {
        var out = "", i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "'" {
                guard let close = s[s.index(after: i)...].firstIndex(of: "'") else { return nil }
                out += s[s.index(after: i)..<close]
                i = s.index(after: close)
            } else if c == "\"" {
                guard let close = s[s.index(after: i)...].firstIndex(of: "\"") else { return nil }
                let inner = s[s.index(after: i)..<close]
                if inner.contains(where: { "$`\\".contains($0) }) { return nil }
                out += inner
                i = s.index(after: close)
            } else if " \t;&|".contains(c) {
                break
            } else if "$`\\".contains(c) {
                // 'a'\''b' is how a single quote goes into a single-quoted word.
                if c == "\\", s[i...].hasPrefix("\\'") { out += "'"; i = s.index(i, offsetBy: 2); continue }
                return nil
            } else {
                out.append(c); i = s.index(after: i)
            }
        }
        return out.isEmpty ? nil : out
    }
}
