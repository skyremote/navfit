import Foundation

// Plain Swift, no HealthKit: the rules behind what the phone reads for itself from Apple Health
// (the night's sleep, the readings taken during it, and the extra readings under "More readings").
// None of this is sent to the server.

/// Where a reading stands against its own recent readings. The same rule as `standing` in the server's
/// core/src/health-view.ts, so the phone and the server say the same words.
nonisolated enum Standing {
  static let readingsForUsual = 5

  static func quantile(_ sorted: [Double], _ share: Double) -> Double {
    guard !sorted.isEmpty else { return .nan }
    let at = min(1, max(0, share)) * Double(sorted.count - 1)
    let below = Int(at.rounded(.down))
    let above = min(sorted.count - 1, below + 1)
    return sorted[below] + (sorted[above] - sorted[below]) * (at - Double(below))
  }

  /// "low", "high", "below", "above", "usual", or nil when there is too little to say.
  static func of(_ value: Double, recent: [Double], partDay: Bool = false) -> String? {
    guard !partDay, recent.count >= readingsForUsual else { return nil }
    let sorted = recent.sorted()
    let low = sorted.first!, high = sorted.last!
    guard high > low else { return nil }
    let at = (value - low) / (high - low)
    if at <= 0.06 { return "low" }
    if at >= 0.94 { return "high" }
    if value < quantile(sorted, 0.25) { return "below" }
    if value > quantile(sorted, 0.75) { return "above" }
    return "usual"
  }

  /// Where a value sits from the low (0) to the high (1). Nil when the range is flat.
  static func position(_ value: Double, recent: [Double]) -> Double? {
    guard let low = recent.min(), let high = recent.max(), high > low else { return nil }
    return min(1, max(0, (value - low) / (high - low)))
  }
}

// MARK: - The night's sleep

/// One piece of a night as Apple Health stores it.
nonisolated struct SleepPiece: Equatable, Sendable {
  enum Stage: String, Sendable { case deep, rem, core, asleep, awake }
  var start: Date
  var end: Date
  var stage: Stage
  var source: String
}

/// The main sleep of one night, from one source, named by the day it ended on.
nonisolated struct Night: Codable, Equatable, Sendable {
  var day: String
  var start: Date
  var end: Date
  var source: String
  var asleep: Double
  var deep: Double
  var rem: Double
  var core: Double
  var awake: Double
  var hasStages: Bool { deep + rem + core > 0 }
  /// Deep and REM sleep as a share of time asleep, when the stages are known.
  var deepAndRemShare: Double? { hasStages && asleep > 0 ? (deep + rem) / asleep : nil }
}

nonisolated enum Nights {
  /// Pieces further apart than this belong to different sleeps.
  static let gap: TimeInterval = 90 * 60

  /// The main sleep of each night: for each source the pieces are joined into sleeps, each sleep is
  /// named by the day it ended on, and the longest sleep of a day wins. When the Watch and the ring
  /// both recorded the night, the longer one is kept.
  static func build(_ pieces: [SleepPiece], calendar: Calendar) -> [Night] {
    var best: [String: Night] = [:]
    for (source, own) in Dictionary(grouping: pieces, by: \.source) {
      var run: [SleepPiece] = []
      func close() {
        defer { run = [] }
        guard let first = run.first else { return }
        let end = run.map(\.end).max()!
        var night = Night(day: DailySummary.dayKey(end, calendar: calendar), start: first.start, end: end, source: source,
                          asleep: 0, deep: 0, rem: 0, core: 0, awake: 0)
        for piece in run {
          let length = piece.end.timeIntervalSince(piece.start)
          switch piece.stage {
          case .deep: night.deep += length; night.asleep += length
          case .rem: night.rem += length; night.asleep += length
          case .core: night.core += length; night.asleep += length
          case .asleep: night.asleep += length
          case .awake: night.awake += length
          }
        }
        guard night.asleep >= 60 * 60 else { return } // a nap or a stray reading, not the night
        if night.asleep > (best[night.day]?.asleep ?? 0) { best[night.day] = night }
      }
      for piece in own.sorted(by: { $0.start < $1.start }) {
        if let last = run.map(\.end).max(), piece.start.timeIntervalSince(last) > gap { close() }
        run.append(piece)
      }
      close()
    }
    return best.values.sorted { $0.day < $1.day }
  }
}

