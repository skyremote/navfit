import Foundation
import Testing

// The Watch's whole nights and heart-rate minutes (contract v1 of 1 December 2026, "both devices"), on
// made-up fixtures written as Apple Health would hand them over, in Berlin time.

private let zone = TimeZone(identifier: "Europe/Berlin")!
private let calendar: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = zone
  return c
}()

/// "2026-11-30 20:10" in Berlin.
private func at(_ text: String) -> Date {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.timeZone = zone
  f.dateFormat = "yyyy-MM-dd HH:mm"
  return f.date(from: text)!
}

private let watchDevice = "<<HKDevice>, name:Apple Watch, manufacturer:Apple Inc., model:Watch, hardware:Watch1,1, software:1.0>"
private let watchSource = "Apple Watch"

private func piece(_ from: String, _ to: String, _ stage: WatchPiece.Stage, source: String = watchSource, device: String = watchDevice) -> WatchPiece {
  WatchPiece(start: at(from), end: at(to), stage: stage, sourceName: source, device: device)
}
private func value(_ when: String, _ v: Double, minutes: Double = 0, source: String = watchSource, device: String = watchDevice) -> WatchValue {
  WatchValue(start: at(when), end: at(when).addingTimeInterval(minutes * 60), value: v, sourceName: source, device: device)
}

/// A made-up early night of 30 November to 1 December: 20:10 to 04:41, a short wake at 21:40, a short gap before midnight.
private let madeUpNight: [WatchPiece] = [
  piece("2026-11-30 20:10", "2026-11-30 21:40", .core),
  piece("2026-11-30 21:40", "2026-11-30 21:50", .awake),
  piece("2026-11-30 21:50", "2026-11-30 23:00", .deep),
  piece("2026-11-30 23:00", "2026-11-30 23:45", .rem),
  piece("2026-12-01 00:05", "2026-12-01 04:41", .core),
]

struct WatchNightTests {
  // MARK: Nights

  @Test func `a night that crosses midnight lands whole on the day it ends`() throws {
    let nights = WatchNights.nights(WatchReadings(sleep: madeUpNight), calendar: calendar)
    #expect(nights.keys.sorted() == ["2026-12-01"])
    let night = try #require(nights["2026-12-01"])
    #expect(WatchNights.iso(night.start, calendar: calendar) == "2026-11-30T20:10:00+01:00")
    #expect(WatchNights.iso(night.end, calendar: calendar) == "2026-12-01T04:41:00+01:00")
    #expect(night.asleep == (90 + 70 + 45 + 276) * 60)
    #expect(night.deep == 4200.0)
    #expect(night.rem == 2700.0)
    #expect(night.core == 21960.0)
    #expect(night.awake == 10 * 60)

    // The legacy field still splits the night as before, for old servers: 3.4 h and 4.6 h.
    let legacy = DailySummary.summarise(
      madeUpNight.filter(\.isAsleep).map { HealthRecord(kind: .asleep, start: $0.start, end: $0.end, sourceName: $0.sourceName, device: $0.device) },
      firstDay: "2026-11-30", today: "2026-12-01", calendar: calendar)
    #expect(legacy.map(\.day) == ["2026-11-30", "2026-12-01"])
    #expect(((legacy[0].watchSleepSeconds ?? 0) / 360).rounded() / 10 == 3.4)
    #expect(((legacy[1].watchSleepSeconds ?? 0) / 360).rounded() / 10 == 4.6)
  }

  @Test func `the ring and other apps never count`() {
    let readings = WatchReadings(
      sleep: [
        piece("2026-11-30 22:00", "2026-12-01 06:30", .asleep, source: "Oura", device: ""),
        piece("2026-11-30 22:00", "2026-12-01 06:30", .core, source: "Sleep Cycle", device: ""),
        piece("2026-11-30 22:00", "2026-12-01 06:30", .inBed, source: "iPhone", device: "<<HKDevice>, name:iPhone, model:iPhone, hardware:iPhone1,1>"),
      ],
      heartRate: [value("2026-12-01 10:00", 120, source: "Oura", device: ""), value("2026-12-01 10:01", 120, source: "Running App", device: "")])
    #expect(WatchNights.nights(readings, calendar: calendar).isEmpty)
    #expect(WatchNights.bands(readings.heartRate, firstDay: "2026-12-01", today: "2026-12-01", calendar: calendar).isEmpty)

    // Oura's readings during a Watch night are left out of the night's figures too.
    var mixed = WatchReadings(sleep: madeUpNight)
    mixed.hrv = [value("2026-12-01 01:00", 40), value("2026-12-01 01:05", 90, source: "Oura", device: "")]
    mixed.heartRate = [value("2026-12-01 01:00", 50), value("2026-12-01 01:10", 41, source: "Oura", device: "")]
    let night = WatchNights.nights(mixed, calendar: calendar)["2026-12-01"]
    #expect(night?.hrv == 40)
    #expect(night?.lowestHeartRate == 50)
  }

