import Foundation

// Plain Swift, no HealthKit: one workout as the Workouts tab lists it, how the app it came from is
// named, and the week's count and minutes in the header.

nonisolated struct WorkoutItem: Codable, Equatable, Sendable, Identifiable {
  var id: String
  /// HKWorkoutActivityType's raw value.
  var activity: UInt
  var start: Date
  var end: Date
  var sourceName: String
  var bundle: String
  var device: String
  var energyKcal: Double?
  var distanceMetres: Double?
  var averageHeartRate: Double?

  var minutes: Double { end.timeIntervalSince(start) / 60 }
  var kind: String { WorkoutNames.kind(activity) }
  var app: String { WorkoutNames.app(sourceName: sourceName, bundle: bundle, device: device) }
}

nonisolated enum WorkoutNames {
  /// The app a workout came from, in plain words. Workouts recorded on the Watch say "Apple Watch",
  /// and any other app keeps the name Health gives it.
  static func app(sourceName: String, bundle: String, device: String) -> String {
    if bundle.hasPrefix("com.apple.health") || device.contains("model:Watch") || sourceName.lowercased().contains("apple watch") { return "Apple Watch" }
    return sourceName.isEmpty ? "Unknown app" : sourceName
  }

  /// The kind of workout, from HKWorkoutActivityType's raw values.
  static func kind(_ raw: UInt) -> String {
    let names: [UInt: String] = [
      1: "American football", 2: "Archery", 3: "Australian football", 4: "Badminton", 5: "Baseball", 6: "Basketball",
      7: "Bowling", 8: "Boxing", 9: "Climbing", 10: "Cricket", 11: "Cross training", 12: "Curling", 13: "Cycling",
      14: "Dance", 16: "Elliptical", 17: "Equestrian sports", 18: "Fencing", 19: "Fishing", 20: "Functional strength training",
      21: "Golf", 22: "Gymnastics", 23: "Handball", 24: "Hiking", 25: "Hockey", 26: "Hunting", 27: "Lacrosse",
      28: "Martial arts", 29: "Mind and body", 31: "Paddle sports", 32: "Play", 33: "Preparation and recovery",
      34: "Racquetball", 35: "Rowing", 36: "Rugby", 37: "Running", 38: "Sailing", 39: "Skating sports", 40: "Snow sports",
      41: "Football", 42: "Softball", 43: "Squash", 44: "Stair climbing", 45: "Surfing", 46: "Swimming",
      47: "Table tennis", 48: "Tennis", 49: "Track and field", 50: "Traditional strength training", 51: "Volleyball",
      52: "Walking", 53: "Water fitness", 54: "Water polo", 55: "Water sports", 56: "Wrestling", 57: "Yoga",
      58: "Barre", 59: "Core training", 60: "Cross-country skiing", 61: "Downhill skiing", 62: "Flexibility",
      63: "High intensity interval training", 64: "Jump rope", 65: "Kickboxing", 66: "Pilates", 67: "Snowboarding",
      68: "Stairs", 69: "Step training", 70: "Wheelchair walk", 71: "Wheelchair run", 72: "Tai chi",
      73: "Mixed cardio", 74: "Hand cycling", 75: "Disc sports", 76: "Fitness gaming", 77: "Cardio dance",
      78: "Social dance", 79: "Pickleball", 80: "Cooldown", 82: "Swim and bike and run", 83: "Transition",
      84: "Underwater diving", 3000: "Workout",
    ]
    return names[raw] ?? "Workout"
  }

  /// The week's count and minutes: Monday to Sunday, the week holding `now`.
  static func week(_ workouts: [WorkoutItem], now: Date, calendar: Calendar) -> (count: Int, minutes: Int) {
    var monday = calendar
    monday.firstWeekday = 2
    guard let week = monday.dateInterval(of: .weekOfYear, for: now) else { return (0, 0) }
    let these = workouts.filter { week.contains($0.start) }
    return (these.count, Int(these.reduce(0) { $0 + $1.minutes }.rounded()))
  }

  /// "1h 05m" or "42 min".
  static func duration(_ minutes: Double) -> String {
    let whole = Int(minutes.rounded())
    return whole >= 60 ? String(format: "%dh %02dm", whole / 60, whole % 60) : "\(whole) min"
  }
}

// MARK: - Where a tap on a widget leads

nonisolated enum AppRoute: Equatable, Sendable {
  case health
  case workouts
  case settings
  case food
  /// An https address (a web link): handed to the system so it opens in the browser.
  case outside(URL)
  /// A picture or PDF opened in NavFit from another app ("Open in" or the share sheet): it leads to
  /// "Log a past workout" with the file attached.
  case file(URL)

  /// navfit://health, navfit://workouts, navfit://food and navfit://settings open those tabs; an https address goes
  /// to the browser; a file goes to "Log a past workout"; anything else opens the Health tab.
  static func from(_ url: URL) -> AppRoute {
    if url.isFileURL { return .file(url) }
    if url.scheme?.lowercased() == "https", url.host != nil { return .outside(url) }
    guard url.scheme?.lowercased() == "navfit" else { return .health }
    switch url.host?.lowercased() {
    case "workouts": return .workouts
    case "settings": return .settings
    case "food": return .food
    default: return .health
    }
  }
}
