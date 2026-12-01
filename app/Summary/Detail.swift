import Foundation

// Plain Swift, no SwiftUI: the rules behind the detail pages (Sleep, Recovery, Strain and a reading's
// own page). How a figure is written, the shaded "usual" band, the sparkline's shape and gaps, the
// bedtime clock, how a night is put together from Oura and Apple Health, and which recovery number leads.

// MARK: - One reading's history

/// How a figure on a detail page is written.
nonisolated enum Figure: String, Sendable {
  /// Seconds, written "7h 30m".
  case duration
  /// Minutes, written "17m" or "1h 5m".
  case minutes
  /// Minutes from midnight, written "23:41". Below zero is the evening before.
  case clock
  case whole
  case tenth
}

/// One reading day by day, with everything its page needs to draw it.
nonisolated struct Series: Equatable, Sendable {
  var key: String
  var title: String
  var glyph: String
  var colour: String
  var figure: Figure
  var unit: String?
  /// Day ("yyyy-mm-dd") to value.
  var values: [String: Double]
  /// Where the readings come from, in plain words.
  var source: String
  /// The chart runs straight across empty days (a reading taken now and then).
  var joins = false
  /// A 0 to 100 score: drawn on a fixed scale.
  var fixed = false
  /// The standing words the server already worked out, by day. Used before working them out here.
  var standings: [String: String] = [:]
  /// One plain sentence on what the reading is, when its name does not say.
  var about: String?

  /// The figure and its unit apart, for a large number with a small unit.
  func parts(_ value: Double) -> (String, String?) {
    let locale = Locale(identifier: "en_GB")
    switch figure {
    case .duration: return (Self.hoursAndMinutes(value / 60), nil)
    case .minutes: return (Self.hoursAndMinutes(value), nil)
    case .clock: return (Self.clock(value), nil)
    case .whole: return (value.formatted(.number.precision(.fractionLength(0)).locale(locale)), unit)
    case .tenth: return (value.formatted(.number.precision(.fractionLength(0...1)).locale(locale)), unit)
    }
  }

  func write(_ value: Double) -> String {
    let (figure, unit) = parts(value)
    return unit.map { "\(figure) \($0)" } ?? figure
  }

  /// Where the day's reading stands against its own last 30 days, in the server's words' keys.
  func standing(on day: String) -> String? {
    if let given = standings[day] { return given }
    guard let value = values[day] else { return nil }
    return Standing.of(value, recent: UsualBand.month(endingOn: day, in: values))
  }

  static func hoursAndMinutes(_ minutes: Double) -> String {
    let whole = Int(minutes.rounded())
    return whole >= 60 ? "\(whole / 60)h \(whole % 60)m" : "\(whole)m"
  }

  static func clock(_ minutes: Double) -> String {
    let m = ((Int(minutes.rounded()) % 1440) + 1440) % 1440
    return String(format: "%02d:%02d", m / 60, m % 60)
  }
}

/// The shaded band of the user's usual range: the middle half of the 30 days that end on a day, the same
/// rule as the "Usual range" standing words, so a usual reading sits inside it and an above or below one outside.
nonisolated enum UsualBand {
  static func month(endingOn day: String, in values: [String: Double]) -> [Double] {
    (0..<30).compactMap { values[HealthDraw.shift(day, by: -$0)] }
  }

  /// Nil with fewer than five readings in the 30 days.
  static func on(_ day: String, in values: [String: Double]) -> (low: Double, high: Double)? {
    let month = month(endingOn: day, in: values)
    guard month.count >= Standing.readingsForUsual else { return nil }
    let sorted = month.sorted()
    return (Standing.quantile(sorted, 0.25), Standing.quantile(sorted, 0.75))
  }
}

/// The low, high and median of the readings in a range.
nonisolated struct RangeSummary: Equatable, Sendable {
  var low: Double
  var high: Double
  var median: Double
  var count: Int

  static func of(_ values: [String: Double], from first: String, to last: String) -> RangeSummary? {
    let inside = values.filter { $0.key >= first && $0.key <= last }.map(\.value)
    guard let low = inside.min(), let high = inside.max() else { return nil }
    return RangeSummary(low: low, high: high, median: HealthDraw.median(inside), count: inside.count)
  }
}

