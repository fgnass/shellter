import AppKit
import Combine
import GhosttyKit

/// Text that the user pinned to the top of a terminal, so it stays in view while the
/// terminal scrolls. The pin lies over the terminal: the terminal keeps its size.
final class TerminalPin: ObservableObject {
    @Published var lines: [StyledLine]?
}

extension TerminalView {
    var hasPinnableSelection: Bool {
        guard let surface else { return false }
        return ghostty_surface_has_selection(surface)
    }

    /// Pins the selected text with its colors. It replaces an earlier pin.
    @objc func pinSelection(_ sender: Any?) {
        guard let surface, ghostty_surface_has_selection(surface) else { return }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(surface, &text) else { return }
        defer { ghostty_surface_free_text(surface, &text) }
        guard let ptr = text.text, text.text_len > 0 else { return }
        let raw = String(decoding: UnsafeRawBufferPointer(start: ptr, count: Int(text.text_len)), as: UTF8.self)
        let columns = Int(ghostty_surface_size(surface).columns)
        // The offset counts cells from the top left of the screen.
        let first = columns > 0 ? Int(text.offset_start) % columns : 0
        // The colors come from a copy in the vt format, which does not reach the clipboard.
        var vt: String?
        GhosttyApp.clipboardCapture = { vt = $0 }
        performBinding("copy_to_clipboard:vt")
        GhosttyApp.clipboardCapture = nil
        guard let lines = PinnedText.make(vt: vt ?? raw, firstColumn: first) else { return }
        pin.lines = lines
    }

    @objc func unpin(_ sender: Any?) { pin.lines = nil }

    /// The terminal's font, row height and colors for its pin.
    var pinAppearance: PinAppearance {
        let app = GhosttyApp.shared
        func color(_ c: (UInt8, UInt8, UInt8)) -> NSColor {
            NSColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1)
        }
        let font = (terminalFont as NSFont?) ?? .monospacedSystemFont(ofSize: 13, weight: .regular)
        var leftInset: CGFloat = 14
        if let surface, let scale = window?.backingScaleFactor {
            // Ghostty centers the grid (window-padding-balance): half of the free width.
            let size = ghostty_surface_size(surface)
            let free = CGFloat(size.width_px) - CGFloat(size.columns) * CGFloat(size.cell_width_px)
            leftInset = max(free / 2, 0) / scale
        }
        return PinAppearance(
            font: font,
            rowHeight: cellSize.height,
            foreground: color(app.configColor("foreground") ?? (0xdd, 0xdd, 0xdd)),
            background: color(app.configColor("background") ?? (0x1e, 0x1e, 0x1e)),
            palette: Self.pinPalette(app.palette.map(color)),
            topInset: max(topPadding, 6),
            leftInset: leftInset)
    }

    /// The 256 colors: the 16 of the theme, the 6x6x6 cube and the gray ramp of xterm.
    private static func pinPalette(_ base: [NSColor]) -> [NSColor] {
        // Without the theme's 16 colors, the indices 0...15 would point into the cube.
        guard base.count == 16 else { return [] }
        var colors = base
        let levels: [CGFloat] = [0, 95, 135, 175, 215, 255].map { $0 / 255 }
        for r in levels { for g in levels { for b in levels {
            colors.append(NSColor(srgbRed: r, green: g, blue: b, alpha: 1))
        } } }
        for i in 0..<24 {
            let v = CGFloat(8 + i * 10) / 255
            colors.append(NSColor(srgbRed: v, green: v, blue: v, alpha: 1))
        }
        return colors
    }
}

