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

    /// A line, and maybe a column, in a file.
    struct Position: Equatable {
        let line: Int
        let column: Int?
    }

    /// The line and column at the end of `link` ("main.swift:12:5"), which `url(for:)`
    /// removes from the path of `file`. Nil when the path of `file` itself ends with them.
    static func position(in link: String, file: URL) -> Position? {
        for form in trimmedForms(link.trimmingCharacters(in: .whitespacesAndNewlines)).reversed() {
            guard let r = form.range(of: #":(\d+)(:\d+)?$"#, options: .regularExpression) else { continue }
            let suffix = form[r]
            guard !file.path.hasSuffix(String(suffix)) else { return nil }
            let numbers = suffix.split(separator: ":").compactMap { Int($0) }
            guard let line = numbers.first, line > 0 else { return nil }
            return Position(line: line, column: numbers.count > 1 && numbers[1] > 0 ? numbers[1] : nil)
        }
        return nil
    }

    /// The file or URL that a click on `link` means. A program can break a long path onto
    /// several lines itself, with a line break and an indent (Claude Code does this). The
    /// terminal then sees only the part on one line, and that part can even be an existing
    /// folder higher up. So the parts on the lines before and after are joined to it, and
    /// the longest form that exists wins. Without one, there is no target: the context menu
    /// then offers no Open or Reveal in Finder that would do nothing.
    ///
    /// The terminal's link can be longer than the path: it allows spaces, so "~/a && X=/b"
    /// is one link. `word` is the word under the mouse; a path found from it comes first.
    static func resolve(_ link: String, word: String? = nil, cwd: String, lines: [String],
                        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                        exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        guard let plain = url(for: link, cwd: cwd, home: home, exists: exists) else { return nil }
        guard plain.isFileURL else { return plain }
        func existing(_ text: String) -> URL? {
            wrappedForms(of: text, in: lines).flatMap(trimmedForms)
                .compactMap { url(for: $0, cwd: cwd, home: home, exists: exists) }
                .filter { $0.isFileURL && exists($0.path) }
                .max { $0.path.count < $1.path.count }
        }
        if let word, !word.isEmpty, link.contains(word) || word.contains(link), let found = existing(word) {
            return found
        }
        return existing(link)
    }

    /// A file path with spaces around `word`, for a click where the terminal found no link:
    /// "strategy/Marketing Plan.pptx" is no link for the terminal, as a pattern cannot tell
    /// where a name with spaces ends. So runs of the words around `word` on its line are
    /// tried, without punctuation around them, and the longest one that exists wins.
    static func spacedPath(around word: String, in lines: [String], cwd: String,
                           home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                           exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        let word = word.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return nil }
        let reach = 8   // words to each side
        var best: URL?
        for line in lines where line.contains(word) {
            // The words of the line, as ranges.
            var words: [Range<String.Index>] = []
            var i = line.startIndex
            while i < line.endIndex {
                guard !line[i].isWhitespace else { i = line.index(after: i); continue }
                let start = i
                while i < line.endIndex, !line[i].isWhitespace { i = line.index(after: i) }
                words.append(start..<i)
            }
            for (k, w) in words.enumerated() where line[w].contains(word) || word.contains(line[w]) {
                for a in max(0, k - reach)...k {
                    for b in k...min(words.count - 1, k + reach) {
                        let run = String(line[words[a].lowerBound..<words[b].upperBound])
                        for form in trimmedForms(run) {
                            guard let url = url(for: form, cwd: cwd, home: home, exists: exists),
                                  url.isFileURL, exists(url.path), url.path != cwd,
                                  url.path.count > (best?.path.count ?? 0) else { continue }
                            best = url
                        }
                    }
                }
            }
        }
        return best
    }

    /// `link` with the parts of a path on the lines before and after it, all combinations.
    static func wrappedForms(of link: String, in lines: [String]) -> [String] {
        var forms: [String] = [link]
        for (i, line) in lines.enumerated() where line.contains(link) {
            // Before: the link starts its line, the previous line ends with the start of the path.
            var heads = [""]
            if trimmedLeft(line).hasPrefix(link) {
                var head = ""
                for prev in lines[..<i].reversed().prefix(5) {
                    let text = trimmedRight(prev)
                    let word = String(text.split(whereSeparator: \.isWhitespace).last ?? "")
                    guard let start = word.firstIndex(where: { $0 == "/" || $0 == "~" }) else { break }
                    head = word[start...] + head
                    heads.append(head)
                    // More text before the path: the path starts on this line.
                    if trimmedLeft(text) != word { break }
                }
            }
            // After: the link ends its line, the next line starts with the rest of the path.
            var tails = [""]
            if trimmedRight(line).hasSuffix(link) {
                var tail = ""
                for next in lines.dropFirst(i + 1).prefix(5) {
                    let rest = trimmedLeft(next)
                    let word = rest.prefix { !$0.isWhitespace }
                    guard !word.isEmpty else { break }
                    tail += word
                    tails.append(tail)
                    // More text after the word: the path ends on this line.
                    if trimmedRight(rest).count > word.count { break }
                }
            }
            for h in heads { for t in tails where !(h.isEmpty && t.isEmpty) { forms.append(h + link + t) } }
        }
        return forms
    }

    /// A path in running text can have a variable name in front ("DIR=/tmp/x") and
    /// punctuation around it ("(/tmp/x)," or "'/tmp/x'").
    static func trimmedForms(_ s: String) -> [String] {
        var forms = [s]
        var t = Substring(s)
        if let eq = t.firstIndex(of: "="), let path = t.firstIndex(where: { $0 == "/" || $0 == "~" }), eq < path {
            t = t[t.index(after: eq)...]
        }
        while let c = t.first, "([{'\"`<".contains(c) { t = t.dropFirst() }
        while let c = t.last, ")]}'\"`>,.;:!?…".contains(c) { t = t.dropLast() }
        if !t.isEmpty, String(t) != s { forms.append(String(t)) }
        return forms
    }

    private static func trimmedLeft(_ s: String) -> String {
        String(s.drop { $0.isWhitespace })
    }

    private static func trimmedRight(_ s: String) -> String {
        var s = Substring(s)
        while let c = s.last, c.isWhitespace { s = s.dropLast() }
        return String(s)
    }
}
