import AppKit
import Combine

/// Layout choices for the sidebar (Settings → Window). Stored in UserDefaults.
final class SidebarSettings: ObservableObject {
    static let shared = SidebarSettings()

    enum GroupStyle: String, CaseIterable, Identifiable {
        case cards, lines
        var id: String { rawValue }
        var label: String { self == .cards ? "Cards" : "Lines in the project color" }
    }

    @Published var groupStyle: GroupStyle {
        didSet { UserDefaults.standard.set(groupStyle.rawValue, forKey: "SidebarGroupStyle") }
    }

    /// Tab titles in a condensed font, so more text fits in a row.
    @Published var condensedTitles: Bool {
        didSet { UserDefaults.standard.set(condensedTitles, forKey: "SidebarCondensedTitles") }
    }

    /// The order of the projects.
    @Published var projectOrder: ProjectOrder {
        didSet { UserDefaults.standard.set(projectOrder.rawValue, forKey: "SidebarProjectOrder") }
    }

    private init() {
        let d = UserDefaults.standard
        projectOrder = ProjectOrder(rawValue: d.string(forKey: "SidebarProjectOrder") ?? "") ?? .manual
        groupStyle = GroupStyle(rawValue: d.string(forKey: "SidebarGroupStyle") ?? "") ?? .cards
        condensedTitles = d.bool(forKey: "SidebarCondensedTitles")
    }
}

/// The main color of a project icon, for the group lines in the sidebar.
enum ProjectColor {
    private static let cache = NSCache<NSImage, NSColor>()

    /// `dark`: the sidebar is dark, so the color must be light enough, and the other way round.
    /// A color the user chose, or the color of a letter icon, is used as it is, so the line
    /// matches the project icon. A color taken from an image icon is made legible.
    static func of(image: NSImage?, key: String, dark: Bool) -> NSColor {
        if let custom = ProjectColors.shared.color(for: key) { return custom }
        guard image != nil else { return IconResolver.color(for: key) }
        return legible(base(image: image, key: key), onDark: dark)
    }

    private static func base(image: NSImage?, key: String) -> NSColor {
        guard let image else { return IconResolver.color(for: key) }
        if let c = cache.object(forKey: image) { return c }
        let c = dominantColor(image) ?? IconResolver.color(for: key)
        cache.setObject(c, forKey: image)
        return c
    }

    /// The strongest hue of the icon: colored pixels are sorted into hue buckets and the
    /// bucket with the most color wins. White, gray and black do not count. The result is
    /// made bright enough to read on a dark sidebar. Icons with almost no color return nil.
    private static func dominantColor(_ image: NSImage) -> NSColor? {
        let n = 32
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()

        let buckets = 12
        var weight = [Double](repeating: 0, count: buckets)
        var sum = [(h: Double, s: Double, b: Double)](repeating: (0, 0, 0), count: buckets)
        var visible = 0.0
        for x in 0..<n {
            for y in 0..<n {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      c.alphaComponent > 0.5 else { continue }
                visible += 1
                let chroma = c.saturationComponent * c.brightnessComponent
                guard chroma > 0.12 else { continue }
                let i = min(Int(c.hueComponent * Double(buckets)), buckets - 1)
                weight[i] += chroma
                sum[i].h += c.hueComponent * chroma
                sum[i].s += c.saturationComponent * chroma
                sum[i].b += c.brightnessComponent * chroma
            }
        }
        guard visible > 0, let best = weight.indices.max(by: { weight[$0] < weight[$1] }),
              weight[best] / visible > 0.02 else { return nil }
        let w = weight[best]
        let hue = sum[best].h / w
        let sat = max(sum[best].s / w, 0.35)
        let bright = sum[best].b / w
        return NSColor(hue: hue, saturation: sat, brightness: bright, alpha: 1)
    }

    /// Blue looks much darker than orange at the same brightness. On a dark sidebar, a dark
    /// color gets lighter until its relative luminance is high enough; on a light sidebar, a
    /// light color gets darker until it is low enough. The lightness changes in OKLCH, which
    /// keeps the hue and as much of the chroma as fits: mixing with white would turn a dark
    /// red into pink and a dark blue into pale blue.
    static func legible(_ color: NSColor, onDark dark: Bool) -> NSColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        func ok(_ l: Double) -> Bool { dark ? l >= 0.24 : l <= 0.28 }
        guard !ok(luminance(c)) else { return c }
        let (l0, chroma, hue) = OKLCH.from(c)
        // The lightness closest to the color's own that is legible.
        var near = l0, far = dark ? 1.0 : 0.0
        for _ in 0..<24 {
            let mid = (near + far) / 2
            if ok(luminance(OKLCH.color(l: mid, c: chroma, h: hue))) { far = mid } else { near = mid }
        }
        return OKLCH.color(l: far, c: chroma, h: hue)
    }

    static func luminance(_ c: NSColor) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }
}

/// The OKLCH color space (lightness, chroma, hue), in which equal steps look equal.
enum OKLCH {
    static func from(_ color: NSColor) -> (l: Double, c: Double, h: Double) {
        let c = color.usingColorSpace(.sRGB) ?? color
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = lin(c.redComponent), g = lin(c.greenComponent), b = lin(c.blueComponent)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (L, (A * A + B * B).squareRoot(), atan2(B, A))
    }

    /// The color with lightness `l` and hue `h`, with the chroma lowered as far as needed
    /// to stay inside sRGB.
    static func color(l: Double, c: Double, h: Double) -> NSColor {
        func rgb(_ c: Double) -> (Double, Double, Double) {
            let A = c * cos(h), B = c * sin(h)
            let l_ = pow(l + 0.3963377774 * A + 0.2158037573 * B, 3)
            let m_ = pow(l - 0.1055613458 * A - 0.0638541728 * B, 3)
            let s_ = pow(l - 0.0894841775 * A - 1.2914855480 * B, 3)
            return (4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_,
                    -1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_,
                    -0.0041960863 * l_ - 0.7034186147 * m_ + 1.7076147010 * s_)
        }
        func inside(_ v: (Double, Double, Double)) -> Bool {
            [v.0, v.1, v.2].allSatisfy { $0 >= -0.0001 && $0 <= 1.0001 }
        }
        var lo = 0.0, hi = c
        if !inside(rgb(c)) {
            for _ in 0..<20 { let mid = (lo + hi) / 2; if inside(rgb(mid)) { lo = mid } else { hi = mid } }
        } else { lo = c }
        let v = rgb(lo)
        func enc(_ x: Double) -> CGFloat {
            let x = min(max(x, 0), 1)
            return CGFloat(x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055)
        }
        return NSColor(srgbRed: enc(v.0), green: enc(v.1), blue: enc(v.2), alpha: 1)
    }
}
