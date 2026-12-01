import Foundation
import Testing
import UIKit

// NavFit's food log (GET and POST /health/food), the food part of health/now, and the energy upload.

private final class FoodFixtureToken {}
private func fixture(_ name: String) throws -> Data {
  let url = try #require(Bundle(for: FoodFixtureToken.self).url(forResource: name, withExtension: "json"))
  return try Data(contentsOf: url)
}

private let day = """
{"ok":true,"day":"2026-11-29","today":"2026-11-29",
 "entries":[
  {"id":"food_a","day":"2026-11-29","time":"2026-11-29T06:40:00.000Z","meal":"breakfast","text":"two boiled eggs and a slice of buttered toast","photo":null,
   "state":"ready","items":[{"name":"boiled egg (2)","grams":100,"kcal":155,"protein":12.6,"carbs":1.1,"fat":10.6},{"name":"butter","grams":7,"kcal":50,"protein":0.1,"carbs":0,"fat":5.7}],
   "totals":{"kcal":205,"protein":12.7,"carbs":1.1,"fat":16.3},"confidence":"medium","note":"Assumed two medium eggs.","reason":null,"source":"phone","createdAt":"2026-11-29T06:40:01.000Z"},
  {"id":"food_b","day":"2026-11-29","time":"2026-11-29T11:50:00.000Z","meal":"lunch","text":"chicken wrap","photo":"food_b.jpg","state":"working","items":[],
   "totals":{"kcal":0,"protein":0,"carbs":0,"fat":0},"confidence":null,"note":null,"reason":null,"source":"chat","createdAt":"2026-11-29T11:50:01.000Z"}],
 "totals":{"kcal":205,"protein":12.7,"carbs":1.1,"fat":16.3},"burned":1840,"burnedPartial":true,"activeKcal":300,"restingKcal":1540,"target":1640,
 "settings":{"proteinGoal":120,"kcalOffset":-200},
 "history":[{"d":"2026-11-28","eaten":2100,"burned":2400,"protein":120},{"d":"2026-11-29","eaten":205,"burned":1840,"protein":12.7}]}
"""

struct FoodFeedTests {
  @Test func `a day of the food log decodes, with a meal still being worked out`() throws {
    let answer = try FoodFeed.interpret(Data(day.utf8), status: 200, contentType: "application/json")
    #expect(answer.entries?.count == 2)
    #expect(answer.entries?[0].items.first == FoodItem(name: "boiled egg (2)", grams: 100, kcal: 155, protein: 12.6, carbs: 1.1, fat: 10.6))
    #expect(answer.entries?[1].working == true)
    #expect(answer.entries?[1].photo == "food_b.jpg")
    #expect(answer.burnedPartial == true)
    #expect(answer.settings == FoodSettings(proteinGoal: 120, kcalOffset: -200))
    #expect(answer.history?.count == 2)
  }

