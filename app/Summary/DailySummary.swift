import Foundation

// Plain Swift, no HealthKit. This mirrors the server's Apple Health
// import rules so the phone sends the
// same numbers a hand-made Health export would give. Keep the two in step.

/// The measures NavFit shows. Raw values match the field names in `appleHealthDay` (health-data.ts).
nonisolated enum Measure: String, CaseIterable, Sendable {
  case watchHrv, watchRestingHeartRate, vo2Max, heartRateRecovery, weightKg, bodyFatPercent, leanMassKg

  /// Heart rate variability and resting heart rate only count when the Watch measured them.
  var watchOnly: Bool { self == .watchHrv || self == .watchRestingHeartRate }
}

/// One reading, already in the server's units: steps as a count, heart rate variability in ms,
/// heart rates in beats a minute, VO2 max in ml/kg/min, masses in kg,
/// body fat as Health stores it (a fraction such as 0.158).
nonisolated struct HealthRecord: Sendable, Equatable {
  enum Kind: Sendable, Equatable {
    case steps
    /// A sleep segment marked as asleep (core, deep, REM or unspecified). In bed and awake are left out.
    case asleep
    case quantity(Measure)
    case workout(activity: String)
  }

  var kind: Kind
  var start: Date
  var end: Date
  var value: Double = 0
  var sourceName: String
  /// The device written the way the Health export writes it, for example
  /// "<<HKDevice>, name:Apple Watch, manufacturer:Apple Inc., model:Watch, hardware:Watch1,1, software:1.0>".
  var device: String = ""
}

