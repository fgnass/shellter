import XCTest

final class CPULoadTests: XCTestCase {
    private let sec: UInt64 = 1_000_000_000
    private let names: [pid_t: String] = [10: "busyloop", 11: "helper"]

    /// Feeds one poll every 2 s; `perPoll` is the CPU time each process used since the last poll.
    private func run(_ load: inout CPULoad, polls: Int, perPoll: [pid_t: UInt64],
                     times: inout [pid_t: UInt64], clock: inout TimeInterval) {
        for _ in 0..<polls {
            for (pid, t) in perPoll { times[pid, default: 0] += t }
            clock += 2
            load.update(times: times, names: names, at: clock)
        }
    }

    func testShortLoadDoesNotCount() {
        var load = CPULoad(), times: [pid_t: UInt64] = [10: 0], clock: TimeInterval = 0
        load.update(times: times, names: names, at: clock)
        run(&load, polls: 10, perPoll: [10: 2 * sec], times: &times, clock: &clock)   // 20 s at 100 %
        XCTAssertNil(load.hog)
    }

    func testSustainedLoadReportsTopProcessAndTotal() {
        var load = CPULoad(), times: [pid_t: UInt64] = [10: 0, 11: 0], clock: TimeInterval = 0
        load.update(times: times, names: names, at: clock)
        run(&load, polls: 16, perPoll: [10: 2 * sec, 11: sec], times: &times, clock: &clock)
        XCTAssertEqual(load.hog, CPUHog(name: "busyloop", percent: 150))
    }

    func testHogStaysUntilLoadDropsBelowLow() {
        var load = CPULoad(), times: [pid_t: UInt64] = [10: 0], clock: TimeInterval = 0
        load.update(times: times, names: names, at: clock)
        run(&load, polls: 16, perPoll: [10: 2 * sec], times: &times, clock: &clock)
        run(&load, polls: 1, perPoll: [10: sec], times: &times, clock: &clock)         // 50 %
        XCTAssertEqual(load.hog?.percent, 50)
        run(&load, polls: 1, perPoll: [10: sec / 10], times: &times, clock: &clock)    // 5 %
        XCTAssertNil(load.hog)
    }

    func testNewAndReusedPIDsAreIgnored() {
        var load = CPULoad(), clock: TimeInterval = 0
        load.update(times: [10: 50 * sec], names: names, at: clock)
        // PID 10 is a new process with less CPU time, PID 11 is new: no load can be measured.
        var times: [pid_t: UInt64] = [10: sec, 11: 100 * sec]
        run(&load, polls: 1, perPoll: [:], times: &times, clock: &clock)
        XCTAssertNil(load.hog)
    }
}