  @Test func `refusals and one-line errors are told apart`() {
    #expect(throws: FeedProblem.tokenRefused) { try FoodFeed.interpret(Data(), status: 401, contentType: "application/json") }
    #expect(throws: FeedProblem.signInPage) { try FoodFeed.interpret(Data("<html>".utf8), status: 200, contentType: "text/html") }
    #expect(throws: FeedProblem.server(status: 400, message: "day must look like 2026-11-29.")) {
      try FoodFeed.interpret(Data(#"{"ok":false,"error":"day must look like 2026-11-29."}"#.utf8), status: 400, contentType: "application/json")
    }
    #expect(throws: FeedProblem.server(status: 400, message: "The photo must be a JPEG.")) {
      try FoodFeed.interpretChange(Data(#"{"ok":false,"error":"The photo must be a JPEG."}"#.utf8), status: 400, contentType: "application/json")
    }
    #expect((try? FoodFeed.interpretChange(Data(#"{"ok":true}"#.utf8), status: 200, contentType: "application/json"))?.ok == true)
  }

  @Test func `the widget's feed carries today's food, and an older server without goals gives no ring`() throws {
    let with = #"{"ok":true,"dayLabel":"Today","rings":{"strain":5,"recovery":68,"sleep":null},"stats":[],"food":{"eaten":900,"burned":1500,"burnedPartial":true,"protein":60,"proteinGoal":null}}"#
    let now = try HealthFeed.interpret(Data(with.utf8), status: 200, contentType: "application/json")
    #expect(now.food == FoodNow(eaten: 900, burned: 1500, burnedPartial: true, protein: 60, proteinGoal: nil))
    // Never eaten against burned: an older server has no goal, so there is no ring.
    #expect(now.food?.share == nil)
    #expect(now.food?.ring == FoodRing.none)
    let without = #"{"ok":true,"dayLabel":"Today","rings":{"strain":5,"recovery":68,"sleep":null},"stats":[]}"#
    #expect(try HealthFeed.interpret(Data(without.utf8), status: 200, contentType: "application/json").food == nil)
  }

  @Test func `the server's health/now carries today's goals and the ring follows them`() throws {
    let now = try HealthFeed.interpret(try fixture("example-food-now-goals"), status: 200, contentType: "application/json")
    let food = try #require(now.food)
    #expect(food.eaten == 1840 && food.carbs == 210 && food.fat == 60 && food.proteinGoal == 160)
    #expect(food.goals == FoodGoals(kcal: 2450, protein: 160, carbs: 260, fat: 70))
    #expect(food.kcalGoal == 2450)
    #expect(food.ring == FoodRing(state: .under, share: 75, percent: 75, over: nil))
  }

  @Test func `the server's day decodes with its goals, dated history and macros`() throws {
    let answer = try FoodFeed.interpret(try fixture("example-food-day-goals"), status: 200, contentType: "application/json")
    #expect(answer.goals == FoodGoals(kcal: 2450, protein: 160, carbs: 260, fat: 70))
    #expect(answer.kcalGoal == 2450 && answer.target == 2450)
    #expect(answer.settings?.goals == FoodGoals(kcal: 2450, protein: 160, carbs: 260, fat: 70))
    #expect(answer.settings?.kcalOffset == 0)
    #expect(answer.ring.state == .under && answer.ring.share == 75)
    let history = try #require(answer.history)
    let today = try #require(history.last)
    #expect(today.carbs == 210 && today.fat == 60 && today.goal == 2450 && today.pg == 160 && today.cg == 260 && today.fg == 70)
    // Past days keep the goal they had: 2,150 kcal and 135 g protein from the 25th, a protein goal alone before.
    let yesterday = try #require(history.first { $0.d == "2026-11-28" })
    #expect(yesterday.goal == 2150 && yesterday.pg == 135 && yesterday.cg == nil)
    #expect(yesterday.ring == FoodGoalRules.ring(eaten: 500, goal: 2150))
    let before = try #require(history.first { $0.d == "2026-11-24" })
    #expect(before.goal == nil && before.pg == 120)
    #expect(before.ring == .none)
  }

  @Test func `an older server's day still decodes, with no goal and no ring`() throws {
    let answer = try FoodFeed.interpret(Data(day.utf8), status: 200, contentType: "application/json")
    #expect(answer.goals == nil && answer.kcalGoal == nil)
    #expect(answer.settings?.goals == FoodGoals(kcal: nil, protein: 120, carbs: nil, fat: nil))
    // Its target was burned plus the offset: the ring does not use it.
    #expect(answer.ring == .none)
    #expect(answer.history?.first?.goal == nil && answer.history?.first?.ring == FoodRing.none)
  }

  @Test func `a meal is sent with the phone's own offset`() throws {
    let date = try #require(ISO8601DateFormatter().date(from: "2026-11-29T12:05:00Z"))
    #expect(FoodFeed.localISO(date, timeZone: TimeZone(identifier: "Europe/Berlin")!) == "2026-11-29T13:05:00+01:00")
    #expect(FoodFeed.localISO(date, timeZone: TimeZone(identifier: "America/Chicago")!) == "2026-11-29T06:05:00-06:00")
  }
}

struct FoodRuleTests {
  private func entries() throws -> [FoodEntry] { try #require(try FoodFeed.interpret(Data(day.utf8), status: 200, contentType: "application/json").entries) }

  @Test func `only worked-out meals count as eaten`() throws {
    #expect(FoodRules.eaten(try entries()) == 205)
    #expect(FoodRules.eaten(try entries().filter(\.working)) == nil)
    #expect(FoodRules.eaten([]) == nil)
  }

  @Test func `eaten, goal and left are written plainly, and burned is a quiet line`() {
    #expect(FoodRules.goalLine(eaten: 1840, goal: 2450) == "1,840 of 2,450 kcal, 610 left")
    #expect(FoodRules.goalLine(eaten: 3100, goal: 2450) == "3,100 of 2,450 kcal, over by 650")
    #expect(FoodRules.goalLine(eaten: nil, goal: nil) == "0 kcal")
    #expect(FoodRules.burnedLine(2950, partial: true, today: true) == "Burned today: 2,950 kcal so far")
    #expect(FoodRules.burnedLine(2950, partial: false, today: false) == "Burned this day: 2,950 kcal")
    #expect(FoodRules.burnedLine(nil, partial: false, today: true) == nil)
    #expect(FoodRules.macros(protein: 30.4, carbs: 80, fat: 19.6) == "P 30 · C 80 · F 20 g")
    #expect(FoodRules.goalsSummary(FoodGoals(kcal: nil, protein: 160, carbs: 260, fat: 70)) == "2,310 kcal · P 160 · C 260 · F 70 g")
    #expect(FoodRules.goalsSummary(.none) == "None set")
  }

  @Test func `meals are grouped breakfast first and empty meals are left out`() throws {
    var list = try entries()
    list.append(FoodEntry(id: "food_c", day: "2026-11-29", time: "2026-11-29T05:00:00Z", meal: "breakfast", text: "coffee", photo: nil, state: "ready",
                          items: [], totals: .zero, confidence: nil, note: nil, reason: nil, source: nil, createdAt: nil))
    let groups = FoodRules.grouped(list)
    #expect(groups.map(\.meal) == ["breakfast", "lunch"])
    #expect(groups[0].entries.map(\.id) == ["food_c", "food_a"])
  }

  @Test func `a correction scales the figures with the grams and drops a zero-gram item`() {
    let egg = FoodItem(name: "egg", grams: 50, kcal: 78, protein: 6.3, carbs: 0.6, fat: 5.3)
    let toast = FoodItem(name: "toast", grams: 30, kcal: 80, protein: 2.7, carbs: 14.5, fat: 1)
    let out = FoodRules.corrected([egg, toast], grams: [egg.id: 100, toast.id: 0])
    #expect(out == [FoodItem(name: "egg", grams: 100, kcal: 156, protein: 12.6, carbs: 1.2, fat: 10.6)])
    #expect(FoodRules.corrected([egg], grams: [:]) == [egg])
  }

  @Test func `a meal being worked out is asked about for five minutes, then left`() throws {
    let working = try entries().filter(\.working)
    let created = try #require(FoodRules.parseTime("2026-11-29T11:50:01.000Z"))
    #expect(FoodRules.shouldPoll(working, now: created.addingTimeInterval(60)))
    #expect(!FoodRules.shouldPoll(working, now: created.addingTimeInterval(6 * 60)))
    #expect(!FoodRules.shouldPoll(try entries().filter(\.ready), now: created))
  }
}

/// The Food ring and the goals: the same table of cases as the server's tests (tests/native-food.test.ts).
struct FoodGoalTests {
  @Test func `the ring fills under goal, is full within 5 per cent, and says how far over`() {
    #expect(FoodGoalRules.ring(eaten: 1840, goal: 2450) == FoodRing(state: .under, share: 75, percent: 75, over: nil))
    #expect(FoodGoalRules.ring(eaten: 949, goal: 1000).state == .under)
    #expect(FoodGoalRules.ring(eaten: 949, goal: 1000).share == 95)
    #expect(FoodGoalRules.ring(eaten: 950, goal: 1000) == FoodRing(state: .at, share: 100, percent: 95, over: nil))
    #expect(FoodGoalRules.ring(eaten: 1000, goal: 1000).state == .at)
    #expect(FoodGoalRules.ring(eaten: 1050, goal: 1000).state == .at)
    // Over: full, the number in the middle is not held at 100, and how far over is given.
    #expect(FoodGoalRules.ring(eaten: 1051, goal: 1000) == FoodRing(state: .over, share: 100, percent: 105, over: 51))
    #expect(FoodGoalRules.ring(eaten: 3100, goal: 2450) == FoodRing(state: .over, share: 100, percent: 127, over: 650))
    #expect(FoodGoalRules.ring(eaten: nil, goal: 2450) == FoodRing(state: .under, share: 0, percent: 0, over: nil))
    #expect(FoodGoalRules.ring(eaten: 1840, goal: nil) == .none)
    #expect(FoodGoalRules.ring(eaten: 1840, goal: 0) == .none)
  }

  @Test func `kcal comes from the macros only when all three are set, and the user's own kcal wins`() {
    #expect(FoodGoalRules.kcal(protein: 160, carbs: 260, fat: 70) == 2310)
    #expect(FoodGoalRules.kcal(protein: 160, carbs: 260, fat: nil) == nil)
    #expect(FoodGoalRules.kcalGoal(FoodGoals(kcal: 2500, protein: 160, carbs: 260, fat: 70)) == 2500)
    #expect(FoodGoalRules.kcalGoal(FoodGoals(kcal: nil, protein: 160, carbs: 260, fat: 70)) == 2310)
    // Old data with a protein goal alone: no kcal goal, never 600 kcal.
    #expect(FoodGoalRules.kcalGoal(FoodGoals(kcal: nil, protein: 120, carbs: nil, fat: nil)) == nil)
  }

  @Test func `left is worked out from the rounded figures, so the three numbers add up`() {
    #expect(FoodGoalRules.left(eaten: 79.6, goal: 160) == 80)
    #expect(FoodGoalRules.left(eaten: 3100, goal: 2450) == -650)
    #expect(FoodGoalRules.left(eaten: 50, goal: nil) == nil)
    #expect(FoodGoalRules.leftWords(eaten: 79.6, goal: 160, unit: " g") == "80 g left")
    #expect(FoodGoalRules.leftWords(eaten: 210, goal: 160, unit: " g") == "over by 50 g")
  }

  @Test func `the goals screen shows the macros' kcal, and a gap without rewriting either number`() {
    var draft = GoalDraft(protein: "160", carbs: "260", fat: "70")
    #expect(draft.kcalGoal == 2310)
    #expect(draft.note == "Your macros add up to 2,310 kcal. That is your kcal goal.")
    draft.kcal = "2200"
    #expect(draft.kcalGoal == 2200)
    #expect(draft.goals == FoodGoals(kcal: 2200, protein: 160, carbs: 260, fat: 70))
    #expect(draft.note == "Your macros add up to 2,310 kcal, 110 more than your kcal goal.")
    draft.kcal = "2310"
    #expect(draft.note == nil)
    #expect(GoalDraft(protein: "160").note == "Set all three macros, or a kcal goal, for the Food ring.")
    #expect(GoalDraft().goals == .none)
    #expect(GoalDraft(kcal: "0").goals.kcal == nil)
    #expect(GoalDraft(kcal: "2,450").goals.kcal == 2450)
    #expect(GoalDraft(kcal: "abc").hasMistake && !GoalDraft(kcal: "").hasMistake && GoalDraft(protein: "5000").hasMistake)
    // "Use these as a start": 160 g protein, 260 g carbs and a fat figure the user can change.
    #expect(GoalDraft.start.goals == FoodGoals(kcal: nil, protein: 160, carbs: 260, fat: 70))
    // Typed fields come back from saved goals as plain numbers.
    #expect(GoalDraft(FoodGoals(kcal: 2450, protein: 160, carbs: nil, fat: 70)) == GoalDraft(kcal: "2450", protein: "160", carbs: "", fat: "70"))
  }
}

struct EnergyUploadTests {
  @Test func `active and resting energy join the days, and a day with only energy is added`() {
    var steps = HealthDay(day: "2026-11-28")
    steps.watchSteps = 4000
    let out = DailySummary.addEnergy([steps], active: ["2026-11-28": 512.4, "2026-11-29": 120, "2026-10-01": 999],
                                     resting: ["2026-11-28": 1801.6], firstDay: "2026-11-23", today: "2026-11-29")
    #expect(out.map(\.day) == ["2026-11-28", "2026-11-29"])
    #expect(out[0].activeEnergyKcal == 512 && out[0].restingEnergyKcal == 1802 && out[0].watchSteps == 4000)
    #expect(out[1].activeEnergyKcal == 120 && out[1].restingEnergyKcal == nil)
  }

  @Test func `energy is sent only when known, so an older server is never sent a new null`() throws {
    var row = HealthDay(day: "2026-11-29")
    row.activeEnergyKcal = 300
    let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
    #expect(json["activeEnergyKcal"] as? Double == 300)
    #expect(json["restingEnergyKcal"] == nil)
    #expect(json.count == 13)
  }
}

struct FoodPhotoTests {
  @Test func `a large photo becomes a JPEG under 1.5 MB`() throws {
    let size = CGSize(width: 4000, height: 3000)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    // Noise, so the JPEG cannot shrink by itself.
    let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
      for x in stride(from: 0, to: 4000, by: 8) {
        for y in stride(from: 0, to: 3000, by: 8) {
          UIColor(hue: CGFloat((x * 7 + y * 13) % 360) / 360, saturation: 0.8, brightness: CGFloat((x ^ y) % 100) / 100, alpha: 1).setFill()
          context.fill(CGRect(x: x, y: y, width: 8, height: 8))
        }
      }
    }
    let data = try #require(FoodPhoto.jpeg(image))
    #expect(data.count <= FoodPhoto.limit)
    #expect(data.prefix(3) == Data([0xFF, 0xD8, 0xFF]))
    let back = try #require(UIImage(data: data))
    #expect(max(back.size.width, back.size.height) <= 1600)
  }

  @Test func `navfit://food opens the Food tab`() {
    #expect(AppRoute.from(URL(string: "navfit://food")!) == .food)
  }
}

struct SourcesLineTests {
  private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
  }()
  private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

  @Test func `after a pull down each source says when it was last fresh`() {
    let now = at("2026-11-29T14:55:00Z")
    #expect(SourcesLine.make(appleSentAt: at("2026-11-29T14:52:00Z"), appleSkipped: nil, ouraCheckedAt: "2026-11-29T14:52:30.000Z",
                             serverAt: now, serverReached: true, now: now, calendar: calendar) == "Apple Watch sent 15:52 · Oura checked 15:52")
  }

  @Test func `a skipped or failed step is named in plain words`() {
    let now = at("2026-11-29T14:55:00Z")
    #expect(SourcesLine.make(appleSentAt: nil, appleSkipped: "phone locked", ouraCheckedAt: "2026-11-28T20:00:00Z",
                             serverAt: at("2026-11-29T13:58:00Z"), serverReached: false, now: now, calendar: calendar)
            == "Apple Health not sent (phone locked) · Server not reached, showing 14:58 · Oura checked 28 Nov 21:00")
    #expect(SourcesLine.make(appleSentAt: nil, appleSkipped: nil, ouraCheckedAt: nil, serverAt: at("2026-11-29T13:58:00Z"), serverReached: true,
                             now: now, calendar: calendar) == "Data from 14:58")
  }
}
