import Foundation

/// Every reading a detail page can open, by key, from the server's feed and from what the phone reads
/// for itself. One page type (`ReadingPage`) draws any of them.
///
/// Keys: the three scores ("recovery", "sleep", "strain"), "lastNight", each feed measure
/// ("overnightHrv" ...), Oura's parts ("readiness.pn", "sleep.ts" ...), the night ("night.rem",
/// "night.fellAsleep" ...) and the phone's own readings ("breathing", "energy" ...).
enum SeriesBook {
  static let nightKeys = ["night.inBed", "night.rem", "night.deep", "night.dip", "night.fellAsleep", "night.woke", "night.latency", "night.breathing"]

  static func series(_ key: String, feed: HealthDays, phone: PhoneModel) -> Series? {
    let days = feed.days ?? []
    switch key {
    case "recovery", "sleep", "strain":
      let score = feed.scores?.first { $0.key == key }
      let mode = feed.mode
      let values = Dictionary(days.compactMap { row in row.score(key, mode: mode).map { (row.d, $0) } }, uniquingKeysWith: { a, _ in a })
      let about: String? = switch key {
      case "recovery": "Oura's readiness score: about two weeks of your nights and days."
      case "sleep": mode.sleep ? "NavFit's own Sleep score for the night, built from your ring and your Apple Watch." : "Oura's sleep score for the night."
      default: mode.strain ? "NavFit's own Strain for the day, built from your Apple Watch heart rate, steps and sessions."
        : "Our own figure: half from steps against 10,000, half from workout minutes against 60."
      }
      let source = switch key {
      case "sleep": mode.sleep ? "NavFit" : "Oura"
      case "strain": mode.strain ? "NavFit" : "Ours, from steps and workouts"
      default: "Oura"
      }
      // "recovery" here is Oura's readiness: it is named as Oura's so it is never read as NavFit's Recovery.
      return Series(key: key, title: key == "recovery" ? "Oura readiness" : score?.title ?? key.capitalized, glyph: Palette.glyph(key), colour: score?.colour ?? "violet",
                    figure: .whole, unit: nil, values: values, source: source, fixed: true, about: about)
    case "lastNight":
      let scores = phone.nightScores
      return Series(key: key, title: "Recovery", glyph: "recovery", colour: "violet", figure: .whole, unit: nil,
                    values: scores.history().mapValues(Double.init), source: scores.source, fixed: true,
                    about: "NavFit's own score: last night against your own usual, formula \(scores.version).")
    default: break
    }
    if let measure = feed.measures?.first(where: { $0.key == key }) {
      var values: [String: Double] = [:]
      var standings: [String: String] = [:]
      var letters: [String: Int] = [:]
      for row in days {
        guard let hit = row.m[key], hit.so != true || row.d == feed.today else { continue }
        values[row.d] = hit.v
        if let p = hit.p { standings[row.d] = p }
        letters[hit.s, default: 0] += 1
      }
      let letter = letters.max { $0.value < $1.value }?.key
      let source = letter.flatMap { feed.sources?[$0] } ?? "NavFit"
      let figure: Figure = switch measure.format {
      case "duration": .duration
      case "whole": .whole
      default: .tenth
      }
      return Series(key: key, title: measure.title, glyph: Palette.glyph(key), colour: measure.colour, figure: figure, unit: measure.unit,
                    values: values, source: source, joins: measure.joins, fixed: measure.score, standings: standings)
    }
    if let dot = key.firstIndex(of: "."), ["readiness", "sleep"].contains(String(key[..<dot])) {
      let kind = String(key[..<dot])
      let short = String(key[key.index(after: dot)...])
      guard let part = feed.parts?.first(where: { $0.of == kind && $0.key == short }) else { return nil }
      let values = Dictionary(days.compactMap { row in feed.part(short, of: kind, on: row).map { (row.d, $0) } }, uniquingKeysWith: { a, _ in a })
      return Series(key: key, title: part.title, glyph: kind == "readiness" ? "recovery" : "sleep", colour: kind == "readiness" ? "violet" : "blue",
                    figure: .whole, unit: nil, values: values, source: kind == "readiness" ? "Oura, part of readiness" : "Oura, part of the sleep score",
                    fixed: true)
    }
    if key.hasPrefix("night.") { return night(key, feed: feed, phone: phone) }
    return phoneSeries(key, phone: phone)
  }

  // MARK: The night

  /// Each night as the Sleep page shows it, Oura first. Kept until the feed or the phone's nights change.
  @MainActor private static var kept: (signature: String, nights: [String: NightView])?

