import Foundation
import Testing

// The feed's "both devices" additions (contract v1 of 1 December 2026): NavFit's own Sleep (s1) and
// Strain (t2) with their "Built from" lines and parts, read from a new server, and the older figures
// from a server that does not send them yet.

private func decodeDays(_ json: String) throws -> HealthDays {
  try JSONDecoder().decode(HealthDays.self, from: Data(json.utf8))
}

private let newRow = """
{"d":"2026-12-01","st":31,"re":74,"sl":82,"m":{},
 "ns":77,"nb":"Good","nx":{"cv":"Oura ring and Apple Watch","p":[{"k":"asleep","t":"Time asleep","r":"7h 19m","u":"usual 7h 32m","s":74,"w":0.35,"ph":"A little under your usual"}]},
 "ts":44,"tx":{"cv":"Apple Watch heart rate, steps and 1 NavFit session","p":[{"k":"heart","t":"Time with a raised heart rate","r":"48 min","u":"usual 35 min","s":62,"w":0.6,"ph":"More than usual"}]},
 "lv":71,"lb":"u","ls":"b","lx":{"c":71,"cv":"Oura ring and Apple Watch","p":[{"k":"hrv","t":"Heart rate variability","r":"34 ms","u":"31 ms","z":0.6,"d":0.4,"w":0.4,"ph":"Above usual"}]}}
"""

private let oldRow = #"{"d":"2026-11-30","st":25,"re":70,"sl":80,"m":{},"lv":68,"lx":{"c":68,"cv":"Based on 5 of 5 signals, ring","p":[]}}"#

private func feed(_ rows: [String]) -> String {
  #"{"ok":true,"today":"2026-12-01","measures":[],"days":["# + rows.joined(separator: ",") + "]}"
}

struct BothDevicesFeedTests {
  @Test func `a new row is read with every new field`() throws {
    let answer = try decodeDays(feed([oldRow, newRow]))
    let row = try #require(answer.days?.last)
    #expect(row.ns == 77 && row.nb == "Good" && row.ts == 44)
    #expect(row.nx?.p?.first?.r == "7h 19m")
    #expect(row.tx?.p?.first?.w == 0.6)
    #expect(row.built("sleep") == "Oura ring and Apple Watch")
    #expect(row.built("strain") == "Apple Watch heart rate, steps and 1 NavFit session")
    #expect(row.built("recovery") == "Oura ring and Apple Watch")
  }

  @Test func `a new server's feed shows NavFit's Sleep and Strain, never Oura's in a gap`() throws {
    let answer = try decodeDays(feed([oldRow, newRow]))
    let mode = answer.mode
    #expect(mode == ScoreMode(sleep: true, strain: true))
    let days = try #require(answer.days)
    #expect(days[1].score("sleep", mode: mode) == 77)
    #expect(days[1].score("strain", mode: mode) == 44)
    // The day without NavFit's score is a gap, not Oura's 80.
    #expect(days[0].score("sleep", mode: mode) == nil)
    #expect(days[0].score("strain", mode: mode) == nil)
    #expect(HealthDraw.values("sleep", from: "2026-11-30", to: "2026-12-01", in: days).map(\.value) == [77])
    // The month calendar follows the same rule.
    #expect(MonthGrid.value("sleep", day: "2026-11-30", row: days[0], recovery: [:], food: [:], mode: mode) == nil)
  }

  @Test func `an older server's feed still shows the older figures`() throws {
    let answer = try decodeDays(feed([oldRow]))
    #expect(answer.mode == .old)
    let row = try #require(answer.days?.first)
    #expect(row.score("sleep", mode: answer.mode) == 80)
    #expect(row.score("strain", mode: answer.mode) == 25)
    #expect(row.built("sleep") == nil)
    #expect(row.built("recovery") == "Based on 5 of 5 signals, ring")
  }

  @Test func `recovery parts without z or d, and a detail without cv, still read`() throws {
    let row = #"{"d":"2026-12-01","m":{},"lv":60,"lx":{"p":[{"k":"hrv","t":"HRV","r":"30 ms","u":"31 ms","w":0.4,"ph":"Near usual"}]}}"#
    let answer = try decodeDays(feed([row]))
    #expect(answer.days?.first?.lx?.p.first?.d == nil)
    #expect(ServerNightScores(feed: answer).score(on: "2026-12-01")?.parts.first?.bar == nil)
  }

  @Test func `both devices names its source`() throws {
    let answer = try decodeDays(feed([oldRow, newRow]))
    let scores = ServerNightScores(feed: answer)
    #expect(scores.score(on: "2026-12-01")?.source == "NavFit, from your ring and Apple Watch")
    #expect(scores.score(on: "2026-11-30")?.source == "NavFit, from your ring")
  }

