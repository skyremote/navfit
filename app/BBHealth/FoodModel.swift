import Foundation
import Observation
import os

/// The food log as the phone sees it: one day at a time from the server, kept while the app is open.
/// A meal still being worked out is asked about again every few seconds, for up to five minutes.
@Observable
final class FoodModel {
  static let shared = FoodModel()

  private let log = Logger(subsystem: "navfit", category: "food")
  private(set) var days: [String: FoodDay] = [:]
  private(set) var today: String?
  private(set) var problem: String?
  private(set) var isLoading = false
  private(set) var isSending = false
  private var polling: Set<String> = []

  init() {
    if SampleMode.on {
      let sample = SampleData.food()
      today = sample.today
      if let day = sample.day { days[day] = sample }
      // Screenshots and the UI test: `-NavFitFood empty|over|nogoal` shows that kind of day.
      if let kind = UserDefaults.standard.string(forKey: "NavFitFood"), let day = sample.day {
        days[day] = SampleData.food(kind)
      }
    }
  }

  /// The settings saved on the server, as last seen.
  var settings: FoodSettings? { today.flatMap { days[$0]?.settings } ?? days.values.first?.settings }

  func day(_ key: String?) -> FoodDay? { days[key ?? today ?? ""] }

  /// Fetches one day (today when `key` is nil).
  func load(_ key: String? = nil) async {
    if SampleMode.on { return }
    isLoading = true
    defer { isLoading = false }
    // Its own task, so a screen that rebuilds cannot cancel it; a cancelled fetch changes nothing.
    let token = TokenStore.read()
    let result = await Task.detached { () -> Result<FoodDay, FeedProblem> in
      do throws(FeedProblem) { return .success(try await FoodFeed.get(token: token, day: key)) } catch { return .failure(error) }
    }.value
    var shown = FeedShown<FoodDay>(value: nil, problem: problem)
    shown.take(result)
    problem = shown.problem
    switch result {
    case .success(let answer):
      if let day = answer.day { days[day] = answer }
      if let t = answer.today { today = t }
      if FoodRules.shouldPoll(answer.entries ?? [], now: Date()), let day = answer.day { Task { await poll(day) } }
    case .failure(.cancelled): break
    case .failure: log.error("food log did not answer")
    }
  }

  /// Asks again every four seconds while a meal on that day is being worked out.
  private func poll(_ day: String) async {
    guard !polling.contains(day) else { return }
    polling.insert(day)
    defer { polling.remove(day) }
    while FoodRules.shouldPoll(days[day]?.entries ?? [], now: Date()) {
      try? await Task.sleep(for: .seconds(4))
      guard let answer = try? await FoodFeed.get(token: TokenStore.read(), day: day) else { continue }
      days[day] = answer
    }
  }

  /// Sends a meal in words, a photo, or both. True when the server took it.
  func add(text: String, photo: Data?) async -> Bool {
    var body: [String: Any] = ["op": "add", "text": text.trimmingCharacters(in: .whitespacesAndNewlines), "at": FoodFeed.localISO(Date())]
    if let photo { body["photo"] = photo.base64EncodedString() }
    return await change(body, reload: nil)
  }

  func save(_ entry: FoodEntry, items: [FoodItem]) async -> Bool {
    await change(["op": "edit", "id": entry.id, "items": FoodFeed.itemJSON(items)], reload: entry.day)
  }

  func delete(_ entry: FoodEntry) async -> Bool {
    await change(["op": "delete", "id": entry.id], reload: entry.day)
  }

  /// The goals as last seen from the server, as the user typed them.
  var goals: FoodGoals { settings?.goals ?? .none }

  /// Saves the user's daily goals on the server (they apply from today on), then reads today again. The older
  /// kcal offset is sent back unchanged, so an older app on the other phone keeps working.
  func saveGoals(_ goals: FoodGoals) async -> Bool {
    func value(_ number: Double?) -> Any { number.map { $0 as Any } ?? NSNull() }
    let body: [String: Any] = ["op": "settings", "kcalGoal": value(goals.kcal), "proteinGoal": value(goals.protein),
                               "carbsGoal": value(goals.carbs), "fatGoal": value(goals.fat), "kcalOffset": settings?.kcalOffset ?? 0]
    if SampleMode.on {
      applySample(goals)
      return true
    }
    return await change(body, reload: nil)
  }

  /// Sample mode has no server: the goals change on today's day here, by the same rules, so the screens and the UI test can see them.
  private func applySample(_ goals: FoodGoals) {
    guard let key = today, var day = days[key] else { return }
    var settings = day.settings ?? FoodSettings(proteinGoal: nil, kcalOffset: 0)
    settings.kcalGoal = goals.kcal
    settings.proteinGoal = goals.protein
    settings.carbsGoal = goals.carbs
    settings.fatGoal = goals.fat
    day.settings = settings
    day.goals = goals
    day.kcalGoal = FoodGoalRules.kcalGoal(goals)
    day.target = day.kcalGoal
    if var history = day.history, let last = history.indices.last, history[last].d == key {
      history[last].goal = day.kcalGoal
      history[last].pg = goals.protein
      history[last].cg = goals.carbs
      history[last].fg = goals.fat
      day.history = history
    }
    days[key] = day
  }

  private func change(_ body: [String: Any], reload day: String?) async -> Bool {
    if SampleMode.on { return true }
    isSending = true
    defer { isSending = false }
    do {
      try await FoodFeed.post(token: TokenStore.read(), body: body)
      problem = nil
      await load(day)
      return true
    } catch {
      problem = error.message
      return false
    }
  }
}
