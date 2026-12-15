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

    func testPositionAtTheEndOfTheLink() {
        let file = URL(fileURLWithPath: "/work/app/src/main.swift")
        XCTAssertEqual(LinkTarget.position(in: "src/main.swift:12:5", file: file), .init(line: 12, column: 5))
        XCTAssertEqual(LinkTarget.position(in: "(src/main.swift:12),", file: file), .init(line: 12, column: nil))
        XCTAssertNil(LinkTarget.position(in: "src/main.swift", file: file))
        XCTAssertNil(LinkTarget.position(in: "src/main.swift:0", file: file))
    }

    func testNoPositionWhenTheFileNameEndsWithIt() {
        let file = URL(fileURLWithPath: "/work/app/log:12")
        XCTAssertNil(LinkTarget.position(in: "log:12", file: file))
    }

    func testEditorURLForALine() {
        let at = LinkTarget.Position(line: 12, column: 5)
        XCTAssertEqual(EditorSettings.lineURL(bundleID: "com.microsoft.VSCode", path: "/tmp/a b.swift", position: at)?
                        .absoluteString, "vscode://file/tmp/a%20b.swift:12:5")
        XCTAssertEqual(EditorSettings.lineURL(bundleID: "dev.zed.Zed", path: "/tmp/a.swift",
                                              position: .init(line: 3, column: nil))?.absoluteString,
                       "zed://file/tmp/a.swift:3")
        XCTAssertNil(EditorSettings.lineURL(bundleID: "com.apple.dt.Xcode", path: "/tmp/a.swift", position: at))
    }

    private func resolve(_ link: String, _ lines: [String], existing: Set<String>) -> String? {
        LinkTarget.resolve(link, cwd: "/work/app", lines: lines, home: "/Users/me",
                           exists: { existing.contains($0) })?.path
    }

    func testPathBrokenOntoTheNextLine() {
        let lines = ["- /tmp/out/report_final_v", "  ersion.pdf", "- /tmp/out/summary.txt"]
        let files: Set = ["/tmp/out/report_final_version.pdf", "/tmp/out/summary.txt"]
        XCTAssertEqual(resolve("/tmp/out/report_final_v", lines, existing: files), "/tmp/out/report_final_version.pdf")
        XCTAssertEqual(resolve("ersion.pdf", lines, existing: files), "/tmp/out/report_final_version.pdf")
        XCTAssertEqual(resolve("/tmp/out/summary.txt", lines, existing: files), "/tmp/out/summary.txt")
    }

    func testTheFirstPartIsAnExistingFolder() {
        // Each line alone is a path: the first one exists, but the whole path is longer.
        let lines = ["run(cd /src && OUT=/var/cache/build-tool-and-more", "    /f3a1c9e2/output &…)"]
        let files: Set = ["/var/cache/build-tool-and-more", "/var/cache/build-tool-and-more/f3a1c9e2/output"]
        let full = "/var/cache/build-tool-and-more/f3a1c9e2/output"
        XCTAssertEqual(resolve("/var/cache/build-tool-and-more", lines, existing: files), full)
        XCTAssertEqual(resolve("OUT=/var/cache/build-tool-and-more", lines, existing: files), full)
        XCTAssertEqual(resolve("/f3a1c9e2/output", lines, existing: files), full)
    }

    func testPathInPunctuation() {
        XCTAssertEqual(resolve("(/tmp/notes.md),", ["see (/tmp/notes.md), then"], existing: ["/tmp/notes.md"]),
                       "/tmp/notes.md")
    }

    func testPathThatDoesNotExistHasNoTarget() {
        XCTAssertNil(resolve("/tmp/missing", ["/tmp/missing", "  more"], existing: []))
        XCTAssertNil(resolve("src/missing.ts:12", ["see src/missing.ts:12"], existing: []))
    }

    func testWebLinkNeedsNoFile() {
        XCTAssertEqual(LinkTarget.resolve("https://example.com/a", cwd: "/work/app", lines: [], home: "/Users/me",
                                          exists: { _ in false })?.absoluteString, "https://example.com/a")
    }

    func testTheWordUnderTheMouseComesFirst() {
        // The terminal sees one link with spaces; the click was on one of the two paths.
        let lines = ["run(cd ~/code/tool && OUT=/var/cache/build-tool-and-more", "    /f3a1c9e2/output &…)"]
        let link = "~/code/tool && OUT=/var/cache/build-tool-and-more"
        let files: Set = ["/Users/me/code/tool", "/var/cache/build-tool-and-more/f3a1c9e2/output"]
        func click(_ word: String) -> String? {
            LinkTarget.resolve(link, word: word, cwd: "/work/app", lines: lines, home: "/Users/me",
                               exists: { files.contains($0) })?.path
        }
        XCTAssertEqual(click("~/code/tool"), "/Users/me/code/tool")
        XCTAssertEqual(click("OUT=/var/cache/build-tool-and-more"), "/var/cache/build-tool-and-more/f3a1c9e2/output")
    }

    func testPathWithSpacesAroundTheClickedWord() {
        let file = "/work/app/plans/Quarterly Garden Plan.key"
        let exists: (String) -> Bool = { $0 == file || $0 == "/work/app/plans" }
        let lines = ["The file is plans/Quarterly Garden Plan.key. The old one is gone."]
        for word in ["plans/Quarterly", "Garden", "Plan.key."] {
            XCTAssertEqual(LinkTarget.spacedPath(around: word, in: lines, cwd: "/work/app",
                                                 home: "/Users/me", exists: exists)?.path, file, word)
        }
        XCTAssertNil(LinkTarget.spacedPath(around: "old", in: lines, cwd: "/work/app",
                                           home: "/Users/me", exists: exists))
    }

    func testAbsolutePathWithSpaces() {
        let file = "/Users/me/Notes/Trip to Lisbon.md"
        let lines = ["Saved to \"/Users/me/Notes/Trip to Lisbon.md\"."]
        XCTAssertEqual(LinkTarget.spacedPath(around: "Lisbon.md", in: lines, cwd: "/work",
                                             home: "/Users/me", exists: { $0 == file })?.path, file)
    }
}
