import Foundation

// NavFit's food log (/health/food on the server). The server keeps the meals and works out each
// item; the phone shows them, adds a meal in words or as a photo, and corrects or deletes one.
// Figures only: nothing here advises what or how much to eat.

nonisolated struct FoodItem: Codable, Equatable, Sendable, Identifiable, Hashable {
  var name: String
  var grams: Double
  var kcal: Double
  var protein: Double
  var carbs: Double
  var fat: Double
  var id: String { name + "|" + String(grams) }
}

nonisolated struct FoodTotals: Codable, Equatable, Sendable {
  var kcal: Double
  var protein: Double
  var carbs: Double
  var fat: Double
  static let zero = FoodTotals(kcal: 0, protein: 0, carbs: 0, fat: 0)
}

nonisolated struct FoodEntry: Codable, Equatable, Sendable, Identifiable {
  var id: String
  var day: String
  var time: String
  var meal: String
  var text: String
  var photo: String?
  /// "working", "ready" or "failed".
  var state: String
  var items: [FoodItem]
  var totals: FoodTotals
  var confidence: String?
  var note: String?
  var reason: String?
  var source: String?
  var createdAt: String?

  var working: Bool { state == "working" }
  var ready: Bool { state == "ready" }
}

/// The goals as kept on the server. proteinGoal keeps its old name for the older app; kcalOffset is from
/// before goals and is only passed back unchanged. An older server leaves kcal, carbs and fat out.
nonisolated struct FoodSettings: Codable, Equatable, Sendable {
  var proteinGoal: Double?
  var kcalOffset: Double
  var kcalGoal: Double? = nil
  var carbsGoal: Double? = nil
  var fatGoal: Double? = nil

  var goals: FoodGoals { FoodGoals(kcal: kcalGoal, protein: proteinGoal, carbs: carbsGoal, fat: fatGoal) }
}

/// One day of the food log, as the server answers it.
nonisolated struct FoodDay: Codable, Equatable, Sendable {
  /// One of the 14 days: what was eaten, and the goals in force that day (goal is the kcal goal the ring
  /// uses; pg, cg and fg the macro goals). An older server leaves carbs, fat and the goals out.
  struct History: Codable, Equatable, Sendable, Identifiable {
    var d: String
    var eaten: Double?
    var burned: Double?
    var protein: Double?
    var carbs: Double? = nil
    var fat: Double? = nil
    var goal: Double? = nil
    var pg: Double? = nil
    var cg: Double? = nil
    var fg: Double? = nil
    var id: String { d }

    /// The ring on this day: eaten against the goal of that day. Nil on a past day with nothing logged.
    var ring: FoodRing { eaten == nil ? .none : FoodGoalRules.ring(eaten: eaten, goal: goal) }

    func value(_ metric: FoodMetric) -> Double? {
      switch metric {
      case .kcal: eaten
      case .protein: protein
      case .carbs: carbs
      case .fat: fat
      }
    }

    func goal(_ metric: FoodMetric) -> Double? {
      switch metric {
      case .kcal: goal
      case .protein: pg
      case .carbs: cg
      case .fat: fg
      }
    }
  }
  var ok: Bool
  var error: String?
  var day: String?
  var today: String?
  var entries: [FoodEntry]?
  var totals: FoodTotals?
  var burned: Double?
  var burnedPartial: Bool?
  var activeKcal: Double?
  var restingKcal: Double?
  /// The day's kcal goal (an older server sent burned plus the offset here).
  var target: Double?
  var settings: FoodSettings?
  var history: [History]?
  /// The goals in force on this day, and the kcal goal the ring uses. Missing from an older server.
  var goals: FoodGoals? = nil
  var kcalGoal: Double? = nil

  /// The ring on this day, from the worked-out meals against this day's kcal goal. No goal from the server: no ring.
  var ring: FoodRing { FoodGoalRules.ring(eaten: FoodRules.eaten(entries ?? []), goal: kcalGoal) }
}

