import AppKit

/// Finds icons for projects (files in the directory) and for local web servers (favicons).
final class IconResolver {
    static let shared = IconResolver()

    private let queue = DispatchQueue(label: "shellter.icons", qos: .utility)
    private struct DirEntry {
        var image: NSImage?
        var source: URL?
        var modified: Date?
        /// The Finder's custom icon settings of the folder, when the icon comes from there.
        var finder: Data?
        var checked: Date
    }
    private var dirCache: [String: DirEntry] = [:]
    private var serverCache: [UInt16: (image: NSImage?, time: Date)] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        c.timeoutIntervalForResource = 4
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    // MARK: Project root

    /// The Git root of `path`, or `path` itself.
    static func projectRoot(for path: String) -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var url = URL(fileURLWithPath: path).standardizedFileURL
        while url.path != "/" && url.path != home {
            if fm.fileExists(atPath: url.appendingPathComponent(".git").path) { return url.path }
            url.deleteLastPathComponent()
        }
        return path
    }

    // MARK: Directory icons

    private static let candidates = [
        "favicon.svg", "favicon.png", "favicon.ico",
        "public/favicon.svg", "public/favicon.png", "public/favicon.ico", "public/apple-touch-icon.png",
        "static/favicon.svg", "static/favicon.png", "static/favicon.ico",
        "app/icon.svg", "app/icon.png", "app/favicon.ico", "app/apple-icon.png",
        "src/app/icon.svg", "src/app/icon.png", "src/app/favicon.ico",
        "src/favicon.svg", "src/favicon.ico", "web/favicon.png", "site/favicon.svg", "site/favicon.ico",
        "assets/icon.svg", "assets/icon.png", "assets/logo.svg", "assets/logo.png",
        "resources/icon.png", "build/icon.png", "build/icon.icns",
        "icon.svg", "icon.png", "icon.icns", "logo.svg", "logo.png",
        ".github/logo.svg", ".github/logo.png", "docs/logo.svg", "docs/logo.png",
    ]

    private static let skipDirs: Set<String> = [
        "node_modules", ".git", "dist", "build", "vendor", "Pods", "DerivedData", ".next",
        ".nuxt", ".svelte-kit", "target", ".venv", "venv", "__pycache__", "coverage", ".turbo",
    ]

    /// The icon of a project directory. A cached icon stays valid while its file has the same
    /// modification date; after a change (or when no icon was found) the directory is searched
    /// again, at most once in `recheck` seconds.
    func directoryIcon(for root: String, recheck: TimeInterval = 5,
                       completion: @escaping (NSImage?) -> Void) {
        queue.async {
            let now = Date()
            if let e = self.dirCache[root] {
                if now.timeIntervalSince(e.checked) < recheck {
                    DispatchQueue.main.async { completion(e.image) }
                    return
                }
                let finder = Self.finderIconSettings(root)
                if finder != e.finder {
                    // Set, changed or removed in the Finder: search again below.
                } else if finder != nil {
                    self.dirCache[root]?.checked = now
                    DispatchQueue.main.async { completion(e.image) }
                    return
                } else if let src = e.source, Self.modified(src) == e.modified {
                    self.dirCache[root]?.checked = now
                    DispatchQueue.main.async { completion(e.image) }
                    return
                }
                if e.source == nil, now.timeIntervalSince(e.checked) < 30 {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
            }
            if let finder = Self.finderIconSettings(root) {
                let image = NSWorkspace.shared.icon(forFile: root)
                self.dirCache[root] = DirEntry(image: image, finder: finder, checked: now)
                DispatchQueue.main.async { completion(image) }
                return
            }
            let found = Self.findDirectoryIcon(root)
            self.dirCache[root] = DirEntry(image: found?.image, source: found?.url,
                                           modified: found.flatMap { Self.modified($0.url) }, checked: now)
            DispatchQueue.main.async { completion(found?.image) }
        }
    }

    func invalidateDirectoryIcon(_ root: String) {
        queue.async { self.dirCache[root] = nil }
    }

    /// The settings of a custom folder icon from the Finder, nil when the folder has none:
    /// the symbol or emoji (macOS 26 and later), or a custom icon image (the "Icon\r" file).
    /// The user chose this icon for the folder, so it comes before all icons in the folder.
    static func finderIconSettings(_ path: String) -> Data? {
        if let data = xattr(path, "com.apple.icon.folder#S"), !data.isEmpty { return data }
        // FinderInfo flags (bytes 8-9, big endian): 0x0400 is kHasCustomIcon.
        if let info = xattr(path, "com.apple.FinderInfo"), info.count >= 10, info[8] & 0x04 != 0 {
            let icon = (path as NSString).appendingPathComponent("Icon\r")
            let date = (try? FileManager.default.attributesOfItem(atPath: icon))?[.modificationDate] as? Date
            return info + Data(String(date?.timeIntervalSince1970 ?? 0).utf8)
        }
        return nil
    }

    private static func xattr(_ path: String, _ name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        return read == size ? data : nil
    }

    /// The modification date of a file, or the newest one inside a folder (`.icon` documents).
    private static func modified(_ url: URL) -> Date? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { return nil }
        var newest = attrs[.modificationDate] as? Date
        if attrs[.type] as? FileAttributeType == .typeDirectory,
           let e = fm.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let f as URL in e {
                if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   newest == nil || d > newest! { newest = d }
            }
        }
        return newest
    }

    private static func findDirectoryIcon(_ root: String) -> (image: NSImage, url: URL)? {
        let base = URL(fileURLWithPath: root)
        let fm = FileManager.default
        for rel in candidates {
            let url = base.appendingPathComponent(rel)
            if fm.fileExists(atPath: url.path), let img = loadImage(url) { return (img, url) }
        }
        // Shallow search for favicons, app icons and Xcode asset catalogs.
        var best: (url: URL, score: Int)?
        // Images in a folder for brand assets ("logos", "brand", ...): used when nothing better is found.
        var brand: [URL] = []
        var visited = 0
        func walk(_ dir: URL, depth: Int, inBrand: Bool = false) {
            guard depth <= 4, visited < 4000,
                  let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles]) else { return }
            for item in items {
                visited += 1
                let name = item.lastPathComponent
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    if name.hasSuffix(".appiconset") {
                        if let png = largestPNG(in: item) { consider(png, score: 90) }
                        continue
                    }
                    if name.hasSuffix(".icon") {
                        consider(item, score: 92)   // Icon Composer document
                        continue
                    }
                    // A nested repository is a project of its own, with its own icon.
                    if !skipDirs.contains(name) && !name.hasSuffix(".app")
                        && !fm.fileExists(atPath: item.appendingPathComponent(".git").path) {
                        walk(item, depth: depth + 1, inBrand: inBrand || brandDirs.contains(name.lowercased()))
                    }
                    continue
                }
                let lower = name.lowercased()
                if inBrand && brand.count < 60 && imageExtensions.contains(item.pathExtension.lowercased()) {
                    brand.append(item)
                }
                if lower.hasPrefix("favicon.") { consider(item, score: 100 - depth) }
                else if lower.hasPrefix("apple-touch-icon") && lower.hasSuffix(".png") { consider(item, score: 95 - depth) }
                else if lower.hasSuffix(".icns") { consider(item, score: 80 - depth) }
                else if lower == "icon.png" || lower == "icon.svg" || lower == "logo.svg" { consider(item, score: 70 - depth) }
            }
        }
        func consider(_ url: URL, score: Int) {
            if best == nil || score > best!.score { best = (url, score) }
        }
        walk(base, depth: 0)
        if let best, let img = loadImage(best.url) { return (img, best.url) }
        return bestBrandImage(brand)
    }

    private static let brandDirs: Set<String> = [
        "logo", "logos", "brand", "branding", "brand-assets", "identity",
    ]
    private static let imageExtensions: Set<String> = ["svg", "png", "icns", "ico", "pdf"]

    /// The image of a brand folder that works best as a small square icon: square before wide,
    /// for a light background before a dark one ("negative", "white"), vector before bitmap,
    /// the basic variant (the shortest name) before the others.
    static func bestBrandImage(_ urls: [URL]) -> (image: NSImage, url: URL)? {
        let dark = ["negative", "white", "inverse", "inverted", "light on dark", "on-dark", "on dark"]
        let ranked: [(image: NSImage, url: URL, key: [Int])] = urls.compactMap { url in
            guard let img = loadImage(url) else { return nil }
            let ratio = img.size.width / max(img.size.height, 1)
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            return (img, url, [
                ratio > 0.8 && ratio < 1.25 ? 0 : 1,
                dark.contains { name.contains($0) } ? 1 : 0,
                url.pathExtension.lowercased() == "svg" ? 0 : 1,
                name.count,
            ])
        }
        guard let best = ranked.min(by: { $0.key.lexicographicallyPrecedes($1.key) }) else { return nil }
        return (best.image, best.url)
    }

    private static func largestPNG(in dir: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "png" }
            .max { a, b in
                let sa = (try? a.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let sb = (try? b.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return sa < sb
            }
    }

    private static func loadImage(_ url: URL) -> NSImage? {
        if url.pathExtension == "icon" { return IconComposerRenderer.render(url) }
        // Read the bytes: `NSImage(contentsOf:)` may return an image that AppKit cached for the
        // path, so a replaced icon file would keep showing the old image.
        let img = (try? Data(contentsOf: url)).flatMap { NSImage(data: $0) } ?? NSImage(contentsOf: url)
        guard let img, img.isValid, img.size.width > 0 else { return nil }
        return img
    }

    // MARK: Server favicons

    /// Tries the given ports in order and returns the first favicon found.
    func serverIcon(ports: [UInt16], completion: @escaping (NSImage?, UInt16?) -> Void) {
        queue.async {
            var pending = ports.filter { $0 >= 1024 }
            func next() {
                guard let port = pending.first else {
                    DispatchQueue.main.async { completion(nil, nil) }
                    return
                }
                pending.removeFirst()
                if let c = self.serverCache[port], Date().timeIntervalSince(c.time) < (c.image == nil ? 20 : 120) {
                    if let img = c.image { DispatchQueue.main.async { completion(img, port) } } else { next() }
                    return
                }
                self.fetchFavicon(port: port) { img in
                    self.queue.async {
                        self.serverCache[port] = (img, Date())
                        if let img { DispatchQueue.main.async { completion(img, port) } } else { next() }
                    }
                }
            }
            next()
        }
    }

    private func fetchFavicon(port: UInt16, completion: @escaping (NSImage?) -> Void) {
        let base = URL(string: "http://localhost:\(port)/")!
        session.dataTask(with: base) { data, response, _ in
            guard let http = response as? HTTPURLResponse else { return completion(nil) }
            var urls: [URL] = []
            if let data, let html = String(data: data.prefix(256_000), encoding: .utf8),
               (http.mimeType ?? "").contains("html") {
                urls = Self.iconLinks(in: html, base: http.url ?? base)
            }
            urls.append(base.appendingPathComponent("favicon.ico"))
            self.fetchFirstImage(urls, completion: completion)
        }.resume()
    }

    private func fetchFirstImage(_ urls: [URL], completion: @escaping (NSImage?) -> Void) {
        guard let url = urls.first else { return completion(nil) }
        session.dataTask(with: url) { data, response, _ in
            if let data, (response as? HTTPURLResponse)?.statusCode == 200,
               let img = NSImage(data: data), img.isValid, img.size.width > 0 {
                return completion(img)
            }
            self.fetchFirstImage(Array(urls.dropFirst()), completion: completion)
        }.resume()
    }

    /// Extracts `<link rel="...icon..." href="...">` URLs, best first.
    static func iconLinks(in html: String, base: URL) -> [URL] {
        guard let tagRe = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return [] }
        let ns = html as NSString
        var found: [(url: URL, score: Int)] = []
        for m in tagRe.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range)
            guard let rel = attr("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  !rel.contains("mask-icon"),
                  let href = attr("href", in: tag),
                  let url = URL(string: href, relativeTo: base)?.absoluteURL else { continue }
            var score = 0
            let type = attr("type", in: tag)?.lowercased() ?? ""
            if type.contains("svg") || href.lowercased().hasSuffix(".svg") { score += 1000 }
            if rel.contains("apple-touch-icon") { score += 500 }
            if let sizes = attr("sizes", in: tag), let n = Int(sizes.split(separator: "x").first ?? "") { score += n }
            found.append((url, score))
        }
        return found.sorted { $0.score > $1.score }.map(\.url)
    }

    private static func attr(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length))
        else { return nil }
        for i in 1...3 where m.range(at: i).location != NSNotFound {
            return (tag as NSString).substring(with: m.range(at: i))
        }
        return nil
    }

    // MARK: Contrast

    /// The tone of an icon with a transparent background, nil when the icon fills its square
    /// or has no clear tone. A dark logo on a transparent background is hard to see on a dark
    /// sidebar, a white one on a light sidebar.
    enum Tone { case dark, light }

    private static let toneCache = NSCache<NSImage, NSNumber>()

    static func tone(of image: NSImage) -> Tone? {
        if let n = toneCache.object(forKey: image) { return Tone(n.intValue) }
        let t = measureTone(image)
        toneCache.setObject(NSNumber(value: t == .dark ? 1 : t == .light ? 2 : 0), forKey: image)
        return t
    }

    private static func measureTone(_ image: NSImage) -> Tone? {
        let n = 32
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        // Drawn like the sidebar draws it: fit into the square, keep the aspect ratio.
        let size = image.size
        let scale = CGFloat(n) / max(size.width, size.height, 1)
        let w = size.width * scale, h = size.height * scale
        image.draw(in: NSRect(x: (CGFloat(n) - w) / 2, y: (CGFloat(n) - h) / 2, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: n * n * 4)

        var opaque = 0, dark = 0, light = 0
        var minX = n, maxX = -1, minY = n, maxY = -1
        for i in 0..<(n * n) {
            let a = Double(px[i * 4 + 3]) / 255
            guard a > 0.5 else { continue }
            opaque += 1
            minX = min(minX, i % n); maxX = max(maxX, i % n)
            minY = min(minY, i / n); maxY = max(maxY, i / n)
            // Premultiplied: divide by alpha for the color of the pixel.
            let l = (0.2126 * Double(px[i * 4]) + 0.7152 * Double(px[i * 4 + 1])
                     + 0.0722 * Double(px[i * 4 + 2])) / 255 / a
            if l < 0.25 { dark += 1 } else if l > 0.85 { light += 1 }
        }
        // A shape that fills most of its square (an app icon, a badge) brings its own background.
        guard opaque > 0, Double(opaque) / Double(n * n) < 0.6 else { return nil }
        // An app icon has a margin around it, but its shape is solid and about square: it fills
        // its own bounding box, and the box covers a large part of the image. A thin bar is a mark.
        let bw = maxX - minX + 1, bh = maxY - minY + 1, box = bw * bh
        let square = Double(min(bw, bh)) / Double(max(bw, bh)) >= 0.8
        let solid = Double(opaque) / Double(box) >= 0.75
        guard !(solid && square && Double(box) / Double(n * n) >= 0.25) else { return nil }
        if Double(dark) / Double(opaque) >= 0.6 { return .dark }
        if Double(light) / Double(opaque) >= 0.85 { return .light }
        return nil
    }

    // MARK: Fallback

    static func color(for key: String) -> NSColor {
        var hash: UInt64 = 5381
        for b in key.utf8 { hash = (hash &* 33) &+ UInt64(b) }
        return NSColor(hue: CGFloat(hash % 360) / 360, saturation: 0.55, brightness: 0.75, alpha: 1)
    }
}

