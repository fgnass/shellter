import AppKit
import GhosttyKit
import WebKit

/// Inline images: a coding agent shows HTML (a chart, a diagram, a table) as an image in
/// the terminal, between the lines of its reply.
///
/// 1. The agent calls the MCP tool of `Shellter --mcp` (see InlineImageMCP) with the HTML.
/// 2. The tool sends it to this app over a Unix socket, with the zmx session of its tab.
/// 3. The app renders the HTML in the colors of the terminal, stores the PNG in its cache
///    and answers with an ID and the number of rows the image needs.
/// 4. The agent writes a code block with the marker `shellter://<id>` and that many blank
///    lines into its reply. libghostty (patches/ghostty-inline-images.patch) finds the
///    marker on screen and shows the image over the blank lines, pinned to the text.
///
/// The marker stays in the scrollback, so after a restart the image comes back from the cache.
enum InlineImages {
    /// Images are at most this wide (points), even in a wide terminal.
    static let maxWidth: CGFloat = 860
    /// Columns that the agent's reply is indented by, and a margin on the right.
    static let reservedColumns = 4

    static let socketPath: String = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shellter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("inline.sock").path
    }()

    static let cacheDirectory: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shellter/InlineImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func cacheURL(_ id: UInt32) -> URL {
        cacheDirectory.appendingPathComponent(hex(id) + ".png")
    }

    static func hex(_ id: UInt32) -> String { String(id, radix: 16) }

    /// A new ID with 7 hex digits.
    static func newID() -> UInt32 {
        while true {
            let id = UInt32.random(in: 0x100_0000...0xFFF_FFFF)
            if !FileManager.default.fileExists(atPath: cacheURL(id).path) { return id }
        }
    }

    /// The code block that the agent puts into its reply: the marker, blank lines and the
    /// end mark, `rows` rows in all. The end mark keeps the room when a program drops
    /// trailing blank lines (Claude Code does at the end of a message).
    static func block(id: UInt32, rows: Int) -> String {
        "```\nshellter://\(hex(id))\n" + String(repeating: "\n", count: max(rows - 2, 0))
            + "shellter:end\n```"
    }

    /// RGBA bytes of an image, not premultiplied (as the Kitty protocol has them).
    static func rgba(_ image: CGImage) -> (width: Int, height: Int, bytes: [UInt8])? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        // Undo the premultiplication. The pages have an opaque background, so this is rare.
        for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] != 0 && bytes[i + 3] != 255 {
            let a = Int(bytes[i + 3])
            for c in 0..<3 { bytes[i + c] = UInt8(min(255, Int(bytes[i + c]) * 255 / a)) }
        }
        return (w, h, bytes)
    }

    static func loadCached(_ id: UInt32) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(cacheURL(id) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// IDs of markers that have no image in the cache, so that they are not looked up again.
    static var unavailable: Set<UInt32> = []

    /// Places the images in the visible terminals, a few times per second.
    static func startSync(store: SessionStore) {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak store] _ in
            guard let store else { return }
            for s in store.sessions {
                guard let v = s.view, let window = v.window, window.isVisible,
                      !v.isHiddenOrHasHiddenAncestor else { continue }
                v.syncInlineImages()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}

extension TerminalView {
    /// Gives libghostty the image, so it can show it at its marker.
    @discardableResult
    func addInlineImage(id: UInt32, image: CGImage) -> Bool {
        guard let surface, let px = InlineImages.rgba(image) else { return false }
        return px.bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return false }
            return ghostty_surface_inline_image_add(surface, id, UInt32(px.width), UInt32(px.height),
                                                    base, buf.count)
        }
    }

    /// Places the images of the markers on screen; loads the missing images from the cache.
    func syncInlineImages() {
        guard let surface else { return }
        var missing = [UInt32](repeating: 0, count: 16)
        let n = missing.withUnsafeMutableBufferPointer { buf in
            ghostty_surface_inline_images_sync(surface, buf.baseAddress!, buf.count)
        }
        guard n > 0 else { return }
        var added = false
        for id in missing.prefix(n) where !InlineImages.unavailable.contains(id) {
            if let image = InlineImages.loadCached(id), addInlineImage(id: id, image: image) {
                added = true
            } else {
                InlineImages.unavailable.insert(id)
            }
        }
        if added {
            _ = missing.withUnsafeMutableBufferPointer { buf in
                ghostty_surface_inline_images_sync(surface, buf.baseAddress!, buf.count)
            }
        }
    }

    /// The terminal's font, in points.
    var terminalFont: CTFont? {
        guard let surface, let raw = ghostty_surface_quicklook_font(surface) else { return nil }
        return Unmanaged<CTFont>.fromOpaque(raw).takeRetainedValue()
    }

    /// Room for an image: width in points and the height of a row.
    var inlineImageFrame: (width: CGFloat, rowHeight: CGFloat) {
        let columns = surface.map { Int(ghostty_surface_size($0).columns) } ?? 80
        let width = CGFloat(max(columns - InlineImages.reservedColumns, 20)) * cellSize.width
        return (min(width, InlineImages.maxWidth), cellSize.height)
    }
}

