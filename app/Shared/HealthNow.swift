import Foundation

// The NavFit widget's feed (GET /health/now on the server): today's three scores and a
// few readings, already written as text by the server. The phone only draws them.

/// One answer from the feed. A refusal has `ok` false and an `error`.
nonisolated struct HealthNow: Codable, Equatable, Sendable {
  struct Rings: Codable, Equatable, Sendable {
    var strain: Double?
    /// NavFit's own last-night score (v2), or nil when NavFit has none in the last week. Never Oura's readiness.
    var recovery: Double?
    var sleep: Double?
    /// Oura's readiness under its own name.
    var readiness: Double?
  }
  /// NavFit's own three numbers (contract v1, "both devices"): Sleep s1, Recovery (the shown version) and
  /// Strain t2. Each nil when NavFit has none. Missing from an older server.
  struct Scores: Codable, Equatable, Sendable {
    var sleep: Double?
    var recovery: Double?
    var strain: Double?
  }
  /// One plain "Built from" line for each score ("Oura ring and Apple Watch").
  struct Built: Codable, Equatable, Sendable {
    var sleep: String?
    var recovery: String?
    var strain: String?
  }
  struct Versions: Codable, Equatable, Sendable {
    var sleep: String?
    var recovery: String?
    var strain: String?
  }
  struct Stat: Codable, Equatable, Sendable, Identifiable {
    var key: String
    var title: String
    var text: String
    var id: String { key }
  }

  var ok: Bool
  var error: String?
  /// "Today", or the day the scores are from when today has none yet ("Sat 28 Nov").
  var dayLabel: String?
  var rings: Rings?
  /// "navfit" or "oura": where the recovery number comes from. Missing from an older server.
  var recoveryFrom: String?
  /// The v2 band in words, and "From Sat 28 Nov" when last night was too thin and an earlier score stands in.
  var recoveryBand: String?
  var recoveryNote: String?
  var stats: [Stat]?
  /// Today's food against today's goals. Missing from a server without the food log.
  var food: FoodNow?
  /// Today's written summaries from the server, oldest first. Missing until one is written, and from an older server.
  var summary: [DayWords]? = nil
  /// NavFit's own three numbers, their "Built from" lines, Oura's own sleep score and the formula versions.
  /// Missing from an older server: then `rings` is drawn as before.
  var scores: Scores? = nil
  var built: Built? = nil
  var ouraSleep: Double? = nil
  var versions: Versions? = nil

  static let sample = HealthNow(
    ok: true, error: nil, dayLabel: "Today",
    rings: Rings(strain: 42, recovery: 71, sleep: 80),
    stats: [
      Stat(key: "steps", title: "Steps", text: "6,240"), Stat(key: "sleep", title: "Sleep", text: "7h 12m"),
      Stat(key: "hrv", title: "HRV", text: "45 ms"), Stat(key: "restingHeartRate", title: "Resting HR", text: "58 bpm"),
      Stat(key: "vo2Max", title: "VO2 max", text: "44.6"), Stat(key: "weight", title: "Weight", text: "80.1 kg"),
    ],
    food: FoodNow(eaten: 1840, burned: 2950, burnedPartial: true, protein: 80, proteinGoal: 160, carbs: 210, fat: 60,
                  goals: FoodGoals(kcal: 2450, protein: 160, carbs: 260, fat: 70), kcalGoal: 2450))
}

/// The server answered but holds no Recovery or no Sleep yet (its Oura sign-in may come minutes after
/// the server starts): the missing rings show a dash and one quiet line, never a spinner and never an older number.
nonisolated enum RingData {
  static let waitingLine = "Waiting for your ring data on the server"

  static func waiting(recovery: Double?, sleep: Double?) -> Bool { recovery == nil || sleep == nil }

  /// A ring's number, or a dash when the server has none.
  static func number(_ value: Double?) -> String { value.map { String(Int($0.rounded())) } ?? "–" }
}

