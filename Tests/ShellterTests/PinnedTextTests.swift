import XCTest

final class PinnedTextTests: XCTestCase {
    private func plain(_ vt: String, firstColumn: Int = 0) -> String? {
        PinnedText.make(vt: vt, firstColumn: firstColumn).map(PinnedText.plain)
    }

    func testRemovesSharedIndentation() {
        XCTAssertEqual(plain("    alpha\n      beta\n    gamma"), "alpha\n  beta\ngamma")
    }

    func testFirstLineKeepsItsColumn() {
        // The selection starts in column 4, after "  ⏺ ".
        XCTAssertEqual(plain("Step one\n    Step two\n      detail", firstColumn: 4),
                       "Step one\nStep two\n  detail")
    }

    func testTrimsEmptyLinesAndTrailingSpaces() {
        XCTAssertEqual(plain("\n\n  first   \n\n  second\t\n\n"), "first\n\nsecond")
    }

    func testEmptySelectionGivesNil() {
        XCTAssertNil(plain("  \n \n"))
        XCTAssertNil(plain("\u{1B}[0m \u{1B}[0m\n"))
    }

    func testParsesColorsAndAttributes() {
        let lines = PinnedText.parse("a\u{1B}[1;31mb\u{1B}[0m\u{1B}[38;2;1;2;3mc\u{1B}[48;5;200md\u{1B}[0m")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0], [
            StyledRun(text: "a", style: TermStyle()),
            StyledRun(text: "b", style: TermStyle(foreground: .palette(1), bold: true)),
            StyledRun(text: "c", style: TermStyle(foreground: .rgb(1, 2, 3))),
            StyledRun(text: "d", style: TermStyle(foreground: .rgb(1, 2, 3), background: .palette(200))),
        ])
    }

    func testCursorForwardBecomesSpacesAndOtherSequencesAreDropped() {
        let vt = "\u{1B}]8;;https://example.com\u{1B}\\x\u{1B}]8;;\u{1B}\\\u{1B}[3X\u{1B}[3Cy\u{1B}[?25l"
        XCTAssertEqual(PinnedText.plain(PinnedText.parse(vt)), "x   y")
    }

    func testIndentationWithStylesIsRemoved() {
        let vt = "  \u{1B}[32m+ added\u{1B}[0m\n  \u{1B}[31m- removed\u{1B}[0m"
        let lines = PinnedText.make(vt: vt)!
        XCTAssertEqual(lines[0], [StyledRun(text: "+ added", style: TermStyle(foreground: .palette(2)))])
        XCTAssertEqual(lines[1], [StyledRun(text: "- removed", style: TermStyle(foreground: .palette(1)))])
    }
}
