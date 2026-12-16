import XCTest

final class ProjectOrderTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2030, month: 3, day: day, hour: hour, minute: minute))!
    }

    private let projects = [("/p/zebra", "zebra"), ("/p/Apple", "Apple"), ("/p/mango", "mango"),
                            ("/q/mango", "mango"), ("/p/item10", "item10"), ("/p/item9", "item9")]

    private func arrange(_ order: ProjectOrder, today: Set<String> = []) -> (today: [String], other: [String]) {
        let r = order.arrange(projects, name: { $0.1 }, id: { $0.0 }, today: today)
        return (r.today.map(\.0), r.other.map(\.0))
    }

    func testManualKeepsTheOrder() {
        let r = arrange(.manual, today: ["/p/zebra"])
        XCTAssertEqual(r.today, [])
        XCTAssertEqual(r.other, projects.map(\.0))
    }

    func testAlphabeticalSortsLikeTheFinder() {
        let r = arrange(.alphabetical, today: ["/p/zebra"])
        XCTAssertEqual(r.today, [])
        XCTAssertEqual(r.other, ["/p/Apple", "/p/item9", "/p/item10", "/p/mango", "/q/mango", "/p/zebra"])
    }

    func testTodayFirstSortsBothPartsByName() {
        let r = arrange(.todayFirst, today: ["/p/zebra", "/p/item10", "/gone"])
        XCTAssertEqual(r.today, ["/p/item10", "/p/zebra"])
        XCTAssertEqual(r.other, ["/p/Apple", "/p/item9", "/p/mango", "/q/mango"])
    }

    func testTheDayStartsAtFourInTheMorning() {
        XCTAssertEqual(ProjectOrder.dayStart(of: date(10, 4), calendar: calendar), date(10, 4))
        XCTAssertEqual(ProjectOrder.dayStart(of: date(10, 23, 59), calendar: calendar), date(10, 4))
        XCTAssertEqual(ProjectOrder.dayStart(of: date(11, 3, 59), calendar: calendar), date(10, 4))
    }

    func testTheDayStartsAtFourAcrossAClockChange() {
        // On 31 March 2030 the clocks in Berlin go from 2:00 to 3:00.
        XCTAssertEqual(ProjectOrder.dayStart(of: date(31, 3, 30), calendar: calendar), date(30, 4))
        XCTAssertEqual(ProjectOrder.dayStart(of: date(31, 5), calendar: calendar), date(31, 4))
    }

    func testWorkAfterMidnightCountsForTheDayBefore() {
        let worked = ["/p/late": date(11, 1), "/p/yesterday": date(10, 3)]
        XCTAssertEqual(ProjectOrder.workedToday(worked, now: date(11, 2), calendar: calendar), ["/p/late"])
        XCTAssertEqual(ProjectOrder.workedToday(worked, now: date(11, 10), calendar: calendar), [])
        let morning = worked.merging(["/p/morning": date(11, 9)]) { $1 }
        XCTAssertEqual(ProjectOrder.workedToday(morning, now: date(11, 10), calendar: calendar), ["/p/morning"])
    }
}
