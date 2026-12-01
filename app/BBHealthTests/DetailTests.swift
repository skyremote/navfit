import Foundation
import Testing

// The rules behind the detail pages: the usual band, the sparkline and its gaps, the bedtime clock,
// how a night is put together, the heart rate dip, which recovery number leads, the feel rating, and
// the feed's new Oura parts.

private func days(_ count: Int, endingOn last: String) -> [String] {
  (0..<count).map { HealthDraw.shift(last, by: $0 - count + 1) }
}

struct UsualBandTests {
  @Test func `the band is the middle half of the 30 days, so a usual reading sits inside it and an above or below one outside`() throws {
    let keys = days(30, endingOn: "2026-11-29")
    var values = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, Double(40 + $0)) })
    let band = try #require(UsualBand.on("2026-11-29", in: values))
    #expect(abs(band.low - 47.25) < 0.001)
    #expect(abs(band.high - 61.75) < 0.001)
    for (day, value) in [("2026-11-29", 55.0), ("2026-11-29", 46.0), ("2026-11-29", 63.0)] {
      values[day] = value
      let band = try #require(UsualBand.on(day, in: values))
      let standing = try #require(Standing.of(value, recent: UsualBand.month(endingOn: day, in: values)))
      let inside = value >= band.low && value <= band.high
      #expect(inside == (standing == "usual"), "\(value) is \(standing)")
    }
  }

  @Test func `the band needs five readings in the 30 days`() {
    let keys = days(4, endingOn: "2026-11-29")
    var values = Dictionary(uniqueKeysWithValues: keys.map { ($0, 50.0) })
    #expect(UsualBand.on("2026-11-29", in: values) == nil)
    values["2026-11-01"] = 52
    #expect(UsualBand.on("2026-11-29", in: values) != nil)
    // A reading 31 days back does not count.
    values = Dictionary(uniqueKeysWithValues: keys.map { ($0, 50.0) })
    values["2026-10-29"] = 52
    #expect(UsualBand.on("2026-11-29", in: values) == nil)
  }

  @Test func `a range gives its low, high and median`() throws {
    let values = ["2026-11-01": 10.0, "2026-11-02": 30, "2026-11-03": 20, "2026-12-01": 99]
    let summary = try #require(RangeSummary.of(values, from: "2026-11-01", to: "2026-11-30"))
    #expect(summary == RangeSummary(low: 10, high: 30, median: 20, count: 3))
    #expect(RangeSummary.of(values, from: "2025-01-01", to: "2025-01-31") == nil)
  }
}

struct SparklineTests {
  @Test func `a day without a reading leaves a gap, and the marker sits on the chosen day at the right`() throws {
    let keys = days(30, endingOn: "2026-11-29")
    var values: [String: Double] = [:]
    for (i, key) in keys.enumerated() where i != 10 && i != 11 { values[key] = Double(i % 5) }
    let layout = SparkLayout.make(values, endingOn: "2026-11-29")
    #expect(layout.runs.count == 2)
    #expect(layout.runs[0].count == 10)
    #expect(layout.runs[1].count == 18)
    let marker = try #require(layout.marker)
    #expect(marker.x == 1)
    let points: [SparkLayout.Point] = layout.runs.flatMap { $0 }
    let inBox = points.allSatisfy { (point: SparkLayout.Point) -> Bool in (0...1).contains(point.x) && (0...1).contains(point.y) }
    #expect(inBox)
  }

  @Test func `a measure that joins runs straight across the gap, and a score keeps its fixed scale`() throws {
    let values = ["2026-11-01": 50.0, "2026-11-15": 100, "2026-11-29": 0]
    let joined = SparkLayout.make(values, endingOn: "2026-11-29", fixed: true, joins: true)
    #expect(joined.runs.count == 1)
    #expect(joined.runs[0].map(\.y) == [0.5, 1, 0])
    #expect(SparkLayout.make(values, endingOn: "2026-11-29").runs.count == 3)
  }

