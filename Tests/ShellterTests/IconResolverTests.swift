import XCTest

final class IconResolverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IconResolverTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    @discardableResult
    private func svg(_ path: String, _ w: Int, _ h: Int) throws -> URL {
        let url = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(w)" height="\(h)" viewBox="0 0 \(w) \(h)">\
        <rect width="\(w)" height="\(h)" fill="red"/></svg>
        """.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func icon(_ root: URL) -> String? {
        let done = expectation(description: "icon")
        var name: String?
        IconResolver.shared.directoryIcon(for: root.path) { img in
            name = img.map { _ in "found" }
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return name
    }

    func testBrandFolderPrefersASquareImageForALightBackground() throws {
        let wide = try svg("logos/Logo colored.svg", 600, 100)
        let negative = try svg("logos/Mark negative.svg", 100, 100)
        let square = try svg("logos/Mark.svg", 128, 128)
        let variant = try svg("logos/Mark positive colored.svg", 180, 180)
        let best = IconResolver.bestBrandImage([wide, negative, variant, square])
        XCTAssertEqual(best?.url, square)
    }

    func testBrandFolderIsFound() throws {
        try svg("assets/brand/Mark.svg", 64, 64)
        XCTAssertNotNil(icon(dir))
    }

    func testNestedRepositoriesAreSkipped() throws {
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("client/.git"),
                                                withIntermediateDirectories: true)
        try svg("client/public/favicon.svg", 32, 32)
        XCTAssertNil(icon(dir))
    }

    func testNoFinderIconOnAPlainFolder() {
        XCTAssertNil(IconResolver.finderIconSettings(dir.path))
    }
}
