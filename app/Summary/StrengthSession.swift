import Foundation

// Plain Swift: the live workout's rules. Every timer is worked out from the stored times (when a set
// started and ended), never from a running counter, so a lock, a kill or a restart changes nothing.

/// Where a set sits in a session.
nonisolated struct SetRef: Equatable, Hashable, Sendable {
  var item: Int
  var set: Int
}

/// The rest after a done set, worked out from its end time and its planned rest.
nonisolated struct RestState: Equatable, Sendable {
  var after: SetRef
  var started: Date
  var target: Int

  var endsAt: Date { started.addingTimeInterval(TimeInterval(target)) }
  /// Seconds left (counting down), or negative once rest runs over.
  func left(_ now: Date) -> Int { Int((endsAt.timeIntervalSince(now)).rounded(.up)) }
  func isOver(_ now: Date) -> Bool { now >= endsAt }
  func taken(_ now: Date) -> Int { max(0, Int(now.timeIntervalSince(started).rounded())) }
}

/// What the floating bar at the bottom shows.
nonisolated enum LivePhase: Equatable, Sendable {
  /// A set is running.
  case set(SetRef, started: Date)
  /// Resting after a set; `next` is the set that comes next, if any.
  case rest(RestState, next: SetRef?)
  /// Nothing running; `next` is the set to do.
  case ready(SetRef)
  /// Every set is done (or there are none).
  case complete
}