/// One day, field for field the `appleHealthDay` shape. Missing readings are sent as null, not left out.
nonisolated struct HealthDay: Codable, Equatable, Sendable {
  var day: String
  var watchSteps: Double?
  var watchSleepSeconds: Double?
  var watchHrv: Double?
  var watchRestingHeartRate: Double?
  var vo2Max: Double?
  var heartRateRecovery: Double?
  var weightKg: Double?
  var bodyFatPercent: Double?
  var leanMassKg: Double?
  var workoutMinutes: Double?
  var workoutCount: Double?
  /// Energy burned in kcal, from Health's own daily totals (sources de-duplicated by Health).
  var activeEnergyKcal: Double?
  var restingEnergyKcal: Double?
  /// How the user felt (1 to 5) and the tags the user switched on, from "How do you feel today?".
  var feel: Int?
  var tags: [String]?
  var drinks: Int?
  var feelAt: String?
  var feelAfterScore: Bool?

  // The Watch night that ended on this day (contract v1, "both devices"): sent only once the server says it
  // reads them (`/healthz`), and then as one set, so a night that changed never keeps the old night's readings.
  /// ISO 8601 with the phone's offset: the start of the night's first piece and the end of its last.
  var watchNightStart: String?
  var watchNightEnd: String?
  var watchAsleepSeconds: Double?
  var watchDeepSeconds: Double?
  var watchRemSeconds: Double?
  var watchCoreSeconds: Double?
  var watchAwakeSeconds: Double?
  var watchNightHrv: Double?
  var watchSleepingHeartRate: Double?
  var watchLowestHeartRate: Double?
  var watchBreathing: Double?
  var watchWristTemperature: Double?
  var watchOxygen: Double?
  /// Minutes in each heart-rate band through the local day, in the order of `HeartBands.lows`
  /// (sent as hrBand80 ... hrBand190), and every minute covered by a Watch heart-rate sample.
  var hrBands: [Double]? = nil
  var hrCoveredMinutes: Double?

  init(day: String) { self.day = day }

  /// The night's thirteen keys, sent all together or not at all.
  static let nightKeys = [
    "watchNightStart", "watchNightEnd", "watchAsleepSeconds", "watchDeepSeconds", "watchRemSeconds", "watchCoreSeconds",
    "watchAwakeSeconds", "watchNightHrv", "watchSleepingHeartRate", "watchLowestHeartRate", "watchBreathing",
    "watchWristTemperature", "watchOxygen",
  ]
  /// The band keys and hrCoveredMinutes, sent all together or not at all.
  static let bandKeys = HeartBands.lows.map { "hrBand\($0)" } + ["hrCoveredMinutes"]

  subscript(measure: Measure) -> Double? {
    get {
      switch measure {
      case .watchHrv: watchHrv
      case .watchRestingHeartRate: watchRestingHeartRate
      case .vo2Max: vo2Max
      case .heartRateRecovery: heartRateRecovery
      case .weightKg: weightKg
      case .bodyFatPercent: bodyFatPercent
      case .leanMassKg: leanMassKg
      }
    }
    set {
      switch measure {
      case .watchHrv: watchHrv = newValue
      case .watchRestingHeartRate: watchRestingHeartRate = newValue
      case .vo2Max: vo2Max = newValue
      case .heartRateRecovery: heartRateRecovery = newValue
      case .weightKg: weightKg = newValue
      case .bodyFatPercent: bodyFatPercent = newValue
      case .leanMassKg: leanMassKg = newValue
      }
    }
  }

  private enum CodingKeys: String, CodingKey {
    case day, watchSteps, watchSleepSeconds, watchHrv, watchRestingHeartRate, vo2Max, heartRateRecovery
    case weightKg, bodyFatPercent, leanMassKg, workoutMinutes, workoutCount
    case activeEnergyKcal, restingEnergyKcal, feel, tags, drinks, feelAt, feelAfterScore
    case watchNightStart, watchNightEnd, watchAsleepSeconds, watchDeepSeconds, watchRemSeconds, watchCoreSeconds
    case watchAwakeSeconds, watchNightHrv, watchSleepingHeartRate, watchLowestHeartRate, watchBreathing
    case watchWristTemperature, watchOxygen, hrCoveredMinutes
  }

  private struct BandKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  // The server needs every key, so a missing reading is written as null.
  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(day, forKey: .day)
    try c.encode(watchSteps, forKey: .watchSteps)
    try c.encode(watchSleepSeconds, forKey: .watchSleepSeconds)
    try c.encode(watchHrv, forKey: .watchHrv)
    try c.encode(watchRestingHeartRate, forKey: .watchRestingHeartRate)
    try c.encode(vo2Max, forKey: .vo2Max)
    try c.encode(heartRateRecovery, forKey: .heartRateRecovery)
    try c.encode(weightKg, forKey: .weightKg)
    try c.encode(bodyFatPercent, forKey: .bodyFatPercent)
    try c.encode(leanMassKg, forKey: .leanMassKg)
    try c.encode(workoutMinutes, forKey: .workoutMinutes)
    try c.encode(workoutCount, forKey: .workoutCount)
    // Newer fields: sent only when known, so a server without them is never asked to store null.
    try c.encodeIfPresent(activeEnergyKcal, forKey: .activeEnergyKcal)
    try c.encodeIfPresent(restingEnergyKcal, forKey: .restingEnergyKcal)
    try c.encodeIfPresent(feel, forKey: .feel)
    try c.encodeIfPresent(tags, forKey: .tags)
    try c.encodeIfPresent(drinks, forKey: .drinks)
    try c.encodeIfPresent(feelAt, forKey: .feelAt)
    try c.encodeIfPresent(feelAfterScore, forKey: .feelAfterScore)
    // The Watch night: all thirteen keys when there was a night (null where a reading is missing), none without one.
    if watchNightStart != nil {
      try c.encode(watchNightStart, forKey: .watchNightStart)
      try c.encode(watchNightEnd, forKey: .watchNightEnd)
      try c.encode(watchAsleepSeconds, forKey: .watchAsleepSeconds)
      try c.encode(watchDeepSeconds, forKey: .watchDeepSeconds)
      try c.encode(watchRemSeconds, forKey: .watchRemSeconds)
      try c.encode(watchCoreSeconds, forKey: .watchCoreSeconds)
      try c.encode(watchAwakeSeconds, forKey: .watchAwakeSeconds)
      try c.encode(watchNightHrv, forKey: .watchNightHrv)
      try c.encode(watchSleepingHeartRate, forKey: .watchSleepingHeartRate)
      try c.encode(watchLowestHeartRate, forKey: .watchLowestHeartRate)
      try c.encode(watchBreathing, forKey: .watchBreathing)
      try c.encode(watchWristTemperature, forKey: .watchWristTemperature)
      try c.encode(watchOxygen, forKey: .watchOxygen)
    }
    // The heart-rate bands: every band and the covered minutes when the Watch measured that day, none otherwise.
    if let hrCoveredMinutes, let hrBands, hrBands.count == HeartBands.lows.count {
      var bands = encoder.container(keyedBy: BandKey.self)
      for (low, minutes) in zip(HeartBands.lows, hrBands) { try bands.encode(minutes, forKey: BandKey(stringValue: "hrBand\(low)")) }
      try c.encode(hrCoveredMinutes, forKey: .hrCoveredMinutes)
    }
  }
}