  @Test func `no reading on the chosen day means no marker, and the band follows the 30 days of each day`() {
    let keys = days(40, endingOn: "2026-11-28")
    let values = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, Double($0)) })
    let layout = SparkLayout.make(values, endingOn: "2026-11-29")
    #expect(layout.marker == nil)
    #expect(layout.band.count == 1)
    #expect(layout.band[0].count == 30)
    #expect(layout.band[0].allSatisfy { $0.low < $0.high })
  }
}

struct NightDetailTests {
  @Test func `a night from 23:30 to 07:00 sits on the dial from just before the top to a quarter past`() throws {
    let arc = try #require(ClockArc.of(start: -30, end: 420))
    #expect(abs(arc.from - 1410.0 / 1440) < 1e-9)
    #expect(abs(arc.to - (1410.0 + 450) / 1440) < 1e-9)
    let late = try #require(ClockArc.of(start: 132, end: 708))
    #expect(abs(late.from - 132.0 / 1440) < 1e-9)
    #expect(ClockArc.of(start: 400, end: 300) == nil)
    #expect(Series.clock(-30) == "23:30")
    #expect(Series.clock(432) == "07:12")
  }

  @Test func `Oura's night comes first, in seconds, and the phone's night fills in when Oura has none`() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    var row = HealthDays.Day(d: "2026-11-28", m: ["sleepLength": .init(v: 25_000, t: "6h 57m", s: "O")])
    row.n = .init(bs: -19, be: 432, ib: 451, la: 9, dp: 70, rm: 100, li: 265, aw: 33, br: 14.6)
    let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 23, minute: 0))!
    let phone = Night(day: "2026-11-28", start: start, end: start.addingTimeInterval(8 * 3600), source: "Apple Watch",
                      asleep: 26_000, deep: 3000, rem: 6000, core: 17_000, awake: 1200)
    let readings = NightReadings(day: "2026-11-28", breathing: 15.1)

    let oura = try #require(NightView.make(day: "2026-11-28", feed: row, phone: phone, readings: readings, calendar: calendar))
    #expect(oura.source == "Oura")
    #expect(oura.bedStart == -19)
    #expect(oura.fellAsleep == -10)
    #expect(oura.inBed == 27_060.0)
    #expect(oura.asleep == 25_000)
    #expect(oura.breathing == 14.6)
    #expect(oura.stageShares?.count == 4)

    row.n = nil
    let watch = try #require(NightView.make(day: "2026-11-28", feed: row, phone: phone, readings: readings, calendar: calendar))
    #expect(watch.source == "Apple Watch")
    #expect(watch.bedStart == -60)
    #expect(watch.bedEnd == 420)
    #expect(watch.inBed == 28_800.0)
    #expect(watch.asleep == 25_000) // the Health tab's sleep duration wins
    #expect(watch.latency == nil)
    #expect(watch.breathing == 15.1)
    #expect(NightView.make(day: "2026-11-28", feed: nil, phone: nil, readings: nil, calendar: calendar) == nil)
  }

  @Test func `the heart rate dip is how far the sleeping average sat below the waking one`() {
    #expect(HeartDip.percent(waking: 80, sleeping: 60) == 25)
    #expect(HeartDip.percent(waking: nil, sleeping: 60) == nil)
    #expect(HeartDip.percent(waking: 0, sleeping: 60) == nil)
  }

  @Test func `figures are written plainly, durations and clock times included`() {
    let base = Series(key: "x", title: "X", glyph: "sleep", colour: "blue", figure: .duration, unit: nil, values: [:], source: "Oura")
    #expect(base.write(27_000) == "7h 30m")
    #expect(base.write(1800) == "30m")
    var minutes = base; minutes.figure = .minutes
    #expect(minutes.write(17) == "17m")
    var tenth = base; tenth.figure = .tenth; tenth.unit = "/min"
    #expect(tenth.write(14.62) == "14.6 /min")
    #expect(tenth.parts(14.0) == ("14", "/min"))
  }

  @Test func `a reading's standing comes from the server when given, else from its own 30 days`() {
    let keys = days(10, endingOn: "2026-11-29")
    var values = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, Double($0)) })
    values["2026-11-29"] = 100
    var series = Series(key: "x", title: "X", glyph: "sleep", colour: "blue", figure: .whole, unit: nil, values: values, source: "Oura")
    #expect(series.standing(on: "2026-11-29") == "high")
    series.standings["2026-11-29"] = "usual"
    #expect(series.standing(on: "2026-11-29") == "usual")
    #expect(series.standing(on: "2026-12-01") == nil)
  }
}

