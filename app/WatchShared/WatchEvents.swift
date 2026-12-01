import Foundation

// Plain Swift, shared: how a Watch event changes a session (the same rule on both devices), the iPhone's
// inbox that applies each event once and in order, and the Watch's own ordered log of events that the
// iPhone has not confirmed yet.

// MARK: - One event on one session

nonisolated extension Session {
  /// Applies one Watch event. Events that name a set or an exercise the iPhone has since removed change
  /// nothing; a set the iPhone already finished is not finished twice.
  mutating func apply(_ kind: WatchEvent.Kind, at: Date) {
    switch kind {
    case .started:
      break
    case .joined:
      core.device = "watch"
    case .setStarted(let id):
      guard let ref = ref(setId: id), let s = set(ref), !s.done else { return }
      startSet(ref, now: at)
    case .setDone(let id):
      guard let ref = ref(setId: id), let s = set(ref), !s.done else { return }
      finishSet(ref, now: at)
    case .setSaved(let id, let kg, let reps, let seconds):
      guard let ref = ref(setId: id), let s = set(ref) else { return }
      if !s.done { finishSet(ref, now: at) }
      if let kg { setKg(ref, kg) }
      if let reps { setReps(ref, reps) }
      if let seconds { setSeconds(ref, seconds) }
    case .restTaken(let id, let seconds):
      guard let ref = ref(setId: id), set(ref)?.done == true else { return }
      core.items[ref.item].sets[ref.set].restTakenSeconds = max(0, seconds)
    case .exerciseSkipped(let itemId):
      guard let i = core.items.firstIndex(where: { $0.id == itemId }) else { return }
      skip(item: i)
    case .ended(let effort):
      if core.endedAt == nil {
        finish(effort: effort, now: at)
      } else if core.effort == nil, let effort {
        core.effort = min(10, max(1, effort))
      }
    case .healthSaved(let workoutId, let heartRate, let energy):
      guard let workoutId else { return }
      core.healthWorkoutId = workoutId
      core.avgHeartRate = heartRate.map { $0.rounded() }
      core.energyKcal = energy.map { $0.rounded() }
    }
  }
}

// MARK: - The iPhone's inbox

/// Which Watch events the iPhone has applied, per session, and those that came early (after a gap).
nonisolated struct WatchInbox: Codable, Equatable, Sendable {
  /// The last event number applied, per session id.
  var applied: [String: Int] = [:]
  /// Events that arrived before the one in front of them; applied once the gap is filled.
  var held: [WatchEvent] = []
}

nonisolated extension StrengthBook {
  var watchInbox: WatchInbox { store.watchInbox ?? WatchInbox() }

  /// The last Watch event the iPhone applied to a session.
  func appliedWatchEvents(_ sessionId: String) -> Int { watchInbox.applied[sessionId] ?? 0 }

  /// Takes events from the Watch: each is applied once, in number order. A duplicate (already applied, or
  /// already waiting) is ignored; one that arrives after a gap waits until the gap is filled. Returns the
  /// ids of the sessions that changed.
  @discardableResult
  mutating func receive(_ events: [WatchEvent], now: Date) -> [String] {
    var inbox = watchInbox
    var waiting: [WatchEvent] = []
    var seen = Set<String>()
    for e in inbox.held + events where !seen.contains(e.id) && e.seq > (inbox.applied[e.sessionId] ?? 0) {
      seen.insert(e.id)
      waiting.append(e)
    }
    var changed: [String] = []
    var moved = true
    while moved {
      moved = false
      for (i, e) in waiting.enumerated() where e.seq == (inbox.applied[e.sessionId] ?? 0) + 1 {
        applyWatchEvent(e, now: now)
        inbox.applied[e.sessionId] = e.seq
        if !changed.contains(e.sessionId) { changed.append(e.sessionId) }
        waiting.remove(at: i)
        moved = true
        break
      }
    }
    // Two events with the same number from one session: only the first counts.
    inbox.held = waiting.filter { $0.seq > (inbox.applied[$0.sessionId] ?? 0) }.sorted { ($0.sessionId, $0.seq) < ($1.sessionId, $1.seq) }
    store.watchInbox = inbox
    return changed
  }

  private mutating func applyWatchEvent(_ e: WatchEvent, now: Date) {
    if case .started(var session) = e.kind {
      guard self.session(e.sessionId) == nil else { return }
      session.core.device = "watch"
      session.core.id = e.sessionId
      session.core.updatedAt = stamp(now)
      store.sessions.append(session)
      markPending(session: e.sessionId)
      return
    }
    guard let s = session(e.sessionId), !s.isDeleted else { return }
    change(session: e.sessionId, now: now) { $0.apply(e.kind, at: e.at) }
  }

  /// What the iPhone sends the Watch about a session: its copy and the last event applied.
  func snapshot(for sessionId: String, now: Date) -> PhoneSnapshot {
    PhoneSnapshot(session: session(sessionId), applied: appliedWatchEvents(sessionId), sentAt: now)
  }
}

