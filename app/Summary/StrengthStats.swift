import Foundation

// Plain Swift: what a finished session adds up to (records, totals), each exercise's progress over
// time, the Apple Health workout that overlaps a session, and the one History list.

nonisolated enum StrengthStats {
  // MARK: Totals

  struct Totals: Equatable, Sendable {
    /// Seconds spent in sets.
    var activeSeconds: Int
    var totalSeconds: Int
    var reps: Int
    /// Kilograms lifted: weight times reps over the done sets.
    var kg: Double
    var doneSets: Int
  }

  static func totals(_ s: Session) -> Totals {
    var active = 0, reps = 0, sets = 0
    var kg = 0.0
    for set in s.items.flatMap(\.sets) where set.done {
      sets += 1
      if let a = set.startedAt, let b = set.endedAt { active += max(0, Int(b.timeIntervalSince(a).rounded())) }
      reps += set.reps ?? 0
      kg += (set.kg ?? 0) * Double(set.reps ?? 0)
    }
    let total = s.endedAt.map { max(0, Int($0.timeIntervalSince(s.startedAt).rounded())) } ?? 0
    return Totals(activeSeconds: active, totalSeconds: total, reps: reps, kg: kg, doneSets: sets)
  }

  /// Estimated one-rep max (Epley). Only sets of 1 to 12 reps give a fair estimate.
  static func oneRepMax(kg: Double, reps: Int) -> Double? {
    guard kg > 0, (1...12).contains(reps) else { return nil }
    return reps == 1 ? kg : kg * (1 + Double(reps) / 30)
  }

  // MARK: Personal records

  enum RecordKind: String, Sendable { case heaviest, repsAtWeight, oneRepMax, mostReps, longest }

  struct Record: Equatable, Sendable, Identifiable {
    var exerciseId: String
    var exerciseName: String
    var kind: RecordKind
    var value: Double
    var previous: Double
    /// The weight, for "most reps at a weight".
    var atKg: Double?
    var id: String { exerciseId + kind.rawValue }

    var title: String {
      switch kind {
      case .heaviest: "Heaviest lift"
      case .repsAtWeight: "Most reps at \(StrengthText.kg(atKg ?? 0)) kg"
      case .oneRepMax: "Best one-rep max (estimated)"
      case .mostReps: "Most reps"
      case .longest: "Longest set"
      }
    }

    var valueText: String {
      switch kind {
      case .heaviest, .oneRepMax: StrengthText.kg(value) + " kg"
      case .repsAtWeight, .mostReps: "\(Int(value)) reps"
      case .longest: StrengthText.clock(Int(value))
      }
    }

    var gainText: String {
      switch kind {
      case .heaviest, .oneRepMax: "up " + StrengthText.kg(value - previous) + " kg"
      case .repsAtWeight, .mostReps: "up \(Int(value - previous))"
      case .longest: "up \(Int(value - previous)) s"
      }
    }
  }

  /// The best values of one exercise across a set of done sets.
  struct Bests: Equatable, Sendable {
    var heaviest: Double?
    var oneRepMax: Double?
    var mostReps: Int?
    var longest: Int?
    var repsAtKg: [Double: Int] = [:]

    init(_ sets: [SessionSet]) {
      for s in sets where s.done {
        if let kg = s.kg, kg > 0 {
          heaviest = max(heaviest ?? 0, kg)
          if let r = s.reps, r > 0 {
            repsAtKg[kg] = max(repsAtKg[kg] ?? 0, r)
            if let e = StrengthStats.oneRepMax(kg: kg, reps: r) { oneRepMax = max(oneRepMax ?? 0, e) }
          }
        }
        if let r = s.reps, r > 0 { mostReps = max(mostReps ?? 0, r) }
        if let sec = s.seconds, sec > 0 { longest = max(longest ?? 0, sec) }
      }
    }
  }

  /// Records set in this session, each against the user's best before it. An exercise never done before
  /// sets no record (there is nothing to beat).
  static func records(_ session: Session, history: [Session]) -> [Record] {
    let earlier = history.filter { !$0.isDeleted && $0.id != session.id && $0.endedAt != nil && $0.startedAt < session.startedAt }
    var out: [Record] = []
    var seen = Set<String>()
    for item in session.items where !seen.contains(item.exerciseId) {
      seen.insert(item.exerciseId)
      let now = Bests(session.items.filter { $0.exerciseId == item.exerciseId }.flatMap(\.sets))
      let beforeSets = earlier.flatMap { $0.items.filter { $0.exerciseId == item.exerciseId }.flatMap(\.sets) }.filter(\.done)
      guard !beforeSets.isEmpty else { continue }
      let before = Bests(beforeSets)
      func add(_ kind: RecordKind, _ new: Double?, _ old: Double?, at kg: Double? = nil) {
        guard let new, let old, new > old + 0.0001 else { return }
        out.append(Record(exerciseId: item.exerciseId, exerciseName: item.exerciseName, kind: kind, value: new, previous: old, atKg: kg))
      }
      add(.heaviest, now.heaviest, before.heaviest)
      add(.oneRepMax, now.oneRepMax.map { ($0 * 10).rounded() / 10 }, before.oneRepMax.map { ($0 * 10).rounded() / 10 })
      // Most reps at a weight: the heaviest weight where the user beat the user's reps.
      if let best = now.repsAtKg.keys.sorted(by: >).first(where: { kg in
        guard let old = before.repsAtKg[kg] else { return false }
        return now.repsAtKg[kg]! > old
      }) {
        add(.repsAtWeight, Double(now.repsAtKg[best]!), Double(before.repsAtKg[best]!), at: best)
      }
      if now.heaviest == nil && before.heaviest == nil { add(.mostReps, now.mostReps.map(Double.init), before.mostReps.map(Double.init)) }
      add(.longest, now.longest.map(Double.init), before.longest.map(Double.init))
    }
    return out
  }

  // MARK: Progress over time

  struct ProgressPoint: Equatable, Sendable, Identifiable {
    var sessionId: String
    var date: Date
    /// The best set: estimated one-rep max for weight and reps, else most reps, else longest seconds.
    var best: Double
    var bestText: String
    /// Weight times reps over the done sets.
    var volume: Double
    var id: String { sessionId }
  }

  static func progress(_ exerciseId: String, sessions: [Session]) -> [ProgressPoint] {
    sessions.filter { !$0.isDeleted && $0.endedAt != nil }.sorted { $0.startedAt < $1.startedAt }.compactMap { s in
      let sets = s.items.filter { $0.exerciseId == exerciseId }.flatMap(\.sets).filter(\.done)
      guard !sets.isEmpty else { return nil }
      let b = Bests(sets)
      let volume = sets.reduce(0) { $0 + ($1.kg ?? 0) * Double($1.reps ?? 0) }
      if let e = b.oneRepMax {
        let top = sets.filter { $0.kg != nil && $0.reps != nil }.max { (oneRepMax(kg: $0.kg!, reps: $0.reps!) ?? 0) < (oneRepMax(kg: $1.kg!, reps: $1.reps!) ?? 0) }
        let text = top.map { "\(StrengthText.kg($0.kg!)) kg x \($0.reps!)" } ?? ""
        return ProgressPoint(sessionId: s.id, date: s.startedAt, best: (e * 10).rounded() / 10, bestText: text, volume: volume)
      }
      if let r = b.mostReps { return ProgressPoint(sessionId: s.id, date: s.startedAt, best: Double(r), bestText: "\(r) reps", volume: volume) }
      if let sec = b.longest { return ProgressPoint(sessionId: s.id, date: s.startedAt, best: Double(sec), bestText: StrengthText.clock(sec), volume: volume) }
      return nil
    }
  }

  // MARK: Apple Health pairing

  /// The Apple Health workout that overlaps a finished session: the one with the most overlap, when the
  /// overlap covers at least half of the shorter of the two. Workouts already paired with another
  /// session are skipped.
  static func match(_ session: Session, among workouts: [WorkoutItem], taken: Set<String> = []) -> WorkoutItem? {
    guard let end = session.endedAt else { return nil }
    let start = session.startedAt
    var best: (WorkoutItem, TimeInterval)?
    for w in workouts where !taken.contains(w.id) {
      let overlap = min(end, w.end).timeIntervalSince(max(start, w.start))
      guard overlap > 0 else { continue }
      let shorter = min(end.timeIntervalSince(start), w.end.timeIntervalSince(w.start))
      guard shorter > 0, overlap >= shorter * 0.5 else { continue }
      if best == nil || overlap > best!.1 { best = (w, overlap) }
    }
    return best?.0
  }

  // MARK: History

  enum HistoryRow: Identifiable, Equatable, Sendable {
    /// A NavFit session, with the Apple Health workout paired with it, if any.
    case session(Session, health: WorkoutItem?)
    /// An Apple Health workout with no NavFit session, and the user's description of it while one is open.
    case health(WorkoutItem, described: WorkoutDescription?)
    /// A past workout the user described without an Apple Health workout (or one this phone does not list),
    /// not saved yet: it counts for nothing until the user saves it.
    case described(WorkoutDescription)

    var id: String {
      switch self {
      case .session(let s, _): "s-" + s.id
      case .health(let w, _): "h-" + w.id
      case .described(let d): "d-" + d.id
      }
    }

    var date: Date {
      switch self {
      case .session(let s, _): s.startedAt
      case .health(let w, _): w.start
      case .described(let d): d.startedAt
      }
    }
  }

  /// NavFit sessions and Apple Health workouts in one list, newest first. A Health workout paired with
  /// a session shows once, inside the session's row. A description open on a Health workout shows in
  /// that workout's row; one without a listed Health workout has its own row. A description whose
  /// workout already has a session (saved on the other phone) is not shown.
  static func history(sessions: [Session], workouts: [WorkoutItem], descriptions: [WorkoutDescription] = []) -> [HistoryRow] {
    let finished = sessions.filter { !$0.isDeleted && $0.endedAt != nil }
    let paired = Set(finished.compactMap(\.healthWorkoutId))
    let saved = Set(sessions.compactMap(\.describedFrom))
    let open = descriptions.filter { !$0.isDeleted && !saved.contains($0.id) && !($0.healthWorkoutId.map(paired.contains) ?? false) }
    let listed = Set(workouts.map(\.id))
    var rows: [HistoryRow] = finished.map { s in .session(s, health: s.healthWorkoutId.flatMap { id in workouts.first { $0.id == id } }) }
    rows += workouts.filter { !paired.contains($0.id) }.map { w in .health(w, described: open.last { $0.healthWorkoutId == w.id }) }
    rows += open.filter { d in !(d.healthWorkoutId.map(listed.contains) ?? false) }.map { .described($0) }
    return rows.sorted { $0.date > $1.date }
  }
}

