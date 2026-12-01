import Foundation

// Plain Swift: the morning tap. "Compared with a usual morning, how do you feel?" from 1 (much worse)
// to 5 (much better), with tags about the night before and, for Alcohol, the drinks if the user counts them.
// Kept on the phone and sent inside the normal Apple Health upload, so a rating made on one phone
// reaches the other through the server. It is recorded to tune the recovery formula to the user later, so it
// notes when the user rated and whether the recovery score was already on screen (it always is: the scores
// never wait for a rating). Nothing here judges.

nonisolated struct FeelEntry: Codable, Equatable, Sendable {
  /// 1 (much worse than a usual morning) to 5 (much better); 3 is a usual morning.
  var feel: Int
  /// Keys from `Feel.tags`, about the night before.
  var tags: [String]
  /// Drinks, 0 to 10, when the user counted them. Only kept while Alcohol is on.
  var drinks: Int? = nil
  /// When the user gave this rating, with the phone's offset ("2026-11-29T07:40:00+01:00").
  var at: String? = nil
  /// True when the recovery score was already on screen as the user rated.
  var afterScore: Bool? = nil
}

nonisolated enum Feel {
  /// The question, and the words under it: the steps are against a usual morning.
  static let question = "How do you feel this morning?"
  /// The question on the slim line under the rings.
  static let shortQuestion = "How do you feel?"
  static let against = "Against a usual morning"
  static let steps = 1...5
  /// The words under the steps: the ends and the middle.
  static func label(_ step: Int) -> String? {
    switch step {
    case 1: "Much worse"
    case 3: "Usual"
    case 5: "Much better"
    default: nil
    }
  }
  static let tagsHeading = "Last night:"
  static let tags: [(key: String, word: String)] = [("alcohol", "Alcohol"), ("lateMeal", "Late meal"), ("ill", "Ill"), ("travel", "Travel")]
  static let drinks = 0...10

  static func word(_ tag: String) -> String { tags.first { $0.key == tag }?.word ?? tag }

  /// "4 · Alcohol (2), Travel", or "4".
  static func line(_ entry: FeelEntry) -> String {
    let words = tags.filter { entry.tags.contains($0.key) }.map { tag in
      tag.key == "alcohol" && entry.drinks != nil ? "\(tag.word) (\(entry.drinks!))" : tag.word
    }
    return words.isEmpty ? String(entry.feel) : "\(entry.feel) · \(words.joined(separator: ", "))"
  }

  /// This phone's rating first; the feed's (made on the other phone) when this phone has none.
  static func shown(own: FeelEntry?, feed: HealthDays.Day?) -> FeelEntry? {
    if let own { return own }
    guard let feel = feed?.f, steps.contains(feel) else { return nil }
    return clean(FeelEntry(feel: feel, tags: feed?.tg ?? [], drinks: feed?.dr, at: feed?.fa, afterScore: feed?.fs))
  }

  /// A rating with its tags in the fixed order, without unknown or repeated ones, and drinks only with Alcohol.
  static func clean(_ entry: FeelEntry) -> FeelEntry? {
    guard steps.contains(entry.feel) else { return nil }
    var out = entry
    out.tags = tags.map(\.key).filter(entry.tags.contains)
    out.drinks = out.tags.contains("alcohol") ? entry.drinks.map { min(drinks.upperBound, max(drinks.lowerBound, $0)) } : nil
    return out
  }

  /// A new or changed rating. A changed step is stamped with the time and whether the score was on
  /// screen; changing only the tags or drinks keeps the first stamp, since the step was given before.
  static func record(previous: FeelEntry?, feel: Int, tags: [String], drinks: Int?, at now: String, scoreSeen: Bool) -> FeelEntry? {
    let keepStamp = previous?.feel == feel
    return clean(FeelEntry(feel: feel, tags: tags, drinks: drinks,
                           at: keepStamp ? previous?.at ?? now : now,
                           afterScore: keepStamp ? previous?.afterScore ?? scoreSeen : scoreSeen))
  }

  /// The phone's time as ISO 8601 with its own offset.
  static func stamp(_ date: Date, zone: TimeZone = .current) -> String {
    let f = ISO8601DateFormatter()
    f.timeZone = zone
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: date)
  }
}

extension DailySummary {
  /// Lays the ratings onto the days being sent. Days inside `firstDay`...`today` carry their rating; a
  /// rating changed on an older day (in `changed`) is sent too, on a day of its own. Oldest first.
  static func addFeel(_ days: [HealthDay], ratings: [String: FeelEntry], changed: Set<String>, firstDay: String, today: String) -> [HealthDay] {
    var byDay = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0) })
    for (key, entry) in ratings where key <= today && (key >= firstDay || changed.contains(key)) {
      guard let entry = Feel.clean(entry) else { continue }
      var row = byDay[key] ?? HealthDay(day: key)
      row.feel = entry.feel
      row.tags = entry.tags
      row.drinks = entry.drinks
      row.feelAt = entry.at
      row.feelAfterScore = entry.afterScore
      byDay[key] = row
    }
    return byDay.keys.sorted().map { byDay[$0]! }
  }
}