struct RecoveryLeadTests {
  @Test func `one Recovery number: NavFit's score or nothing, never Oura's on NavFit's scale`() {
    let night = NightScore(day: "2026-11-29", value: 96, parts: [], version: "v2", source: "NavFit", weights: "")
    #expect(RecoveryLead.ring(night) == 96)
    #expect(RecoveryLead.ring(nil) == nil)
    #expect(RecoveryLead.strip(44) == 44)
    #expect(RecoveryLead.strip(nil) == nil)
  }

  @Test func `the band words are plain and follow the number the user sees`() {
    let words = [99, 90, 89, 75, 74, 50, 49, 25, 24, 5].map(RecoveryBand.words)
    #expect(words == ["Excellent", "Excellent", "Good", "Good", "Fair", "Fair", "Low", "Low", "Very low", "Very low"])
    #expect(!words.contains { $0.localizedCaseInsensitiveContains("usual") })
  }

  @Test func `Last night's history gives each night its own score, and the formula is v1 in one place`() {
    let usual = NightReadings(day: "", asleep: 25_000, hrv: 40, sleepingHeartRate: 50)
    let nights = (0..<12).map { i -> NightReadings in
      var night = usual
      night.day = HealthDraw.shift("2026-11-01", by: i)
      night.hrv = 40 + Double(i % 3)
      return night
    }
    let history = LastNight.history(nights)
    #expect(history.count == 7) // the first five nights have no five earlier nights
    #expect(history["2026-11-12"] == LastNight.score(nights)?.score)
    #expect(LastNightFormula.version == "v1")
    #expect(abs(LastNight.Part.allCases.reduce(0) { $0 + LastNightFormula.weight($1) } - 1) < 1e-9)
    #expect(LastNightFormula.weightsLine.hasPrefix("heart rate variability 30%"))
  }
}

struct StrainAndDaysTests {
  @Test func `Strain is half steps against 10,000 and half workout minutes against 60`() {
    #expect(StrainParts.steps(5000) == 25)
    #expect(StrainParts.steps(20_000) == 50)
    #expect(StrainParts.workout(30) == 25)
    #expect(StrainParts.workout(nil) == 0)
  }

  @Test func `the day switcher stops at the first and last day`() {
    #expect(DayStep.move("2026-11-28", by: 1, first: "2026-01-01", last: "2026-11-29") == "2026-11-29")
    #expect(DayStep.move("2026-11-29", by: 1, first: "2026-01-01", last: "2026-11-29") == nil)
    #expect(DayStep.move("2026-01-01", by: -1, first: "2026-01-01", last: "2026-11-29") == nil)
    #expect(DayStep.move("2026-03-01", by: -1, first: "2026-01-01", last: "2026-11-29") == "2026-02-28")
  }
}

struct FeelTests {
  @Test func `a rating is written as one line with its tags in a fixed order`() {
    #expect(Feel.line(FeelEntry(feel: 4, tags: ["travel", "alcohol"])) == "4 · Alcohol, Travel")
    #expect(Feel.line(FeelEntry(feel: 2, tags: [])) == "2")
  }

  @Test func `this phone's rating is shown first, the other phone's from the feed when this one has none`() {
    var row = HealthDays.Day(d: "2026-11-29", m: [:])
    row.f = 3
    row.tg = ["ill", "coffee"]
    #expect(Feel.shown(own: nil, feed: row) == FeelEntry(feel: 3, tags: ["ill"]))
    #expect(Feel.shown(own: FeelEntry(feel: 5, tags: []), feed: row) == FeelEntry(feel: 5, tags: []))
    row.f = 9
    #expect(Feel.shown(own: nil, feed: row) == nil)
  }

