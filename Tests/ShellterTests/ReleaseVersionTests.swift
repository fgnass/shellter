import XCTest

final class ReleaseVersionTests: XCTestCase {
    func testParsesTags() {
        XCTAssertEqual(ReleaseVersion("v0.3.0")?.parts, [0, 3, 0])
        XCTAssertEqual(ReleaseVersion("1.12")?.parts, [1, 12])
        XCTAssertEqual(ReleaseVersion("v2.0.1-beta.1")?.parts, [2, 0, 1])
        XCTAssertNil(ReleaseVersion("nightly"))
        XCTAssertNil(ReleaseVersion("v1..2"))
        XCTAssertNil(ReleaseVersion(""))
    }

    func testComparesNumerically() {
        let v = { ReleaseVersion($0)! }
        XCTAssertLessThan(v("0.9.0"), v("0.10.0"))
        XCTAssertLessThan(v("0.3.0"), v("0.3.1"))
        XCTAssertLessThan(v("0.3.9"), v("1.0.0"))
        XCTAssertEqual(v("1.2"), v("1.2.0"))
        XCTAssertFalse(v("0.4.0") < v("0.3.5"))
    }
}