/// Renders an HTML page into an image, in an off-screen web view.
@MainActor
final class HTMLSnapshotter: NSObject, WKNavigationDelegate {
    private let window: NSWindow
    private let webView: WKWebView
    private var completion: ((Result<CGImage, Error>) -> Void)?
    private var timeout: DispatchWorkItem?
    private let width: CGFloat
    private let scale: CGFloat

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Keeps the snapshotters alive while they work.
    private static var running: Set<HTMLSnapshotter> = []

    static func render(html: String, width: CGFloat, css: String,
                       completion: @escaping (Result<CGImage, Error>) -> Void) {
        let s = HTMLSnapshotter(width: width, css: css)
        running.insert(s)
        s.start(html: html) { result in
            running.remove(s)
            completion(result)
        }
    }

    private init(width: CGFloat, css: String) {
        self.width = width
        scale = NSScreen.main?.backingScaleFactor ?? 2
        let config = WKWebViewConfiguration()
        // The agent's CSS comes after ours, so it can override it. In a function: a global
        // name of ours would break a page script that declares the same name.
        let js = "(()=>{const s=document.createElement('style');s.textContent=\(Self.jsString(css));"
            + "document.documentElement.prepend(s);})();"
        config.userContentController.addUserScript(
            WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 1), configuration: config)
        // No white page behind the HTML: the image keeps the page's own transparency.
        webView.setValue(false, forKey: "drawsBackground")
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: width, height: 1),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        super.init()
        webView.navigationDelegate = self
    }

    private func start(html: String, completion: @escaping (Result<CGImage, Error>) -> Void) {
        self.completion = completion
        let t = DispatchWorkItem { [weak self] in self?.finish(.failure(Failure(message: "The page did not load in time."))) }
        timeout = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: t)
        webView.loadHTMLString(html, baseURL: nil)
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            // Give scripts (charts) a moment to draw.
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.measureAndSnapshot()
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }

    private func measureAndSnapshot() {
        // Wait for the fonts first: text in a font that is still loading has other metrics.
        let js = """
            await Promise.race([document.fonts.ready, new Promise(r => setTimeout(r, 2000))]);
            return Math.ceil(Math.max(document.documentElement.scrollHeight,
                                      document.body ? document.body.scrollHeight : 0));
            """
        webView.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            let value = try? result.get()
            let height = min(max((value as? NSNumber)?.doubleValue ?? 0, 1), 4000)
            let frame = NSRect(x: 0, y: 0, width: self.width, height: height)
            self.window.setContentSize(frame.size)
            self.webView.frame = frame
            // Let the page lay out in its new height.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.snapshot(height: height) }
        }
    }

    private func snapshot(height: CGFloat) {
        let config = WKSnapshotConfiguration()
        config.rect = NSRect(x: 0, y: 0, width: width, height: height)
        config.snapshotWidth = NSNumber(value: Double(width * scale))
        webView.takeSnapshot(with: config) { [weak self] image, error in
            guard let self else { return }
            guard let image, let cg = Self.bitmap(image, width: Int(self.width * self.scale),
                                                     height: Int(height * self.scale)) else {
                self.finish(.failure(error ?? Failure(message: "The snapshot failed.")))
                return
            }
            self.finish(.success(cg))
        }
    }

    /// The image at exactly this pixel size.
    private static func bitmap(_ image: NSImage, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private func finish(_ result: Result<CGImage, Error>) {
        guard let completion else { return }
        self.completion = nil
        timeout?.cancel()
        webView.navigationDelegate = nil
        webView.stopLoading()
        window.close()
        completion(result)
    }

    private static func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return array + "[0]"
    }
}