  @Test func `a group under three hours asleep is a nap, not a night`() {
    let nap = WatchReadings(sleep: [piece("2026-12-01 13:00", "2026-12-01 15:45", .core)])
    #expect(WatchNights.nights(nap, calendar: calendar).isEmpty)
    // A nap on the same day as a real night never takes its place.
    let both = WatchReadings(sleep: madeUpNight + nap.sleep)
    #expect(WatchNights.nights(both, calendar: calendar)["2026-12-01"]?.start == at("2026-11-30 20:10"))
  }

  @Test func `pieces three hours apart are two groups`() {
    let split = WatchReadings(sleep: [
      piece("2026-11-30 22:00", "2026-12-01 01:30", .core),
      piece("2026-12-01 04:30", "2026-12-01 06:00", .core),
    ])
    let night = WatchNights.nights(split, calendar: calendar)["2026-12-01"]
    #expect(night?.start == at("2026-11-30 22:00"))
    #expect(night?.asleep == 12600.0)
    // Under three hours apart: one night.
    let joined = WatchReadings(sleep: [
      piece("2026-11-30 22:00", "2026-12-01 01:30", .core),
      piece("2026-12-01 04:29", "2026-12-01 06:00", .core),
    ])
    #expect(WatchNights.nights(joined, calendar: calendar)["2026-12-01"]?.asleep == 18060.0)
  }

  @Test func `two nights ending on one day keeps the longer`() throws {
    let readings = WatchReadings(sleep: [
      piece("2026-11-30 22:00", "2026-12-01 02:00", .core),
      piece("2026-12-01 05:30", "2026-12-01 11:00", .core),
    ])
    let night = try #require(WatchNights.nights(readings, calendar: calendar)["2026-12-01"])
    #expect(night.start == at("2026-12-01 05:30"))
    #expect(night.asleep == 330 * 60)
  }

  @Test func `no stages from the Watch gives null stages`() throws {
    let readings = WatchReadings(sleep: [piece("2026-11-30 23:00", "2026-12-01 07:00", .asleep), piece("2026-11-30 22:40", "2026-12-01 07:10", .inBed)])
    let night = try #require(WatchNights.nights(readings, calendar: calendar)["2026-12-01"])
    #expect(night.deep == nil && night.rem == nil && night.core == nil)
    #expect(night.asleep == 8 * 3600)
    // In bed counts for the night's start and end.
    #expect(night.start == at("2026-11-30 22:40"))
    #expect(night.end == at("2026-12-01 07:10"))
  }

  @Test func `the night's readings are the Watch's between start and end`() throws {
    var readings = WatchReadings(sleep: madeUpNight)
    readings.hrv = [value("2026-11-30 18:00", 99), value("2026-11-30 22:00", 30), value("2026-12-01 02:00", 41)]
    // 21:45 is awake: not a sleeping heart rate. 18:00 is before the night.
    readings.heartRate = [value("2026-11-30 18:00", 40), value("2026-11-30 21:45", 45), value("2026-11-30 22:00", 52), value("2026-12-01 02:00", 49)]
    readings.breathing = [value("2026-11-30 22:00", 14.2), value("2026-12-01 02:00", 14.6)]
    readings.oxygen = [value("2026-11-30 22:00", 95), value("2026-12-01 02:00", 97)]
    readings.wristTemperature = [value("2026-11-29 23:00", 35.9, minutes: 480), value("2026-11-30 19:30", 35.47, minutes: 500)]
    let night = try #require(WatchNights.nights(readings, calendar: calendar)["2026-12-01"])
    #expect(night.hrv == 35.5)
    #expect(night.sleepingHeartRate == 50.5)
    #expect(night.lowestHeartRate == 49)
    #expect(night.breathing == 14.4)
    #expect(night.oxygen == 96)
    #expect(night.wristTemperature == 35.47)
  }

  // MARK: Heart-rate bands

