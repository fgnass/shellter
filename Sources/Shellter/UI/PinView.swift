import AppKit

/// How the pin looks: the terminal's font, row height and colors.
struct PinAppearance: Equatable {
    var font: NSFont
    var rowHeight: CGFloat
    var foreground: NSColor
    var background: NSColor
    /// The 256 palette colors; empty means palette colors use the foreground.
    var palette: [NSColor]
    /// Empty space above the first row, e.g. for the title bar.
    var topInset: CGFloat
    /// The terminal's left padding, so the text starts where the terminal's text starts.
    var leftInset: CGFloat
}

/// Pinned terminal text at the top of a terminal. It lies over the terminal, so the
/// terminal keeps its size. Long text scrolls inside the pin. Below the panel the view
/// has a strip for its shadow, which lets clicks through.
final class PinView: NSView {
    /// The terminal that the pin belongs to.
    weak var owner: AnyObject?
    var onUnpin: (() -> Void)?
    /// The scroll wheel, when the pin has nothing to scroll.
    var forwardScroll: ((NSEvent) -> Void)?
    /// Typing in the pin goes to the terminal.
    var forwardKey: ((NSEvent) -> Void)?

    static let shadowHeight: CGFloat = 18
    static let bottomInset: CGFloat = 8
    /// Room right of the text for the scroller and the close button.
    static let rightInset: CGFloat = 28

    private(set) var lines: [StyledLine]
    private(set) var style: PinAppearance
    let scrollView = PinScrollView()
    let textView = PinTextView(usingTextLayoutManager: false)
    private let panel = PinPanelView()
    private let shadowStrip = PinShadowView()
    private let closeButton = NSButton()
    private let rows = PinRowLayout()