/// What the food chart and the macro bars show: kcal, or one macro in grams.
nonisolated enum FoodMetric: String, CaseIterable, Sendable, Identifiable {
  case kcal, protein, carbs, fat
  var id: String { rawValue }
  var title: String {
    switch self {
    case .kcal: "kcal"
    case .protein: "Protein"
    case .carbs: "Carbs"
    case .fat: "Fat"
    }
  }
  var unit: String { self == .kcal ? "kcal" : "g" }
}

/// The goals screen's typed fields, before they are saved: each one empty or a number.
nonisolated struct GoalDraft: Equatable, Sendable {
  var kcal = ""
  var protein = ""
  var carbs = ""
  var fat = ""

  /// The fat figure offered with "Use these as a start"; the user can change it before saving.
  static let startFat = 70.0
  static let start = GoalDraft(kcal: "", protein: "160", carbs: "260", fat: "70")

  init(kcal: String = "", protein: String = "", carbs: String = "", fat: String = "") {
    self.kcal = kcal; self.protein = protein; self.carbs = carbs; self.fat = fat
  }

  init(_ goals: FoodGoals) {
    func text(_ value: Double?) -> String { value.map { FoodGoalRules.whole($0) }.map { $0.replacingOccurrences(of: ",", with: "") } ?? "" }
    self.init(kcal: text(goals.kcal), protein: text(goals.protein), carbs: text(goals.carbs), fat: text(goals.fat))
  }

  /// A typed figure as a number: empty is none, and 0 is none too. Commas and spaces are ignored.
  static func number(_ text: String) -> Double? {
    let clean = text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "")
    guard !clean.isEmpty, let value = Double(clean), value.isFinite, value > 0 else { return nil }
    return value
  }

  /// A field that is not empty and not a number above 0 is a mistake to show.
  static func isBad(_ text: String, max: Double) -> Bool {
    let clean = text.trimmingCharacters(in: .whitespaces)
    guard !clean.isEmpty else { return false }
    guard let value = number(clean) else { return true }
    return value > max
  }

  var goals: FoodGoals { FoodGoals(kcal: Self.number(kcal), protein: Self.number(protein), carbs: Self.number(carbs), fat: Self.number(fat)) }
  var hasMistake: Bool { Self.isBad(kcal, max: 10_000) || Self.isBad(protein, max: 1000) || Self.isBad(carbs, max: 2000) || Self.isBad(fat, max: 1000) }
  /// What the macros add up to, when all three are typed.
  var macroKcal: Double? { FoodGoalRules.kcal(protein: goals.protein, carbs: goals.carbs, fat: goals.fat) }
  /// The kcal goal that will be used: the user's own, or the macros' sum when kcal is empty.
  var kcalGoal: Double? { FoodGoalRules.kcalGoal(goals) }

  /// One quiet line under the fields. With macros and no kcal: the kcal they add up to. With both and a
  /// gap: the difference, leaving both numbers as typed. Otherwise nil.
  var note: String? {
    let goals = goals
    if goals.kcal == nil, let sum = macroKcal { return "Your macros add up to \(FoodGoalRules.whole(sum)) kcal. That is your kcal goal." }
    if goals.kcal == nil, goals.protein != nil || goals.carbs != nil || goals.fat != nil {
      return "Set all three macros, or a kcal goal, for the Food ring."
    }
    if let kcal = goals.kcal, let sum = macroKcal, abs(kcal - sum) >= 1 {
      let gap = (kcal - sum).rounded()
      return "Your macros add up to \(FoodGoalRules.whole(sum)) kcal, \(FoodGoalRules.whole(abs(gap))) \(gap > 0 ? "less" : "more") than your kcal goal."
    }
    return nil
  }
}

// MARK: - Rules for drawing

