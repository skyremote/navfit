import Foundation

// The Health tab's feed (GET /health/days?days=365 on the server): the whole Health
// card, day by day, already worked out on the server. The phone only draws it. The few rules here are
// about drawing: carrying a now-and-then reading forward, the trend's gaps, the 30-day median line
// and the Short view's one line per group.

/// One answer from the feed. A refusal has `ok` false and an `error`.
nonisolated struct HealthDays: Codable, Equatable, Sendable {
  struct Score: Codable, Equatable, Sendable, Identifiable {
    var key: String
    var title: String
    var note: String
    var colour: String
    var id: String { key }
  }
  struct Group: Codable, Equatable, Sendable, Identifiable {
    var key: String
    var title: String
    var id: String { key }
  }
  struct Measure: Codable, Equatable, Sendable, Identifiable {
    var key: String
    var title: String
    var short: String
    var group: String
    var unit: String?
    /// "daily", or "sometimes" for a reading taken now and then (weight, VO2 max).
    var taken: String
    var colour: String
    /// "duration", "whole" or "tenth": how to write a figure the phone works out itself.
    var format: String
    var joins: Bool
    var score: Bool
    var none: String?
    var id: String { key }
    var sometimes: Bool { taken == "sometimes" }
  }
  /// One measure on one day, with the feed's short keys.
  struct Reading: Codable, Equatable, Sendable {
    /// The number.
    var v: Double
    /// The text, written by the server.
    var t: String
    /// Where it came from, as a letter spelt out in `sources`.
    var s: String
    /// Where it stands against its own last 30 days: low, high, below, above or usual.
    var p: String?
    /// Where it sits from the 30-day low (0) to the 30-day high (1).
    var g: Double?
    /// A total of today that is still growing.
    var so: Bool?
  }
  /// One of Oura's part scores ("contributors"), described once. A row's `rp` (readiness) and `sp`
  /// (sleep) lists hold them in the order of their kind's parts here.
  struct Part: Codable, Equatable, Sendable, Identifiable {
    var key: String
    /// "readiness" or "sleep".
    var of: String
    var oura: String
    var title: String
    var id: String { of + "." + key }
  }
  /// The night's detail from Oura. `bs` and `be`: went to bed and got up, in minutes from midnight at
  /// the start of the day the night ended (23:30 the evening before is -30). The lengths are minutes.
  struct NightDetail: Codable, Equatable, Sendable {
    var bs: Double?
    var be: Double?
    var ib: Double?
    var la: Double?
    var dp: Double?
    var rm: Double?
    var li: Double?
    var aw: Double?
    var br: Double?
    /// The stages every five minutes from going to bed: 1 deep, 2 light, 3 REM, 4 awake (recent nights only).
    var ph: String?
  }
  /// The detail of NavFit recovery v2 for one day: c the centred value, cv the coverage line, ne true when
  /// there was not enough for a number, sv true when several overnight signals sit outside the user's usual
  /// range, p the parts, t the 7-day Trend.
  struct RecoveryDetail: Codable, Equatable, Sendable {
    struct Part: Codable, Equatable, Sendable {
      var k: String
      var t: String
      var r: String
      var u: String
      /// Optional so a later formula's parts never stop the whole feed from being read.
      var z: Double?
      var d: Double?
      var w: Double
      var ph: String
    }
    struct Trend: Codable, Equatable, Sendable {
      /// The week as a count of the nightly bands. An older server sent a weekly score (v, c, b); it is not read.
      var w: String?
      var l: [String]
    }
    var c: Double?
    /// The "Built from" line: which devices the night's number was built from.
    var cv: String?
    var ne: Bool?
    var sv: Bool?
    var p: [Part]
    var t: Trend?
  }
  /// v2 described once: its version, weights, band and source words and its one-line note.
  struct RecoveryInfo: Codable, Equatable, Sendable {
    var version: String
    var weights: [String: Double]
    var bands: [String: String]
    var sources: [String: String]
    var note: String
  }
  /// NavFit's own Sleep (s1) or Strain (t2) detail for one day, on the last week only: cv the "Built from"
  /// line, p the parts.
  struct ScoreDetail: Codable, Equatable, Sendable {
    /// One part: k key, t title, r the reading as text ("7h 11m"), u the usual or the target as text,
    /// s the part's own score 0 to 100, w its weight 0 to 1, ph a few plain words. Every field is optional
    /// on the phone, so one odd part never stops the feed from being read.
    struct Part: Codable, Equatable, Sendable, Identifiable {
      var k: String
      var t: String?
      var r: String?
      var u: String?
      var s: Double?
      var w: Double?
      var ph: String?
      var id: String { k }
    }
    var cv: String?
    var p: [Part]?
  }
  struct Day: Codable, Equatable, Sendable, Identifiable {
    var d: String
    var st: Double?
    var re: Double?
    var sl: Double?
    var m: [String: Reading]
    /// Oura's readiness part scores, in the order of the readiness parts in `parts`. Older servers send none.
    var rp: [Double?]? = nil
    /// Oura's sleep part scores, in the order of the sleep parts in `parts`.
    var sp: [Double?]? = nil
    var n: NightDetail? = nil
    /// How the user felt against a usual morning, 1 to 5, from either phone.
    var f: Int? = nil
    /// The tags the user switched on about the night before.
    var tg: [String]? = nil
    /// Drinks, when Alcohol is on and the user counted them.
    var dr: Int? = nil
    /// When the user rated, and whether the recovery score was already on screen.
    var fa: String? = nil
    var fs: Bool? = nil
    /// NavFit recovery v2 from the server: the value the user sees (the user's middle night reads 75), its band ("u"),
    /// and "w" when the night was scored from the Watch alone (left out for the ring).
    var lv: Double? = nil
    var lb: String? = nil
    var ls: String? = nil
    /// v2's detail, on the last week only.
    var lx: RecoveryDetail? = nil
    /// The day's written summary, on the last week only: the latest version, and every version today.
    var sm: [DayWords]? = nil
    /// NavFit's own Sleep (s1) for the night that ended this day, its band word and, on the last week, its detail.
    var ns: Double? = nil
    var nb: String? = nil
    var nx: ScoreDetail? = nil
    /// NavFit's own Strain (t2) for the day and, on the last week, its detail.
    var ts: Double? = nil
    var tx: ScoreDetail? = nil
    var id: String { d }

    /// A score of the day. Sleep and Strain are NavFit's own (`ns`, `ts`) from a server that sends them, and
    /// the older figures (`sl` Oura's sleep score, `st` Strain v1) only from a server that does not. The
    /// choice is made for the whole feed (`ScoreMode`), so an Oura number never fills a gap under NavFit's name.
    /// "recovery" is Oura's readiness (`re`), as before.
    func score(_ key: String, mode: ScoreMode) -> Double? {
      switch key {
      case "strain": mode.strain ? ts : st
      case "recovery": re
      case "sleep": mode.sleep ? ns : sl
      default: nil
      }
    }

    /// The "Built from" line under a ring: which devices the day's number was built from. Last week only.
    func built(_ key: String) -> String? {
      let line: String? = switch key {
      case "sleep": nx?.cv
      case "strain": tx?.cv
      case "recovery": lx?.cv
      default: nil
      }
      return line.flatMap { $0.isEmpty ? nil : $0 }
    }
  }

  var ok: Bool
  var error: String?
  var updatedAt: String?
  var today: String?
  var ouraCheckedAt: String?
  var appleAt: String?
  var sources: [String: String]?
  var scores: [Score]?
  var groups: [Group]?
  var measures: [Measure]?
  var parts: [Part]?
  var tags: [String: String]?
  var recovery: RecoveryInfo?
  var days: [Day]?

  /// Which Sleep and Strain the feed carries: NavFit's own from a new server, the older ones otherwise.
  var mode: ScoreMode { ScoreMode(days: days ?? []) }

  /// A part score of one day, by its kind ("readiness" or "sleep") and short key.
  func part(_ key: String, of kind: String, on row: Day?) -> Double? {
    guard let row, let list = kind == "readiness" ? row.rp : row.sp,
          let index = (parts ?? []).filter({ $0.of == kind }).firstIndex(where: { $0.key == key }), index < list.count else { return nil }
    return list[index]
  }
}