extension HealthNow {
  /// The rings to draw: NavFit's own `scores` from a server that sends them, else the older `rings`
  /// (whose sleep is Oura's). An answer without either draws three empty rings with dashes.
  var shownRings: Rings {
    guard let scores else { return rings ?? Rings() }
    return Rings(strain: scores.strain, recovery: scores.recovery, sleep: scores.sleep, readiness: rings?.readiness)
  }
  var waitingForRingData: Bool { ok && RingData.waiting(recovery: shownRings.recovery, sleep: shownRings.sleep) }
}

/// The food part of the widget's feed: today's kcal and macros against today's goals, what is left, and
/// burned as information only. An older server sends only eaten, burned and protein: then there is no goal.
nonisolated struct FoodNow: Codable, Equatable, Sendable {
  var eaten: Double?
  var burned: Double?
  var burnedPartial: Bool?
  var protein: Double?
  var proteinGoal: Double?
  var carbs: Double? = nil
  var fat: Double? = nil
  /// Today's goals as the user typed them.
  var goals: FoodGoals? = nil
  /// The kcal goal the ring fills towards: the user's own, or the macros' sum.
  var kcalGoal: Double? = nil

  /// The ring against today's kcal goal (never against burned).
  var ring: FoodRing { FoodGoalRules.ring(eaten: eaten, goal: kcalGoal) }
  /// How full the ring is, 0 to 100, or nil without a goal.
  var share: Double? { ring.share }
}

/// The user's daily food goals, each optional. kcal is the user's own kcal goal, not one worked out from the macros.
nonisolated struct FoodGoals: Codable, Equatable, Sendable {
  var kcal: Double?
  var protein: Double?
  var carbs: Double?
  var fat: Double?
  static let none = FoodGoals(kcal: nil, protein: nil, carbs: nil, fat: nil)
  var isEmpty: Bool { kcal == nil && protein == nil && carbs == nil && fat == nil }
}

/// The Food ring on one day. `share` fills the ring (0 to 100); `percent` is eaten against the goal,
/// not held at 100, for the number in the middle; `over` is the kcal above the goal when over.
nonisolated struct FoodRing: Equatable, Sendable {
  enum State: String, Sendable { case none, under, at, over }
  var state: State
  var share: Double?
  var percent: Double?
  var over: Double?
  static let none = FoodRing(state: .none, share: nil, percent: nil, over: nil)
}

/// The goal rules, the same as the server's (src/food-goals.ts) and pinned by the same table of cases.
nonisolated enum FoodGoalRules {
  /// Within 5 per cent either side of the goal counts as at goal.
  static let atLow = 0.95
  static let atHigh = 1.05

  /// 4 kcal a gram of protein and carbs, 9 of fat; only when all three are set.
  static func kcal(protein: Double?, carbs: Double?, fat: Double?) -> Double? {
    guard let protein, let carbs, let fat else { return nil }
    return (protein * 4 + carbs * 4 + fat * 9).rounded()
  }

  /// The kcal goal the ring uses: the user's own, or the macros' sum when the user left kcal empty.
  static func kcalGoal(_ goals: FoodGoals) -> Double? {
    goals.kcal ?? kcal(protein: goals.protein, carbs: goals.carbs, fat: goals.fat)
  }

  /// Under 95 per cent the ring fills to the share; 95 to 105 per cent it is full; above that it stays full
  /// and says how far over. No goal: no ring. Nothing eaten yet against a goal: an empty ring at 0.
  static func ring(eaten: Double?, goal: Double?) -> FoodRing {
    guard let goal, goal > 0 else { return .none }
    let ate = (eaten ?? 0).rounded()
    let target = goal.rounded()
    let part = ate / target
    let percent = (part * 100).rounded()
    if part < atLow { return FoodRing(state: .under, share: percent, percent: percent, over: nil) }
    if part <= atHigh { return FoodRing(state: .at, share: 100, percent: percent, over: nil) }
    return FoodRing(state: .over, share: 100, percent: percent, over: ate - target)
  }

  /// What is left of a goal, from the rounded figures, so eaten plus left adds up on screen. Negative when over.
  static func left(eaten: Double?, goal: Double?) -> Double? {
    guard let goal else { return nil }
    return goal.rounded() - (eaten ?? 0).rounded()
  }

  /// "760 left", "over by 120", or nil without a goal. Unit added by the caller.
  static func leftWords(eaten: Double?, goal: Double?, unit: String) -> String? {
    guard let left = left(eaten: eaten, goal: goal) else { return nil }
    return left >= 0 ? "\(whole(left))\(unit) left" : "over by \(whole(-left))\(unit)"
  }

  static func whole(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_GB")))
  }
}