// MARK: - "Last night": NavFit's own score

/// The readings of one night that the "Last night" score weighs.
nonisolated struct NightReadings: Codable, Equatable, Sendable {
  var day: String
  var asleep: Double?
  var deepAndRemShare: Double?
  var hrv: Double?
  var sleepingHeartRate: Double?
  var breathing: Double?
  var oxygen: Double?
  var temperature: Double?
  /// The average heart rate during the sleep, and in the 12 waking hours before it: the heart rate dip.
  var averageSleepingHeartRate: Double?
  var wakingHeartRate: Double?
}

/// NavFit's description of last night against the user's own usual: 50 is a usual night. It is about
/// The user's own range, not a population and not medical advice.
///
/// Each part is last night's reading against the median and spread of the nights before it. Every
/// number (the weights, how many nights, how sharp the curve) lives in `LastNightFormula`.
nonisolated enum LastNight {
  enum Part: String, CaseIterable, Sendable {
    case hrv, sleepingHeartRate, sleep, breathing, temperature, oxygen

    var weight: Double { LastNightFormula.weight(self) }

    /// A few words for the weights line.
    var shortTitle: String {
      switch self {
      case .hrv: "heart rate variability"
      case .sleepingHeartRate: "sleeping heart rate"
      case .sleep: "sleep"
      case .breathing: "breathing rate"
      case .temperature: "wrist temperature"
      case .oxygen: "blood oxygen"
      }
    }

    var title: String {
      switch self {
      case .hrv: "Heart rate variability during sleep"
      case .sleepingHeartRate: "Lowest heart rate during sleep"
      case .sleep: "Time asleep"
      case .breathing: "Breathing rate during sleep"
      case .temperature: "Wrist temperature"
      case .oxygen: "Blood oxygen during sleep"
      }
    }

    var rule: String {
      switch self {
      case .hrv: "Higher than usual lifts the score."
      case .sleepingHeartRate: "Lower than usual lifts the score."
      case .sleep: "Longer than usual, and more deep and REM sleep, lift the score."
      case .breathing: "Closer to usual lifts the score."
      case .temperature: "Closer to usual lifts the score."
      case .oxygen: "Lower than usual lowers the score."
      }
    }
  }

  struct PartResult: Equatable, Sendable, Identifiable {
    var part: Part
    var value: Double
    var usual: Double
    /// How far the reading sits from usual, in its own spreads, with the sign of its effect on the score.
    var effect: Double
    /// This part's share of the score once missing parts are left out.
    var share: Double
    var id: String { part.rawValue }

    var moved: String {
      if effect >= LastNightFormula.movedAt { return "Lifted the score" }
      if effect <= -LastNightFormula.movedAt { return "Lowered the score" }
      return "Held it near usual"
    }
  }

  struct Result: Equatable, Sendable {
    var day: String
    var score: Int
    var parts: [PartResult]
  }

  static var nightsForBaseline: Int { LastNightFormula.nightsForBaseline }
  static var readingsNeeded: Int { LastNightFormula.readingsNeeded }

  /// The score for the newest night in `nights` (oldest first), or nil when it cannot be worked out.
  static func score(_ nights: [NightReadings]) -> Result? {
    guard let tonight = nights.last else { return nil }
    let before = Array(nights.dropLast().suffix(nightsForBaseline))
    func part(_ read: (NightReadings) -> Double?) -> (value: Double, history: [Double])? {
      guard let value = read(tonight) else { return nil }
      let history = before.compactMap(read)
      return history.count >= readingsNeeded ? (value, history) : nil
    }
    var found: [(Part, Double, Double, Double)] = [] // part, value, usual, effect

    if let hit = part(\.hrv) { found.append((.hrv, hit.value, median(hit.history), distance(hit.value, hit.history))) }
    if let hit = part(\.sleepingHeartRate) { found.append((.sleepingHeartRate, hit.value, median(hit.history), -distance(hit.value, hit.history))) }
    if let hit = part(\.asleep) {
      var effect = distance(hit.value, hit.history)
      if let share = part(\.deepAndRemShare) { effect = (effect + distance(share.value, share.history)) / 2 }
      found.append((.sleep, hit.value, median(hit.history), effect))
    }
    if let hit = part(\.breathing) { found.append((.breathing, hit.value, median(hit.history), -abs(distance(hit.value, hit.history)))) }
    if let hit = part(\.temperature) { found.append((.temperature, hit.value, median(hit.history), -abs(distance(hit.value, hit.history)))) }
    if let hit = part(\.oxygen) { found.append((.oxygen, hit.value, median(hit.history), min(LastNightFormula.oxygenLiftAtMost, distance(hit.value, hit.history)))) }

    guard found.count >= LastNightFormula.partsNeeded else { return nil }
    let total = found.reduce(0) { $0 + $1.0.weight }
    let parts = found.map { PartResult(part: $0.0, value: $0.1, usual: $0.2, effect: $0.3, share: $0.0.weight / total) }
    let combined = parts.reduce(0) { $0 + $1.effect * $1.share }
    let score = Int((100 / (1 + exp(-LastNightFormula.steepness * combined))).rounded())
    return Result(day: tonight.day, score: score, parts: parts)
  }

  /// How many of its own spreads a reading sits from its usual, kept within three either way.
  /// The spread is the middle half of the readings (as a standard deviation); a flat history falls
  /// back to the median distance, then to 2% of the usual, so one odd night cannot swing the score wildly.
  static func distance(_ value: Double, _ history: [Double]) -> Double {
    let usual = median(history)
    let sorted = history.sorted()
    var spread = (Standing.quantile(sorted, 0.75) - Standing.quantile(sorted, 0.25)) / 1.349
    if spread <= 0 { spread = median(history.map { abs($0 - usual) }) * 1.4826 }
    spread = max(spread, abs(usual) * 0.02, 1e-6)
    return min(LastNightFormula.furthest, max(-LastNightFormula.furthest, (value - usual) / spread))
  }

  static func median(_ values: [Double]) -> Double { HealthDraw.median(values) }

  /// The score of every night in `nights` (oldest first) that has one, each against the nights before it.
  static func history(_ nights: [NightReadings]) -> [String: Int] {
    var out: [String: Int] = [:]
    for index in nights.indices {
      let start = max(0, index - nightsForBaseline)
      if let result = score(Array(nights[start...index])) { out[result.day] = result.score }
    }
    return out
  }
}