  @Test func `ratings go inside the upload, an older changed day is added, and a day without one sends no field`() throws {
    var health = HealthDay(day: "2026-11-28")
    health.watchSteps = 5000
    let ratings = ["2026-11-28": FeelEntry(feel: 4, tags: ["travel", "travel", "x"]), "2026-11-01": FeelEntry(feel: 2, tags: []),
                   "2026-10-01": FeelEntry(feel: 5, tags: [])]
    let sent = DailySummary.addFeel([health, HealthDay(day: "2026-11-29")], ratings: ratings, changed: ["2026-11-01"], firstDay: "2026-11-23", today: "2026-11-29")
    #expect(sent.map(\.day) == ["2026-11-01", "2026-11-28", "2026-11-29"])
    #expect(sent[1].feel == 4)
    #expect(sent[1].tags == ["travel"])
    #expect(sent[1].watchSteps == 5000)
    let json = String(decoding: try JSONEncoder().encode(sent), as: UTF8.self)
    #expect(json.contains(#""feel":4"#))
    #expect(json.contains(#""tags":["travel"]"#))
    let last = String(decoding: try JSONEncoder().encode(sent[2]), as: UTF8.self)
    #expect(!last.contains("feel"))
    #expect(!last.contains("tags"))
  }
}

struct OuraPartsTests {
  private let answer = """
  {"ok":true,"today":"2026-11-29","measures":[],
   "parts":[{"key":"pn","of":"readiness","oura":"previous_night","title":"Previous night"},{"key":"sb","of":"readiness","oura":"sleep_balance","title":"Sleep balance"},
            {"key":"ts","of":"sleep","oura":"total_sleep","title":"Total sleep"},{"key":"ef","of":"sleep","oura":"efficiency","title":"Efficiency"}],
   "tags":{"travel":"Travel"},
   "days":[{"d":"2026-11-28","st":null,"re":71,"sl":80,"m":{}},
           {"d":"2026-11-29","st":null,"re":68,"sl":83,"m":{},"rp":[93,null],"sp":[97],"n":{"bs":132,"be":708,"ib":576,"la":17,"br":15.9},"f":4,"tg":["travel"]}]}
  """

  @Test func `the feed's part scores, night detail and rating decode, and an older answer without them still does`() throws {
    let feed = try HealthDaysFeed.interpret(Data(answer.utf8), status: 200, contentType: "application/json")
    let days = try #require(feed.days)
    #expect(feed.part("pn", of: "readiness", on: days[1]) == 93)
    #expect(feed.part("sb", of: "readiness", on: days[1]) == nil)
    #expect(feed.part("ts", of: "sleep", on: days[1]) == 97)
    #expect(feed.part("ef", of: "sleep", on: days[1]) == nil) // a trailing part Oura did not give is left off the list
    #expect(feed.part("pn", of: "readiness", on: days[0]) == nil)
    #expect(days[1].n?.bs == 132)
    #expect(days[1].f == 4)
    #expect(days[1].tg == ["travel"])
    #expect(days[0].n == nil)
  }
}

struct MorningTapTests {
  @Test func `the question is against a usual morning, with the ends and the middle named`() {
    #expect(Feel.question == "How do you feel this morning?")
    #expect(Feel.against == "Against a usual morning")
    #expect((1...5).map(Feel.label) == ["Much worse", nil, "Usual", nil, "Much better"])
    #expect(Feel.tagsHeading == "Last night:")
  }

  @Test func `a rating records when it was given and whether the score was on screen, and a tag change keeps that`() throws {
    let first = try #require(Feel.record(previous: nil, feel: 4, tags: ["travel"], drinks: nil, at: "2026-11-29T07:40:00+01:00", scoreSeen: false))
    #expect(first == FeelEntry(feel: 4, tags: ["travel"], drinks: nil, at: "2026-11-29T07:40:00+01:00", afterScore: false))
    let tagged = try #require(Feel.record(previous: first, feel: 4, tags: ["alcohol", "travel"], drinks: 2, at: "2026-11-29T12:00:00+01:00", scoreSeen: true))
    #expect(tagged.at == "2026-11-29T07:40:00+01:00")
    #expect(tagged.afterScore == false)
    #expect(tagged.drinks == 2)
    let changed = try #require(Feel.record(previous: tagged, feel: 2, tags: tagged.tags, drinks: 2, at: "2026-11-29T12:05:00+01:00", scoreSeen: true))
    #expect(changed.at == "2026-11-29T12:05:00+01:00")
    #expect(changed.afterScore == true)
  }