/// A trend card's sparkline: the last 30 days drawn left to right in a box from 0 to 1, with a gap
/// where a day has no reading, the usual band behind it, and a marker on the chosen day.
nonisolated struct SparkLayout: Equatable, Sendable {
  struct Point: Equatable, Sendable { var x: Double; var y: Double }
  struct BandPoint: Equatable, Sendable { var x: Double; var low: Double; var high: Double }
  var runs: [[Point]]
  var band: [[BandPoint]]
  var marker: Point?

  static func make(_ values: [String: Double], endingOn day: String, days count: Int = 30, fixed: Bool = false, joins: Bool = false) -> SparkLayout {
    let keys = (0..<count).map { HealthDraw.shift(day, by: $0 - count + 1) }
    let bands = keys.map { UsualBand.on($0, in: values) }
    var seen = keys.compactMap { values[$0] }
    for band in bands.compactMap({ $0 }) { seen += [band.low, band.high] }
    var low = fixed ? 0 : seen.min() ?? 0
    var high = fixed ? 100 : seen.max() ?? 1
    if high - low < 1e-9 { low -= 1; high += 1 }
    if !fixed { let pad = (high - low) * 0.08; low -= pad; high += pad }
    let x = { (i: Int) in count > 1 ? Double(i) / Double(count - 1) : 0.5 }
    let y = { (v: Double) in (v - low) / (high - low) }

    var runs: [[Point]] = []
    var bandRuns: [[BandPoint]] = []
    var lastValue: Int?
    var lastBand: Int?
    for (i, key) in keys.enumerated() {
      if let value = values[key] {
        let point = Point(x: x(i), y: y(value))
        if let last = lastValue, joins || last == i - 1 { runs[runs.count - 1].append(point) } else { runs.append([point]) }
        lastValue = i
      }
      if let band = bands[i] {
        let point = BandPoint(x: x(i), low: y(band.low), high: y(band.high))
        if lastBand == i - 1 { bandRuns[bandRuns.count - 1].append(point) } else { bandRuns.append([point]) }
        lastBand = i
      }
    }
    let marker = values[day].map { Point(x: x(count - 1), y: y($0)) }
    return SparkLayout(runs: runs, band: bandRuns, marker: marker)
  }
}

// MARK: - The night

/// Where the night sits on a 24-hour dial with midnight at the top, going clockwise: `from` is a share
/// of the day from 0 to 1, and `to` may pass 1 when the night crosses midnight.
nonisolated enum ClockArc {
  static func of(start: Double, end: Double) -> (from: Double, to: Double)? {
    let length = end - start
    guard length > 0, length < 1440 else { return nil }
    let from = Double(((Int(start.rounded()) % 1440) + 1440) % 1440) / 1440
    return (from, from + length / 1440)
  }
}

/// One night as the Sleep page shows it: Oura's own night when the server holds it, otherwise the one the
/// phone read from Apple Health. Times are minutes from midnight at the start of the night's day,
/// lengths are seconds.
nonisolated struct NightView: Equatable, Sendable {
  var day: String
  var source: String
  var bedStart: Double?
  var bedEnd: Double?
  var inBed: Double?
  var asleep: Double?
  var latency: Double?
  var deep: Double?
  var rem: Double?
  /// Core sleep on the Watch, light sleep on Oura.
  var core: Double?
  var awake: Double?
  var breathing: Double?

  var fellAsleep: Double? { bedStart.map { $0 + (latency ?? 0) / 60 } }

  /// Deep, REM, core and awake as shares of the night, when the stages are known.
  var stageShares: [Double]? {
    guard let deep, let rem, let core else { return nil }
    let whole = deep + rem + core + (awake ?? 0)
    guard whole > 0 else { return nil }
    return [deep / whole, rem / whole, core / whole, (awake ?? 0) / whole]
  }

  /// Oura first, the phone's Apple Health night when Oura has none. `asleep` is the feed's sleep
  /// duration for the day (Oura or the Watch), which is what the Health tab shows.
  static func make(day: String, feed: HealthDays.Day?, phone: Night?, readings: NightReadings?, calendar: Calendar) -> NightView? {
    let asleep = feed?.m["sleepLength"]?.v
    if let n = feed?.n {
      let stages = [n.dp, n.rm, n.li].compactMap { $0 }
      return NightView(day: day, source: "Oura", bedStart: n.bs, bedEnd: n.be, inBed: n.ib.map { $0 * 60 },
                       asleep: asleep ?? (stages.count == 3 ? stages.reduce(0, +) * 60 : nil), latency: n.la.map { $0 * 60 },
                       deep: n.dp.map { $0 * 60 }, rem: n.rm.map { $0 * 60 }, core: n.li.map { $0 * 60 }, awake: n.aw.map { $0 * 60 },
                       breathing: n.br ?? readings?.breathing)
    }
    guard let phone else {
      return asleep.map { NightView(day: day, source: "Oura", asleep: $0, breathing: readings?.breathing) }
    }
    return NightView(day: day, source: phone.source, bedStart: minutes(phone.start, from: day, calendar: calendar),
                     bedEnd: minutes(phone.end, from: day, calendar: calendar), inBed: phone.end.timeIntervalSince(phone.start),
                     asleep: asleep ?? phone.asleep, latency: nil,
                     deep: phone.hasStages ? phone.deep : nil, rem: phone.hasStages ? phone.rem : nil,
                     core: phone.hasStages ? phone.core : nil, awake: phone.hasStages ? phone.awake : nil, breathing: readings?.breathing)
  }

  /// Minutes from midnight at the start of `day` in `calendar` (negative for the evening before).
  static func minutes(_ date: Date, from day: String, calendar: Calendar) -> Double? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, let midnight = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return nil }
    return (date.timeIntervalSince(midnight) / 60).rounded()
  }
}

