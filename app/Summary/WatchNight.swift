import Foundation

// Plain Swift, no HealthKit: the Watch's whole nights and its heart-rate minutes, as the phone sends
// them to the NavFit server (contract v1 of 1 December 2026, "both devices"). Watch samples only:
// never Oura's and never another app's, by the same tests as the daily summaries.
//
// Why a night of its own: the legacy `watchSleepSeconds` files each sleep piece under the day that piece
// ends on, so a night that crosses midnight is split over two days. It stays as it is for old servers;
// the fields here carry the whole night, filed under the day its last piece ends.

/// One sleep piece from Apple Health, with its stage. In bed and awake are kept: they join the night.
nonisolated struct WatchPiece: Equatable, Sendable {
  enum Stage: String, Sendable { case inBed, awake, core, deep, rem, asleep }
  var start: Date
  var end: Date
  var stage: Stage
  var sourceName: String
  var device: String = ""

  var isAsleep: Bool { stage == .core || stage == .deep || stage == .rem || stage == .asleep }
}

/// One reading from Apple Health (heart rate, heart rate variability, breathing, blood oxygen 0 to 100,
/// wrist temperature in degrees C), with where it came from.
nonisolated struct WatchValue: Equatable, Sendable {
  var start: Date
  var end: Date
  var value: Double
  var sourceName: String
  var device: String = ""
}

/// Everything the night and band fields are made from, as read from Apple Health (any source; the
/// rules below keep the Watch's own).
nonisolated struct WatchReadings: Sendable {
  var sleep: [WatchPiece] = []
  var heartRate: [WatchValue] = []
  var hrv: [WatchValue] = []
  var breathing: [WatchValue] = []
  var oxygen: [WatchValue] = []
  var wristTemperature: [WatchValue] = []
}

/// The Watch night that ended on `day`.
nonisolated struct WatchNight: Equatable, Sendable {
  var day: String
  var start: Date
  var end: Date
  var asleep: Double
  /// Nil when the Watch gave no stages for the night.
  var deep: Double?
  var rem: Double?
  var core: Double?
  var awake: Double
  var hrv: Double?
  var sleepingHeartRate: Double?
  var lowestHeartRate: Double?
  var breathing: Double?
  var wristTemperature: Double?
  var oxygen: Double?
}

/// Minutes in each heart-rate band on one local day: [80, 90) ... [180, 190), then 190 and over.
nonisolated struct HeartBands: Equatable, Sendable {
  static let lows = Array(stride(from: 80, through: 190, by: 10))
  /// One entry a band, in the order of `lows`.
  var minutes: [Double] = Array(repeating: 0, count: HeartBands.lows.count)
  /// Every minute covered by a Watch heart-rate sample that day, at any rate.
  var covered: Double = 0

  /// The band of a heart rate, or nil under 80.
  static func band(_ bpm: Double) -> Int? {
    guard bpm.isFinite, bpm >= 80 else { return nil }
    return min(lows.count - 1, Int((bpm - 80) / 10))
  }
}

