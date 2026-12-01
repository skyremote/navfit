import Foundation

/// Every number behind NavFit's "Last night" score, in one place, so the formula can be studied and
/// changed without hunting through the code. Change `version` whenever any number here changes; the
/// Recovery page and the Last night sheet show it. The tests in `LastNightTests` pin what v1 does.
nonisolated enum LastNightFormula {
  static let version = "v1"

  /// How much each part counts. Parts that cannot be worked out are left out and the rest share their weight.
  static func weight(_ part: LastNight.Part) -> Double {
    switch part {
    case .hrv: 0.30
    case .sleepingHeartRate: 0.20
    case .sleep: 0.25
    case .breathing: 0.10
    case .temperature: 0.10
    case .oxygen: 0.05
    }
  }

  /// The nights before tonight that make up "your usual".
  static let nightsForBaseline = 60
  /// A part needs at least this many earlier nights with a reading.
  static let readingsNeeded = 5
  /// The score needs at least this many parts.
  static let partsNeeded = 2
  /// How sharply the combined effect turns into a score from 0 to 100 (50 is a usual night).
  static let steepness = 1.1
  /// A part is never counted as more than this many spreads from usual, either way.
  static let furthest = 3.0
  /// Blood oxygen can lower the score but lifts it by at most this much.
  static let oxygenLiftAtMost = 0.5
  /// A part whose effect is at least this far from zero "lifted" or "lowered" the score.
  static let movedAt = 0.25

  /// The weights in words, for the sheet and the Recovery page.
  static var weightsLine: String {
    LastNight.Part.allCases.map { "\($0.shortTitle) \(Int((weight($0) * 100).rounded()))%" }.joined(separator: ", ")
  }
}
