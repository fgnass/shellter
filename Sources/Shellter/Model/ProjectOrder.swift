import Foundation

/// The order of the projects in the sidebar (Settings → Window).
enum ProjectOrder: String, CaseIterable, Identifiable {
    /// The user drags the projects into their order.
    case manual
    /// By name.
    case alphabetical
    /// The projects the user worked on today first, then the others; each part by name.
    /// A project only moves when it goes from one part to the other.
    case todayFirst

    var id: String { rawValue }

    var label: String {
        switch self {
        case .manual: return "Manual"
        case .alphabetical: return "Alphabetical"
        case .todayFirst: return "Today first"
        }
    }

    /// A work day starts at 4:00, so work after midnight counts for the day before.
    static let dayStartHour = 4

    /// When the work day that contains `date` started.
    static func dayStart(of date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.date(bySettingHour: dayStartHour, minute: 0, second: 0, of: date)!
        return start <= date ? start : calendar.date(byAdding: .day, value: -1, to: start)!
    }

    /// The projects in `lastWorked` that the user worked on in the work day of `now`.
    static func workedToday(_ lastWorked: [String: Date], now: Date = Date(),
                            calendar: Calendar = .current) -> Set<String> {
        let start = dayStart(of: now, calendar: calendar)
        return Set(lastWorked.filter { $0.value >= start }.keys)
    }

    /// Splits the projects into the part "Today" and the other part. Only `todayFirst` has
    /// a part "Today". `manual` keeps the order of `items`; the other orders sort by name.
    func arrange<T>(_ items: [T], name: (T) -> String, id: (T) -> String,
                    today: Set<String>) -> (today: [T], other: [T]) {
        guard self != .manual else { return ([], items) }
        let sorted = items.sorted {
            switch name($0).localizedStandardCompare(name($1)) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return id($0) < id($1)
            }
        }
        guard self == .todayFirst else { return ([], sorted) }
        return (sorted.filter { today.contains(id($0)) }, sorted.filter { !today.contains(id($0)) })
    }
}