nonisolated enum FoodRules {
  static let mealOrder = ["breakfast", "lunch", "dinner", "snack"]

  static func mealTitle(_ meal: String) -> String {
    switch meal {
    case "breakfast": "Breakfast"
    case "lunch": "Lunch"
    case "dinner": "Dinner"
    default: "Snack"
    }
  }

  /// The meals of a day, breakfast first, each with its entries in time order. Empty meals are left out.
  static func grouped(_ entries: [FoodEntry]) -> [(meal: String, entries: [FoodEntry])] {
    mealOrder.compactMap { meal in
      let these = entries.filter { ($0.meal == meal) || (meal == "snack" && !mealOrder.contains($0.meal)) }.sorted { $0.time < $1.time }
      return these.isEmpty ? nil : (meal, these)
    }
  }

  /// What was eaten: the worked-out meals only, or nil when none is.
  static func eaten(_ entries: [FoodEntry]) -> Double? {
    let ready = entries.filter(\.ready)
    return ready.isEmpty ? nil : ready.reduce(0) { $0 + $1.totals.kcal }
  }

  /// "1,840 of 2,450 kcal, 760 left", "3,100 of 2,450 kcal, over by 500", or "1,840 kcal" without a goal.
  static func goalLine(eaten: Double?, goal: Double?) -> String {
    let ate = whole(eaten ?? 0)
    guard let goal else { return "\(ate) kcal" }
    return "\(ate) of \(whole(goal)) kcal, " + (FoodGoalRules.leftWords(eaten: eaten, goal: goal, unit: "") ?? "")
  }

  /// "Burned today: 2,950 kcal so far", as one quiet line of information.
  static func burnedLine(_ burned: Double?, partial: Bool, today: Bool) -> String? {
    guard let burned else { return nil }
    return "Burned \(today ? "today" : "this day"): \(whole(burned)) kcal" + (partial && today ? " so far" : "")
  }

  /// "2,450 kcal · P 160 · C 260 · F 70 g", or "None set", for the Settings row.
  static func goalsSummary(_ goals: FoodGoals) -> String {
    guard !goals.isEmpty else { return "None set" }
    let kcal = FoodGoalRules.kcalGoal(goals).map { "\(whole($0)) kcal" }
    let macros = [goals.protein.map { "P \(whole($0))" }, goals.carbs.map { "C \(whole($0))" }, goals.fat.map { "F \(whole($0))" }].compactMap { $0 }
    return ([kcal] + [macros.isEmpty ? nil : macros.joined(separator: " · ") + " g"]).compactMap { $0 }.joined(separator: " · ")
  }

  /// "P 30 · C 80 · F 20 g": a meal's or an item's macros, short.
  static func macros(protein: Double, carbs: Double, fat: Double) -> String {
    "P \(whole(protein)) · C \(whole(carbs)) · F \(whole(fat)) g"
  }

  /// The items after a correction: the grams change and the figures scale with them; a zero-gram item is dropped.
  static func corrected(_ items: [FoodItem], grams: [String: Double]) -> [FoodItem] {
    items.compactMap { item in
      guard let new = grams[item.id] else { return item }
      guard new > 0 else { return nil }
      guard item.grams > 0 else { return FoodItem(name: item.name, grams: new, kcal: item.kcal, protein: item.protein, carbs: item.carbs, fat: item.fat) }
      let f = new / item.grams
      func r(_ v: Double) -> Double { (v * f * 10).rounded() / 10 }
      return FoodItem(name: item.name, grams: new.rounded(), kcal: (item.kcal * f).rounded(), protein: r(item.protein), carbs: r(item.carbs), fat: r(item.fat))
    }
  }

  /// Keep asking while a meal is worked out, for at most five minutes after it was added.
  static func shouldPoll(_ entries: [FoodEntry], now: Date) -> Bool {
    entries.contains { entry in
      guard entry.working else { return false }
      guard let created = entry.createdAt.flatMap(parseTime) else { return true }
      return now.timeIntervalSince(created) < 5 * 60 + 15
    }
  }

  static func parseTime(_ iso: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
  }

  static func whole(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_GB")))
  }
}