// MARK: - Words and numbers

nonisolated enum StrengthText {
  static let gb = Locale(identifier: "en_GB")

  /// "82.5", "81.25" or "80".
  static func kg(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...2)).locale(gb))
  }

  /// "1:05", "12:30" or "1:02:03".
  static func clock(_ seconds: Int) -> String {
    let s = max(0, seconds)
    if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
    return String(format: "%d:%02d", s / 60, s % 60)
  }

  /// "7,720".
  static func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0)).locale(gb)) }

  /// The effort dial's words: a word and a one-line meaning for each step from 1 to 10.
  static func effort(_ value: Int) -> (word: String, meaning: String) {
    switch value {
    case 1: ("Very light", "Barely working; you could keep this up all day.")
    case 2: ("Light", "Easy work; breathing stays calm.")
    case 3: ("Easy", "Comfortable; you could chat the whole way through.")
    case 4: ("Steady", "Working, but every set felt under control.")
    case 5: ("Moderate", "A proper session; a few sets asked for effort.")
    case 6: ("Solid", "Hard in places; talking between sets took a breath.")
    case 7: ("Hard", "Most sets were demanding; rests felt needed.")
    case 8: ("Very hard", "Close to your limit on many sets.")
    case 9: ("Near maximum", "Little left at the end of the sets.")
    default: ("All out", "Nothing left; the hardest you can train.")
    }
  }
}