  @Test func `drinks count only with Alcohol, from 0 to 10, and show in the line`() throws {
    #expect(Feel.clean(FeelEntry(feel: 3, tags: ["travel"], drinks: 4))?.drinks == nil)
    #expect(Feel.clean(FeelEntry(feel: 3, tags: ["alcohol"], drinks: 14))?.drinks == 10)
    #expect(Feel.line(FeelEntry(feel: 3, tags: ["alcohol", "ill"], drinks: 2)) == "3 · Alcohol (2), Ill")
    #expect(Feel.line(FeelEntry(feel: 3, tags: ["alcohol"], drinks: 0)) == "3 · Alcohol (0)")
  }

  @Test func `the time and the score flag go in the upload, and the other phone's come back from the feed`() throws {
    let entry = FeelEntry(feel: 4, tags: ["alcohol"], drinks: 1, at: "2026-11-29T07:40:00+01:00", afterScore: false)
    let sent = DailySummary.addFeel([], ratings: ["2026-11-29": entry], changed: [], firstDay: "2026-11-23", today: "2026-11-29")
    let json = String(decoding: try JSONEncoder().encode(sent), as: UTF8.self)
    #expect(json.contains(#""drinks":1"#))
    #expect(json.contains(#""feelAt":"2026-11-29T07:40:00+01:00""#))
    #expect(json.contains(#""feelAfterScore":false"#))
    var row = HealthDays.Day(d: "2026-11-29", m: [:])
    row.f = 4; row.tg = ["alcohol"]; row.dr = 1; row.fa = "2026-11-29T07:40:00+01:00"; row.fs = false
    #expect(Feel.shown(own: nil, feed: row) == entry)
    #expect(Feel.stamp(Date(timeIntervalSince1970: 1_795_934_400), zone: TimeZone(identifier: "Europe/Berlin")!) == "2026-11-29T07:40:00+01:00")
  }
}

struct NightScoreTests {
  @Test func `the screens see Last night through one small shape: a value, its parts, a version and a source`() throws {
    let nights = (0..<12).map { i in
      NightReadings(day: HealthDraw.shift("2026-11-01", by: i), asleep: 25_000 + Double(i % 3) * 600, hrv: 40 + Double(i % 3), sleepingHeartRate: 50)
    }
    let source: any NightScoreSource = PhoneNightScores(nights: nights)
    let score = try #require(source.score(on: "2026-11-12"))
    #expect(score.centred == LastNight.score(nights)?.score)
    #expect(score.value == RecoveryScale.display(Double(LastNight.score(nights)!.score)))
    #expect(score.version == "v1")
    #expect(score.source == "v1, from this phone")
    #expect(score.parts.map(\.title) == ["Heart rate variability during sleep", "Lowest heart rate during sleep", "Time asleep"])
    #expect(score.parts[0].value.hasSuffix(" ms"))
    #expect(source.history()["2026-11-12"] == score.value)
    #expect(source.score(on: "2026-11-02") == nil)
  }
}