// MARK: - Talking to the server

nonisolated enum FoodFeed {
  static func get(token: String?, day: String?, address: String = NavFitServer.food,
                  fetch: FeedTransport.Fetch = FeedTransport.live) async throws(FeedProblem) -> FoodDay {
    var parts = URLComponents(string: address)
    if let day { parts?.queryItems = [URLQueryItem(name: "day", value: day)] }
    let data = try await send(token: token, url: parts?.url, method: "GET", body: nil, fetch: fetch)
    return try interpret(data.0, status: data.1, contentType: data.2)
  }

  /// One change: add, edit, delete or settings. The answer's own fields are not needed; a fresh day is fetched after.
  static func post(token: String?, body: [String: Any], address: String = NavFitServer.food,
                   fetch: FeedTransport.Fetch = FeedTransport.live) async throws(FeedProblem) {
    guard let json = try? JSONSerialization.data(withJSONObject: body) else { throw .unreadable }
    let (data, status, type) = try await send(token: token, url: URL(string: address), method: "POST", body: json, fetch: fetch)
    _ = try interpretChange(data, status: status, contentType: type)
  }

  private static func send(token: String?, url: URL?, method: String, body: Data?,
                           fetch: FeedTransport.Fetch) async throws(FeedProblem) -> (Data, Int, String?) {
    guard let token, !token.isEmpty else { throw .noToken }
    guard let url, url.scheme == "https", url.host != nil else { throw .badAddress }
    let request = NavFitServer.request(url, token: token, method: method, body: body, timeout: body == nil ? 20 : 60)
    let data: Data
    let response: URLResponse
    // Only a read is tried again: a meal sent twice would be logged twice.
    (data, response) = try await NavFitServer.load(request, retry: method == "GET", fetch: fetch)
    guard let http = response as? HTTPURLResponse else { throw .network }
    return (data, http.statusCode, http.value(forHTTPHeaderField: "Content-Type"))
  }

  static func interpret(_ data: Data, status: Int, contentType: String?) throws(FeedProblem) -> FoodDay {
    if status == 401 { throw .tokenRefused }
    guard (contentType ?? "").lowercased().contains("json") else {
      if status == 404 { throw .server(status: 404, message: nil) }
      throw .signInPage
    }
    let decoded = try? JSONDecoder().decode(FoodDay.self, from: data)
    guard (200..<300).contains(status) else { throw .server(status: status, message: decoded?.error) }
    guard let decoded, decoded.ok, decoded.entries != nil else { throw .unreadable }
    return decoded
  }

  struct Change: Decodable { var ok: Bool; var error: String? }

  static func interpretChange(_ data: Data, status: Int, contentType: String?) throws(FeedProblem) -> Change {
    if status == 401 { throw .tokenRefused }
    guard (contentType ?? "").lowercased().contains("json") else { throw status == 404 ? .server(status: 404, message: nil) : .signInPage }
    let decoded = try? JSONDecoder().decode(Change.self, from: data)
    guard (200..<300).contains(status), let decoded, decoded.ok else { throw .server(status: status, message: decoded?.error) }
    return decoded
  }

  /// "2026-11-29T13:05:00+01:00": the moment with the phone's own offset, so the server files it on the right day.
  static func localISO(_ date: Date, timeZone: TimeZone = .current) -> String {
    let f = ISO8601DateFormatter()
    f.timeZone = timeZone
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: date)
  }

  static func itemJSON(_ items: [FoodItem]) -> [[String: Any]] {
    items.map { ["name": $0.name, "grams": $0.grams, "kcal": $0.kcal, "protein": $0.protein, "carbs": $0.carbs, "fat": $0.fat] }
  }
}