/// Whether the feed carries NavFit's own Sleep (s1) and Strain (t2). A server that knows them sends `ns` and
/// `ts` on the days it has them; an older one never does, and then the older figures are shown.
nonisolated struct ScoreMode: Equatable, Sendable {
  var sleep: Bool
  var strain: Bool
  static let old = ScoreMode(sleep: false, strain: false)

  init(sleep: Bool, strain: Bool) {
    self.sleep = sleep
    self.strain = strain
  }

  init(days: [HealthDays.Day]) {
    sleep = days.contains { $0.ns != nil }
    strain = days.contains { $0.ts != nil }
  }
}

// MARK: - Fetching and keeping

nonisolated enum HealthDaysFeed {
  /// The year the trend's widest range needs. A now-and-then reading may also be months old.
  static let days = 365

  /// `fresh` (a pull down) asks the server to check Oura again rather than use its recent copy.
  static func fetch(token: String?, fresh: Bool = false, address: String = NavFitServer.days,
                    fetch: FeedTransport.Fetch = FeedTransport.live) async throws(FeedProblem) -> (HealthDays, Data) {
    guard let token, !token.isEmpty else { throw .noToken }
    guard var parts = URLComponents(string: address), parts.scheme == "https", parts.host != nil else { throw .badAddress }
    parts.queryItems = [URLQueryItem(name: "days", value: String(days))] + (fresh ? [URLQueryItem(name: "fresh", value: "1")] : [])
    guard let url = parts.url else { throw .badAddress }

    let request = NavFitServer.request(url, token: token, timeout: 30)
    let data: Data
    let response: URLResponse
    (data, response) = try await NavFitServer.load(request, fetch: fetch)
    guard let http = response as? HTTPURLResponse else { throw .network }
    return (try interpret(data, status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type")), data)
  }

  /// Turns one HTTP answer into days or a problem. Kept apart from the network so it can be tested.
  static func interpret(_ data: Data, status: Int, contentType: String?) throws(FeedProblem) -> HealthDays {
    if status == 401 { throw .tokenRefused }
    guard (contentType ?? "").lowercased().contains("json") else {
      if status == 404 { throw .server(status: 404, message: nil) }
      throw .signInPage
    }
    let decoded = try? JSONDecoder().decode(HealthDays.self, from: data)
    guard (200..<300).contains(status) else { throw .server(status: status, message: decoded?.error) }
    guard let decoded else { throw .unreadable }
    guard decoded.ok, decoded.days != nil, decoded.measures != nil else { throw .server(status: status, message: decoded.error) }
    return decoded
  }
}

/// Keeps the last good answer in a file, so the Health tab opens at once and works without the server.
nonisolated struct HealthDaysCache: Sendable {
  let file: URL

  static var standard: HealthDaysCache {
    let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return HealthDaysCache(file: folder.appendingPathComponent("health-days.json"))
  }

  func save(_ data: Data, at date: Date = Date()) {
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
  }

  func load() -> (days: HealthDays, fetchedAt: Date)? {
    guard let data = try? Data(contentsOf: file),
          let days = try? JSONDecoder().decode(HealthDays.self, from: data), days.ok, days.days != nil else { return nil }
    let at = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? Date.distantPast
    return (days, at)
  }
}

// MARK: - Drawing rules

/// One reading as a tile shows it.
nonisolated struct TileReading: Equatable, Sendable {
  var reading: HealthDays.Reading
  /// The day the reading was taken: the chosen day, or an earlier one for a now-and-then measure.
  var day: String
}

nonisolated enum HealthDraw {
  /// The words for each standing. They describe this person's own range, never a verdict.
  static func standingText(_ standing: String?) -> String? {
    switch standing {
    case "low": "30-day low"
    case "high": "30-day high"
    case "below": "Below usual"
    case "above": "Above usual"
    case "usual": "Usual range"
    default: nil
    }
  }

  /// The reading a tile shows on `day`: that day's, or for a now-and-then measure the newest on or before it.
  static func reading(_ measure: HealthDays.Measure, on day: String, in days: [HealthDays.Day]) -> TileReading? {
    guard let index = days.lastIndex(where: { $0.d <= day }) else { return nil }
    if !measure.sometimes {
      guard days[index].d == day, let hit = days[index].m[measure.key] else { return nil }
      return TileReading(reading: hit, day: day)
    }
    for row in days[...index].reversed() {
      if let hit = row.m[measure.key] { return TileReading(reading: hit, day: row.d) }
    }
    return nil
  }

  /// The quiet line under a tile's figure.
  static func line(_ measure: HealthDays.Measure, _ tile: TileReading?, on day: String, sources: [String: String]) -> String {
    guard let tile else { return measure.none == nil ? "No reading" : "" }
    let source = sources[tile.reading.s] ?? tile.reading.s
    if measure.sometimes { return "\(source) · \(tile.day == day ? "this day" : dayLabel(tile.day))" }
    if tile.reading.so == true { return "So far today" }
    return standingText(tile.reading.p) ?? source
  }

  /// The values to chart from `first` to `last`, a run of days that holds each reading.
  static func values(_ key: String, from first: String, to last: String, in days: [HealthDays.Day]) -> [(day: String, value: Double)] {
    let mode = ScoreMode(days: days)
    return days.filter { $0.d >= first && $0.d <= last }.compactMap { row in
      if let score = row.score(key, mode: mode) { return (row.d, score) }
      if let hit = row.m[key] { return (row.d, hit.v) }
      return nil
    }
  }

  /// Splits the readings into runs drawn as one line each. A daily measure breaks where a day has no
  /// reading, so a gap shows; a measure that `joins` (weight, workouts) runs straight across.
  static func segments(_ points: [(day: String, value: Double)], joins: Bool) -> [[(day: String, value: Double)]] {
    var runs: [[(day: String, value: Double)]] = []
    for point in points {
      if var last = runs.last, let previous = last.last, joins || shift(previous.day, by: 1) == point.day {
        last.append(point)
        runs[runs.count - 1] = last
      } else {
        runs.append([point])
      }
    }
    return runs
  }

  /// The median of the 30 days that end on `day`, when there are at least seven readings.
  static func median30(_ key: String, endingOn day: String, in days: [HealthDays.Day]) -> Double? {
    let values = values(key, from: shift(day, by: -29), to: day, in: days).map(\.value)
    guard values.count >= 7 else { return nil }
    return median(values)
  }

  static func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    let middle = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
  }

  /// The Short view's line for a group: what moved (a 30-day low or high) first, then the first
  /// readings, at most four, each as "Short name value".
  static func shortLine(_ group: String, on day: String, in answer: HealthDays) -> [ShortChip] {
    let days = answer.days ?? []
    let tiles = (answer.measures ?? []).filter { $0.group == group }.compactMap { measure -> ShortChip? in
      guard let tile = reading(measure, on: day, in: days) else { return nil }
      let moved = tile.day == day && (tile.reading.p == "low" || tile.reading.p == "high") ? tile.reading.p : nil
      return ShortChip(key: measure.key, name: measure.short, text: tile.reading.t, moved: moved, colour: measure.colour)
    }
    return Array((tiles.filter { $0.moved != nil } + tiles.filter { $0.moved == nil }).prefix(4))
  }

  /// The last day of the seven-day strip that keeps `chosen` in view, between `first` and `last`
  /// (the same rule as `stripEnd` in the server's core/src/health-view.ts).
  static func stripEnd(chosen: String, end: String, first: String, last: String) -> String {
    var next = end
    if chosen > next { next = chosen }
    if chosen < shift(next, by: -6) { next = shift(chosen, by: 6) }
    let earliest = shift(first, by: 6)
    if next < earliest { next = earliest }
    return next > last ? last : next
  }

  /// Writes a figure the phone worked out (a median) the way the measure is written.
  static func format(_ value: Double, _ measure: HealthDays.Measure?) -> String {
    guard let measure else { return String(Int(value.rounded())) }
    let figure: String
    switch measure.format {
    case "duration":
      let minutes = Int((value / 60).rounded())
      figure = "\(minutes / 60)h \(minutes % 60)m"
    case "whole": figure = value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_GB")))
    default: figure = value.formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "en_GB")))
    }
    return measure.unit.map { "\(figure) \($0)" } ?? figure
  }

  // Days are "yyyy-mm-dd" keys, worked on in UTC so a time zone change never shifts them.
  private static let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
  }()

  static func date(_ day: String) -> Date? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }

  static func shift(_ day: String, by count: Int) -> String {
    guard let date = date(day), let moved = calendar.date(byAdding: .day, value: count, to: date) else { return day }
    let c = calendar.dateComponents([.year, .month, .day], from: moved)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }

  /// "13 Nov".
  static func dayLabel(_ day: String) -> String { written(day, "d MMM") }
  /// "Sunday 29 November".
  static func longLabel(_ day: String) -> String { written(day, "EEEE d MMMM") }
  /// "Sun".
  static func weekday(_ day: String) -> String { written(day, "EEE") }

  private static func written(_ day: String, _ pattern: String) -> String {
    guard let date = date(day) else { return day }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_GB")
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
  }
}