/// The page style: the terminal's colors and fonts as CSS variables.
enum InlineImageStyle {
    /// The family name of the terminal font in the page.
    fileprivate static let fontAlias = "Shellter Terminal"

    static func css(font: CTFont?) -> String {
        let app = GhosttyApp.shared
        let bg = app.configColor("background") ?? (0x1e, 0x1e, 0x1e)
        let fg = app.configColor("foreground") ?? (0xdd, 0xdd, 0xdd)
        let palette = app.palette
        func hex(_ c: (UInt8, UInt8, UInt8)) -> String { String(format: "#%02x%02x%02x", c.0, c.1, c.2) }
        func mix(_ a: (UInt8, UInt8, UInt8), _ b: (UInt8, UInt8, UInt8), _ t: Double) -> String {
            func m(_ x: UInt8, _ y: UInt8) -> UInt8 { UInt8(Double(x) * (1 - t) + Double(y) * t) }
            return hex((m(a.0, b.0), m(a.1, b.1), m(a.2, b.2)))
        }
        func p(_ i: Int, _ fallback: (UInt8, UInt8, UInt8)) -> String { hex(palette.count > i ? palette[i] : fallback) }
        let dark = Int(bg.0) + Int(bg.1) + Int(bg.2) < 384
        let family = font.map { CTFontCopyFamilyName($0) as String }
            ?? AppearanceSettings.shared.state.fontFamily ?? FontLibrary.defaultFamily
        let size = font.map { CTFontGetSize($0) } ?? 13
        let faces = font.map(fontFaces) ?? ""
        return faces + """
        :root {
          color-scheme: \(dark ? "dark" : "light");
          --background: \(hex(bg));
          --foreground: \(hex(fg));
          --muted: \(mix(fg, bg, 0.4));
          --border: \(mix(fg, bg, 0.8));
          --card: \(mix(bg, fg, 0.06));
          --accent: \(p(4, (0x5c, 0x9c, 0xf5)));
          --red: \(p(1, (0xe0, 0x6c, 0x75)));
          --green: \(p(2, (0x98, 0xc3, 0x79)));
          --yellow: \(p(3, (0xe5, 0xc0, 0x7b)));
          --blue: \(p(4, (0x61, 0xaf, 0xef)));
          --magenta: \(p(5, (0xc6, 0x78, 0xdd)));
          --cyan: \(p(6, (0x56, 0xb6, 0xc2)));
          --chart-1: var(--blue);
          --chart-2: var(--green);
          --chart-3: var(--yellow);
          --chart-4: var(--magenta);
          --chart-5: var(--cyan);
          --chart-6: var(--red);
          --font-mono: "\(fontAlias)", "\(family)", ui-monospace, Menlo, monospace;
          --font-sans: -apple-system, system-ui, sans-serif;
          --font-size: \(String(format: "%.1f", size))px;
        }
        html, body { background: transparent !important; }
        html { color: var(--foreground); font: var(--font-size)/1.4 var(--font-mono); }
        body { margin: 0; padding: 4px 0; }
        """
    }
}

extension InlineImageStyle {
    private static var faceCache: [String: String] = [:]

    /// @font-face rules for the terminal font and its bold face, with the font files as data
    /// URLs: the web view renders in its own process, which does not see fonts that only
    /// Shellter registered.
    fileprivate static func fontFaces(_ font: CTFont) -> String {
        // Ghostty loads its default font from memory: then the file comes from the font's name.
        let font = fileURL(font) != nil ? font
            : CTFontCreateWithName(CTFontCopyPostScriptName(font), CTFontGetSize(font), nil)
        guard let regular = fileURL(font) else { return "" }
        let bold = CTFontCreateCopyWithSymbolicTraits(font, 0, nil, .traitBold, .traitBold)
        var urls: [(URL, String)] = [(regular, "normal")]
        if let bold, let url = fileURL(bold) {
            if urls.first?.0 == url {
                urls[0].1 = "100 900"   // a variable font: one file for all weights
            } else {
                urls.append((url, "bold"))
            }
        }
        return urls.map { face($0.0, weight: $0.1) }.joined()
    }