nonisolated enum WatchNights {
  /// Pieces further apart than this start a new group.
  static let gap: TimeInterval = 3 * 3600
  /// A group with less sleep than this is a nap, not the night.
  static let nightAtLeast: TimeInterval = 3 * 3600
  /// Each heart-rate sample counts until the next one starts, but never for more than this.
  static let sampleAtMost: TimeInterval = 5 * 60
  /// The wrist temperature sample covers the sleep; a sample this close to the night still counts.
  static let temperatureReach: TimeInterval = 3 * 3600
  /// How many days of history the phone sends once with the new fields.
  static let historyDays = 120

  /// The Watch's own, by the daily summaries' tests: the source or the device names an Apple Watch, and never Oura.
  static func isWatch(_ source: String, _ device: String) -> Bool {
    !DailySummary.isOura(source) && DailySummary.isWatch(source: source, device: device)
  }

  /// The same test, asked once for each source and device (a history holds many readings from a few devices).
  struct WatchTest {
    private var known: [String: Bool] = [:]
    mutating func callAsFunction(_ source: String, _ device: String) -> Bool {
      let key = source + "\u{0}" + device
      if let hit = known[key] { return hit }
      let answer = WatchNights.isWatch(source, device)
      known[key] = answer
      return answer
    }
  }

  // MARK: Nights

  /// The Watch's nights, one a day at most, by the day each ended on. Pieces with gaps under three hours
  /// form a group; a group with at least three hours asleep is a night; of two nights ending on one day
  /// the one with more sleep is kept.
  static func nights(_ readings: WatchReadings, calendar: Calendar) -> [String: WatchNight] {
    let pieces = readings.sleep.filter { isWatch($0.sourceName, $0.device) && $0.end > $0.start }.sorted { $0.start < $1.start }
    let heart = sortedWatch(readings.heartRate)
    let hrv = sortedWatch(readings.hrv)
    let breathing = sortedWatch(readings.breathing)
    let oxygen = sortedWatch(readings.oxygen)
    let temperature = readings.wristTemperature.filter { isWatch($0.sourceName, $0.device) }

    var groups: [[WatchPiece]] = []
    var until = Date.distantPast
    for piece in pieces {
      if groups.isEmpty || piece.start.timeIntervalSince(until) >= gap {
        groups.append([piece])
        until = piece.end
      } else {
        groups[groups.count - 1].append(piece)
        until = max(until, piece.end)
      }
    }

    var best: [String: WatchNight] = [:]
    for group in groups {
      let asleepSpans = group.filter(\.isAsleep).map { ($0.start, $0.end) }
      let asleep = union(asleepSpans)
      guard asleep >= nightAtLeast else { continue } // a nap
      let start = group.map(\.start).min()!
      let end = group.map(\.end).max()!
      func stage(_ s: WatchPiece.Stage) -> Double { union(group.filter { $0.stage == s }.map { ($0.start, $0.end) }) }
      let deep = stage(.deep), rem = stage(.rem), core = stage(.core)
      let staged = deep + rem + core > 0
      let merged = merge(asleepSpans)
      let sleepingBeats = slice(heart, start, end).filter { value in merged.contains { value.start >= $0.0 && value.start < $0.1 } }.map(\.value)
      let night = WatchNight(
        day: DailySummary.dayKey(end, calendar: calendar), start: start, end: end,
        asleep: asleep.rounded(),
        deep: staged ? deep.rounded() : nil, rem: staged ? rem.rounded() : nil, core: staged ? core.rounded() : nil,
        awake: stage(.awake).rounded(),
        hrv: mean(between(hrv, start, end)).map { tenth($0) },
        sleepingHeartRate: mean(sleepingBeats).map { tenth($0) },
        lowestHeartRate: sleepingBeats.min().map { tenth($0) },
        breathing: mean(between(breathing, start, end)).map { tenth($0) },
        wristTemperature: wrist(temperature, start, end).map { ($0 * 100).rounded() / 100 },
        oxygen: mean(between(oxygen, start, end)).map { tenth($0) })
      if night.asleep > (best[night.day]?.asleep ?? 0) { best[night.day] = night }
    }
    return best
  }

  private static func sortedWatch(_ values: [WatchValue]) -> [WatchValue] {
    var test = WatchTest()
    return values.filter { test($0.sourceName, $0.device) && $0.value.isFinite }.sorted { $0.start < $1.start }
  }

  /// Values whose start falls between `from` and `to`, both included.
  private static func between(_ sorted: [WatchValue], _ from: Date, _ to: Date) -> [Double] {
    slice(sorted, from, to).map(\.value)
  }

  /// The run of `sorted` (by start) whose start falls between `from` and `to`, found by halving.
  private static func slice(_ sorted: [WatchValue], _ from: Date, _ to: Date) -> ArraySlice<WatchValue> {
    func first(_ isAfter: (WatchValue) -> Bool) -> Int {
      var low = 0, high = sorted.count
      while low < high {
        let middle = (low + high) / 2
        if isAfter(sorted[middle]) { high = middle } else { low = middle + 1 }
      }
      return low
    }
    let lower = first { $0.start >= from }
    let upper = first { $0.start > to }
    return lower < upper ? sorted[lower..<upper] : []
  }

  /// The sample that covers most of the night; a sample just outside it still counts.
  private static func wrist(_ samples: [WatchValue], _ from: Date, _ to: Date) -> Double? {
    let near = samples.filter { $0.start <= to.addingTimeInterval(temperatureReach) && $0.end >= from.addingTimeInterval(-temperatureReach) }
    func overlap(_ s: WatchValue) -> TimeInterval { min(s.end, to).timeIntervalSince(max(s.start, from)) }
    return near.max { overlap($0) != overlap($1) ? overlap($0) < overlap($1) : $0.start < $1.start }?.value
  }

  private static func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
  private static func tenth(_ value: Double) -> Double { (value * 10).rounded() / 10 }

  /// Spans joined where they overlap, in order.
  private static func merge(_ spans: [(Date, Date)]) -> [(Date, Date)] {
    var out: [(Date, Date)] = []
    for span in spans.filter({ $0.1 > $0.0 }).sorted(by: { $0.0 < $1.0 }) {
      if let last = out.last, span.0 <= last.1 { out[out.count - 1].1 = max(last.1, span.1) } else { out.append(span) }
    }
    return out
  }

  /// Seconds covered, overlaps counted once.
  private static func union(_ spans: [(Date, Date)]) -> Double {
    merge(spans).reduce(0) { $0 + $1.1.timeIntervalSince($1.0) }
  }

  // MARK: Heart-rate bands

  /// Minutes in each band, a local day each from `firstDay` to `today` (both yyyy-mm-dd). Each Watch sample
  /// counts from its start until the next sample's start, five minutes at most, split at midnight.
  static func bands(_ heartRate: [WatchValue], firstDay: String, today: String, calendar: Calendar) -> [String: HeartBands] {
    let samples = sortedWatch(heartRate)
    var out: [String: HeartBands] = [:]
    for (index, sample) in samples.enumerated() {
      let limit = sample.start.addingTimeInterval(sampleAtMost)
      let to = index + 1 < samples.count ? min(samples[index + 1].start, limit) : limit
      var from = sample.start
      while from < to {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: from)) ?? to
        let stop = min(to, midnight)
        let key = DailySummary.dayKey(from, calendar: calendar)
        if key >= firstDay && key <= today {
          let minutes = stop.timeIntervalSince(from) / 60
          out[key, default: HeartBands()].covered += minutes
          if let band = HeartBands.band(sample.value) { out[key, default: HeartBands()].minutes[band] += minutes }
        }
        from = stop
      }
    }
    return out.mapValues { day in
      HeartBands(minutes: day.minutes.map { ($0 * 10).rounded() / 10 }, covered: (day.covered * 10).rounded() / 10)
    }
  }

  // MARK: Onto the upload

  /// ISO 8601 with the phone's offset for that moment ("2026-11-30T20:10:00+01:00").
  static func iso(_ date: Date, calendar: Calendar) -> String {
    let f = ISO8601DateFormatter()
    f.timeZone = calendar.timeZone
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: date)
  }

  /// Lays the Watch nights and heart-rate bands of `firstDay`...`today` onto the days being sent, adding a
  /// day that had nothing else. Every other field is left as it was. Oldest first, one row a day.
  static func add(_ days: [HealthDay], readings: WatchReadings, firstDay: String, today: String, calendar: Calendar) -> [HealthDay] {
    var byDay = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0) })
    for (key, night) in nights(readings, calendar: calendar) where key >= firstDay && key <= today {
      var row = byDay[key] ?? HealthDay(day: key)
      row.watchNightStart = iso(night.start, calendar: calendar)
      row.watchNightEnd = iso(night.end, calendar: calendar)
      row.watchAsleepSeconds = night.asleep
      row.watchDeepSeconds = night.deep
      row.watchRemSeconds = night.rem
      row.watchCoreSeconds = night.core
      row.watchAwakeSeconds = night.awake
      row.watchNightHrv = night.hrv
      row.watchSleepingHeartRate = night.sleepingHeartRate
      row.watchLowestHeartRate = night.lowestHeartRate
      row.watchBreathing = night.breathing
      row.watchWristTemperature = night.wristTemperature
      row.watchOxygen = night.oxygen
      byDay[key] = row
    }
    for (key, day) in bands(readings.heartRate, firstDay: firstDay, today: today, calendar: calendar) {
      var row = byDay[key] ?? HealthDay(day: key)
      row.hrBands = day.minutes
      row.hrCoveredMinutes = day.covered
      byDay[key] = row
    }
    return byDay.keys.sorted().map { byDay[$0]! }
  }
}
