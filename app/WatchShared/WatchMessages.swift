import Foundation

// Plain Swift, shared by the iPhone app and the Watch app: what the two say to each other.
//
// The iPhone keeps the session record. The Watch never edits it directly: it records events (set started,
// set done, set saved with its values, rest taken, exercise skipped, ended), each with an id and a number
// in order, and the iPhone applies them once, in order. The iPhone answers with its copy of the session and
// the last event number it applied, so the Watch can drop what is confirmed. Nothing here holds the
// phone's token: the Watch talks only to the iPhone.

/// One thing that happened on the Watch, numbered in order within its session.
nonisolated struct WatchEvent: Codable, Equatable, Sendable, Identifiable {
  var id: String
  var sessionId: String
  /// 1, 2, 3 within the session: the iPhone applies them in this order, each once.
  var seq: Int
  var at: Date
  var kind: Kind

  nonisolated enum Kind: Codable, Equatable, Sendable {
    /// A workout begun on the Watch alone: the whole record as it started (always number 1).
    case started(Session)
    /// The Watch is recording a workout the iPhone started (always number 1).
    case joined
    case setStarted(setId: String)
    /// The tick: the set's time ends and its rest begins. Its values come with `setSaved`.
    case setDone(setId: String)
    /// "Save set": the values as typed on the Watch. A nil value is left as it is.
    case setSaved(setId: String, kg: Double?, reps: Int?, seconds: Int?)
    /// The rest after a set, as taken, when the next set started.
    case restTaken(setId: String, seconds: Int)
    case exerciseSkipped(itemId: String)
    case ended(effort: Int?)
    /// The Watch finished its Apple Health workout. A nil id means none was saved (the Settings switch is off).
    case healthSaved(workoutId: String?, avgHeartRate: Double?, energyKcal: Double?)
  }
}

/// The iPhone's copy of the running workout, sent to the Watch after every change.
nonisolated struct PhoneSnapshot: Codable, Equatable, Sendable {
  /// The session as the iPhone keeps it (finished or discarded ones too, so the Watch can follow).
  var session: Session?
  /// The last Watch event number the iPhone applied to this session.
  var applied: Int
  var sentAt: Date
}

/// Heart rate and energy as they arrive on the Watch.
nonisolated struct LiveStats: Codable, Equatable, Sendable {
  var sessionId: String
  var heartRate: Double?
  var energyKcal: Double?
  var at: Date
  var paused: Bool = false
}

/// What the Watch needs ahead of time to start a workout without the phone in reach.
nonisolated struct WatchPack: Codable, Equatable, Sendable {
  var plans: [Plan]
  /// The user's own exercises (the built-in library ships inside the Watch app).
  var exercises: [Exercise]
  var saveToHealth: Bool
  var sentAt: Date

  static let empty = WatchPack(plans: [], exercises: [], saveToHealth: true, sentAt: .distantPast)
}

/// Everything that travels between the two, as one value.
nonisolated enum LinkMessage: Codable, Equatable, Sendable {
  /// Watch to iPhone: events not yet confirmed, in order.
  case events([WatchEvent])
  /// Watch to iPhone: heart rate and energy.
  case live(LiveStats)
  /// Watch to iPhone: send me the snapshot and the pack again (after a launch or a reconnect).
  case hello
  /// iPhone to Watch.
  case snapshot(PhoneSnapshot)
  case pack(WatchPack)

  func encoded() throws -> Data { try Wire.encoder().encode(self) }
  static func decode(_ data: Data) -> LinkMessage? { try? Wire.decoder().decode(LinkMessage.self, from: data) }

  /// The key a message travels under in a WatchConnectivity dictionary.
  static let key = "navfit"
}

// MARK: - Heart rate zones

nonisolated enum HeartZone {
  /// Without the user's age, NavFit counts zones from a maximum of 185 beats a minute.
  static let defaultMax = 185.0

  /// Zone 1 to 5: under 60 %, 60-70, 70-80, 80-90 and 90 % or more of the maximum. Nil without a reading.
  static func zone(_ bpm: Double?, max: Double = defaultMax) -> Int? {
    guard let bpm, bpm > 0, max > 0 else { return nil }
    let share = bpm / max
    switch share {
    case ..<0.6: return 1
    case ..<0.7: return 2
    case ..<0.8: return 3
    case ..<0.9: return 4
    default: return 5
    }
  }

  static func name(_ zone: Int) -> String {
    switch zone {
    case 1: "Easy"
    case 2: "Steady"
    case 3: "Working"
    case 4: "Hard"
    default: "Maximum"
    }
  }
}

// MARK: - The iPhone's live line

nonisolated enum WatchHint {
  /// Heart rate from the Watch older than this is not shown as live.
  static let freshSeconds: TimeInterval = 15

  /// The Watch's latest reading for this workout, while it is fresh.
  static func fresh(_ live: LiveStats?, sessionId: String, now: Date) -> LiveStats? {
    guard let live, live.sessionId == sessionId, now.timeIntervalSince(live.at) < freshSeconds else { return nil }
    return live
  }

  /// Start workout also opens the Watch app only when a Watch is paired and NavFit is on it. A phone
  /// with no Watch (the Duo) never tries, so it never waits on or prompts for something that cannot happen.
  static func canStartWatch(paired: Bool, installed: Bool) -> Bool { paired && installed }

  /// The one quiet line on the live screen when no heart rate is arriving: only when a Watch is paired
  /// (without one, the phone looks exactly as it did before the Watch app).
  static func line(paired: Bool, live: LiveStats?, sessionId: String, now: Date) -> String? {
    guard paired, fresh(live, sessionId: sessionId, now: now) == nil else { return nil }
    return "Open NavFit on your Watch for live heart rate"
  }
}
