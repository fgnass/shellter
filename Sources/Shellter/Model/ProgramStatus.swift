import Foundation

/// A status report from a program (OSC 7501, the program status protocol): what it does,
/// or what it needs from the user. libghostty parses and checks the report.
struct ProgramStatus: Equatable {
    enum State: Hashable { case idle, working, done, blocked, failed }
    /// What a blocked program needs.
    enum Kind: Equatable { case permission, question, auth }

    var state: State
    var kind: Kind? = nil
    /// 0…100, nil when the program has no percentage.
    var progress: Int? = nil
    /// One line for people: what the program does or waits for.
    var message: String? = nil
}

/// The status records of one tab. A program can report several records (e.g. one per
/// subagent): the id names the record, "" is the program itself. `a/b` is a child of `a`.
struct ProgramStatusRecords: Equatable {
    private(set) var records: [String: ProgramStatus] = [:]

    var isEmpty: Bool { records.isEmpty }

    /// A report replaces its record. `nil` (state=clear) removes the record and its children;
    /// without an id it removes all records.
    mutating func apply(id: String, _ status: ProgramStatus?) {
        guard let status else {
            if id.isEmpty { records = [:]; return }
            records = records.filter { key, _ in key != id && !key.hasPrefix(id + "/") }
            return
        }
        records[id] = status
    }

    mutating func removeAll() { records = [:] }

    /// Removes the records in one of `states`.
    mutating func remove(_ states: Set<ProgramStatus.State>) {
        records = records.filter { !states.contains($0.value.state) }
    }

    /// The record that matters most for the tab: blocked, then failed, then working.
    /// Among records of the same state, the program itself ("") first.
    var summary: ProgramStatus? {
        func rank(_ s: ProgramStatus.State) -> Int {
            switch s {
            case .blocked: return 4
            case .failed: return 3
            case .working: return 2
            case .done: return 1
            case .idle: return 0
            }
        }
        return records.max { a, b in
            let ra = rank(a.value.state), rb = rank(b.value.state)
            if ra != rb { return ra < rb }
            // Same state: a shorter id counts as more (the root "" most).
            return a.key.count > b.key.count
        }?.value
    }
}
