import Foundation

/// A calendar day, stored as "2026-01-31". The day rolls over at 3am so that
/// logging at 00:30 still lands on the day you lived it.
struct Day: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    let key: String

    static let rolloverHour = 3
    static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        // Follows the phone when they travel, even if the app stays open.
        c.timeZone = .autoupdatingCurrent
        return c
    }()

    init?(_ key: String) {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, key.count == 10,
              let d = Day.calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])),
              Day.calendar.component(.month, from: d) == p[1] else { return nil }
        self.key = key
    }

    init(containing date: Date) {
        let shifted = Day.calendar.date(byAdding: .hour, value: -Day.rolloverHour, to: date) ?? date
        self.init(calendarDate: shifted)
    }

    private init(calendarDate: Date) {
        let c = Day.calendar.dateComponents([.year, .month, .day], from: calendarDate)
        key = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    #if DEBUG
    /// `-ahead 1`: the app takes tomorrow for today, to see how things look the day after.
    private static let ahead = Sandbox.name == nil ? 0 : UserDefaults.standard.integer(forKey: "ahead")
    static var today: Day { ahead == 0 ? Day(containing: .now) : Day(containing: .now).adding(ahead) }
    #else
    static var today: Day { Day(containing: .now) }
    #endif

    /// Midday, so daylight saving shifts never change the day.
    var date: Date {
        let p = key.split(separator: "-").map { Int($0)! }
        return Day.calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))!
    }
    var start: Date { Day.calendar.date(bySettingHour: Day.rolloverHour, minute: 0, second: 0, of: date)! }
    var end: Date { adding(1).start }

    func adding(_ days: Int) -> Day { Day(calendarDate: Day.calendar.date(byAdding: .day, value: days, to: date)!) }
    func days(until other: Day) -> Int {
        Day.calendar.dateComponents([.day], from: Day.calendar.startOfDay(for: date), to: Day.calendar.startOfDay(for: other.date)).day!
    }

    /// 1 = Monday … 7 = Sunday.
    var weekday: Int { (Day.calendar.component(.weekday, from: date) + 5) % 7 + 1 }
    var weekStart: Day { adding(1 - weekday) }

    var description: String { key }
    static func < (a: Day, b: Day) -> Bool { a.key < b.key }

    init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let d = Day(s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Expected a day like 2026-01-31, got \(s)"))
        }
        self = d
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(key)
    }
}

extension Day {
    var friendly: String {
        let n = Day.today.days(until: self)
        switch n {
        case 0: return "Today"
        case -1: return "Yesterday"
        case 1: return "Tomorrow"
        case 2...6: return date.formatted(.dateTime.weekday(.wide))
        default: return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }
    static let weekdayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
}
