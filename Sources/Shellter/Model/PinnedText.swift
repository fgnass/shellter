import Foundation

/// A color as the terminal sets it: an index into the 256-color palette or an RGB value.
enum TermColor: Equatable {
    case palette(Int)
    case rgb(UInt8, UInt8, UInt8)
}

/// The text attributes of SGR (Select Graphic Rendition).
struct TermStyle: Equatable {
    var foreground: TermColor?
    var background: TermColor?
    var bold = false
    var faint = false
    var italic = false
    var underline = false
    var strikethrough = false
    var inverse = false
}

struct StyledRun: Equatable {
    var text: String
    var style: TermStyle
}

typealias StyledLine = [StyledRun]

/// Prepares selected terminal text for the pin at the top of the terminal.
enum PinnedText {
    /// `vt` is the selection with its SGR sequences, as Ghostty copies it in the `vt`
    /// format; `firstColumn` is the column where it starts. The first line gets its
    /// indentation back, so the columns stay aligned. Then the indentation that all lines
    /// share is removed, and empty lines at the start and at the end. Returns nil when
    /// nothing remains.
    static func make(vt: String, firstColumn: Int = 0) -> [StyledLine]? {
        var lines = parse(vt).map(trimTrailing)
        if !lines.isEmpty, firstColumn > 0 {
            lines[0].insert(StyledRun(text: String(repeating: " ", count: firstColumn), style: TermStyle()), at: 0)
        }
        while let first = lines.first, isEmpty(first) { lines.removeFirst() }
        while let last = lines.last, isEmpty(last) { lines.removeLast() }
        guard !lines.isEmpty else { return nil }
        let indent = lines.filter { !isEmpty($0) }.map(leadingSpaces).min() ?? 0
        return lines.map { dropLeading(indent, from: $0) }
    }

    static func plain(_ lines: [StyledLine]) -> String {
        lines.map { $0.map(\.text).joined() }.joined(separator: "\n")
    }

    // MARK: Parser

    /// Splits `vt` into lines of styled runs. SGR sets the style, cursor forward (CUF)
    /// becomes spaces; all other escape sequences are dropped.
    static func parse(_ vt: String) -> [StyledLine] {
        var lines: [StyledLine] = [[]]
        var style = TermStyle()
        var text = ""
        func flush() {
            guard !text.isEmpty else { return }
            if var last = lines[lines.count - 1].last, last.style == style {
                last.text += text
                lines[lines.count - 1][lines[lines.count - 1].count - 1] = last
            } else {
                lines[lines.count - 1].append(StyledRun(text: text, style: style))
            }
            text = ""
        }

        let scalars = Array(vt.replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == "\u{1B}", i + 1 < scalars.count {
                let kind = scalars[i + 1]
                if kind == "[" {
                    // CSI: parameters and intermediates, then a final byte in 0x40...0x7E.
                    var j = i + 2
                    var params = ""
                    while j < scalars.count, !(0x40...0x7E).contains(scalars[j].value) {
                        params.unicodeScalars.append(scalars[j])
                        j += 1
                    }
                    let final = j < scalars.count ? scalars[j] : "\0"
                    if final == "m", !params.contains(where: { "<=>?".contains($0) }) {
                        flush()
                        applySGR(params, to: &style)
                    } else if final == "C", let n = Int(params.isEmpty ? "1" : params), n > 0 {
                        text += String(repeating: " ", count: min(n, 1000))
                    }
                    i = j + 1
                } else if kind == "]" || kind == "P" || kind == "_" || kind == "^" {
                    // OSC, DCS, APC, PM: up to BEL or ST.
                    var j = i + 2
                    while j < scalars.count {
                        if scalars[j] == "\u{07}" { j += 1; break }
                        if scalars[j] == "\u{1B}", j + 1 < scalars.count, scalars[j + 1] == "\\" { j += 2; break }
                        j += 1
                    }
                    i = j
                } else {
                    i += 2
                }
                continue
            }
            if c == "\n" {
                flush()
                lines.append([])
            } else if c == "\t" || c.value >= 0x20 {
                text.unicodeScalars.append(c)
            }
            i += 1
        }
        flush()
        return lines
    }

    private static func applySGR(_ params: String, to style: inout TermStyle) {
        // Subparameters (38:2::r:g:b) use colons; treat them like semicolons.
        let p = params.isEmpty ? [0]
            : params.split(separator: ";", omittingEmptySubsequences: false)
                .flatMap { $0.split(separator: ":", omittingEmptySubsequences: false) }
                .map { Int($0) ?? 0 }
        var i = 0
        func extendedColor() -> TermColor? {
            guard i + 1 < p.count else { return nil }
            if p[i + 1] == 5, i + 2 < p.count {
                defer { i += 2 }
                return .palette(p[i + 2])
            }
            if p[i + 1] == 2, i + 4 < p.count {
                // With colons there may be a color space id before r, g, b.
                let rgbStart = params.contains(":") && i + 5 < p.count ? i + 3 : i + 2
                defer { i = rgbStart + 2 }
                func byte(_ v: Int) -> UInt8 { UInt8(clamping: v) }
                return .rgb(byte(p[rgbStart]), byte(p[rgbStart + 1]), byte(p[rgbStart + 2]))
            }
            return nil
        }
        while i < p.count {
            switch p[i] {
            case 0: style = TermStyle()
            case 1: style.bold = true
            case 2: style.faint = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 7: style.inverse = true
            case 9: style.strikethrough = true
            case 21: style.underline = true
            case 22: style.bold = false; style.faint = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 29: style.strikethrough = false
            case 30...37: style.foreground = .palette(p[i] - 30)
            case 38: style.foreground = extendedColor()
            case 39: style.foreground = nil
            case 40...47: style.background = .palette(p[i] - 40)
            case 48: style.background = extendedColor()
            case 49: style.background = nil
            case 90...97: style.foreground = .palette(p[i] - 90 + 8)
            case 100...107: style.background = .palette(p[i] - 100 + 8)
            default: break
            }
            i += 1
        }
    }

    // MARK: Lines

    private static func isBlank(_ run: StyledRun) -> Bool {
        run.style.background == nil && !run.style.inverse
            && run.text.allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func isEmpty(_ line: StyledLine) -> Bool { line.allSatisfy(isBlank) }

    private static func trimTrailing(_ line: StyledLine) -> StyledLine {
        var line = line
        while var last = line.last, last.style.background == nil, !last.style.inverse {
            while let c = last.text.last, c == " " || c == "\t" { last.text.removeLast() }
            if last.text.isEmpty { line.removeLast() } else { line[line.count - 1] = last; break }
        }
        return line
    }

    private static func leadingSpaces(_ line: StyledLine) -> Int {
        var count = 0
        for run in line {
            guard run.style.background == nil, !run.style.inverse else { return count }
            let spaces = run.text.prefix(while: { $0 == " " }).count
            count += spaces
            if spaces < run.text.count { return count }
        }
        return count
    }

    private static func dropLeading(_ n: Int, from line: StyledLine) -> StyledLine {
        var rest = n
        var out: StyledLine = []
        for var run in line {
            if rest > 0 {
                let drop = min(rest, run.text.count)
                run.text = String(run.text.dropFirst(drop))
                rest -= drop
                if run.text.isEmpty { continue }
            }
            out.append(run)
        }
        return out
    }
}