    init(lines: [StyledLine], appearance: PinAppearance) {
        self.lines = lines
        self.style = appearance
        super.init(frame: .zero)

        textView.isEditable = false
        textView.isSelectable = true
        // An opaque text view and clip view: a transparent clip view copies stale
        // pixels when it scrolls, which left lines behind.
        textView.drawsBackground = true
        textView.isRichText = false
        textView.textContainerInset = .zero
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        if let container = textView.textContainer {
            container.lineFragmentPadding = 0
            // The pin sets the width itself (see layout).
            container.widthTracksTextView = false
            container.heightTracksTextView = false
        }
        textView.layoutManager?.delegate = rows
        textView.pin = self

        scrollView.documentView = textView
        scrollView.drawsBackground = true
        // Under the transparent title bar the scroll view would move its content down.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        // The clip view adjusts its own insets too (by 16 pt in a window with a toolbar).
        scrollView.contentView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.contentInsets = NSEdgeInsetsZero
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        // A scroller that stays visible while the text is longer than the pin; overlay
        // scrollers hide and do not show that the pin scrolls.
        scrollView.scrollerStyle = .legacy
        scrollView.verticalScrollElasticity = .none
        scrollView.pin = self

        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Unpin")
        closeButton.imageScaling = .scaleProportionallyDown
        closeButton.toolTip = "Unpin"
        closeButton.target = self
        closeButton.action = #selector(unpin(_:))

        addSubview(shadowStrip)
        addSubview(panel)
        panel.addSubview(scrollView)
        panel.addSubview(closeButton)
        apply()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    @objc func unpin(_ sender: Any?) { onUnpin?() }

    func update(lines: [StyledLine]) {
        self.lines = lines
        apply()
    }

    func update(appearance: PinAppearance) {
        guard appearance != self.style else { return }
        self.style = appearance
        apply()
    }

    // MARK: Size

    /// The height of the text for a pin of the given width.
    func textHeight(width: CGFloat) -> CGFloat {
        guard let container = textView.textContainer, let manager = textView.layoutManager else { return 0 }
        container.size = NSSize(width: textWidth(for: width), height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return ceil(manager.usedRect(for: container).height)
    }

    /// The panel height that shows all the text; the view adds `shadowHeight` below.
    func panelHeight(width: CGFloat) -> CGFloat {
        textHeight(width: width) + style.topInset + Self.bottomInset
    }

    private func textWidth(for width: CGFloat) -> CGFloat {
        max(width - style.leftInset - Self.rightInset, 40)
    }

    override func layout() {
        super.layout()
        let panelHeight = max(bounds.height - Self.shadowHeight, 0)
        panel.frame = NSRect(x: 0, y: Self.shadowHeight, width: bounds.width, height: panelHeight)
        shadowStrip.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Self.shadowHeight)

        let a = style
        let visible = max(panelHeight - a.topInset - Self.bottomInset, 0)
        let width = textWidth(for: bounds.width)
        let height = textHeight(width: bounds.width)
        // The scroll view reaches to the right edge: its scroller lies in the margin.
        scrollView.frame = NSRect(x: a.leftInset, y: Self.bottomInset,
                                  width: bounds.width - a.leftInset, height: visible)
        textView.minSize = NSSize(width: width, height: 0)
        textView.maxSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        textView.frame = NSRect(x: 0, y: 0, width: width, height: max(height, visible))
        // The close button mirrors the window's close button: the same height as the
        // traffic lights and the same distance from the right edge as they have from the
        // left edge. So it keeps clear of the rounded corner. The scroller starts below it.
        let size: CGFloat = 16
        var button = NSRect(x: bounds.width - 12 - size, y: panelHeight - a.topInset - size,
                            width: size, height: size)
        if let window, let lights = window.standardWindowButton(.closeButton), lights.superview != nil {
            let inWindow = lights.convert(lights.bounds, to: nil)
            let mirrored = NSRect(x: window.frame.width - inWindow.minX - size, y: inWindow.midY - size / 2,
                                  width: size, height: size)
            // The button and the scroll view lie in the panel: use its coordinates.
            let here = panel.convert(mirrored, from: nil)
            if here.maxY <= panel.bounds.maxY, here.minY > 0 {
                button = NSRect(x: here.minX.rounded(), y: here.minY.rounded(), width: size, height: size)
            }
        }
        closeButton.frame = button
        let top = max(scrollView.frame.maxY - button.minY + 6, 0)
        if scrollView.scrollerInsets.top != top {
            scrollView.scrollerInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
        }
    }

    var canScroll: Bool { textView.frame.height > scrollView.contentView.bounds.height + 0.5 }

    // MARK: Style

    private func apply() {
        let a = style
        let panelColor = a.background.blended(withFraction: 0.07, of: a.foreground) ?? a.background
        panel.color = panelColor
        textView.backgroundColor = panelColor
        scrollView.backgroundColor = panelColor
        let dark = (panelColor.usingColorSpace(.sRGB)?.brightnessComponent ?? 0) < 0.5
        scrollView.scrollerKnobStyle = dark ? .light : .dark
        // The scroller's track follows the appearance: match the terminal's colors.
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.lineColor = a.foreground.withAlphaComponent(0.2)
        closeButton.contentTintColor = a.foreground.withAlphaComponent(0.55)
        rows.rowHeight = a.rowHeight
        rows.font = a.font

        let base: [NSAttributedString.Key: Any] = [.font: a.font, .foregroundColor: a.foreground]
        func resolve(_ c: TermColor?) -> NSColor? {
            switch c {
            case .palette(let i)?: return a.palette.indices.contains(i) ? a.palette[i] : nil
            case let .rgb(r, g, b)?:
                return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
            case nil: return nil
            }
        }
        let text = NSMutableAttributedString()
        for (n, line) in lines.enumerated() {
            if n > 0 { text.append(NSAttributedString(string: "\n", attributes: base)) }
            for run in line {
                var attrs = base
                let s = run.style
                var fg = resolve(s.foreground) ?? a.foreground
                var bg = resolve(s.background)
                if s.inverse { (fg, bg) = (bg ?? a.background, fg) }
                if s.faint { fg = fg.withAlphaComponent(0.6) }
                attrs[.foregroundColor] = fg
                if let bg { attrs[.backgroundColor] = bg }
                var traits: NSFontDescriptor.SymbolicTraits = []
                if s.bold { traits.insert(.bold) }
                if s.italic { traits.insert(.italic) }
                if !traits.isEmpty {
                    attrs[.font] = NSFont(descriptor: a.font.fontDescriptor.withSymbolicTraits(traits),
                                          size: a.font.pointSize) ?? a.font
                }
                if s.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if s.strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                text.append(NSAttributedString(string: run.text, attributes: attrs))
            }
        }
        textView.textStorage?.setAttributedString(text)
        textView.typingAttributes = base
        textView.selectedTextAttributes = [.backgroundColor: a.foreground.withAlphaComponent(0.25)]
        needsLayout = true
    }

    // MARK: Events

    /// Clicks on the panel stay in the pin; the shadow strip lets them through.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard panel.frame.contains(local) else { return nil }
        return super.hitTest(point) ?? self
    }

