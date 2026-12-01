import Foundation
import Testing

// The first test is the server's own Apple Health import fixture, written as HealthKit readings, so
// both sides must agree on the numbers.

private let zone = TimeZone(secondsFromGMT: 3600)!
private let calendar: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = zone
  return c
}()

/// "2026-11-27 01:05" in UTC+1.
private func at(_ text: String) -> Date {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.timeZone = zone
  f.dateFormat = "yyyy-MM-dd HH:mm"
  return f.date(from: text)!
}

private let watch = "<<HKDevice>, name:Apple Watch, manufacturer:Apple Inc., model:Watch, hardware:Watch1,1, software:1.0>"
private let phone = "<<HKDevice>, name:iPhone, manufacturer:Apple Inc., model:iPhone, hardware:iPhone1,1, software:1.0>"

private func steps(_ from: String, _ to: String, _ n: Double, source: String = "Apple Watch", device: String = watch) -> HealthRecord {
  HealthRecord(kind: .steps, start: at(from), end: at(to), value: n, sourceName: source, device: device)
}
private func asleep(_ from: String, _ to: String, source: String = "Apple Watch") -> HealthRecord {
  HealthRecord(kind: .asleep, start: at(from), end: at(to), sourceName: source, device: watch)
}
private func reading(_ m: Measure, _ when: String, _ v: Double, source: String, device: String = "") -> HealthRecord {
  HealthRecord(kind: .quantity(m), start: at(when), end: at(when), value: v, sourceName: source, device: device)
}
private func workout(_ from: String, _ to: String, source: String, device: String = "") -> HealthRecord {
  HealthRecord(kind: .workout(activity: "37"), start: at(from), end: at(to), sourceName: source, device: device)
}
private func run(_ records: [HealthRecord], from: String = "2026-11-01", to: String = "2026-11-27") -> [HealthDay] {
  DailySummary.summarise(records, firstDay: from, today: to, calendar: calendar)
}

struct DailySummaryTests {
  @Test func `matches the server's importer on its own sample`() throws {
    let d = "2026-11-27 "
    let days = run([
      steps(d + "01:00", d + "01:10", 300, source: "Apple Watch", device: ""),
      steps(d + "01:05", d + "01:15", 200, source: "Apple Watch", device: ""),
      steps(d + "01:00", d + "01:15", 550, source: "iPhone", device: phone),
      steps(d + "01:00", d + "01:15", 2400, source: "Oura", device: ""),
      asleep(d + "02:00", d + "03:00", source: "Apple Watch"),
      asleep(d + "02:00", d + "03:30", source: "Apple Watch"),
      reading(.watchHrv, d + "07:00", 45, source: "Apple Watch"),
      reading(.weightKg, d + "10:00", 180 * 0.45359237, source: "Scale"),
      reading(.bodyFatPercent, d + "10:00", 0.21, source: "Scale"),
      workout(d + "08:00", d + "08:45", source: "Apple Watch"),
      workout(d + "08:00", d + "08:45", source: "Workout App"),
      workout(d + "08:00", d + "08:45", source: "Oura"),
    ])
    #expect(days.count == 1)
    let day = try #require(days.first)
    #expect(day.day == "2026-11-27")
    #expect(day.watchSteps == 400)
    #expect(day.watchSleepSeconds == 5400)
    #expect(day.watchHrv == 45)
    #expect(day.workoutCount == 1)
    #expect(day.workoutMinutes == 45)
    #expect(abs(day.weightKg! - 81.647) < 0.001)
    #expect(abs(day.bodyFatPercent! - 21.0) < 0.000_1)
    #expect(day.watchRestingHeartRate == nil)
    #expect(day.vo2Max == nil)
  }

