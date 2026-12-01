import Foundation
import Observation

/// The morning tap: the ratings made on this phone, kept in the app's settings and sent inside the
/// normal Apple Health upload. Days changed since the last upload are remembered, so a change to an
/// older day is sent even when that day is outside the upload's usual week. A day where the user pressed
/// Skip shows its recovery score without a rating.
@Observable
final class FeelStore {
  static let shared = FeelStore()

  private let defaults = UserDefaults.standard
  private(set) var ratings: [String: FeelEntry] = [:]
  private(set) var changed: Set<String> = []
  private(set) var skipped: Set<String> = []

  private init() {
    if let data = defaults.data(forKey: "feelRatings"), let kept = try? JSONDecoder().decode([String: FeelEntry].self, from: data) { ratings = kept }
    changed = Set(defaults.stringArray(forKey: "feelChanged") ?? [])
    skipped = Set(defaults.stringArray(forKey: "feelSkipped") ?? [])
    #if targetEnvironment(simulator)
    // Screenshots: `-NavFitSkipFeel YES` puts today's rating row away, and
    // `-NavFitSeedFeel YES` shows today as rated 4 with Alcohol (2 drinks) and Travel. Neither is kept.
    if SampleMode.on {
      let today = DailySummary.dayKey(Date(), calendar: .current)
      if UserDefaults.standard.bool(forKey: "NavFitSkipFeel") { skipped.insert(today) }
      if UserDefaults.standard.bool(forKey: "NavFitSeedFeel") {
        ratings[today] = FeelEntry(feel: 4, tags: ["alcohol", "travel"], drinks: 2, at: Feel.stamp(Date()), afterScore: false)
      }
    }
    #endif
  }

  /// This phone's rating for `day`, else the one the other phone sent through the server.
  func entry(for day: String, feed: HealthDays.Day?) -> FeelEntry? {
    Feel.shown(own: ratings[day], feed: feed)
  }

  /// True when the small rating row should show for `day`: not rated yet and not put away for the day.
  func asks(_ day: String, feed: HealthDays.Day?) -> Bool { entry(for: day, feed: feed) == nil && !skipped.contains(day) }

  /// Puts the rating row away for the day. The scores never wait for it.
  func skip(_ day: String) {
    skipped.insert(day)
    // Only the last few days matter.
    skipped = skipped.filter { $0 >= HealthDraw.shift(day, by: -14) }
    defaults.set(Array(skipped), forKey: "feelSkipped")
  }

  /// Saves a rating at once and sends it with an upload in the background.
  func rate(_ feel: Int, tags: [String], drinks: Int?, for day: String, today: String, feed: HealthDays.Day?) {
    let previous = entry(for: day, feed: feed)
    // The scores are always on screen, so every rating is given after the score.
    guard let entry = Feel.record(previous: previous, feel: feel, tags: tags, drinks: drinks, at: Feel.stamp(Date()), scoreSeen: true),
          ratings[day] != entry else { return }
    ratings[day] = entry
    changed.insert(day)
    save()
    if SampleMode.on { return }
    Task { await SyncEngine.shared.sync(quiet: true) }
  }

  /// After an upload: forget the changes that went out unchanged since.
  func sent(_ ratings: [String: FeelEntry]) {
    let gone = changed.filter { self.ratings[$0] == ratings[$0] }
    guard !gone.isEmpty else { return }
    changed.subtract(gone)
    save()
  }

  private func save() {
    defaults.set(try? JSONEncoder().encode(ratings), forKey: "feelRatings")
    defaults.set(Array(changed), forKey: "feelChanged")
  }
}
