import Foundation
import Testing

// The Health tab's feed (GET /health/days) and the drawing rules the phone keeps for itself.

private let answer = """
{"ok":true,"updatedAt":"2026-11-29T12:00:00.000Z","today":"2026-11-29","ouraCheckedAt":null,"appleAt":"2026-11-29T10:00:00.000Z",
 "sources":{"O":"Oura","W":"Apple Watch","H":"Apple Health"},
 "scores":[{"key":"strain","title":"Strain","note":"x","colour":"green"},{"key":"recovery","title":"Recovery","note":"x","colour":"violet"},{"key":"sleep","title":"Sleep","note":"x","colour":"blue"}],
 "groups":[{"key":"recovery","title":"Sleep and recovery"},{"key":"activity","title":"Activity"},{"key":"body","title":"Body and fitness"}],
 "measures":[
  {"key":"sleepLength","title":"Sleep duration","short":"Sleep","group":"recovery","unit":null,"taken":"daily","colour":"blue","format":"duration","joins":false,"score":false,"none":null},
  {"key":"overnightHrv","title":"Overnight HRV (RMSSD)","short":"Overnight HRV","group":"recovery","unit":"ms","taken":"daily","colour":"violet","format":"tenth","joins":false,"score":false,"none":null},
  {"key":"watchHrv","title":"Watch HRV (SDNN)","short":"Watch HRV","group":"recovery","unit":"ms","taken":"daily","colour":"violet","format":"tenth","joins":false,"score":false,"none":null},
  {"key":"steps","title":"Steps","short":"Steps","group":"activity","unit":null,"taken":"daily","colour":"green","format":"whole","joins":false,"score":false,"none":null},
  {"key":"workoutMinutes","title":"Workout duration","short":"Workout","group":"activity","unit":"min","taken":"daily","colour":"green","format":"tenth","joins":true,"score":false,"none":"No workout"},
  {"key":"weight","title":"Weight","short":"Weight","group":"body","unit":"kg","taken":"sometimes","colour":"blue","format":"tenth","joins":true,"score":false,"none":null}],
 "days":[
  {"d":"2026-11-25","st":10,"re":60,"sl":70,"m":{"weight":{"v":80.12,"t":"80.1 kg","s":"H"},"watchHrv":{"v":30,"t":"30 ms","s":"W","p":"usual","g":0.5}}},
  {"d":"2026-11-26","st":null,"re":null,"sl":null,"m":{}},
  {"d":"2026-11-27","st":20,"re":64,"sl":null,"m":{"watchHrv":{"v":31,"t":"31 ms","s":"W"}}},
  {"d":"2026-11-28","st":30,"re":66,"sl":80,"m":{"sleepLength":{"v":27000,"t":"7h 30m","s":"O","p":"above","g":0.8},"overnightHrv":{"v":40,"t":"40 ms","s":"O","p":"usual","g":0.4},"watchHrv":{"v":16.4,"t":"16.4 ms","s":"W","p":"low","g":0}}},
  {"d":"2026-11-29","st":6,"re":68,"sl":83,"m":{"steps":{"v":1133,"t":"1,133","s":"O","so":true,"g":0.1}}}]}
"""

private func decoded() throws -> HealthDays {
  try HealthDaysFeed.interpret(Data(answer.utf8), status: 200, contentType: "application/json")
}

struct HealthDaysTests {
  @Test func `a real-shaped answer decodes with short keys and empty days`() throws {
    let feed = try decoded()
    #expect(feed.today == "2026-11-29")
    #expect(feed.days?.count == 5)
    #expect(feed.days?[1].m.isEmpty == true)
    #expect(feed.days?[3].m["watchHrv"] == HealthDays.Reading(v: 16.4, t: "16.4 ms", s: "W", p: "low", g: 0, so: nil))
    #expect(feed.days?.last?.score("recovery", mode: feed.mode) == 68)
    #expect(feed.measures?.first { $0.key == "weight" }?.sometimes == true)
  }

