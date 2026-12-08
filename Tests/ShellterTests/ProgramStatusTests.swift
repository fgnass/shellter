import XCTest

final class ProgramStatusTests: XCTestCase {
    func testReportReplacesRecord() {
        var r = ProgramStatusRecords()
        r.apply(id: "", ProgramStatus(state: .working, progress: 40))
        r.apply(id: "", ProgramStatus(state: .done))
        XCTAssertEqual(r.summary, ProgramStatus(state: .done))
    }

    func testClearRemovesRecordAndChildren() {
        var r = ProgramStatusRecords()
        r.apply(id: "build", ProgramStatus(state: .working))
        r.apply(id: "build/lint", ProgramStatus(state: .failed))
        r.apply(id: "builder", ProgramStatus(state: .idle))
        r.apply(id: "build", nil)
        XCTAssertEqual(r.records.keys.sorted(), ["builder"])
        r.apply(id: "", nil)
        XCTAssertTrue(r.isEmpty)
    }

    func testSummaryPrefersBlockedThenFailedThenWorking() {
        var r = ProgramStatusRecords()
        r.apply(id: "", ProgramStatus(state: .working))
        r.apply(id: "tests", ProgramStatus(state: .failed))
        XCTAssertEqual(r.summary?.state, .failed)
        r.apply(id: "deploy", ProgramStatus(state: .blocked, kind: .auth))
        XCTAssertEqual(r.summary, ProgramStatus(state: .blocked, kind: .auth))
    }

    func testSummaryPrefersRootAmongEqualStates() {
        var r = ProgramStatusRecords()
        r.apply(id: "sub/a", ProgramStatus(state: .working, message: "child"))
        r.apply(id: "", ProgramStatus(state: .working, message: "root"))
        r.apply(id: "sub", ProgramStatus(state: .working, message: "parent"))
        XCTAssertEqual(r.summary?.message, "root")
    }

    func testRemoveWorkingKeepsTheOtherStates() {
        var r = ProgramStatusRecords()
        r.apply(id: "", ProgramStatus(state: .working))
        r.apply(id: "helper", ProgramStatus(state: .blocked, kind: .question))
        r.remove([.working])
        XCTAssertEqual(r.summary?.state, .blocked)
        r.apply(id: "helper", nil)
        r.apply(id: "", ProgramStatus(state: .working))
        r.remove([.working])
        XCTAssertTrue(r.isEmpty)
    }

    func testPromptKeepsDoneAndError() {
        var r = ProgramStatusRecords()
        r.apply(id: "build", ProgramStatus(state: .failed))
        r.apply(id: "deploy", ProgramStatus(state: .blocked, kind: .auth))
        r.apply(id: "", ProgramStatus(state: .working))
        r.remove([.working, .blocked, .idle])
        XCTAssertEqual(r.summary?.state, .failed)
        r.remove([.done, .failed])
        XCTAssertTrue(r.isEmpty)
    }
}