  @Test func `band minutes count until the next sample, five minutes at most`() throws {
    let samples = [
      value("2026-12-01 10:00", 85),  // 2 minutes to the next
      value("2026-12-01 10:02", 95),  // 18 minutes to the next: 5
      value("2026-12-01 10:20", 70),  // under 80: covered, no band
      value("2026-12-01 10:21", 130), // 1 minute
      value("2026-12-01 10:22", 195), // the last: 5
    ]
    let day = try #require(WatchNights.bands(samples, firstDay: "2026-12-01", today: "2026-12-01", calendar: calendar)["2026-12-01"])
    #expect(day.minutes[0] == 2)   // hrBand80
    #expect(day.minutes[1] == 5)   // hrBand90
    #expect(day.minutes[5] == 1)   // hrBand130
    #expect(day.minutes[11] == 5)  // hrBand190
    #expect(day.minutes.reduce(0, +) == 13)
    #expect(day.covered == 14)
  }

  @Test func `a sample over midnight is split between the two days`() {
    let samples = [value("2026-11-30 23:58", 100), value("2026-12-01 00:03", 100)]
    let days = WatchNights.bands(samples, firstDay: "2026-11-30", today: "2026-12-01", calendar: calendar)
    #expect(days["2026-11-30"]?.minutes[2] == 2)
    #expect(days["2026-12-01"]?.minutes[2] == 8.0)
    #expect(days["2026-12-01"]?.covered == 8)
  }

  // MARK: The upload row

  @Test func `a night goes up as all thirteen keys, bands as all thirteen`() throws {
    var readings = WatchReadings(sleep: madeUpNight)
    readings.heartRate = [value("2026-12-01 01:00", 50)]
    let days = WatchNights.add([HealthDay(day: "2026-12-01")], readings: readings, firstDay: "2026-11-25", today: "2026-12-01", calendar: calendar)
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(days[0])) as! [String: Any]
    for key in HealthDay.nightKeys + HealthDay.bandKeys { #expect(json[key] != nil, "missing \(key)") }
    // No HRV that night: an explicit null, so a changed night never keeps the old night's reading.
    #expect(json["watchNightHrv"] is NSNull)
    #expect(json["watchNightStart"] as? String == "2026-11-30T20:10:00+01:00")

    // A day with neither: none of the new keys.
    let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(HealthDay(day: "2026-11-20"))) as! [String: Any]
    for key in HealthDay.nightKeys + HealthDay.bandKeys { #expect(plain[key] == nil) }
  }

