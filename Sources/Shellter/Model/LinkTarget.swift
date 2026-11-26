import Foundation

/// What a link that is clicked in a terminal opens: a URL with a scheme as it is, else a
/// file path. "~" is the home folder; a relative path is relative to the tab's directory.
/// A path from compiler output ("main.swift:12:5") opens the file when the path with the
/// line and column does not exist.
enum LinkTarget {
    static func url(for link: String, cwd: String,
                    home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                    exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) != nil,
           !text.hasPrefix("file:"), let url = URL(string: text), url.scheme != nil {
            return url
        }
        var path = text
        if path.hasPrefix("file://") { path = URL(string: path)?.path ?? String(path.dropFirst(7)) }
        if path == "~" { path = home }
        else if path.hasPrefix("~/") { path = home + path.dropFirst(1) }
        else if !path.hasPrefix("/") { path = (cwd as NSString).appendingPathComponent(path) }
        path = (path as NSString).standardizingPath
        if !exists(path), let r = path.range(of: #"(:\d+)+$"#, options: .regularExpression) {
            let file = String(path[..<r.lowerBound])
            if exists(file) { path = file }
        }
        return URL(fileURLWithPath: path)
    }
}