    override func mouseDown(with event: NSEvent) {}
}

/// Every row is exactly as high as a terminal row, with the text in the middle, so the
/// pin's rows look like the terminal's.
private final class PinRowLayout: NSObject, NSLayoutManagerDelegate {
    var rowHeight: CGFloat = 16
    var font: NSFont = .monospacedSystemFont(ofSize: 13, weight: .regular)

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        let textHeight = font.ascender - font.descender
        lineFragmentRect.pointee.size.height = rowHeight
        lineFragmentUsedRect.pointee.size.height = rowHeight
        baselineOffset.pointee = ((rowHeight - textHeight) / 2 + font.ascender).rounded()
        return true
    }
}

private final class PinPanelView: NSView {
    var color: NSColor = .black { didSet { needsDisplay = true } }
    var lineColor: NSColor = .gray { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        // Fill the bounds, not dirtyRect: dirtyRect may reach outside the view.
        color.setFill()
        bounds.fill()
        lineColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

/// The shadow below the panel: a gradient from dark to clear.
private final class PinShadowView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSGradient(colors: [NSColor.black.withAlphaComponent(0.7),
                            NSColor.black.withAlphaComponent(0.25),
                            NSColor.black.withAlphaComponent(0)],
                   atLocations: [0, 0.4, 1], colorSpace: .sRGB)?
            .draw(in: bounds, angle: -90)
    }
}

/// Forwards the scroll wheel to the terminal when the pin has nothing to scroll.
final class PinScrollView: NSScrollView {
    weak var pin: PinView?

    override func scrollWheel(with event: NSEvent) {
        if let pin, !pin.canScroll, let forward = pin.forwardScroll {
            forward(event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// The pinned text can be selected and copied. Typing goes on to the terminal.
final class PinTextView: NSTextView {
    weak var pin: PinView?

    /// The rows are as high as the terminal's, which is rarely a whole number of points.
    /// Then the edge of the selection lies between pixels, and AppKit redraws too little
    /// of it: lines of the old selection stayed. Redraw a little more.
    override func setNeedsDisplay(_ invalidRect: NSRect, avoidAdditionalLayout flag: Bool) {
        super.setNeedsDisplay(invalidRect.insetBy(dx: 0, dy: -2), avoidAdditionalLayout: flag)
    }

    override func keyDown(with event: NSEvent) {
        guard let forward = pin?.forwardKey else { return super.keyDown(with: event) }
        setSelectedRange(NSRange(location: 0, length: 0))
        forward(event)
    }

    override func resignFirstResponder() -> Bool {
        setSelectedRange(NSRange(location: 0, length: 0))
        return super.resignFirstResponder()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if selectedRange().length > 0 {
            menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
        }
        let unpin = menu.addItem(withTitle: "Unpin", action: #selector(PinView.unpin(_:)), keyEquivalent: "")
        unpin.target = pin
        unpin.image = NSImage(systemSymbolName: "pin.slash", accessibilityDescription: nil)
        return menu
    }
}