  @Test func `refusals and pages that are not the feed are told apart`() {
    #expect(throws: FeedProblem.tokenRefused) { try HealthDaysFeed.interpret(Data(), status: 401, contentType: "application/json") }
    #expect(throws: FeedProblem.signInPage) { try HealthDaysFeed.interpret(Data("<html>".utf8), status: 200, contentType: "text/html") }
    #expect(throws: FeedProblem.server(status: 400, message: "days must be a whole number from 1 to 365.")) {
      try HealthDaysFeed.interpret(Data(#"{"ok":false,"error":"days must be a whole number from 1 to 365."}"#.utf8), status: 400, contentType: "application/json")
    }
    #expect(throws: FeedProblem.unreadable) { try HealthDaysFeed.interpret(Data("[]".utf8), status: 200, contentType: "application/json") }
  }

  @Test func `the cache keeps the last good answer in a file`() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("navfit-test-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: file) }
    let cache = HealthDaysCache(file: file)
    #expect(cache.load() == nil)
    cache.save(Data(answer.utf8))
    #expect(cache.load()?.days.days?.count == 5)
  }

  @Test func `a now-and-then reading is carried forward with its day, a daily one is not`() throws {
    let feed = try decoded()
    let days = feed.days!
    let weight = feed.measures!.first { $0.key == "weight" }!
    let hrv = feed.measures!.first { $0.key == "watchHrv" }!
    let carried = HealthDraw.reading(weight, on: "2026-11-29", in: days)
    #expect(carried?.day == "2026-11-25")
    #expect(HealthDraw.line(weight, carried, on: "2026-11-29", sources: feed.sources!) == "Apple Health · 25 Nov")
    #expect(HealthDraw.reading(hrv, on: "2026-11-29", in: days) == nil)
    #expect(HealthDraw.line(hrv, nil, on: "2026-11-29", sources: feed.sources!) == "No reading")
    let low = HealthDraw.reading(hrv, on: "2026-11-28", in: days)
    #expect(HealthDraw.line(hrv, low, on: "2026-11-28", sources: feed.sources!) == "30-day low")
    // A reading with too little history to place shows where it came from.
    #expect(HealthDraw.line(hrv, HealthDraw.reading(hrv, on: "2026-11-27", in: days), on: "2026-11-27", sources: feed.sources!) == "Apple Watch")
    let steps = feed.measures!.first { $0.key == "steps" }!
    #expect(HealthDraw.line(steps, HealthDraw.reading(steps, on: "2026-11-29", in: days), on: "2026-11-29", sources: feed.sources!) == "So far today")
  }

  @Test func `the trend leaves a gap where a day has no reading, unless the measure joins`() {
    let points = [("2026-11-25", 1.0), ("2026-11-26", 2.0), ("2026-11-28", 3.0), ("2026-11-29", 4.0), ("2026-12-02", 5.0)].map { (day: $0.0, value: $0.1) }
    let daily = HealthDraw.segments(points, joins: false)
    #expect(daily.map { $0.map(\.day) } == [["2026-11-25", "2026-11-26"], ["2026-11-28", "2026-11-29"], ["2026-12-02"]])
    #expect(HealthDraw.segments(points, joins: true).count == 1)
    #expect(HealthDraw.segments([], joins: false).isEmpty)
  }

  @Test func `the trend's values read scores and measures alike, and the median needs seven readings`() throws {
    let days = try decoded().days!
    #expect(HealthDraw.values("recovery", from: "2026-11-26", to: "2026-11-29", in: days).map(\.value) == [64, 66, 68])
    #expect(HealthDraw.values("watchHrv", from: "2026-11-01", to: "2026-11-29", in: days).count == 3)
    #expect(HealthDraw.median30("recovery", endingOn: "2026-11-29", in: days) == nil)
    let week = (0..<8).map { HealthDays.Day(d: HealthDraw.shift("2026-11-29", by: -$0), re: Double(60 + $0), m: [:]) }.reversed()
    #expect(HealthDraw.median30("recovery", endingOn: "2026-11-29", in: Array(week)) == 63.5)
  }

  @Test func `the Short view names what moved first, then the first readings, at most four`() throws {
    let feed = try decoded()
    let line = HealthDraw.shortLine("recovery", on: "2026-11-28", in: feed)
    #expect(line.map(\.key) == ["watchHrv", "sleepLength", "overnightHrv"])
    #expect(line.first?.moved == "low")
    #expect(line.first.map { "\($0.name) \($0.text)" } == "Watch HRV 16.4 ms")
    #expect(HealthDraw.shortLine("body", on: "2026-11-29", in: feed).map(\.text) == ["80.1 kg"])
    #expect(HealthDraw.shortLine("activity", on: "2026-11-26", in: feed).isEmpty)
  }

  @Test func `figures the phone works out are written the way the measure is`() throws {
    let measures = try decoded().measures!
    #expect(HealthDraw.format(27_000, measures[0]) == "7h 30m")
    #expect(HealthDraw.format(38.26, measures[1]) == "38.3 ms")
    #expect(HealthDraw.format(1234.4, measures[3]) == "1,234")
    #expect(HealthDraw.format(70.4, nil) == "70")
  }

  @Test func `days move across months and the strip keeps the chosen day in view`() {
    #expect(HealthDraw.shift("2026-12-01", by: -1) == "2026-11-30")
    #expect(HealthDraw.shift("2026-12-31", by: 1) == "2027-01-01")
    #expect(HealthDraw.stripEnd(chosen: "2026-11-29", end: "2026-11-29", first: "2025-12-01", last: "2026-11-29") == "2026-11-29")
    #expect(HealthDraw.stripEnd(chosen: "2026-11-20", end: "2026-11-29", first: "2025-12-01", last: "2026-11-29") == "2026-11-26")
    #expect(HealthDraw.stripEnd(chosen: "2026-11-25", end: "2026-11-29", first: "2025-12-01", last: "2026-11-29") == "2026-11-29")
    #expect(HealthDraw.stripEnd(chosen: "2025-12-01", end: "2026-11-29", first: "2025-12-01", last: "2026-11-29") == "2025-12-07")
  }
}

struct StandingTests {
  // The same cases as the server's tests of `standing` in core/src/health-view.ts.
  @Test func `a reading is placed against its own recent readings with the server's words`() {
    let month = (0..<30).map { Double(30 + $0) } // 30 ... 59
    #expect(Standing.of(59, recent: month) == "high")
    #expect(Standing.of(30, recent: month) == "low")
    #expect(Standing.of(33, recent: month) == "below")
    #expect(Standing.of(56, recent: month) == "above")
    #expect(Standing.of(45, recent: month) == "usual")
    #expect(Standing.of(45, recent: month, partDay: true) == nil)
    #expect(Standing.of(45, recent: [40, 50, 60, 45]) == nil)
    #expect(Standing.of(45, recent: Array(repeating: 45, count: 10)) == nil)
    #expect(Standing.position(45, recent: [40, 50]) == 0.5)
  }
}

struct NightTests {
  private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
  }()
  private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

