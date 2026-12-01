import Foundation

/// The "Last night" score as every screen sees it: a value, its parts, a formula version and where it
/// comes from. The server works out v2 from Oura's nightly values; the phone's own v1 stands in only on a
/// day the server has no v2 for. The screens never see which formula made the number, only this shape.
nonisolated struct NightScore: Equatable, Sendable {
  struct Part: Equatable, Sendable, Identifiable {
    var title: String
    /// The night's reading, written ("38 ms").
    var value: String
    /// The usual reading, written.
    var usual: String
    /// How it moved the score, in a few plain words.
    var moved: String
    /// What moves this part, in one sentence (v1 only).
    var rule: String?
    /// This part's share of the score, 0 to 1.
    var share: Double
    /// Where the night sits for this part, 0 (more strained) to 1 (less strained), for a bar.
    var bar: Double?
    var id: String { title }
  }
  /// The week: a count of the last 7 nights' bands ("This week: 3 nights Good or better, …") and the
  /// factual lines. No weekly score: an older server may still send one, and it is never read.
  struct Trend: Equatable, Sendable {
    var week: String?
    var lines: [String]
  }

  /// The night the score is for (it may be earlier than the day asked for; see `note`).
  var day: String
  /// The value the user sees: the user's middle night reads 75.
  var value: Int
  /// The centred value behind it (the user's middle night is 50), when the formula has one.
  var centred: Int? = nil
  /// The band in plain words ("Good"), always from `value` (see `RecoveryBand`).
  var band: String? = nil
  /// "Based on 5 of 5 signals, ring".
  var coverage: String? = nil
  /// "Several overnight signals are outside your usual range".
  var several = false
  var parts: [Part]
  var version: String
  var source: String
  /// The weights in words.
  var weights: String
  var trend: Trend? = nil
  /// Set when last night had too little data and an earlier night's score stands in.
  var note: String? = nil
}

/// Where the screens get the "Last night" score from.
nonisolated protocol NightScoreSource: Sendable {
  /// The formula version, where the score comes from, and the weights in words, even on a day without a score.
  var version: String { get }
  var source: String { get }
  var weights: String { get }
  func score(on day: String) -> NightScore?
  /// The value of every night that has one, by day.
  func history() -> [String: Int]
}

/// The scale the user sees: the centred value (their middle night 50, from 1 to 99) mapped so that 1
/// reads 5, 50 reads 75 and 99 reads 99, with straight lines between. The same rule as `displayValue`
/// in the server's core/src/recovery.ts.
nonisolated enum RecoveryScale {
  static func display(_ centred: Double) -> Int {
    let c = min(99, max(1, centred))
    return Int((c <= 50 ? 5 + (c - 1) * (70 / 49) : 75 + (c - 50) * (24 / 49)).rounded())
  }
}

/// The band in plain words on the scale the user sees ("Far above your usual" was not clear).
/// The same rule as `bandOf` in the server's core/src/recovery.ts. "Usual" stays only in the parts list.
nonisolated enum RecoveryBand {
  static func words(_ value: Int) -> String {
    switch value {
    case 90...: "Excellent"
    case 75..<90: "Good"
    case 50..<75: "Fair"
    case 25..<50: "Low"
    default: "Very low"
    }
  }
}