// MARK: - Readings the phone reads for itself

/// One tile under "More readings" (or one of the three night tiles), for the chosen day.
nonisolated struct PhoneReading: Equatable, Sendable, Identifiable {
  var key: String
  var title: String
  var glyph: String
  var colour: String
  var value: Double
  var text: String
  var unit: String?
  var standing: String?
  var gauge: Double?
  var source: String
  /// Sleep stages as shares of the night: deep, REM, core, awake.
  var stages: [Double]?
  /// A total of today that is still growing: it gets no standing yet.
  var soFar = false
  var id: String { key }

  /// A reading of `day` placed against its own 30 days (the server's rule), or nil when the day has none.
  static func make(key: String, title: String, glyph: String, colour: String, unit: String?, source: String,
                   day: String, values: [String: Double], partDay: Bool = false, write: (Double) -> String) -> PhoneReading? {
    guard let value = values[day] else { return nil }
    let month = (0..<30).compactMap { values[HealthDraw.shift(day, by: -$0)] }
    return PhoneReading(key: key, title: title, glyph: glyph, colour: colour, value: value, text: write(value), unit: unit,
                        standing: Standing.of(value, recent: month, partDay: partDay), gauge: Standing.position(value, recent: month),
                        source: source, soFar: partDay)
  }
}
