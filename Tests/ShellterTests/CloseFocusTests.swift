import XCTest

final class CloseFocusTests: XCTestCase {
    private let groups = [["a1", "a2"], ["b1", "b2", "b3"], ["c1"]]

    private func next(_ selected: String, _ closing: Set<String>) -> String? {
        CloseFocus.next(after: selected, closing: closing, groups: groups)
    }

    func testTabAboveInSameProject() {
        XCTAssertEqual(next("b3", ["b3"]), "b2")
        XCTAssertEqual(next("b2", ["b2"]), "b1")
    }

    func testFirstTabGoesToTabBelowInSameProject() {
        XCTAssertEqual(next("b1", ["b1"]), "b2")
    }

    func testClosedProjectGoesToLastTabOfProjectAbove() {
        XCTAssertEqual(next("b2", ["b1", "b2", "b3"]), "a2")
        XCTAssertEqual(next("c1", ["c1"]), "b3")
    }

    func testFirstProjectGoesToFirstTabOfProjectBelow() {
        XCTAssertEqual(next("a1", ["a1", "a2"]), "b1")
    }

    func testSkipsClosingTabs() {
        XCTAssertEqual(next("b3", ["b2", "b3"]), "b1")
        XCTAssertEqual(next("c1", ["c1", "b3"]), "b2")
    }

    func testLastTab() {
        XCTAssertNil(CloseFocus.next(after: "a", closing: ["a"], groups: [["a"]]))
    }
}
