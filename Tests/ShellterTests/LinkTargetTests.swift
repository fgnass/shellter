import XCTest

final class LinkTargetTests: XCTestCase {
    private func url(_ link: String, existing: Set<String> = []) -> URL? {
        LinkTarget.url(for: link, cwd: "/work/app", home: "/Users/me", exists: { existing.contains($0) })
    }

    func testWebURLStaysAsItIs() {
        XCTAssertEqual(url("https://example.com/a?b=1")?.absoluteString, "https://example.com/a?b=1")
        XCTAssertEqual(url("mailto:a@b.c")?.scheme, "mailto")
    }

    func testTildeIsTheHomeFolder() {
        XCTAssertEqual(url("~/code/site/build/assets/")?.path, "/Users/me/code/site/build/assets")
        XCTAssertEqual(url("~")?.path, "/Users/me")
    }

    func testRelativePathIsInTheTabsDirectory() {
        XCTAssertEqual(url("src/main.swift")?.path, "/work/app/src/main.swift")
        XCTAssertEqual(url("../lib")?.path, "/work/lib")
    }

    func testFileURLAndAbsolutePath() {
        XCTAssertEqual(url("file:///tmp/a%20b")?.path, "/tmp/a b")
        XCTAssertEqual(url("/etc/hosts")?.path, "/etc/hosts")
    }

    func testLineAndColumnAreRemovedWhenOnlyTheFileExists() {
        XCTAssertEqual(url("src/main.swift:12:5", existing: ["/work/app/src/main.swift"])?.path,
                       "/work/app/src/main.swift")
        XCTAssertEqual(url("src/main.swift:12:5")?.path, "/work/app/src/main.swift:12:5")
    }
}