  @MainActor static func nights(feed: HealthDays, phone: PhoneModel) -> [String: NightView] {
    let signature = "\(feed.updatedAt ?? "")|\(feed.days?.count ?? 0)|\(phone.nights.count)|\(phone.stages.count)|\(phone.nights.last?.day ?? "")"
    if let kept, kept.signature == signature { return kept.nights }
    let rows = Dictionary((feed.days ?? []).map { ($0.d, $0) }, uniquingKeysWith: { a, _ in a })
    let readings = Dictionary(phone.nights.map { ($0.day, $0) }, uniquingKeysWith: { _, b in b })
    var out: [String: NightView] = [:]
    for day in Set(rows.keys).union(phone.stages.keys) {
      if let view = NightView.make(day: day, feed: rows[day], phone: phone.stages[day], readings: readings[day], calendar: .current) { out[day] = view }
    }
    kept = (signature, out)
    return out
  }

  @MainActor private static func night(_ key: String, feed: HealthDays, phone: PhoneModel) -> Series? {
    let nights = nights(feed: feed, phone: phone)
    func build(_ read: (NightView) -> Double?) -> [String: Double] {
      Dictionary(nights.compactMap { day, view in read(view).map { (day, $0) } }, uniquingKeysWith: { a, _ in a })
    }
    let source = nights.values.contains { $0.source == "Oura" } ? "Oura, else Apple Health" : "Apple Health"
    switch key {
    case "night.inBed":
      return Series(key: key, title: "Time in bed", glyph: "bed", colour: "blue", figure: .duration, unit: nil, values: build(\.inBed), source: source)
    case "night.rem":
      return Series(key: key, title: "REM sleep", glyph: "rem", colour: "violet", figure: .duration, unit: nil, values: build(\.rem), source: source)
    case "night.deep":
      return Series(key: key, title: "Deep sleep", glyph: "deep", colour: "blue", figure: .duration, unit: nil, values: build(\.deep), source: source)
    case "night.fellAsleep":
      return Series(key: key, title: "Fell asleep", glyph: "fell-asleep", colour: "blue", figure: .clock, unit: nil, values: build(\.fellAsleep), source: source,
                    about: "When you went to bed plus the time it took to fall asleep.")
    case "night.woke":
      return Series(key: key, title: "Woke", glyph: "woke", colour: "blue", figure: .clock, unit: nil, values: build(\.bedEnd), source: source,
                    about: "When the night ended.")
    case "night.latency":
      return Series(key: key, title: "Time to fall asleep", glyph: "latency", colour: "blue", figure: .duration, unit: nil, values: build(\.latency),
                    source: "Oura")
    case "night.breathing":
      return Series(key: key, title: "Breathing rate", glyph: "breathing", colour: "violet", figure: .tenth, unit: "/min", values: build(\.breathing),
                    source: source)
    case "night.dip":
      let values = Dictionary(phone.nights.compactMap { n in
        HeartDip.percent(waking: n.wakingHeartRate, sleeping: n.averageSleepingHeartRate).map { (n.day, $0) }
      }, uniquingKeysWith: { _, b in b })
      return Series(key: key, title: "Heart rate dip", glyph: "heart-dip", colour: "violet", figure: .whole, unit: "%", values: values,
                    source: "Apple Health", about: HeartDip.about)
    default: return nil
    }
  }

  // MARK: The phone's own readings

  /// Readings the phone reads from Apple Health, with their history from the phone too.
  static let phoneKeys: [(key: String, title: String, glyph: String, colour: String, unit: String?, figure: Figure, night: Bool)] = [
    ("breathing", "Breathing rate", "breathing", "violet", "/min", .tenth, true),
    ("oxygen", "Blood oxygen", "oxygen", "violet", "%", .tenth, true),
    ("temperature", "Wrist temperature", "temperature", "violet", "°C", .tenth, true),
    ("energy", "Active energy", "energy", "green", "kcal", .whole, false),
    ("exercise", "Exercise minutes", "exercise", "green", "min", .whole, false),
    ("stand", "Stand hours", "stand", "green", "h", .whole, false),
    ("distance", "Distance", "distance", "green", "km", .tenth, false),
    ("flights", "Flights climbed", "flights", "green", nil, .whole, false),
    ("walkingHeart", "Walking heart rate", "walking-hr", "violet", "bpm", .whole, false),
    ("daylight", "Time in daylight", "daylight", "gold", "min", .whole, false),
  ]

  static func isPhoneNight(_ key: String) -> Bool {
    key == "lastNight" || key.hasPrefix("night.") || phoneKeys.contains { $0.key == key && $0.night }
  }

  private static func phoneSeries(_ key: String, phone: PhoneModel) -> Series? {
    guard let spec = phoneKeys.first(where: { $0.key == key }) else { return nil }
    let values: [String: Double]
    if spec.night {
      let read: (NightReadings) -> Double? = switch key {
      case "breathing": { $0.breathing }
      case "oxygen": { $0.oxygen }
      default: { $0.temperature }
      }
      values = Dictionary(phone.nights.compactMap { n in read(n).map { (n.day, $0) } }, uniquingKeysWith: { _, b in b })
    } else {
      values = phone.dailyValues(key)
    }
    return Series(key: key, title: spec.title, glyph: spec.glyph, colour: spec.colour, figure: spec.figure, unit: spec.unit, values: values,
                  source: spec.night ? "Apple Watch, during sleep" : "Apple Health")
  }
}
