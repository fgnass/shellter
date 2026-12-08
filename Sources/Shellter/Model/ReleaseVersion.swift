import Foundation

/// A release version such as "0.3.0", from a tag such as "v0.3.0".
struct ReleaseVersion: Comparable, CustomStringConvertible {
    let parts: [Int]

    /// Nil when the text is not a version (e.g. "nightly").
    init?(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        // A suffix such as "-beta.1" or "+build" does not count.
        if let cut = t.firstIndex(where: { $0 == "-" || $0 == "+" }) { t = String(t[..<cut]) }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        self.parts = parts.map { $0! }
    }

    var description: String { parts.map(String.init).joined(separator: ".") }

    /// Missing parts count as 0: "1.2" == "1.2.0".
    static func < (a: ReleaseVersion, b: ReleaseVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0
            let y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    static func == (a: ReleaseVersion, b: ReleaseVersion) -> Bool { !(a < b) && !(b < a) }
}