nonisolated enum HealthFeed {
  /// Fetches the feed once. The token goes in the request header and nowhere else.
  static func fetch(token: String?, address: String = NavFitServer.now,
                    fetch: FeedTransport.Fetch = FeedTransport.live) async throws(FeedProblem) -> (HealthNow, Data) {
    guard let token, !token.isEmpty else { throw .noToken }
    guard let url = URL(string: address), url.scheme == "https", url.host != nil else { throw .badAddress }

    let request = NavFitServer.request(url, token: token, timeout: 20)
    let data: Data
    let response: URLResponse
    (data, response) = try await NavFitServer.load(request, fetch: fetch)
    guard let http = response as? HTTPURLResponse else { throw .network }
    let now = try interpret(data, status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    return (now, data)
  }

  /// Turns one HTTP answer into scores or a problem. Kept apart from the network so it can be tested.
  static func interpret(_ data: Data, status: Int, contentType: String?) throws(FeedProblem) -> HealthNow {
    if status == 401 { throw .tokenRefused }
    guard (contentType ?? "").lowercased().contains("json") else {
      if status == 404 { throw .server(status: 404, message: nil) }
      throw .signInPage
    }
    let decoded = try? JSONDecoder().decode(HealthNow.self, from: data)
    guard (200..<300).contains(status) else { throw .server(status: status, message: decoded?.error) }
    guard let decoded else { throw .unreadable }
    guard decoded.ok else { throw .server(status: status, message: decoded.error) }
    return decoded
  }
}

/// Keeps the last good answer, so the widget still shows scores when the server cannot be reached.
nonisolated struct HealthCache {
  let defaults: UserDefaults
  private static let dataKey = "healthNow.lastGood"
  private static let atKey = "healthNow.lastGoodAt"

  func save(_ data: Data, at date: Date = Date()) {
    defaults.set(data, forKey: Self.dataKey)
    defaults.set(date, forKey: Self.atKey)
  }

  func load() -> (now: HealthNow, fetchedAt: Date)? {
    guard let data = defaults.data(forKey: Self.dataKey), let at = defaults.object(forKey: Self.atKey) as? Date,
          let now = try? JSONDecoder().decode(HealthNow.self, from: data), now.ok else { return nil }
    return (now, at)
  }

  /// The last good answer only when it was fetched today: an answer from an earlier day says "Today"
  /// about that day, so it is never shown as today's.
  func loadToday(now: Date = Date(), calendar: Calendar = .current) -> HealthNow? {
    guard let cached = load(), calendar.isDate(cached.fetchedAt, inSameDayAs: now) else { return nil }
    return cached.now
  }
}

/// One written summary of the day from the server's summary worker: h the title, x the lines, a when it was
/// written (ISO), k "w" when it was written after a workout. Built from the day's numbers only.
nonisolated struct DayWords: Codable, Equatable, Sendable, Identifiable {
  var h: String
  var x: String
  var a: String
  var k: String? = nil
  var id: String { a }

  /// "Written 07:01", or "Written 13:20, after a workout", in the phone's own time.
  var writtenLine: String {
    let time = Self.date(a).map { $0.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "en_GB"))) }
    return "Written" + (time.map { " " + $0 } ?? "") + (k == "w" ? ", after a workout" : "")
  }

  static func date(_ text: String) -> Date? {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
  }
}