/// One measure in the Short view's line.
nonisolated struct ShortChip: Equatable, Sendable, Identifiable {
  var key: String
  var name: String
  var text: String
  /// "low" or "high" when the reading is at the end of its last 30 days.
  var moved: String?
  var colour: String
  var id: String { key }
}

// MARK: - Where each source stands

/// The quiet line under the Health title after a pull down: each source and when it was last fresh,
/// and in plain words any step that was skipped or failed. "Apple Watch sent 15:52 · Oura checked 15:52".
nonisolated enum SourcesLine {
  static func make(appleSentAt: Date?, appleSkipped: String?, ouraCheckedAt: String?, serverAt: Date?, serverReached: Bool,
                   now: Date = Date(), calendar: Calendar = .current) -> String {
    func when(_ date: Date) -> String {
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_GB")
      f.timeZone = calendar.timeZone
      f.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "d MMM HH:mm"
      return f.string(from: date)
    }
    var parts: [String] = []
    if let appleSkipped { parts.append("Apple Health not sent (\(appleSkipped))") }
    else if let appleSentAt { parts.append("Apple Watch sent \(when(appleSentAt))") }
    if !serverReached { parts.append("Server not reached" + (serverAt.map { ", showing \(when($0))" } ?? "")) }
    if let oura = ouraCheckedAt.flatMap(parse) { parts.append("Oura checked \(when(oura))") }
    return parts.isEmpty ? (serverAt.map { "Data from \(when($0))" } ?? "") : parts.joined(separator: " · ")
  }

  private static func parse(_ iso: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
  }
}
