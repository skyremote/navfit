import Foundation
import Testing

// The month calendar's rules and the day in words from the server.

struct MonthGridTests {
  @Test func `the month is laid out Monday first, with blanks before the 1st`() {
    let november = MonthGrid.cells("2026-11") // 1 November 2026 is a Sunday
    #expect(november.prefix(6).allSatisfy { $0 == nil })
    #expect(november[6] == "2026-11-01")
    #expect(november.compactMap { $0 }.count == 30)
    #expect(november.last == "2026-11-30")
    #expect(MonthGrid.cells("2026-12")[1] == "2026-12-01") // a Tuesday: one blank
    #expect(MonthGrid.daysIn("2028-02") == 29)
    #expect(MonthGrid.daysIn("2026-02") == 28)
  }

  @Test func `only days the Health tab holds can be picked, and months step within them`() {
    let first = "2025-12-04"
    let today = "2026-11-29"
    #expect(MonthGrid.canPick("2026-11-29", first: first, today: today))
    #expect(MonthGrid.canPick("2025-12-04", first: first, today: today))
    #expect(!MonthGrid.canPick("2026-11-30", first: first, today: today)) // tomorrow
    #expect(!MonthGrid.canPick("2025-12-03", first: first, today: today)) // before the feed
    #expect(!MonthGrid.canStep("2026-11", by: 1, first: first, today: today))
    #expect(MonthGrid.canStep("2026-11", by: -1, first: first, today: today))
    #expect(!MonthGrid.canStep("2025-12", by: -1, first: first, today: today))
    #expect(MonthGrid.shift(month: "2026-01", by: -1) == "2025-12")
    #expect(MonthGrid.shift(month: "2026-12", by: 1) == "2027-01")
    #expect(MonthGrid.monthTitle("2026-11") == "November 2026")
  }

  @Test func `the date title says Today or Yesterday, then the date`() {
    #expect(MonthGrid.title("2026-11-29", today: "2026-11-29") == "Today, 29 November")
    #expect(MonthGrid.title("2026-11-28", today: "2026-11-29") == "Yesterday, 28 November")
    #expect(MonthGrid.title("2026-11-26", today: "2026-11-29") == "Thursday, 26 November")
  }

  @Test func `each tab's ring: Recovery is NavFit's own only, Food is eaten against that day's goal`() {
    let row = HealthDays.Day(d: "2026-11-27", st: 52, re: 47, sl: 80, m: [:])
    let food = [
      "2026-11-27": FoodDay.History(d: "2026-11-27", eaten: 1800, burned: 2100, protein: 120, goal: 2150),
      "2026-11-25": FoodDay.History(d: "2026-11-25", eaten: 3000, burned: 2100, protein: 120, goal: 2150),
      "2026-11-24": FoodDay.History(d: "2026-11-24", eaten: 1800, burned: 2100, protein: 120, goal: nil),
      "2026-11-23": FoodDay.History(d: "2026-11-23", eaten: nil, burned: 2100, protein: nil, goal: 2150),
    ]
    #expect(MonthGrid.value("strain", day: "2026-11-27", row: row, recovery: [:], food: food) == 52)
    #expect(MonthGrid.value("sleep", day: "2026-11-27", row: row, recovery: [:], food: food) == 80)
    // Oura's 47 is never shown as Recovery.
    #expect(MonthGrid.value("recovery", day: "2026-11-27", row: row, recovery: [:], food: food) == nil)
    #expect(MonthGrid.value("recovery", day: "2026-11-27", row: row, recovery: ["2026-11-27": 78], food: food) == 78)
    #expect(MonthGrid.value("food", day: "2026-11-27", row: row, recovery: [:], food: food) == 84)
    // Over: full, in the second tone. No goal, or nothing logged: an empty ring, never eaten against burned.
    #expect(MonthGrid.value("food", day: "2026-11-25", row: nil, recovery: [:], food: food) == 100)
    #expect(MonthGrid.foodOver(day: "2026-11-25", food: food) && !MonthGrid.foodOver(day: "2026-11-27", food: food))
    #expect(MonthGrid.value("food", day: "2026-11-24", row: nil, recovery: [:], food: food) == nil)
    #expect(MonthGrid.value("food", day: "2026-11-23", row: nil, recovery: [:], food: food) == nil)
    #expect(MonthGrid.value("food", day: "2026-11-26", row: nil, recovery: [:], food: food) == nil)
  }
}

struct DayWordsTests {
  @Test func `the day's summaries decode from both feeds, and a feed without them still does`() throws {
    let days = #"{"ok":true,"today":"2026-11-29","measures":[],"days":[{"d":"2026-11-29","st":9,"re":68,"sl":83,"m":{},"sm":[{"h":"A strong night, a tired week","x":"Recovery is 82 after 7h 52m of Sleep.","a":"2026-11-29T16:05:30.250Z"},{"h":"A good session","x":"Strain is 52.","a":"2026-11-29T18:20:00Z","k":"w"}]},{"d":"2026-11-28","st":null,"re":71,"sl":null,"m":{}}]}"#
    let feed = try HealthDaysFeed.interpret(Data(days.utf8), status: 200, contentType: "application/json")
    let words = try #require(feed.days?.first?.sm)
    #expect(words.last?.h == "A good session")
    #expect(words.last?.writtenLine.hasSuffix(", after a workout") == true)
    #expect(words.first?.writtenLine.hasPrefix("Written ") == true)
    #expect(feed.days?.last?.sm == nil)
    let now = #"{"ok":true,"dayLabel":"Today","rings":{"strain":9,"recovery":82,"sleep":83},"summary":[{"h":"A strong night","x":"Recovery is 82.","a":"2026-11-29T16:05:30.250Z"}],"stats":[]}"#
    #expect(try HealthFeed.interpret(Data(now.utf8), status: 200, contentType: "application/json").summary?.first?.h == "A strong night")
    #expect(DayWords.date("2026-11-29T16:05:30.250Z") != nil)
    #expect(DayWords.date("2026-11-29T16:05:30Z") != nil)
  }
}
