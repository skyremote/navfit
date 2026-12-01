import Foundation

/// The month calendar's rules, kept apart from the view so they can be tested: the title over the
/// Health tab, the weeks of a month (Monday first, as in Britain), stepping between months, which days
/// can be picked, and what each ring shows on a day. Days are "yyyy-mm-dd" keys, months "yyyy-mm".
nonisolated enum MonthGrid {
  static let tabs: [(key: String, title: String)] = [("strain", "Strain"), ("recovery", "Recovery"), ("sleep", "Sleep"), ("food", "Food")]
  static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

  /// The date title: "Today, 29 November", "Yesterday, 28 November", or "Friday, 27 November".
  static func title(_ day: String, today: String) -> String {
    let date = HealthDraw.longLabel(day)
    let words = date.split(separator: " ", maxSplits: 1).map(String.init)
    let rest = words.count == 2 ? words[1] : date
    if day == today { return "Today, " + rest }
    if day == HealthDraw.shift(today, by: -1) { return "Yesterday, " + rest }
    return words.count == 2 ? "\(words[0]), \(rest)" : date
  }

  static func month(of day: String) -> String { String(day.prefix(7)) }

  /// "November 2026".
  static func monthTitle(_ month: String) -> String {
    let parts = month.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 2, (1...12).contains(parts[1]) else { return month }
    let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    return "\(names[parts[1] - 1]) \(parts[0])"
  }

  static func shift(month: String, by count: Int) -> String {
    let parts = month.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 2 else { return month }
    let index = parts[0] * 12 + (parts[1] - 1) + count
    return String(format: "%04d-%02d", index / 12, index % 12 + 1)
  }

  static func daysIn(_ month: String) -> Int {
    let parts = month.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 2 else { return 30 }
    switch parts[1] {
    case 2: return (parts[0] % 4 == 0 && parts[0] % 100 != 0) || parts[0] % 400 == 0 ? 29 : 28
    case 4, 6, 9, 11: return 30
    default: return 31
    }
  }

  /// The month's cells, Monday first: nil for the blanks before the 1st, then every day of the month.
  static func cells(_ month: String) -> [String?] {
    let first = month + "-01"
    guard let date = HealthDraw.date(first) else { return [] }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let weekday = calendar.component(.weekday, from: date) // 1 Sunday ... 7 Saturday
    let blanks = (weekday + 5) % 7
    return Array(repeating: nil, count: blanks) + (1...daysIn(month)).map { String(format: "%@-%02d", month, $0) }
  }

  /// A day can be picked when the Health tab holds it: from the first day of the feed up to today.
  static func canPick(_ day: String, first: String, today: String) -> Bool { day >= first && day <= today }

  /// Months step back no further than the month of the first day, and forward no further than today's.
  static func canStep(_ month: String, by count: Int, first: String, today: String) -> Bool {
    let next = shift(month: month, by: count)
    return next >= Self.month(of: first) && next <= Self.month(of: today)
  }

  /// What a ring shows on a day, 0 to 100, or nil for an empty ring. Recovery is NavFit's own number
  /// only; Food is eaten against that day's kcal goal (nil with no goal or nothing logged; full when over).
  static func value(_ tab: String, day: String, row: HealthDays.Day?, recovery: [String: Int], food: [String: FoodDay.History], mode: ScoreMode = .old) -> Double? {
    switch tab {
    case "strain": return row?.score("strain", mode: mode)
    case "recovery": return recovery[day].map(Double.init)
    case "sleep": return row?.score("sleep", mode: mode)
    default: return food[day]?.ring.share
    }
  }

  /// True when the day's food went over its kcal goal, for the second tone on the calendar.
  static func foodOver(day: String, food: [String: FoodDay.History]) -> Bool { food[day]?.ring.state == .over }
}