private let v2Feed = """
{"ok":true,"today":"2026-11-29","measures":[],
 "recovery":{"version":"v2","weights":{"hrv":0.25,"heart":0.25,"sleep":0.2,"breathing":0.15,"temperature":0.15},
   "bands":{"e":"Excellent","g":"Good","f":"Fair","l":"Low","v":"Very low"},
   "sources":{"r":"ring","w":"watch-only"},"note":"The weights are NavFit's own. No vendor publishes its formula."},
 "days":[
  {"d":"2026-11-26","st":null,"re":49,"sl":null,"m":{},"lv":56,"lb":"f"},
  {"d":"2026-11-27","st":null,"re":47,"sl":null,"m":{},"lv":78,"lb":"g","ls":"w"},
  {"d":"2026-11-28","st":null,"re":71,"sl":null,"m":{},"n":{"bs":279,"ph":"4422111"}},
  {"d":"2026-11-29","st":null,"re":68,"sl":83,"m":{},"lv":96,"lb":"e",
   "lx":{"c":93,"cv":"Based on 5 of 5 signals, ring","p":[{"k":"hrv","t":"Heart rate variability","r":"32 ms","u":"23 ms","z":0.84,"d":-0.84,"w":0.25,"ph":"Lifted the score"}],
         "t":{"v":48,"c":31,"b":"l","w":"This week: 3 nights Good or better, 3 Low or worse, 1 Fair.","l":["Heart rate variability: 21 ms this week, usual 19 to 28 ms"]}}}]}
"""

struct RecoveryV2Tests {
  private func feed() throws -> HealthDays { try HealthDaysFeed.interpret(Data(v2Feed.utf8), status: 200, contentType: "application/json") }

  @Test func `the scale the user sees: 1 reads 5, the user's middle night reads 75, 99 reads 99`() {
    #expect(RecoveryScale.display(1) == 5)
    #expect(RecoveryScale.display(50) == 75)
    #expect(RecoveryScale.display(99) == 99)
    #expect(RecoveryScale.display(25) == 39)
    #expect(RecoveryScale.display(75) == 87)
  }

  @Test func `the server's v2 decodes with its band, coverage, parts and Trend`() throws {
    let mac = ServerNightScores(feed: try feed())
    let score = try #require(mac.score(on: "2026-11-29"))
    #expect(score.value == 96)
    #expect(score.centred == 93)
    #expect(score.band == "Excellent")
    #expect(score.coverage == "Based on 5 of 5 signals, ring")
    #expect(score.parts.first?.moved == "Lifted the score")
    #expect(score.parts.first?.share == 0.25)
    // The week as a count; a weekly score from an older server (v 48, b "l") is never read.
    #expect(score.trend == NightScore.Trend(week: "This week: 3 nights Good or better, 3 Low or worse, 1 Fair.", lines: ["Heart rate variability: 21 ms this week, usual 19 to 28 ms"]))
    #expect(score.version == "v2")
    #expect(mac.weights.hasPrefix("heart rate variability 25%"))
    #expect(mac.score(on: "2026-11-27")?.source.contains("Watch") == true)
    #expect(mac.history() == ["2026-11-26": 56, "2026-11-27": 78, "2026-11-29": 96])
  }

  @Test func `the order: the server's v2 for the day, then the phone's v1, then an earlier v2 with its date`() throws {
    let mac = ServerNightScores(feed: try feed())
    let nights = (0..<12).map { i in
      NightReadings(day: HealthDraw.shift("2026-11-17", by: i), asleep: 25_000 + Double(i % 3) * 600, hrv: 40 + Double(i % 3), sleepingHeartRate: 50)
    }
    let phone = PhoneNightScores(nights: nights)
    let scores = NightScores(mac: mac, phone: phone)
    #expect(scores.score(on: "2026-11-29")?.value == 96)
    #expect(scores.score(on: "2026-11-28")?.source == "v1, from this phone")
    let noPhone = NightScores(mac: mac, phone: PhoneNightScores(nights: []))
    let standIn = try #require(noPhone.score(on: "2026-11-28"))
    #expect(standIn.day == "2026-11-27")
    #expect(standIn.note?.contains("Fri 27 Nov") == true)
    #expect(noPhone.score(on: "2026-12-20") == nil)
  }

  @Test func `the Recovery ring shows a number when no rating exists`() throws {
    let answer = try feed()
    let today = try #require(answer.days?.last)
    #expect(today.f == nil)
    let night = NightScores(mac: ServerNightScores(feed: answer), phone: PhoneNightScores(nights: [])).score(on: today.d)
    #expect(RecoveryLead.ring(night) == 96)
    // And with no NavFit score at all, the ring is empty: Oura's 68 is never drawn on NavFit's scale.
    #expect(RecoveryLead.ring(nil) == nil)
  }