    /// The font's file, if it has one and it has the font's family (CoreText gives a
    /// fallback font for a name it does not know).
    private static func fileURL(_ font: CTFont) -> URL? {
        CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL
    }

    private static func face(_ url: URL, weight: String) -> String {
        let key = url.path + "|" + weight
        if let cached = faceCache[key] { return cached }
        let format: String
        switch url.pathExtension.lowercased() {
        case "ttf": format = "truetype"
        case "otf": format = "opentype"
        default: return ""   // e.g. a font collection (.ttc), which @font-face cannot load
        }
        guard let data = try? Data(contentsOf: url), data.count < 20 << 20 else { return "" }
        let rule = "@font-face { font-family: \"\(fontAlias)\"; font-weight: \(weight); "
            + "src: url(data:font/\(format);base64,\(data.base64EncodedString())) format(\"\(format)\"); }\n"
        faceCache[key] = rule
        return rule
    }
}

/// The Unix socket that `Shellter --mcp` talks to. One request per connection: a JSON line
/// `{"session": "<zmx session>", "html": "…"}`. The answer is a JSON line with `id`, `rows`
/// and `block`, or `error`.
final class InlineImageServer {
    private let store: SessionStore
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "shellter.inline-images", attributes: .concurrent)

    init(store: SessionStore) { self.store = store }

    func start() {
        let path = InlineImages.socketPath
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var addr = UnixSocket.address(path) else { return }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        guard ok, listen(fd, 8) == 0 else { close(fd); return }
        chmod(path, 0o600)
        listenFD = fd
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            self?.queue.async { self?.handle(client) }
        }
        src.resume()
        source = src
    }

    private func handle(_ fd: Int32) {
        guard let line = UnixSocket.readLine(fd, limit: 4 << 20),
              let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let html = json["html"] as? String else {
            reply(fd, ["error": "Bad request."])
            return
        }
        let sessionName = json["session"] as? String
        DispatchQueue.main.async { [weak self] in
            guard let self else { close(fd); return }
            MainActor.assumeIsolated {
                self.render(html: html, session: sessionName) { answer in
                    self.queue.async { self.reply(fd, answer) }
                }
            }
        }
    }

    @MainActor
    private func render(html: String, session name: String?, completion: @escaping ([String: Any]) -> Void) {
        guard let session = store.sessions.first(where: { name != nil && $0.zmxSession == name }),
              let view = session.view else {
            completion(["error": "This terminal tab is not open in Shellter."])
            return
        }
        let frame = view.inlineImageFrame
        HTMLSnapshotter.render(html: html, width: frame.width, css: InlineImageStyle.css(font: view.terminalFont)) { result in
            switch result {
            case .failure(let error):
                completion(["error": "Could not render the HTML: \(error.localizedDescription)"])
            case .success(let image):
                let id = InlineImages.newID()
                guard let dest = CGImageDestinationCreateWithURL(
                    InlineImages.cacheURL(id) as CFURL, "public.png" as CFString, 1, nil) else {
                    completion(["error": "Could not store the image."])
                    return
                }
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
                view.addInlineImage(id: id, image: image)
                let scale = view.window?.backingScaleFactor ?? 2
                let rows = max(2, Int((CGFloat(image.height) / scale / frame.rowHeight).rounded(.up)))
                completion(["id": InlineImages.hex(id), "rows": rows,
                            "block": InlineImages.block(id: id, rows: rows)])
            }
        }
    }

    private func reply(_ fd: Int32, _ object: [String: Any]) {
        if var data = try? JSONSerialization.data(withJSONObject: object) {
            data.append(0x0A)
            UnixSocket.write(fd, data)
        }
        close(fd)
    }
}

/// Small helpers for a Unix domain socket.
enum UnixSocket {
    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        return addr
    }

    static func connect(_ path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var addr = address(path) else { return nil }
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        if !ok { close(fd); return nil }
        return fd
    }

    /// Reads up to the first newline (without it), or nil.
    static func readLine(_ fd: Int32, limit: Int) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while data.count < limit {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            if let nl = buf[0..<n].firstIndex(of: 0x0A) {
                data.append(contentsOf: buf[0..<nl])
                return data
            }
            data.append(contentsOf: buf[0..<n])
        }
        return data.isEmpty ? nil : data
    }

    static func write(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n <= 0 { return }
                offset += n
            }
        }
    }
}