  @Test func `the main sleep of each night is named by the day it ended, and the longer source wins`() {
    let pieces = [
      SleepPiece(start: at("2026-11-28T22:30:00Z"), end: at("2026-11-29T01:00:00Z"), stage: .core, source: "Watch"),
      SleepPiece(start: at("2026-11-29T01:00:00Z"), end: at("2026-11-29T02:00:00Z"), stage: .deep, source: "Watch"),
      SleepPiece(start: at("2026-11-29T02:00:00Z"), end: at("2026-11-29T02:20:00Z"), stage: .awake, source: "Watch"),
      SleepPiece(start: at("2026-11-29T02:20:00Z"), end: at("2026-11-29T05:20:00Z"), stage: .rem, source: "Watch"),
      SleepPiece(start: at("2026-11-28T23:00:00Z"), end: at("2026-11-29T05:00:00Z"), stage: .asleep, source: "Oura"),
      // An afternoon nap, apart from the night: too short to count.
      SleepPiece(start: at("2026-11-29T13:00:00Z"), end: at("2026-11-29T13:30:00Z"), stage: .asleep, source: "Watch"),
    ]
    let nights = Nights.build(pieces, calendar: calendar)
    #expect(nights.count == 1)
    let night = nights[0]
    #expect(night.day == "2026-11-29")
    #expect(night.source == "Watch")
    #expect(night.asleep == 6.5 * 3600)
    #expect(night.awake == 20 * 60)
    #expect(night.deepAndRemShare == 4.0 / 6.5)
  }
}

struct LastNightTests {
  private func nights(_ count: Int, tonight: NightReadings? = nil) -> [NightReadings] {
    var list = (0..<count).map { i in
      NightReadings(day: HealthDraw.shift("2026-11-28", by: i - count + 1), asleep: 25_000 + Double(i % 5) * 600, deepAndRemShare: nil,
                    hrv: 30 + Double(i % 5) * 2, sleepingHeartRate: 52 + Double(i % 5), breathing: 14 + Double(i % 5) * 0.2,
                    oxygen: nil, temperature: nil)
    }
    if let tonight { list.append(tonight) }
    return list
  }

  @Test func `a usual night scores 50 and every part counts`() throws {
    let usual = NightReadings(day: "2026-11-29", asleep: 26_200, hrv: 34, sleepingHeartRate: 54, breathing: 14.4)
    let result = try #require(LastNight.score(nights(60, tonight: usual)))
    #expect(result.score == 50)
    #expect(result.parts.map(\.part) == [.hrv, .sleepingHeartRate, .sleep, .breathing])
    // Without temperature and oxygen the other parts share their weight: HRV 30 of 85.
    #expect(abs(result.parts[0].share - 0.30 / 0.85) < 1e-9)
  }