// MARK: - The Watch's own log

/// The workout as the Watch knows it: the iPhone's last copy, plus the Watch's events the iPhone has not
/// confirmed yet, in order. What the Watch shows is the copy with those events applied on top, so an
/// iPhone edit never loses a set made on the Watch, and a set made on the Watch never waits for the phone.
nonisolated struct WatchLog: Codable, Equatable, Sendable {
  var sessionId: String
  /// The iPhone's copy (nil until it answers, for a workout started on the Watch).
  var base: Session?
  /// The last event number the iPhone confirmed.
  var confirmed: Int = 0
  /// Events not yet confirmed, in order.
  var events: [WatchEvent] = []
  var nextSeq: Int = 1

  init(sessionId: String, base: Session? = nil) {
    self.sessionId = sessionId
    self.base = base
  }

  /// The session as the Watch shows it.
  var shown: Session? {
    var s = base
    for e in events {
      if case .started(let start) = e.kind, s == nil { s = start; s?.core.id = sessionId; s?.core.device = "watch"; continue }
      s?.apply(e.kind, at: e.at)
    }
    return s
  }

  /// Records an event with the next number and returns it.
  @discardableResult
  mutating func record(_ kind: WatchEvent.Kind, at: Date, id: String = StrengthBook.newId()) -> WatchEvent {
    let e = WatchEvent(id: id, sessionId: sessionId, seq: nextSeq, at: Wire.whole(at), kind: kind)
    nextSeq += 1
    events.append(e)
    return e
  }

  /// Takes the iPhone's copy: confirmed events are dropped; an older copy than the one held is ignored.
  /// Returns whether anything changed.
  @discardableResult
  mutating func take(_ snap: PhoneSnapshot) -> Bool {
    guard let incoming = snap.session, incoming.id == sessionId else { return false }
    if snap.applied < confirmed { return false }
    if let base, snap.applied == confirmed, incoming.updatedAt < base.updatedAt { return false }
    base = incoming
    confirmed = snap.applied
    events.removeAll { $0.seq <= snap.applied }
    return true
  }

  /// Every event is confirmed and the workout is over: nothing left to deliver.
  var settled: Bool { events.isEmpty && (base?.endedAt != nil || base?.isDeleted == true) }
}

// MARK: - Saving to Apple Health

nonisolated enum HealthSave {
  /// What the Watch tells the phone after its Apple Health workout ends. With the Settings switch off the
  /// Watch discards its workout and reports none, whatever came back: the session stays unmatched, as
  /// before the Watch app.
  static func event(saveToHealth: Bool, id: String?, heartRate: Double?, energy: Double?) -> WatchEvent.Kind {
    guard saveToHealth, let id else { return .healthSaved(workoutId: nil, avgHeartRate: nil, energyKcal: nil) }
    return .healthSaved(workoutId: id, avgHeartRate: heartRate, energyKcal: energy)
  }
}