/// How far the heart rate fell during sleep: the average during sleep against the average in the 12
/// waking hours before it, as a percentage. Bigger means a deeper fall.
nonisolated enum HeartDip {
  static let about = "How far your average heart rate during sleep sat below your average in the 12 hours before you went to bed, from Apple Health."

  static func percent(waking: Double?, sleeping: Double?) -> Double? {
    guard let waking, let sleeping, waking > 0, sleeping > 0 else { return nil }
    return (waking - sleeping) / waking * 100
  }
}

// MARK: - Recovery

/// One Recovery number: NavFit's last-night score whenever there is one (for the day, or an earlier
/// night named with its date). Oura's two-week readiness is never drawn on NavFit's scale: with no
/// NavFit score the ring is empty and a chart has a gap. Oura's number has its own line on the Recovery page.
nonisolated enum RecoveryLead {
  static func ring(_ night: NightScore?) -> Double? { night.map { Double($0.value) } }

  /// The day strip's small ring and every Recovery chart: that night's NavFit score, else a gap.
  static func strip(_ navfit: Int?) -> Double? { navfit.map(Double.init) }
}

/// A note on blood oxygen, never part of the score: when it sat 3 or more points below the user's median on
/// the last two nights in a row (the median of the 60 nights before them, at least 14 needed).
nonisolated enum OxygenNote {
  static let text = "Blood oxygen was 3 or more points below your usual on the last two nights. It is not part of the score."

  static func applies(_ nights: [NightReadings], on day: String) -> Bool {
    let yesterday = HealthDraw.shift(day, by: -1)
    guard let last = nights.last(where: { $0.day == day })?.oxygen, let before = nights.last(where: { $0.day == yesterday })?.oxygen else { return false }
    let history = nights.filter { $0.day < yesterday }.suffix(60).compactMap(\.oxygen)
    guard history.count >= 14 else { return false }
    let usual = HealthDraw.median(history)
    return last <= usual - 3 && before <= usual - 3
  }
}

// MARK: - Strain

/// How Strain is made (the server's rule in src/health-view.ts): half from steps against 10,000, half
/// from workout minutes against 60.
nonisolated enum StrainParts {
  static let stepsForFull = 10_000.0
  static let minutesForFull = 60.0

  static func steps(_ steps: Double?) -> Double { 50 * min(1, max(0, steps ?? 0) / stepsForFull) }
  static func workout(_ minutes: Double?) -> Double { 50 * min(1, max(0, minutes ?? 0) / minutesForFull) }
}

// MARK: - Moving between days

nonisolated enum DayStep {
  /// The day `count` days on, or nil when it falls outside `first`...`last`.
  static func move(_ day: String, by count: Int, first: String, last: String) -> String? {
    let next = HealthDraw.shift(day, by: count)
    return next >= first && next <= last && next != day ? next : nil
  }
}

// MARK: - The night's stages over time

/// Oura's stages every five minutes ("1" deep, "2" light, "3" REM, "4" awake) as runs of one stage.
nonisolated enum Hypnogram {
  enum Stage: Int, Sendable, CaseIterable { case deep = 1, light = 2, rem = 3, awake = 4 }
  struct Run: Equatable, Sendable {
    var stage: Stage
    /// Five-minute steps from going to bed.
    var start: Int
    var length: Int
  }

  /// Nil when the string holds anything but the four stage digits.
  static func runs(_ phases: String?) -> [Run]? {
    guard let phases, !phases.isEmpty else { return nil }
    var out: [Run] = []
    for (i, character) in phases.enumerated() {
      guard let digit = character.wholeNumberValue, let stage = Stage(rawValue: digit) else { return nil }
      if let last = out.last, last.stage == stage { out[out.count - 1].length += 1 } else { out.append(Run(stage: stage, start: i, length: 1)) }
    }
    return out
  }
}

// MARK: - Running a thumb along a chart

/// Which day the thumb is on, and what the readout says. The readout has the same form as the
/// server's Health card hover: the date, a middle dot, then the value with its unit.
nonisolated enum ChartScrub {
  /// The day under `date`, between `first` and `last`. Points sit at the start of their day, so the
  /// nearest start wins; bars fill their whole day (`spans`), so the day the date falls in wins.
  /// A day without a reading is still a day: the thumb lands on it.
  static func snap(_ date: Date, first: String, last: String, spans: Bool = false) -> String? {
    guard let start = HealthDraw.date(first), let end = HealthDraw.date(last), start <= end else { return nil }
    let days = date.timeIntervalSince(start) / 86_400
    let index = Int(spans ? days.rounded(.down) : days.rounded())
    let total = Int((end.timeIntervalSince(start) / 86_400).rounded())
    return HealthDraw.shift(first, by: min(total, max(0, index)))
  }

  /// "24 Nov · 46 ms", or "24 Nov · No reading".
  static func readout(_ day: String, _ value: String?) -> String {
    "\(HealthDraw.dayLabel(day)) · \(value ?? "No reading")"
  }
}