  @Test func `higher variability and a lower heart rate lift it, the opposite lowers it`() throws {
    let strong = NightReadings(day: "2026-11-29", asleep: 26_200, hrv: 40, sleepingHeartRate: 50, breathing: 14.4)
    let weak = NightReadings(day: "2026-11-29", asleep: 26_200, hrv: 28, sleepingHeartRate: 58, breathing: 14.4)
    let up = try #require(LastNight.score(nights(60, tonight: strong)))
    let down = try #require(LastNight.score(nights(60, tonight: weak)))
    #expect(up.score > 70)
    #expect(down.score < 30)
    #expect(up.parts.first { $0.part == .hrv }?.moved == "Lifted the score")
    #expect(down.parts.first { $0.part == .sleepingHeartRate }?.moved == "Lowered the score")
    // A breathing rate far from usual lowers the score whichever way it moved.
    let odd = NightReadings(day: "2026-11-29", asleep: 26_200, hrv: 34, sleepingHeartRate: 54, breathing: 10)
    #expect(try #require(LastNight.score(nights(60, tonight: odd))).score < 50)
  }

  @Test func `a part needs five earlier nights, and the score needs two parts`() {
    let tonight = NightReadings(day: "2026-11-29", asleep: 26_000, hrv: 34, sleepingHeartRate: 54, breathing: 14)
    #expect(LastNight.score(nights(4, tonight: tonight)) == nil)
    #expect(LastNight.score(nights(5, tonight: tonight)) != nil)
    let one = NightReadings(day: "2026-11-29", hrv: 34)
    #expect(LastNight.score(nights(60, tonight: one)) == nil)
    #expect(LastNight.score([]) == nil)
  }

  @Test func `only the 60 nights before tonight count`() throws {
    var history = nights(60)
    // A very different, older stretch must not move the usual.
    history.insert(contentsOf: (0..<30).map { NightReadings(day: "2026-08-\(String(format: "%02d", $0 + 1))", hrv: 90, sleepingHeartRate: 80) }, at: 0)
    let usual = NightReadings(day: "2026-11-29", asleep: 26_200, hrv: 34, sleepingHeartRate: 54, breathing: 14.4)
    #expect(try #require(LastNight.score(history + [usual])).score == 50)
  }
}

struct WorkoutAndRouteTests {
  @Test func `the app a workout came from is named plainly`() {
    #expect(WorkoutNames.app(sourceName: "Apple Watch", bundle: "com.apple.health.0F1", device: "") == "Apple Watch")
    #expect(WorkoutNames.app(sourceName: "Running App", bundle: "com.example.running", device: "") == "Running App")
    #expect(WorkoutNames.kind(50) == "Traditional strength training")
    #expect(WorkoutNames.kind(9999) == "Workout")
    #expect(WorkoutNames.duration(42.4) == "42 min")
    #expect(WorkoutNames.duration(65) == "1h 05m")
  }

  @Test func `this week runs Monday to Sunday`() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    let sunday = ISO8601DateFormatter().date(from: "2026-11-29T12:00:00Z")!
    func workout(_ iso: String, _ minutes: Double) -> WorkoutItem {
      let start = ISO8601DateFormatter().date(from: iso)!
      return WorkoutItem(id: iso, activity: 50, start: start, end: start.addingTimeInterval(minutes * 60), sourceName: "", bundle: "", device: "")
    }
    let list = [workout("2026-11-29T08:00:00Z", 30), workout("2026-11-23T07:00:00Z", 45), workout("2026-11-22T20:00:00Z", 60)]
    let week = WorkoutNames.week(list, now: sunday, calendar: calendar)
    #expect(week.count == 2)
    #expect(week.minutes == 75)
  }

  @Test func `a tap on a widget opens the right place`() {
    #expect(AppRoute.from(URL(string: "navfit://health")!) == .health)
    #expect(AppRoute.from(URL(string: "navfit://workouts")!) == .workouts)
    #expect(AppRoute.from(URL(string: "NAVFIT://settings")!) == .settings)
    #expect(AppRoute.from(URL(string: "navfit://somewhere")!) == .health)
    let chat = URL(string: "https://example.com/threads/thr_1")!
    #expect(AppRoute.from(chat) == .outside(chat))
    #expect(AppRoute.from(URL(string: "http://example.com")!) == .health)
  }
}