  @Test func `before the flags the body has only the old keys`() throws {
    let rows = DailySummary.summarise(
      [HealthRecord(kind: .asleep, start: at("2026-11-30 23:00"), end: at("2026-12-01 07:00"), sourceName: watchSource, device: watchDevice),
       HealthRecord(kind: .steps, start: at("2026-12-01 09:00"), end: at("2026-12-01 09:10"), value: 900, sourceName: watchSource, device: watchDevice)],
      firstDay: "2026-11-25", today: "2026-12-01", calendar: calendar)
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(HealthUpload(days: rows))) as! [String: Any]
    let row = (json["days"] as! [[String: Any]])[0]
    #expect(Set(row.keys) == ["day", "watchSteps", "watchSleepSeconds", "watchHrv", "watchRestingHeartRate", "vo2Max", "heartRateRecovery",
                              "weightKg", "bodyFatPercent", "leanMassKg", "workoutMinutes", "workoutCount"])
  }

  @Test func `nights outside the days being sent are left off`() {
    let days = WatchNights.add([], readings: WatchReadings(sleep: madeUpNight), firstDay: "2026-12-02", today: "2026-12-03", calendar: calendar)
    #expect(days.isEmpty)
  }

  /// The row for 1 December as the phone would send it, from the made-up night above.
  @Test func `sample row for 1 December`() throws {
    var readings = WatchReadings(sleep: madeUpNight)
    readings.hrv = [value("2026-11-30 22:00", 31.4), value("2026-12-01 02:00", 38.2)]
    readings.heartRate = [value("2026-11-30 20:00", 56), value("2026-11-30 22:00", 51), value("2026-12-01 02:00", 49),
                          value("2026-12-01 08:00", 72), value("2026-12-01 08:03", 88), value("2026-12-01 18:00", 142), value("2026-12-01 18:04", 156)]
    readings.breathing = [value("2026-11-30 22:00", 14.1), value("2026-12-01 02:00", 14.5)]
    readings.oxygen = [value("2026-11-30 22:00", 96), value("2026-12-01 02:00", 95)]
    readings.wristTemperature = [value("2026-11-30 19:30", 35.42, minutes: 500)]
    var legacy = HealthDay(day: "2026-12-01")
    legacy.watchSleepSeconds = 14040
    let days = WatchNights.add([legacy], readings: readings, firstDay: "2026-11-25", today: "2026-12-01", calendar: calendar)
    let row = try #require(days.last { $0.day == "2026-12-01" })
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let text = String(decoding: try encoder.encode(row), as: UTF8.self)
    #expect(text.contains("\"watchAsleepSeconds\" : 28860"))
  }

  @Test func `a 120-day history with 200,000 heart-rate readings is quick`() {
    var readings = WatchReadings()
    let first = at("2026-08-04 00:00")
    for i in 0..<200_000 {
      let when = first.addingTimeInterval(Double(i) * 51.8) // about 120 days
      readings.heartRate.append(WatchValue(start: when, end: when, value: 60 + Double(i % 90), sourceName: watchSource, device: watchDevice))
      if i % 97 == 0 { readings.heartRate.append(WatchValue(start: when, end: when, value: 55, sourceName: "Oura", device: "")) }
    }
    for day in 0..<120 {
      let evening = first.addingTimeInterval(Double(day) * 86_400 + 23 * 3600)
      readings.sleep.append(WatchPiece(start: evening, end: evening.addingTimeInterval(7 * 3600), stage: .core, sourceName: watchSource, device: watchDevice))
    }
    let clock = ContinuousClock()
    var rows: [HealthDay] = []
    let took = clock.measure {
      rows = WatchNights.add([], readings: readings, firstDay: "2026-08-04", today: "2026-12-01", calendar: calendar)
    }
    #expect(rows.count >= 119)
    #expect(took < .seconds(10), "took \(took)")
  }

  @Test func `the kept line says what the sync did with the Watch nights`() {
    var night = HealthDay(day: "2026-12-01")
    night.watchNightStart = "2026-11-30T20:10:00+01:00"
    night.hrCoveredMinutes = 900
    night.hrBands = Array(repeating: 0, count: 12)
    let days = [HealthDay(day: "2026-11-20"), night]
    #expect(WatchLine.sent(days, firstDay: "2026-11-25", foreground: false, history: false)
      == "Watch nights: 1 night and 1 day of heart rate, in the background, without the history.")
    #expect(WatchLine.sent([], firstDay: "2026-11-25", foreground: true, history: true)
      == "Watch nights: 0 nights and 0 days of heart rate, with the 120-day history.")
    #expect(WatchLine.sent(days, firstDay: "2026-11-25", foreground: false, history: false, notAllowed: ["heart rate", "breathing rate"])
      == "Watch nights: 1 night and 1 day of heart rate, in the background, without the history. Not allowed in Health on this phone yet: heart rate, breathing rate. Pull down on the Health tab to allow them.")
    let locked = NSError(domain: "com.apple.healthkit", code: 6, userInfo: [NSLocalizedDescriptionKey: "Protected health data is inaccessible"])
    #expect(WatchLine.failed(locked) == "Watch nights: not sent, Health said \"Protected health data is inaccessible\" (com.apple.healthkit 6).")
  }

  @Test func `a type never asked for or refused reads as empty, a locked phone still fails`() {
    func hk(_ code: Int) -> NSError { NSError(domain: "com.apple.healthkit", code: code) }
    #expect(HealthAccess.notAllowed(hk(5)))  // errorAuthorizationNotDetermined
    #expect(HealthAccess.notAllowed(hk(4)))  // errorAuthorizationDenied
    #expect(!HealthAccess.notAllowed(hk(6))) // errorDatabaseInaccessible: the phone is locked
    #expect(!HealthAccess.notAllowed(NSError(domain: NSURLErrorDomain, code: 5)))
    #expect(HealthAccess.locked(hk(6)) && !HealthAccess.locked(hk(5)))
  }

  // MARK: When the history goes

  @Test func `no re-send before the flags, exactly one after`() async {
    let defaults = UserDefaults(suiteName: "watch-night-gate-\(UUID().uuidString)")!
    let gate = IngestGate(defaults: defaults)
    let base = "https://navfit.example"
    let old = Answers(body: #"{"ok":true,"service":"navfit","version":"0.1.0"}"#)
    let new = Answers(body: #"{"ok":true,"service":"navfit","ingest":{"watchNight":1,"hrBands":1}}"#)

    #expect(await gate.plan(base: base, foreground: true, fetch: old.fetch) == .legacy)
    #expect(await gate.plan(base: base, foreground: true, fetch: old.fetch) == .legacy)
    // A server that cannot be reached changes nothing.
    #expect(await gate.plan(base: base, foreground: true, fetch: { _ in throw URLError(.notConnectedToInternet) }) == .legacy)
    // Only one flag is not enough.
    #expect(await gate.plan(base: base, foreground: true, fetch: Answers(body: #"{"ingest":{"watchNight":1}}"#).fetch) == .legacy)

    // A background wake sees the flags but leaves the history for when the app is open.
    #expect(await gate.plan(base: base, foreground: false, fetch: new.fetch) == IngestGate.Plan(newFields: true, resendDays: nil))
    let first = await gate.plan(base: base, foreground: true, fetch: new.fetch)
    #expect(first == IngestGate.Plan(newFields: true, resendDays: 120))
    // Not marked (a body failed, or the run was cut off): it is asked for again.
    #expect(await gate.plan(base: base, foreground: true, fetch: new.fetch).resendDays == 120)
    gate.markHistorySent(base)
    let after = await gate.plan(base: base, foreground: true, fetch: new.fetch)
    #expect(after == IngestGate.Plan(newFields: true, resendDays: nil))
    // Remembered: the flags are not asked for again, and the history never goes again.
    #expect(await gate.plan(base: base, foreground: true, fetch: old.fetch) == IngestGate.Plan(newFields: true, resendDays: nil))
    #expect(new.count >= 1)
    // Another server address starts again.
    #expect(await gate.plan(base: "https://other.example", foreground: true, fetch: new.fetch).resendDays == 120)
  }

  @Test func `the healthz request carries no token`() async {
    let seen = Answers(body: #"{"ingest":{"watchNight":1,"hrBands":1}}"#)
    #expect(await IngestGate.check(base: "https://navfit.example", fetch: seen.fetch))
    #expect(seen.requests.first?.url?.absoluteString == "https://navfit.example/healthz")
    #expect(seen.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
  }

  @Test func `a large re-send splits into bodies under the limit`() async throws {
    // 400 full days with every field, sent with a small limit, then a year of them with the real one.
    var rows: [HealthDay] = []
    for i in 0..<400 {
      var row = HealthDay(day: HealthDraw.shift("2026-12-01", by: -i))
      row.watchSteps = 9000
      row.watchSleepSeconds = 27000
      row.watchNightStart = "2026-11-30T23:00:00+01:00"
      row.watchNightEnd = "2026-12-01T07:00:00+01:00"
      row.watchAsleepSeconds = 27000
      row.hrBands = Array(repeating: 12.3, count: 12)
      row.hrCoveredMinutes = 1400
      row.tags = Array(repeating: "late meal", count: 20)
      rows.append(row)
    }
    rows.reverse()
    let limit = 20_000
    let bodies = UploadBodies.split(rows, limit: limit)
    #expect(bodies.count > 1)
    #expect(bodies.flatMap { $0 }.map(\.day) == rows.map(\.day))
    for body in bodies { #expect(try JSONEncoder().encode(HealthUpload(days: body)).count < limit) }

    // Through the uploader: every body under 1,000,000 bytes, every day sent once, in order.
    let server = Answers(body: #"{"ok":true,"days":400,"received":1}"#)
    let reply = try await Uploader.sendAll(rows, to: "https://navfit.example/health/ingest", token: "t", limit: limit, fetch: server.fetch)
    #expect(server.requests.count == bodies.count)
    for request in server.requests { #expect((request.httpBody?.count ?? .max) < UploadBodies.serverLimit) }
    #expect(reply.received == bodies.count)
    let sent = try server.requests.flatMap { try JSONDecoder().decode(HealthUpload.self, from: $0.httpBody!).days.map(\.day) }
    #expect(sent == rows.map(\.day))
    // The real limit still splits a body that would be too big.
    let big = Array(repeating: rows, count: 8).flatMap { $0 }
    for body in UploadBodies.split(big) { #expect(try JSONEncoder().encode(HealthUpload(days: body)).count < UploadBodies.serverLimit) }
  }
}

/// A fake server: answers every request with `body`, and keeps the requests.
private final class Answers: @unchecked Sendable {
  let body: String
  private let lock = NSLock()
  private var kept: [URLRequest] = []
  init(body: String) { self.body = body }

  var requests: [URLRequest] { lock.withLock { kept } }
  var count: Int { requests.count }

  var fetch: FeedTransport.Fetch {
    { request in
      self.lock.withLock { self.kept.append(request) }
      let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
      return (Data(self.body.utf8), response)
    }
  }
}