  @Test func `the widget draws NavFit's scores, else the older rings`() throws {
    let new = try JSONDecoder().decode(HealthNow.self, from: Data("""
      {"ok":true,"dayLabel":"Today","rings":{"strain":31,"recovery":71,"sleep":82,"readiness":74},
       "scores":{"sleep":77,"recovery":71,"strain":44},
       "built":{"sleep":"Oura ring and Apple Watch","recovery":"Oura ring and Apple Watch","strain":"Apple Watch only"},
       "ouraSleep":82,"versions":{"sleep":"s1","recovery":"v2","strain":"t2"}}
      """.utf8))
    #expect(new.shownRings == HealthNow.Rings(strain: 44, recovery: 71, sleep: 77, readiness: 74))
    #expect(new.built?.strain == "Apple Watch only")
    #expect(new.ouraSleep == 82)
    #expect(new.versions?.strain == "t2")
    #expect(!new.waitingForRingData)

    // NavFit has no Sleep yet: a dash, never Oura's 82.
    let thin = try JSONDecoder().decode(HealthNow.self, from: Data(#"{"ok":true,"rings":{"sleep":82,"recovery":71},"scores":{"sleep":null,"recovery":71,"strain":10}}"#.utf8))
    #expect(thin.shownRings.sleep == nil)
    #expect(thin.waitingForRingData)

    let old = try JSONDecoder().decode(HealthNow.self, from: Data(#"{"ok":true,"rings":{"strain":31,"recovery":71,"sleep":82}}"#.utf8))
    #expect(old.shownRings == HealthNow.Rings(strain: 31, recovery: 71, sleep: 82))
  }
}

// The server's own feeds, made by its code from the made-up card in server/packages/service/test/ported/tests/fixtures/navfit-both.
private final class FixtureToken {}

private func fixture(_ name: String) throws -> Data {
  let url = try #require(Bundle(for: FixtureToken.self).url(forResource: name, withExtension: "json"))
  return try Data(contentsOf: url)
}

struct BothDevicesFixtureTests {
  @Test(arguments: ["both-health-days-15", "both-health-days-15-v3"])
  func `the server's day feed reads whole`(_ name: String) throws {
    let answer = try HealthDaysFeed.interpret(try fixture(name), status: 200, contentType: "application/json")
    let days = try #require(answer.days)
    #expect(days.count == 15)
    #expect(answer.mode == ScoreMode(sleep: true, strain: true))
    let today = try #require(days.last)
    #expect(today.ns != nil && today.ts != nil && today.nb != nil)
    #expect(today.nx?.cv?.isEmpty == false && today.nx?.p?.isEmpty == false)
    #expect(today.tx?.p?.allSatisfy { $0.s != nil && $0.w != nil } == true)
    #expect(today.built("sleep") != nil && today.built("strain") != nil && today.built("recovery") != nil)
    // The older rows carry the numbers but not the detail.
    #expect(days.first?.ns != nil && days.first?.nx == nil)
    // A day without Watch heart rate: Strain v1 with its own line.
    #expect(days.first { $0.d == "2026-11-18" }?.built("strain")?.contains("no Watch heart rate") ?? true)
    // The ring-less night is named as the Watch's alone.
    #expect(ServerNightScores(feed: answer).score(on: "2026-11-20")?.source == "NavFit, from the Watch alone")
  }

  @Test func `a v3 row with both devices reads, its parts and its source`() throws {
    let row = try JSONDecoder().decode(HealthDays.Day.self, from: try fixture("both-health-days-row-v3"))
    #expect(row.ls == "b")
    #expect(row.lx?.p.first?.r == "45 ms ring, 65 ms Watch")
    let answer = HealthDays(ok: true, days: [row])
    #expect(ServerNightScores(feed: answer).score(on: row.d)?.source == "NavFit, from your ring and Apple Watch")
    _ = try JSONDecoder().decode(HealthDays.Day.self, from: try fixture("both-health-days-row"))
  }

  @Test(arguments: ["both-health-now", "both-health-now-v3"])
  func `the server's widget feed draws NavFit's scores`(_ name: String) throws {
    let now = try HealthFeed.interpret(try fixture(name), status: 200, contentType: "application/json")
    let scores = try #require(now.scores)
    #expect(now.shownRings.sleep == scores.sleep && now.shownRings.strain == scores.strain && now.shownRings.recovery == scores.recovery)
    #expect(now.built?.sleep != nil)
    #expect(now.versions?.sleep == "s1" && now.versions?.strain == "t2")
  }
}
