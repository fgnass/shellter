import Foundation

/// A tab whose processes use much CPU for some time, e.g. a build in a loop or a hung tool.
struct CPUHog: Equatable {
    /// The process that uses the most CPU.
    var name: String
    /// All processes of the tab together, in percent of one core (can be above 100).
    var percent: Int
}

/// Measures the CPU use of a tab's processes from one poll to the next.
/// It reports a hog only after the load stayed high for some time, so a short build does not count.
struct CPULoad {
    /// Percent of one core from which the load counts as high.
    static let high = 80.0
    /// Below this, a reported hog ends. Between `low` and `high`, nothing changes.
    static let low = 40.0
    /// The load must stay high this long before the tab shows it.
    static let sustain: TimeInterval = 30

    private var lastTimes: [pid_t: UInt64] = [:]
    private var lastAt: TimeInterval?
    private var highSince: TimeInterval?
    private(set) var hog: CPUHog?

    /// `times`: CPU time of each process in nanoseconds; `at`: when they were read, in seconds.
    /// Returns the current hog, or nil.
    @discardableResult
    mutating func update(times: [pid_t: UInt64], names: [pid_t: String], at: TimeInterval) -> CPUHog? {
        defer { lastTimes = times; lastAt = at }
        guard let lastAt, at > lastAt else { return hog }
        let wall = (at - lastAt) * 1e9
        var total = 0.0
        var top: (pid: pid_t, percent: Double)?
        for (pid, t) in times {
            // A new process has no earlier value; a reused PID can have a smaller one.
            guard let old = lastTimes[pid], t >= old else { continue }
            let percent = Double(t - old) / wall * 100
            total += percent
            if percent > (top?.percent ?? -1) { top = (pid, percent) }
        }
        if total >= Self.high {
            if highSince == nil { highSince = lastAt }
        } else if total < Self.low || hog == nil {
            highSince = nil
        }
        if let since = highSince, at - since >= Self.sustain, let top {
            hog = CPUHog(name: names[top.pid] ?? "", percent: Int(total.rounded()))
        } else if highSince == nil {
            hog = nil
        }
        return hog
    }
}