nonisolated extension Session {
  func set(_ ref: SetRef) -> SessionSet? {
    guard core.items.indices.contains(ref.item), core.items[ref.item].sets.indices.contains(ref.set) else { return nil }
    return core.items[ref.item].sets[ref.set]
  }

  func ref(setId: String) -> SetRef? {
    for (i, item) in core.items.enumerated() {
      if let j = item.sets.firstIndex(where: { $0.id == setId }) { return SetRef(item: i, set: j) }
    }
    return nil
  }

  private mutating func edit(_ ref: SetRef, _ change: (inout SessionSet) -> Void) {
    guard set(ref) != nil else { return }
    change(&core.items[ref.item].sets[ref.set])
  }

  // MARK: Order

  /// The order sets are done in. Exercises linked as a superset take turns, one set each round;
  /// any other exercise is done set after set.
  var order: [SetRef] {
    var out: [SetRef] = []
    var i = 0
    while i < core.items.count {
      var block = [i]
      if let group = core.items[i].supersetGroup {
        while i + block.count < core.items.count, core.items[i + block.count].supersetGroup == group { block.append(i + block.count) }
      }
      let rounds = block.map { core.items[$0].sets.count }.max() ?? 0
      for round in 0..<rounds {
        for item in block where round < core.items[item].sets.count { out.append(SetRef(item: item, set: round)) }
      }
      i += block.count
    }
    return out
  }

  /// The first set in order that is neither done nor running, in an exercise that was not skipped.
  var nextSet: SetRef? { order.first { !isSkipped($0.item) && (set($0).map { !$0.done && !$0.isRunning } ?? false) } }

  /// An exercise skipped on the Watch. Kept as an extra field on the item (`"skipped": true`), which the
  /// server keeps as it is; starting one of its sets brings it back.
  func isSkipped(_ item: Int) -> Bool {
    guard core.items.indices.contains(item) else { return false }
    return core.items[item].extra["skipped"] == .bool(true)
  }

  /// Skips an exercise: its sets not yet done stay as planned and the next exercise comes up.
  /// A set of it that is running is taken back.
  mutating func skip(item: Int) {
    guard core.items.indices.contains(item) else { return }
    for j in core.items[item].sets.indices where core.items[item].sets[j].isRunning { undoSet(SetRef(item: item, set: j)) }
    core.items[item].extra["skipped"] = .bool(true)
  }

  var runningSet: SetRef? { order.first { set($0)?.isRunning ?? false } }

  /// The rest under way: after the set that ended last, while no set is running, its rest not yet
  /// recorded, and the workout not finished.
  var rest: RestState? {
    guard core.endedAt == nil, runningSet == nil else { return nil }
    var latest: (SetRef, Date)?
    for ref in order {
      guard let s = set(ref), s.done, let end = s.endedAt else { continue }
      if latest == nil || end > latest!.1 { latest = (ref, end) }
    }
    guard let (ref, end) = latest, let s = set(ref), s.restTakenSeconds == nil else { return nil }
    return RestState(after: ref, started: end, target: s.plannedRestSeconds ?? 0)
  }

  var phase: LivePhase {
    if let r = runningSet, let started = set(r)?.startedAt { return .set(r, started: started) }
    if let rest, rest.target > 0 { return .rest(rest, next: nextSet) }
    if let next = nextSet { return .ready(next) }
    return .complete
  }

  // MARK: Set by set

  /// Starts a set. A set already running is finished first; a rest under way is recorded as taken.
  mutating func startSet(_ ref: SetRef, now: Date) {
    guard set(ref) != nil else { return }
    let now = Wire.whole(now)
    core.items[ref.item].extra["skipped"] = nil
    if let running = runningSet, running != ref { finishSet(running, now: now) }
    closeRest(now)
    edit(ref) { s in
      s.startedAt = now
      s.endedAt = nil
      s.done = false
      s.restTakenSeconds = nil
      if s.kg == nil { s.kg = s.plannedKg }
      if s.reps == nil { s.reps = s.plannedReps }
    }
  }

  /// Finishes a set: it is done, its values are filled from the plan when left empty, and its rest begins.
  /// A set that was never started is done at once (it counts as a set with no time).
  mutating func finishSet(_ ref: SetRef, now: Date) {
    guard let current = set(ref) else { return }
    let now = Wire.whole(now)
    if current.startedAt == nil { closeRest(now) }
    edit(ref) { s in
      if s.startedAt == nil { s.startedAt = now }
      s.endedAt = now
      s.done = true
      if s.kg == nil { s.kg = s.plannedKg }
      if s.reps == nil { s.reps = s.plannedReps }
      if s.seconds == nil, s.plannedSeconds != nil, let start = s.startedAt {
        s.seconds = max(1, Int(now.timeIntervalSince(start).rounded()))
      }
    }
  }

  /// Takes a done or running set back to not done. Its times and rest are cleared.
  mutating func undoSet(_ ref: SetRef) {
    edit(ref) { s in
      s.done = false
      s.startedAt = nil
      s.endedAt = nil
      s.restTakenSeconds = nil
    }
  }

  /// Records the rest under way as taken, up to `now`.
  private mutating func closeRest(_ now: Date) {
    guard let rest else { return }
    edit(rest.after) { $0.restTakenSeconds = rest.taken(now) }
  }

  // MARK: Values

  mutating func setKg(_ ref: SetRef, _ value: Double?) { edit(ref) { $0.kg = Wire.kg(value.map { max(0, $0) }) } }
  mutating func setReps(_ ref: SetRef, _ value: Int?) { edit(ref) { $0.reps = value.map { max(0, $0) } } }
  mutating func setSeconds(_ ref: SetRef, _ value: Int?) { edit(ref) { $0.seconds = value.map { max(0, $0) } } }
  mutating func setRest(_ ref: SetRef, _ value: Int) { edit(ref) { $0.plannedRestSeconds = max(0, value) } }
  mutating func toggleWarmup(_ ref: SetRef) { edit(ref) { $0.kind = $0.kind == "warmup" ? "work" : "warmup" } }

  // MARK: Exercises and sets

  /// A new set at the end of an exercise, copying the last set's planned values and rest.
  mutating func addSet(item: Int) {
    guard core.items.indices.contains(item) else { return }
    let last = core.items[item].sets.last
    let copy = SessionSet(SessionSetCore(
      id: StrengthBook.newId(), kind: "work", plannedKg: last?.kg ?? last?.plannedKg, plannedReps: last?.reps ?? last?.plannedReps,
      plannedSeconds: last?.seconds ?? last?.plannedSeconds, plannedRestSeconds: last?.plannedRestSeconds ?? 90,
      kg: nil, reps: nil, seconds: nil, startedAt: nil, endedAt: nil, restTakenSeconds: nil, done: false))
    core.items[item].sets.append(copy)
  }

  mutating func removeSet(_ ref: SetRef) {
    guard set(ref) != nil else { return }
    core.items[ref.item].sets.remove(at: ref.set)
  }

  mutating func removeItem(_ index: Int) {
    guard core.items.indices.contains(index) else { return }
    let group = core.items[index].supersetGroup
    core.items.remove(at: index)
    if let group { tidyGroup(group) }
  }

  /// Is this exercise linked to the one after it?
  func isLinked(_ index: Int) -> Bool {
    guard index + 1 < core.items.count, let g = core.items[index].supersetGroup else { return false }
    return core.items[index + 1].supersetGroup == g
  }

  /// One tap between two cards: links them as a superset, or unlinks them if they are linked.
  /// While linked, the earlier exercise's open sets get no rest, so the turn goes straight on.
  mutating func toggleLink(_ index: Int) {
    guard index + 1 < core.items.count else { return }
    core.items.toggleSupersetLink(index)
    if isLinked(index) {
      for i in core.items.indices where core.items[i].supersetGroup == core.items[index].supersetGroup && isLinked(i) {
        for j in core.items[i].sets.indices where !core.items[i].sets[j].done { core.items[i].sets[j].plannedRestSeconds = 0 }
      }
    }
  }

  private mutating func tidyGroup(_ group: String) { core.items.tidySupersets() }

  // MARK: Finishing

  /// Ends the workout with an effort from 1 to 10. A running set is finished; a rest under way is not
  /// counted (there was no next set).
  mutating func finish(effort: Int?, now: Date) {
    let now = Wire.whole(now)
    if let running = runningSet { finishSet(running, now: now) }
    core.endedAt = max(now, core.startedAt)
    core.effort = effort.map { min(10, max(1, $0)) }
  }

  /// Seconds since the start (or the whole length once finished).
  func elapsed(_ now: Date) -> Int { max(0, Int(((core.endedAt ?? now).timeIntervalSince(core.startedAt)).rounded(.down))) }
}