  @Test func `a night's sleep across midnight counts for the morning it ends`() throws {
    let days = run([
      asleep("2026-11-26 22:30", "2026-11-26 23:50"), // ends before midnight: counts for the 26th
      asleep("2026-11-26 23:55", "2026-11-27 02:00"), // crosses midnight: counts for the 27th, whole
      asleep("2026-11-27 02:00", "2026-11-27 06:30"),
      asleep("2026-11-27 06:00", "2026-11-27 06:45"), // overlaps the last segment by 30 min
    ])
    #expect(days.map(\.day) == ["2026-11-26", "2026-11-27"])
    #expect(days[0].watchSleepSeconds == Double(80 * 60))
    #expect(days[1].watchSleepSeconds == Double((125 + 270 + 15) * 60))
    #expect(days[1].watchSteps == nil)
  }

  @Test func `a day with no readings is left out`() {
    let days = run([
      steps("2026-11-25 09:00", "2026-11-25 09:10", 100),
      steps("2026-11-27 09:00", "2026-11-27 09:10", 250),
    ])
    #expect(days.map(\.day) == ["2026-11-25", "2026-11-27"])
    #expect(run([]).isEmpty)
  }

  @Test func `only Watch heart readings count, and the latest reading of the day wins`() {
    let days = run([
      reading(.watchHrv, "2026-11-27 07:00", 60, source: "iPhone", device: phone),
      reading(.watchRestingHeartRate, "2026-11-27 06:00", 55, source: "Apple Watch", device: watch),
      reading(.watchRestingHeartRate, "2026-11-27 18:00", 52, source: "Apple Watch", device: watch),
      reading(.watchRestingHeartRate, "2026-11-27 12:00", 58, source: "Apple Watch", device: watch),
      reading(.vo2Max, "2026-11-27 12:00", 41.5, source: "Apple Watch", device: watch),
      reading(.bodyFatPercent, "2026-11-27 08:00", 16.2, source: "Scale"), // already a percentage
      reading(.leanMassKg, "2026-11-27 08:00", 70.1, source: "Scale"),
    ])
    #expect(days.count == 1)
    #expect(days[0].watchHrv == nil)
    #expect(days[0].watchRestingHeartRate == 52)
    #expect(days[0].vo2Max == 41.5)
    #expect(days[0].bodyFatPercent == 16.2)
    #expect(days[0].leanMassKg == 70.1)
  }

  @Test func `steps take the busiest Watch, not the sum of two`() {
    let older = "<<HKDevice>, name:Apple Watch, model:Watch, hardware:Watch6,1, software:10.0>"
    let days = run([
      steps("2026-11-27 09:00", "2026-11-27 10:00", 1200),
      steps("2026-11-27 09:00", "2026-11-27 10:00", 900, device: older),
      steps("2026-11-27 23:50", "2026-11-28 00:10", 80), // starts on the 27th: counts there, whole
    ])
    #expect(days.count == 1)
    #expect(days[0].watchSteps == 1280)
  }

  @Test func `readings outside the window are dropped`() {
    let days = run([
      steps("2026-11-20 09:00", "2026-11-20 09:10", 100),
      steps("2026-11-21 09:00", "2026-11-21 09:10", 200),
      asleep("2026-11-20 23:00", "2026-11-21 01:00"),
    ], from: "2026-11-21")
    #expect(days.map(\.day) == ["2026-11-21"])
    #expect(days[0].watchSleepSeconds == 7200)
  }

  @Test func `upload JSON writes missing readings as null`() throws {
    var day = HealthDay(day: "2026-11-27")
    day.watchSteps = 400
    let data = try JSONEncoder().encode(HealthUpload(days: [day]))
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let rows = try #require(json["days"] as? [[String: Any]])
    #expect(rows[0].count == 12)
    #expect(rows[0]["vo2Max"] is NSNull)
    #expect(rows[0]["watchSteps"] as? Double == 400)
  }

  @Test func `the window starts at local midnight 364 days back`() {
    let first = DailySummary.firstDay(endingOn: at("2026-11-27 15:00"), days: 365, calendar: calendar)
    #expect(DailySummary.dayKey(first, calendar: calendar) == "2025-11-28")
    #expect(first == at("2025-11-28 00:00"))
  }
}