/// Draws an Icon Composer document (`.icon` folder): the fill from `icon.json`, then the
/// layer images of each group, bottom to top, in the rounded macOS icon shape. Glass
/// effects are left out; at sidebar size they do not show.
private extension IconResolver.Tone {
    init?(_ n: Int) {
        switch n {
        case 1: self = .dark
        case 2: self = .light
        default: return nil
        }
    }
}

enum IconComposerRenderer {
    static func render(_ url: URL, size: CGFloat = 128) -> NSImage? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("icon.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let assets = url.appendingPathComponent("Assets")
        let groups = json["groups"] as? [[String: Any]] ?? []
        // In icon.json the first group and the first layer are on top.
        let layers: [NSImage] = groups.reversed().flatMap { group -> [NSImage] in
            let list = (group["layers"] as? [[String: Any]] ?? []).reversed()
            return list.compactMap { layer in
                if layer["hidden"] as? Bool == true { return nil }
                guard let name = layer["image-name"] as? String else { return nil }
                return NSImage(contentsOf: assets.appendingPathComponent(name))
            }
        }
        guard !layers.isEmpty else { return nil }

        let fill = json["fill"] as? [String: Any]
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: size * 0.225, yRadius: size * 0.225).addClip()
            if let stops = fill?["linear-gradient"] as? [String],
               let gradient = NSGradient(colors: stops.compactMap(color)) {
                gradient.draw(in: rect, angle: -90)
            } else if let solid = (fill?["solid"] as? String).flatMap(color) {
                solid.setFill()
                rect.fill()
            } else {
                NSColor.white.setFill()
                rect.fill()
            }
            for layer in layers { layer.draw(in: rect) }
            return true
        }
    }

    /// Parses "srgb:0.1,0.2,0.3,1.0" (also display-p3, extended-srgb, extended-gray).
    private static func color(_ s: String) -> NSColor? {
        let parts = s.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let v = parts[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        switch (parts[0], v.count) {
        case ("display-p3", 4): return NSColor(displayP3Red: v[0], green: v[1], blue: v[2], alpha: v[3])
        case (_, 4): return NSColor(srgbRed: v[0], green: v[1], blue: v[2], alpha: v[3])
        case (_, 2): return NSColor(white: v[0], alpha: v[1])
        default: return nil
        }
    }
}