// MARK: - Superset links, shared by plans and sessions

nonisolated protocol SupersetMember {
  var supersetGroup: String? { get set }
}
nonisolated protocol SupersetCore: KnownFields {
  var supersetGroup: String? { get set }
}
nonisolated extension SessionItemCore: SupersetCore {}
nonisolated extension PlanItemCore: SupersetCore {}
nonisolated extension Kept: SupersetMember where Core: SupersetCore {
  var supersetGroup: String? { get { core.supersetGroup } set { core.supersetGroup = newValue } }
}

nonisolated extension Array where Element: SupersetMember {
  /// Links item `index` and the next one, or unlinks them if they are linked. A group is always a run of
  /// neighbours; a group of one is no group.
  mutating func toggleSupersetLink(_ index: Int) {
    guard index >= 0, index + 1 < count else { return }
    if let g = self[index].supersetGroup, self[index + 1].supersetGroup == g {
      // Split: the items after the cut get a new letter.
      let fresh = nextGroupLetter()
      var j = index + 1
      while j < count, self[j].supersetGroup == g { self[j].supersetGroup = fresh; j += 1 }
    } else {
      let g = self[index].supersetGroup ?? self[index + 1].supersetGroup ?? nextGroupLetter()
      let other = self[index + 1].supersetGroup
      self[index].supersetGroup = g
      var j = index + 1
      if let other, other != g {
        while j < count, self[j].supersetGroup == other { self[j].supersetGroup = g; j += 1 }
      } else {
        self[j].supersetGroup = g
      }
    }
    tidySupersets()
  }

  /// Clears a group letter that only one item carries, or that is split by another item.
  mutating func tidySupersets() {
    for i in indices {
      guard let g = self[i].supersetGroup else { continue }
      let before = i > 0 && self[i - 1].supersetGroup == g
      let after = i + 1 < count && self[i + 1].supersetGroup == g
      if !before && !after { self[i].supersetGroup = nil }
    }
  }

  func nextGroupLetter() -> String {
    let used = Set(compactMap(\.supersetGroup))
    for scalar in UnicodeScalar("A").value...UnicodeScalar("Z").value {
      let letter = String(UnicodeScalar(scalar)!)
      if !used.contains(letter) { return letter }
    }
    return "G\(used.count)"
  }
}