/// v2 from the server's day feed.
nonisolated struct ServerNightScores: NightScoreSource {
  let rows: [String: HealthDays.Day]
  let info: HealthDays.RecoveryInfo?

  init(feed: HealthDays?) {
    rows = Dictionary((feed?.days ?? []).map { ($0.d, $0) }, uniquingKeysWith: { a, _ in a })
    info = feed?.recovery
  }

  var version: String { info?.version ?? "v2" }
  var source: String { "NavFit, from your ring" }
  var weights: String {
    let w = info?.weights ?? [:]
    let names: [(String, String)] = [("hrv", "heart rate variability"), ("heart", "sleeping heart rate"), ("sleep", "sleep"), ("breathing", "breathing rate"), ("temperature", "temperature")]
    return names.compactMap { key, name in w[key].map { "\(name) \(Int(($0 * 100).rounded()))%" } }.joined(separator: ", ")
  }

  func score(on day: String) -> NightScore? {
    guard let row = rows[day], let value = row.lv else { return nil }
    let detail = row.lx
    let watch = row.ls == "w"
    let both = row.ls == "b"
    return NightScore(
      day: day, value: Int(value.rounded()), centred: detail?.c.map { Int($0.rounded()) },
      band: RecoveryBand.words(Int(value.rounded())), coverage: detail?.cv, several: detail?.sv == true,
      parts: (detail?.p ?? []).map { part in
        NightScore.Part(title: part.t, value: part.r, usual: part.u, moved: part.ph, rule: nil, share: part.w,
                        bar: part.d.map { 1 - min(1, max(0, ($0 + 1) / 4)) })
      },
      version: version, source: watch ? "NavFit, from the Watch alone" : both ? "NavFit, from your ring and Apple Watch" : source, weights: weights,
      trend: detail?.t.map { NightScore.Trend(week: $0.w, lines: $0.l) })
  }

  func history() -> [String: Int] {
    rows.compactMapValues { $0.lv.map { Int($0.rounded()) } }
  }
}

/// The order the screens use: the server's v2 for the day; else the phone's v1 for the day; else the
/// latest v2 of the week before, named with its date. Nil when none of them has a number.
nonisolated struct NightScores: NightScoreSource {
  let mac: any NightScoreSource
  let phone: any NightScoreSource

  var version: String { mac.version }
  var source: String { mac.source }
  var weights: String { mac.weights }

  func score(on day: String) -> NightScore? {
    if let own = mac.score(on: day) { return own }
    if let local = phone.score(on: day) { return local }
    for back in 1...7 {
      let earlier = HealthDraw.shift(day, by: -back)
      if var standIn = mac.score(on: earlier) {
        standIn.note = "Last night had too little data for a score. This is the score from \(HealthDraw.weekday(earlier)) \(HealthDraw.dayLabel(earlier))."
        return standIn
      }
    }
    return nil
  }

  func history() -> [String: Int] { phone.history().merging(mac.history()) { _, mac in mac } }
}

/// Formula v1, worked out on the phone from Apple Health. Only stands in when the server has no v2.
nonisolated struct PhoneNightScores: NightScoreSource {
  let nights: [NightReadings]
  let scores: [String: Int]

  var version: String { LastNightFormula.version }
  var source: String { "v1, from this phone" }
  var weights: String { LastNightFormula.weightsLine }

  init(nights: [NightReadings]) {
    self.nights = nights
    scores = LastNight.history(nights).mapValues { RecoveryScale.display(Double($0)) }
  }

  func score(on day: String) -> NightScore? {
    guard let index = nights.lastIndex(where: { $0.day == day }), let result = LastNight.score(Array(nights[...index])) else { return nil }
    let shown = RecoveryScale.display(Double(result.score))
    return NightScore(day: result.day, value: shown, centred: result.score, band: RecoveryBand.words(shown),
                      parts: result.parts.map { part in
                        NightScore.Part(title: part.part.title, value: Self.write(part.part, part.value), usual: Self.write(part.part, part.usual),
                                        moved: part.moved, rule: part.part.rule, share: part.share,
                                        bar: min(1, max(0, (part.effect + 3) / 6)))
                      }, version: version, source: source, weights: weights)
  }

  func history() -> [String: Int] { scores }

  static func write(_ part: LastNight.Part, _ value: Double) -> String {
    let one = value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_GB")))
    switch part {
    case .hrv: return "\(Int(value.rounded())) ms"
    case .sleepingHeartRate: return "\(Int(value.rounded())) bpm"
    case .sleep: return Series.hoursAndMinutes(value / 60)
    case .breathing: return "\(one) a minute"
    case .temperature: return "\(one) °C"
    case .oxygen: return "\(one) %"
    }
  }
}