  @Test func `the widget feed's v2 fields decode, and an older server without them still does`() throws {
    let new = #"{"ok":true,"dayLabel":"Today","rings":{"strain":20,"recovery":96,"sleep":83,"readiness":68},"recoveryFrom":"navfit","recoveryBand":"Excellent","stats":[]}"#
    let now = try HealthFeed.interpret(Data(new.utf8), status: 200, contentType: "application/json")
    #expect(now.rings?.recovery == 96)
    #expect(now.rings?.readiness == 68)
    #expect(now.recoveryFrom == "navfit")
    let old = #"{"ok":true,"dayLabel":"Today","rings":{"strain":20,"recovery":68,"sleep":83},"stats":[]}"#
    #expect(try HealthFeed.interpret(Data(old.utf8), status: 200, contentType: "application/json").rings?.readiness == nil)
  }

  @Test func `the night's stages become runs, and a string it cannot read gives none`() {
    let runs = Hypnogram.runs("4422111")
    #expect(runs == [.init(stage: .awake, start: 0, length: 2), .init(stage: .light, start: 2, length: 2), .init(stage: .deep, start: 4, length: 3)])
    #expect(Hypnogram.runs("44x2") == nil)
    #expect(Hypnogram.runs(nil) == nil)
  }

  @Test func `blood oxygen gets a note only after two nights 3 points below usual, never a score`() {
    var nights = (0..<20).map { NightReadings(day: HealthDraw.shift("2026-11-01", by: $0), oxygen: 96) }
    nights.append(NightReadings(day: "2026-11-21", oxygen: 92.5))
    #expect(!OxygenNote.applies(nights, on: "2026-11-21"))
    nights.append(NightReadings(day: "2026-11-22", oxygen: 92.9))
    #expect(OxygenNote.applies(nights, on: "2026-11-22"))
    #expect(!OxygenNote.applies(Array(nights.suffix(10)), on: "2026-11-22"))
  }
}


struct ChartScrubTests {
  private func at(_ day: String, hours: Double) -> Date { HealthDraw.date(day)!.addingTimeInterval(hours * 3600) }

  @Test func `the thumb snaps to the nearest day, a gap day included, and never past the first or last`() {
    // Points sit at the start of their day: 13:00 is nearer the next day.
    #expect(ChartScrub.snap(at("2026-11-20", hours: 11), first: "2026-11-01", last: "2026-11-30") == "2026-11-20")
    #expect(ChartScrub.snap(at("2026-11-20", hours: 13), first: "2026-11-01", last: "2026-11-30") == "2026-11-21")
    // A day without a reading is still a day.
    #expect(ChartScrub.readout("2026-11-24", nil) == "24 Nov · No reading")
    #expect(ChartScrub.snap(at("2026-10-20", hours: 0), first: "2026-11-01", last: "2026-11-30") == "2026-11-01")
    #expect(ChartScrub.snap(at("2026-12-09", hours: 0), first: "2026-11-01", last: "2026-11-30") == "2026-11-30")
    #expect(ChartScrub.snap(at("2026-11-01", hours: 0), first: "2026-11-01", last: "2026-11-30") == "2026-11-01")
  }

  @Test func `bars fill their day, so the day the thumb is in wins; a year of days still snaps to a day`() {
    #expect(ChartScrub.snap(at("2026-11-20", hours: 20), first: "2026-11-16", last: "2026-11-29", spans: true) == "2026-11-20")
    #expect(ChartScrub.snap(at("2026-03-03", hours: 2), first: "2025-11-30", last: "2026-11-29") == "2026-03-03")
    #expect(ChartScrub.snap(Date(), first: "2026-11-30", last: "2026-11-29") == nil)
  }

  @Test func `the readout reads like the server's hover: the date, a middle dot, the value with its unit`() {
    #expect(ChartScrub.readout("2026-11-28", "90") == "28 Nov · 90")
    #expect(ChartScrub.readout("2026-11-24", "46 ms") == "24 Nov · 46 ms")
  }
}