/// What the phone sends: `{ "days": [...] }`, oldest day first.
nonisolated struct HealthUpload: Codable, Sendable {
  var days: [HealthDay]
}

nonisolated enum DailySummary {
  /// Lays each day's active and resting energy onto the days, adding a day that had only energy.
  /// Days outside `firstDay`...`today` are left out. Oldest first, one row a day.
  static func addEnergy(_ days: [HealthDay], active: [String: Double], resting: [String: Double], firstDay: String, today: String) -> [HealthDay] {
    var byDay = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0) })
    for (key, value) in active where key >= firstDay && key <= today && value.isFinite && value >= 0 {
      byDay[key, default: HealthDay(day: key)].activeEnergyKcal = value.rounded()
    }
    for (key, value) in resting where key >= firstDay && key <= today && value.isFinite && value >= 0 {
      byDay[key, default: HealthDay(day: key)].restingEnergyKcal = value.rounded()
    }
    return byDay.keys.sorted().map { byDay[$0]! }
  }

  /// Same test as the importer: the source or the device names an Apple Watch.
  static func isWatch(source: String, device: String) -> Bool {
    (source + " " + device).contains(/(?i)apple\s*watch|hardware:\s*watch\d/)
  }

  /// The server already has the direct Oura feed, so Oura's copies in Health are skipped.
  static func isOura(_ source: String) -> Bool { source.contains(/(?i)\boura\b/) }

  /// Steps are counted per device: the hardware name up to the first comma ("Watch7"), else the source name.
  static func stepDevice(source: String, device: String) -> String {
    if let match = device.firstMatch(of: /(?i)hardware:\s*([^,>]+)/) { return String(match.1) }
    return source
  }

  /// The calendar date of a moment, written yyyy-mm-dd, in the phone's time zone.
  static func dayKey(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  /// The first day of a window of `days` days that ends today (365 gives the importer's year).
  static func firstDay(endingOn today: Date, days: Int, calendar: Calendar) -> Date {
    let midnight = calendar.startOfDay(for: today)
    return calendar.date(byAdding: .day, value: -(days - 1), to: midnight) ?? midnight
  }

  private struct Interval { var from: Date; var to: Date; var amount: Double }
  private struct Workout { var from: Date; var to: Date; var activity: String; var priority: Int }
  private struct Builder {
    var steps: [String: [Interval]] = [:]
    var sleep: [Interval] = []
    var quantities: [Measure: (at: Date, value: Double)] = [:]
    var workouts: [Workout] = []
  }

  /// Adds up intervals without counting overlaps twice. Earlier, broader samples win.
  /// Steps in a partly covered sample count in proportion to the part not yet covered.
  private static func intervalTotal(_ samples: [Interval], counts: Bool) -> Double {
    var sum = 0.0
    var until = Date.distantPast
    let ordered = samples.sorted {
      if $0.from != $1.from { return $0.from < $1.from }
      if $0.to != $1.to { return $0.to > $1.to }
      return $0.amount > $1.amount
    }
    for sample in ordered {
      let duration = sample.to.timeIntervalSince(sample.from)
      if sample.to <= until || duration <= 0 { continue }
      let span = sample.to.timeIntervalSince(max(sample.from, until))
      sum += counts ? sample.amount * span / duration : span
      until = sample.to
    }
    return sum
  }

  /// One workout recorded by two apps counts once: the Watch copy first, then any other.
  private static func uniqueWorkouts(_ workouts: [Workout]) -> [Workout] {
    var kept: [Workout] = []
    let ordered = workouts.sorted { $0.priority != $1.priority ? $0.priority > $1.priority : $0.from < $1.from }
    for workout in ordered {
      let duplicate = kept.contains { item in
        let overlap = min(workout.to, item.to).timeIntervalSince(max(workout.from, item.from))
        let longer = max(workout.to.timeIntervalSince(workout.from), item.to.timeIntervalSince(item.from))
        return item.activity == workout.activity && overlap >= 0.8 * longer
      }
      if !duplicate { kept.append(workout) }
    }
    return kept
  }

  /// Turns raw readings into one row per day from `firstDay` to `today` (both yyyy-mm-dd).
  /// A day with no reading at all is left out, as the importer does.
  ///
  /// Day rules, as in the importer: a sleep segment belongs to the day it ends on;
  /// everything else belongs to the day it starts on, and is not split at midnight.
  static func summarise(_ records: [HealthRecord], firstDay: String, today: String, calendar: Calendar) -> [HealthDay] {
    var days: [String: Builder] = [:]

    for record in records {
      if isOura(record.sourceName) { continue }
      let watch = isWatch(source: record.sourceName, device: record.device)
      switch record.kind {
      case .steps, .asleep: if !watch { continue }
      case .quantity(let measure): if measure.watchOnly && !watch { continue }
      case .workout: break
      }
      let isSleep = record.kind == .asleep
      let day = dayKey(isSleep ? record.end : record.start, calendar: calendar)
      if day < firstDay || day > today { continue }

      switch record.kind {
      case .workout(let activity):
        guard record.end > record.start else { continue }
        let priority = watch ? 1 : 0
        days[day, default: Builder()].workouts.append(Workout(from: record.start, to: record.end, activity: activity, priority: priority))
      case .asleep:
        guard record.end > record.start else { continue }
        days[day, default: Builder()].sleep.append(Interval(from: record.start, to: record.end, amount: 0))
      case .steps:
        guard record.value.isFinite, record.value >= 0, record.end > record.start else { continue }
        let device = stepDevice(source: record.sourceName, device: record.device)
        days[day, default: Builder()].steps[device, default: []].append(Interval(from: record.start, to: record.end, amount: record.value))
      case .quantity(let measure):
        guard record.value.isFinite, record.value >= 0 else { continue }
        // Health stores body fat as a fraction (0.2 for 20 %).
        let value = measure == .bodyFatPercent && record.value <= 1 ? record.value * 100 : record.value
        // The latest reading of the day wins; on a tie, the later one in the list.
        if let known = days[day]?.quantities[measure], record.start < known.at { continue }
        days[day, default: Builder()].quantities[measure] = (record.start, value)
      }
    }

    return days.keys.sorted().map { key in
      let data = days[key]!
      var row = HealthDay(day: key)
      let steps = data.steps.values.map { intervalTotal($0, counts: true) }
      row.watchSteps = steps.max().map { $0.rounded() }
      row.watchSleepSeconds = data.sleep.isEmpty ? nil : intervalTotal(data.sleep, counts: false).rounded()
      for measure in Measure.allCases { row[measure] = data.quantities[measure]?.value }
      let workouts = uniqueWorkouts(data.workouts)
      if !workouts.isEmpty {
        row.workoutMinutes = workouts.reduce(0.0) { $0 + $1.to.timeIntervalSince($1.from) / 60 }.rounded()
        row.workoutCount = Double(workouts.count)
      }
      return row
    }
  }
}
