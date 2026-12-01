import Foundation

// Plain Swift, shared: the set loop on the wrist as a state machine. Two taps a set: play starts it, the
// tick ends it and opens "Save set" (reps and weight), and rest starts counting at once. Save brings up the
// next set with the rest running; past zero the rest counts up. Every state is worked out from the
// session's stored times plus the one thing only the Watch holds: the values being typed on "Save set".
// The moves return the events to record; the session itself changes only through those events, the same
// way on both devices.

nonisolated struct SetLoop: Equatable, Sendable {
  /// "Save set" open: the set just ticked and the values on screen.
  var draft: Draft?

  nonisolated struct Draft: Equatable, Sendable {
    var setId: String
    var kg: Double?
    var reps: Int?
    var seconds: Int?
    /// The value the Digital Crown changes.
    var focus: Field
  }

  nonisolated enum Field: Equatable, Sendable { case kg, reps, seconds }

  nonisolated enum State: Equatable, Sendable {
    /// No exercises yet (an empty workout): add them on the iPhone.
    case empty
    /// A set waits for play.
    case ready(SetRef)
    /// A set is under way since `since`.
    case running(SetRef, since: Date)
    /// "Save set" is open for this set; the rest behind it is already counting.
    case saving(SetRef, rest: RestState?)
    /// Resting, counting down to the next set.
    case resting(RestState, next: SetRef?)
    /// Rest ran past zero: counting up.
    case overrun(RestState, next: SetRef?)
    /// Every set is done or skipped.
    case complete
    case ended

    var name: String {
      switch self {
      case .empty: "empty"
      case .ready: "ready"
      case .running: "running"
      case .saving: "saving"
      case .resting: "resting"
      case .overrun: "overrun"
      case .complete: "complete"
      case .ended: "ended"
      }
    }
  }

  nonisolated enum Action: Equatable, Sendable {
    case play
    case tick
    /// Minus or plus on one value.
    case step(Field, up: Bool)
    /// The Digital Crown on the value in focus: whole steps.
    case crown(Int)
    case focus(Field)
    case save
    case skipExercise
    case end(effort: Int?)
  }

  /// Steps for minus, plus and each turn of the crown.
  static let kgStep = 2.5
  static let secondsStep = 5

  // MARK: State

  func state(_ s: Session, now: Date) -> State {
    if s.endedAt != nil || s.isDeleted { return .ended }
    if let draft, let ref = s.ref(setId: draft.setId), s.set(ref) != nil { return .saving(ref, rest: s.rest.flatMap { $0.target > 0 ? $0 : nil }) }
    if let r = s.runningSet, let since = s.set(r)?.startedAt { return .running(r, since: since) }
    if let rest = s.rest, rest.target > 0 {
      return rest.isOver(now) ? .overrun(rest, next: s.nextSet) : .resting(rest, next: s.nextSet)
    }
    if let next = s.nextSet { return .ready(next) }
    return s.items.isEmpty ? .empty : .complete
  }

  /// The set the screen is about: the one running, being saved, or next.
  func current(_ s: Session, now: Date) -> SetRef? {
    switch state(s, now: now) {
    case .ready(let r), .running(let r, _), .saving(let r, _): r
    case .resting(_, let next), .overrun(_, let next): next
    default: nil
    }
  }

  // MARK: Moves

  /// Handles one tap, turn or swipe. Returns the events to record, in order (often none: a value changed
  /// on "Save set" stays on the Watch until Save).
  mutating func handle(_ action: Action, session s: Session, now: Date) -> [WatchEvent.Kind] {
    let now = Wire.whole(now)
    let st = state(s, now: now)
    switch action {
    case .play:
      switch st {
      case .ready(let ref):
        return start(ref, in: s)
      case .resting(let rest, let next?), .overrun(let rest, let next?):
        guard let after = s.set(rest.after) else { return start(next, in: s) }
        return [.restTaken(setId: after.id, seconds: rest.taken(now))] + start(next, in: s)
      default:
        return []
      }
    case .tick:
      guard case .running(let ref, _) = st, let set = s.set(ref) else { return [] }
      let timed = set.plannedSeconds != nil || set.seconds != nil
      var seconds = set.seconds
      if timed, seconds == nil, let started = set.startedAt { seconds = max(1, Int(now.timeIntervalSince(started).rounded())) }
      draft = Draft(setId: set.id, kg: set.shownKg, reps: set.shownReps, seconds: seconds,
                    focus: timed ? .seconds : (set.shownKg != nil || set.plannedKg != nil) ? .kg : .reps)
      return [.setDone(setId: set.id)]
    case .step(let field, let up):
      guard draft != nil else { return [] }
      change(field, by: up ? 1 : -1)
      return []
    case .crown(let steps):
      guard let focus = draft?.focus, steps != 0 else { return [] }
      change(focus, by: steps)
      return []
    case .focus(let field):
      draft?.focus = field
      return []
    case .save:
      guard let d = draft else { return [] }
      draft = nil
      guard s.ref(setId: d.setId) != nil else { return [] }
      return [.setSaved(setId: d.setId, kg: d.kg, reps: d.reps, seconds: d.seconds)]
    case .skipExercise:
      let ref: SetRef?
      switch st {
      case .ready(let r), .running(let r, _): ref = r
      case .resting(_, let next), .overrun(_, let next): ref = next
      default: ref = nil
      }
      guard let ref, s.core.items.indices.contains(ref.item) else { return [] }
      return [.exerciseSkipped(itemId: s.core.items[ref.item].id)]
    case .end(let effort):
      if st == .ended { return [] }
      var out: [WatchEvent.Kind] = []
      // Values being typed are kept, not lost.
      if let d = draft, s.ref(setId: d.setId) != nil { out.append(.setSaved(setId: d.setId, kg: d.kg, reps: d.reps, seconds: d.seconds)) }
      draft = nil
      out.append(.ended(effort: effort.map { min(10, max(1, $0)) }))
      return out
    }
  }

  private func start(_ ref: SetRef, in s: Session) -> [WatchEvent.Kind] {
    guard let set = s.set(ref) else { return [] }
    return [.setStarted(setId: set.id)]
  }

  private mutating func change(_ field: Field, by steps: Int) {
    guard var d = draft else { return }
    switch field {
    case .kg: d.kg = Wire.kg(max(0, (d.kg ?? 0) + Double(steps) * Self.kgStep))
    case .reps: d.reps = max(0, (d.reps ?? 0) + steps)
    case .seconds: d.seconds = max(0, (d.seconds ?? 0) + steps * Self.secondsStep)
    }
    draft = d
  }

  /// The moment rest reaches zero, for the tap on the wrist: true when `before` was resting and `after`
  /// has run over.
  static func restRanOut(before: State, after: State) -> Bool {
    if case .resting = before, case .overrun = after { return true }
    return false
  }
}

// MARK: - Words for the small screen

nonisolated extension Session {
  /// "Set 2 of 4" or "Warm-up", for the set loop's header.
  func setLabel(_ ref: SetRef) -> String {
    guard let set = set(ref) else { return "" }
    if set.isWarmup { return "Warm-up" }
    let work = core.items[ref.item].sets.filter { !$0.isWarmup }
    let number = core.items[ref.item].sets.prefix(ref.set + 1).filter { !$0.isWarmup }.count
    return "Set \(number) of \(work.count)"
  }

  /// "60 kg x 8", "x 12" or "0:45": what the set asks for.
  func targetText(_ ref: SetRef) -> String {
    guard let set = set(ref) else { return "" }
    if let seconds = set.shownSeconds { return StrengthText.clock(seconds) }
    let reps = set.shownReps.map { "x \($0)" } ?? "x –"
    if let kg = set.shownKg { return "\(StrengthText.kg(kg)) kg \(reps)" }
    return reps
  }
}
