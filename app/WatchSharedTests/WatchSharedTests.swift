import Foundation
import Testing

// The Watch side of strength workouts, as plain rules shared by both apps: the set loop on the wrist,
// Watch events applied once and in order on the iPhone, the Watch's own log, a workout started on the Watch
// alone, finishing with one Apple Health workout, and the iPhone without a Watch. This file is compiled
// into both the iPhone tests and the Watch tests.

private let w0 = Date(timeIntervalSince1970: 1_796_054_400) // 2026-11-30 17:00 in Berlin
private func t(_ seconds: Int) -> Date { w0.addingTimeInterval(TimeInterval(seconds)) }

/// Bench press (a warm-up and two work sets, 90 s rest), then a plank of 45 s, then curls.
private func watchPlan() -> Plan {
  Plan(PlanCore(id: "plan-w", name: "Upper body", note: nil, by: "user", updatedAt: t(-1000), deleted: nil, items: [
    PlanItem(PlanItemCore(id: "pi-1", exerciseId: "ex.bench-press-barbell", exerciseName: "Bench Press", supersetGroup: nil, note: nil, sets: [
      PlanSet(PlanSetCore(kind: "warmup", kg: 40, reps: 10, seconds: nil, restSeconds: 60)),
      PlanSet(PlanSetCore(kind: "work", kg: 60, reps: 8, seconds: nil, restSeconds: 90)),
      PlanSet(PlanSetCore(kind: "work", kg: 60, reps: 8, seconds: nil, restSeconds: 90)),
    ])),
    PlanItem(PlanItemCore(id: "pi-2", exerciseId: "ex.plank", exerciseName: "Plank", supersetGroup: nil, note: nil, sets: [
      PlanSet(PlanSetCore(kind: "work", kg: nil, reps: nil, seconds: 45, restSeconds: 60)),
    ])),
    PlanItem(PlanItemCore(id: "pi-3", exerciseId: "ex.bench-press-barbell", exerciseName: "Curl", supersetGroup: nil, note: nil, sets: [
      PlanSet(PlanSetCore(kind: "work", kg: 12, reps: 12, seconds: nil, restSeconds: 60)),
    ])),
  ]))
}

/// A phone book with the plan and a workout started on the phone at t(0).
private func phoneWithWorkout() -> (StrengthBook, String) {
  var book = StrengthBook()
  book.savePlan(watchPlan(), now: t(-900))
  let id = book.startSession(plan: "plan-w", now: t(0))
  return (book, id)
}

/// The Watch's side of a phone-started workout: the phone's copy, joined.
private func watchJoined(_ book: StrengthBook, _ id: String) -> WatchLog {
  var log = WatchLog(sessionId: id, base: book.session(id))
  log.record(.joined, at: t(1))
  return log
}

/// Drives the loop on the Watch: handles an action and records its events.
private func act(_ loop: inout SetLoop, _ log: inout WatchLog, _ action: SetLoop.Action, at time: Date) {
  let kinds = loop.handle(action, session: log.shown!, now: time)
  for k in kinds { log.record(k, at: time) }
}

private func setId(_ s: Session, _ item: Int, _ set: Int) -> String { s.items[item].sets[set].id }

// MARK: - The set loop

struct SetLoopTests {
  @Test func `ready, play, running, tick, saving, save, resting, overrun, play again`() throws {
    let (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    let s0 = try #require(log.shown)
    #expect(loop.state(s0, now: t(5)) == .ready(SetRef(item: 0, set: 0)))
    #expect(s0.setLabel(SetRef(item: 0, set: 0)) == "Warm-up")
    #expect(s0.targetText(SetRef(item: 0, set: 0)) == "40 kg x 10")

    act(&loop, &log, .play, at: t(10))
    #expect(loop.state(log.shown!, now: t(20)) == .running(SetRef(item: 0, set: 0), since: t(10)))

    act(&loop, &log, .tick, at: t(40))
    let saving = loop.state(log.shown!, now: t(45))
    guard case .saving(let ref, let rest?) = saving else { Issue.record("not saving: \(saving)"); return }
    #expect(ref == SetRef(item: 0, set: 0))
    #expect(rest.started == t(40) && rest.target == 60, "rest starts counting at the tick")
    #expect(loop.draft?.kg == 40 && loop.draft?.reps == 10 && loop.draft?.focus == .kg)
    #expect(log.shown!.set(ref)!.done)

    act(&loop, &log, .save, at: t(48))
    #expect(loop.draft == nil)
    #expect(loop.state(log.shown!, now: t(60)) == .resting(RestState(after: ref, started: t(40), target: 60), next: SetRef(item: 0, set: 1)))
    let before = loop.state(log.shown!, now: t(99))
    let after = loop.state(log.shown!, now: t(101))
    #expect(after.name == "overrun")
    #expect(SetLoop.restRanOut(before: before, after: after))

    act(&loop, &log, .play, at: t(115))
    let s = log.shown!
    #expect(s.set(SetRef(item: 0, set: 0))?.restTakenSeconds == 75)
    #expect(loop.state(s, now: t(116)) == .running(SetRef(item: 0, set: 1), since: t(115)))
    #expect(log.events.map(\.seq) == Array(1...log.events.count), "events are numbered in order")
  }

  @Test func `minus, plus and the crown change the values on Save set, and Save sends them`() throws {
    let (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .step(.kg, up: true), at: t(41))
    act(&loop, &log, .crown(2), at: t(42))
    act(&loop, &log, .focus(.reps), at: t(43))
    act(&loop, &log, .step(.reps, up: false), at: t(43))
    act(&loop, &log, .crown(-1), at: t(44))
    #expect(loop.draft?.kg == 47.5)
    #expect(loop.draft?.reps == 8)
    #expect(log.events.count == 3, "values being typed stay on the Watch until Save")
    act(&loop, &log, .save, at: t(45))
    let set = try #require(log.shown?.set(SetRef(item: 0, set: 0)))
    #expect(set.kg == 47.5 && set.reps == 8 && set.done)
    #expect(log.events.last?.kind == .setSaved(setId: set.id, kg: 47.5, reps: 8, seconds: nil))
  }

  @Test func `a timed set records its seconds at the tick`() throws {
    let (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .skipExercise, at: t(5))
    #expect(loop.state(log.shown!, now: t(6)) == .ready(SetRef(item: 1, set: 0)))
    #expect(log.shown!.targetText(SetRef(item: 1, set: 0)) == "0:45")
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(58))
    #expect(loop.draft?.seconds == 48 && loop.draft?.focus == .seconds)
    act(&loop, &log, .save, at: t(60))
    #expect(log.shown!.set(SetRef(item: 1, set: 0))?.seconds == 48)
  }

  @Test func `skip moves to the next exercise; starting a skipped set brings it back`() throws {
    let (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .skipExercise, at: t(5))
    var s = log.shown!
    #expect(s.isSkipped(0))
    #expect(s.nextSet == SetRef(item: 1, set: 0))
    // On the phone the user taps a bench set after all.
    s.startSet(SetRef(item: 0, set: 1), now: t(30))
    #expect(!s.isSkipped(0))
    // On the Watch the plank comes up; skipping while it runs takes that set back.
    act(&loop, &log, .play, at: t(40))
    #expect(log.shown!.runningSet == SetRef(item: 1, set: 0))
    act(&loop, &log, .skipExercise, at: t(50))
    s = log.shown!
    #expect(s.runningSet == nil)
    #expect(s.set(SetRef(item: 1, set: 0))?.done == false && s.set(SetRef(item: 1, set: 0))?.startedAt == nil)
    #expect(loop.state(s, now: t(51)) == .ready(SetRef(item: 2, set: 0)))
  }

  @Test func `complete, then end; ending while Save set is open keeps the values`() throws {
    var book = StrengthBook()
    let id = book.startSession(plan: nil, now: t(0))
    var log = WatchLog(sessionId: id, base: book.session(id))
    var loop = SetLoop()
    #expect(loop.state(log.shown!, now: t(1)) == .empty)
    #expect(loop.handle(.play, session: log.shown!, now: t(2)).isEmpty)

    let (book2, id2) = phoneWithWorkout()
    var log2 = watchJoined(book2, id2)
    for item in 0..<3 { act(&loop, &log2, .skipExercise, at: t(3 + item)) }
    #expect(loop.state(log2.shown!, now: t(10)) == .complete)
    _ = log
    log = log2
    // Start curls again, tick, change reps, then end straight from Save set.
    var s = log.shown!
    s.startSet(SetRef(item: 2, set: 0), now: t(20))
    log.base = s
    log.events = []
    act(&loop, &log, .tick, at: t(50))
    act(&loop, &log, .focus(.reps), at: t(51))
    act(&loop, &log, .step(.reps, up: true), at: t(52))
    act(&loop, &log, .end(effort: 7), at: t(60))
    s = log.shown!
    #expect(s.set(SetRef(item: 2, set: 0))?.reps == 13)
    #expect(s.endedAt == t(60) && s.effort == 7)
    #expect(loop.state(s, now: t(61)) == .ended)
    #expect(loop.handle(.end(effort: 3), session: s, now: t(62)).isEmpty, "ending twice does nothing")
  }

  @Test func `values changed on the iPhone reach the Watch's next set`() throws {
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    _ = book.receive(log.events, now: t(2))
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .save, at: t(41))
    // The phone gets those events, then the user types 62.5 kg on the next set.
    book.receive(log.events, now: t(42))
    book.change(session: id, now: t(50)) { $0.setKg(SetRef(item: 0, set: 1), 62.5) }
    let r1 = log.take(book.snapshot(for: id, now: t(51)))
    #expect(r1)
    #expect(log.events.isEmpty)
    #expect(loop.state(log.shown!, now: t(60)).name == "resting")
    #expect(log.shown!.targetText(SetRef(item: 0, set: 1)) == "62.5 kg x 8")
    act(&loop, &log, .play, at: t(110))
    act(&loop, &log, .tick, at: t(140))
    #expect(loop.draft?.kg == 62.5, "Save set opens with the phone's value")
  }
}

// MARK: - Events on the iPhone

struct WatchInboxTests {
  /// The Watch's events for: joined, warm-up started, done, saved, rest taken, set 1 started.
  private func someEvents() -> (StrengthBook, String, [WatchEvent]) {
    let (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .save, at: t(42))
    act(&loop, &log, .play, at: t(120))
    return (book, id, log.events)
  }

  @Test func `each event is applied once; a duplicate is ignored`() throws {
    var (book, id, events) = someEvents()
    let r2 = book.receive(events, now: t(130))
    #expect(r2 == [id])
    let once = book.session(id)
    let r3 = book.receive(events, now: t(131))
    #expect(r3.isEmpty)
    let r4 = book.receive([events[2], events[2]], now: t(132))
    #expect(r4.isEmpty)
    #expect(book.session(id) == once, "nothing changes the second time")
    #expect(book.appliedWatchEvents(id) == events.count)
    let s = try #require(book.session(id))
    #expect(s.device == "watch")
    #expect(s.set(SetRef(item: 0, set: 0))?.done == true && s.set(SetRef(item: 0, set: 0))?.restTakenSeconds == 80)
    #expect(s.runningSet == SetRef(item: 0, set: 1))
    #expect(book.pending.sessions.contains(id))
  }

  @Test func `after a gap, events wait and are then applied in order`() throws {
    var (book, id, events) = someEvents()
    var inOrder = book
    inOrder.receive(events, now: t(130))
    // Event 1 and 2 arrive, then 4, 5 and 6 (3 was lost), then 3 again on reconnect.
    book.receive(Array(events[0...1]), now: t(130))
    book.receive(Array(events[3...]), now: t(130))
    #expect(book.appliedWatchEvents(id) == 2)
    #expect(book.watchInbox.held.map(\.seq) == [4, 5, 6])
    #expect(book.session(id)?.runningSet == SetRef(item: 0, set: 0), "nothing after the gap is applied yet")
    book.receive(events, now: t(130))
    #expect(book.appliedWatchEvents(id) == 6)
    #expect(book.watchInbox.held.isEmpty)
    #expect(book.session(id)?.items == inOrder.session(id)?.items)
  }

  @Test func `events in reverse order land the same as in order`() throws {
    var (book, id, events) = someEvents()
    var inOrder = book
    inOrder.receive(events, now: t(130))
    for e in events.reversed() { book.receive([e], now: t(130)) }
    #expect(book.session(id)?.items == inOrder.session(id)?.items)
  }

  @Test func `the Watch drops what the iPhone confirmed and sends the rest after a reconnect`() throws {
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    book.receive(log.events, now: t(41))
    let r5 = log.take(book.snapshot(for: id, now: t(41)))
    #expect(r5)
    #expect(log.events.isEmpty && log.confirmed == 3)
    // The link drops: two more events wait on the Watch.
    act(&loop, &log, .save, at: t(42))
    act(&loop, &log, .play, at: t(130))
    #expect(log.events.map(\.seq) == [4, 5, 6])
    // An old copy arriving late changes nothing on the Watch.
    var stale = book.snapshot(for: id, now: t(40))
    stale.applied = 1
    let r6 = log.take(stale)
    #expect(!r6)
    // Reconnect: everything unconfirmed is sent again, together with an old duplicate.
    book.receive([log.events[0]] + log.events, now: t(140))
    #expect(book.appliedWatchEvents(id) == 6)
    let r7 = log.take(book.snapshot(for: id, now: t(141)))
    #expect(r7)
    #expect(log.events.isEmpty)
    #expect(log.shown == book.session(id))
  }

  @Test func `an iPhone edit during a Watch set does not lose the set`() throws {
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    book.receive(log.events, now: t(2))
    _ = log.take(book.snapshot(for: id, now: t(2)))
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    // Before the start reaches the phone, the user adds a set to the bench and changes the curl weight.
    book.change(session: id, now: t(12)) { $0.addSet(item: 0); $0.setKg(SetRef(item: 2, set: 0), 14) }
    let r8 = log.take(book.snapshot(for: id, now: t(13)))
    #expect(r8)
    // The Watch still shows its set running, on top of the phone's edits.
    let shown = try #require(log.shown)
    #expect(shown.runningSet == SetRef(item: 0, set: 0))
    #expect(shown.items[0].sets.count == 4 && shown.set(SetRef(item: 2, set: 0))?.kg == 14)
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .save, at: t(42))
    book.receive(log.events, now: t(43))
    let s = try #require(book.session(id))
    #expect(s.set(SetRef(item: 0, set: 0))?.done == true && s.set(SetRef(item: 0, set: 0))?.startedAt == t(10))
    #expect(s.items[0].sets.count == 4 && s.set(SetRef(item: 2, set: 0))?.kg == 14)
  }

  @Test func `an event for a set the iPhone deleted changes nothing else`() throws {
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    let gone = setId(log.shown!, 0, 0)
    book.change(session: id, now: t(11)) { $0.removeSet(SetRef(item: 0, set: 0)) }
    let before = book.session(id)!.items
    book.receive(log.events, now: t(12))
    #expect(book.session(id)!.items == before)
    #expect(book.session(id)!.ref(setId: gone) == nil)
    #expect(book.appliedWatchEvents(id) == 2, "still counted, so it is never applied later")
  }

  #if os(iOS)
  @Test func `the inbox survives a kill and relaunch of the iPhone app`() throws {
    var (book, id, events) = someEvents()
    book.receive(Array(events[0...2]), now: t(130))
    book.receive([events[4]], now: t(130))
    let (reloaded, _) = try StrengthFile.decode(StrengthFile.encode(book))
    var again = reloaded
    #expect(again.appliedWatchEvents(id) == 3 && again.watchInbox.held.map(\.seq) == [5])
    again.receive(events, now: t(140))
    #expect(again.appliedWatchEvents(id) == 6)
    #expect(again.session(id)?.runningSet == SetRef(item: 0, set: 1))
  }
  #endif

  @Test func `messages travel and come back equal`() throws {
    let (book, id, events) = someEvents()
    var started = WatchLog(sessionId: "w-1")
    started.record(.started(book.session(id)!), at: t(0))
    for m in [LinkMessage.events(events + started.events), .live(LiveStats(sessionId: id, heartRate: 128, energyKcal: 40, at: t(5))),
              .snapshot(book.snapshot(for: id, now: t(6))), .pack(WatchPack(plans: book.plans, exercises: [], saveToHealth: false, sentAt: t(7))), .hello] {
      #expect(LinkMessage.decode(try m.encoded()) == m)
    }
  }
}

// MARK: - A workout on the Watch alone

struct WatchAloneTests {
  /// The Watch starts the plan with the phone away, does two sets, skips the plank, ends with effort 8
  /// and saves its Apple Health workout. Nothing has reached the phone.
  private func watchWorkout(saveToHealth: Bool = true) -> (WatchLog, String) {
    var watchBook = StrengthBook()
    watchBook.store.plans = [watchPlan()]
    let id = watchBook.startSession(plan: "plan-w", now: t(0))
    var s = watchBook.session(id)!
    s.core.device = "watch"
    var log = WatchLog(sessionId: id)
    log.record(.started(s), at: t(0))
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .save, at: t(42))
    act(&loop, &log, .play, at: t(110))
    act(&loop, &log, .tick, at: t(150))
    act(&loop, &log, .step(.reps, up: false), at: t(151))
    act(&loop, &log, .save, at: t(152))
    act(&loop, &log, .play, at: t(260))
    act(&loop, &log, .tick, at: t(290))
    act(&loop, &log, .save, at: t(291))
    act(&loop, &log, .skipExercise, at: t(300))
    act(&loop, &log, .end(effort: 8), at: t(1800))
    log.record(HealthSave.event(saveToHealth: saveToHealth, id: "HK-NAVFIT-1", heartRate: 121.6, energy: 288.4), at: t(1805))
    return (log, id)
  }

  @Test func `it lands on the iPhone complete when the link returns`() throws {
    let (log, id) = watchWorkout()
    var phone = StrengthBook()
    phone.savePlan(watchPlan(), now: t(-900))
    // The queued transfer arrives in one piece, after an old partial one.
    phone.receive(Array(log.events.prefix(3)), now: t(4000))
    phone.receive(log.events, now: t(4001))
    let s = try #require(phone.session(id))
    #expect(s.device == "watch")
    #expect(s.planId == "plan-w" && s.name == "Upper body")
    #expect(s.startedAt == t(0) && s.endedAt == t(1800) && s.effort == 8)
    #expect(StrengthStats.totals(s).doneSets == 3)
    #expect(s.set(SetRef(item: 0, set: 1))?.reps == 7)
    #expect(s.isSkipped(1))
    #expect(s.healthWorkoutId == "HK-NAVFIT-1" && s.avgHeartRate == 122 && s.energyKcal == 288)
    #expect(phone.pending.sessions.contains(id))
#if os(iOS) // the sync rules live in the iPhone app only
    #expect(!StrengthSync.isHeldBack(s, now: t(1810)), "it carries its Health workout, so it is sent at once")
#endif
    #expect(phone.running == nil)
#if os(iOS) // the sync rules live in the iPhone app only
    #expect(phone.uploadBodies(now: t(1810)).flatMap(\.sent).contains { $0.id == id })
#endif
    // The Watch, answered, has nothing left to send.
    var watch = log
    let r9 = watch.take(phone.snapshot(for: id, now: t(4002)))
    #expect(r9)
    #expect(watch.settled)
  }

  @Test func `a workout started on the Watch is the iPhone's running workout while it lasts`() throws {
    let (log, id) = watchWorkout()
    var phone = StrengthBook()
    phone.receive(Array(log.events.prefix(4)), now: t(50))
    #expect(phone.running?.id == id)
    let r10 = phone.startSession(plan: nil, now: t(60))
    #expect(r10 == id, "Start workout on the phone opens the same one")
  }
}

// MARK: - Finishing

struct WatchFinishTests {
  private func navfitWorkout(_ id: String, from: Int, to: Int) -> WorkoutItem {
    WorkoutItem(id: id, activity: 50, start: t(from), end: t(to), sourceName: "NavFit", bundle: "com.example.navfit.watchkitapp",
                device: "<<HKDevice>, name:Apple Watch, model:Watch>", energyKcal: 290, distanceMetres: nil, averageHeartRate: 121.6)
  }

  @Test func `ended on the iPhone, the Watch's saved workout sets healthWorkoutId and History has one row`() throws {
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .save, at: t(42))
    book.receive(log.events, now: t(43))
    // The user ends on the phone with the effort dial.
    book.change(session: id, now: t(1500)) { $0.finish(effort: 6, now: t(1500)) }
#if os(iOS) // the sync rules live in the iPhone app only
    #expect(StrengthSync.isHeldBack(book.session(id)!, now: t(1510)), "held while the Watch saves")
#endif
    // The Watch learns of the end from the phone's copy, finishes its builder and reports the workout.
    let r11 = log.take(book.snapshot(for: id, now: t(1501)))
    #expect(r11)
    #expect(log.shown?.endedAt == t(1500))
    log.record(HealthSave.event(saveToHealth: true, id: "HK-1", heartRate: 121.6, energy: 290), at: t(1504))
    book.receive(log.events, now: t(1505))
    let s = try #require(book.session(id))
    #expect(s.healthWorkoutId == "HK-1" && s.avgHeartRate == 122 && s.energyKcal == 290 && s.effort == 6)
#if os(iOS) // the sync rules live in the iPhone app only
    #expect(!StrengthSync.isHeldBack(s, now: t(1506)), "no ten-minute wait")
#endif
    // Pairing later finds the same Apple Health workout and changes nothing; History shows one row.
    let health = [navfitWorkout("HK-1", from: 2, to: 1500)]
#if os(iOS) // the sync rules live in the iPhone app only
    let r12 = book.pair(with: health, since: t(-86_400), now: t(1600))
    #expect(r12.isEmpty)
#endif
    let rows = StrengthStats.history(sessions: book.sessions, workouts: health)
    #expect(rows.count == 1)
    #expect(book.finished.count == 1)
  }

  @Test func `ended on the Watch, the iPhone gets one finished session with its workout`() throws {
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .end(effort: 9), at: t(900))
    log.record(HealthSave.event(saveToHealth: true, id: "HK-2", heartRate: 130, energy: 200), at: t(903))
    book.receive(log.events, now: t(904))
    let s = try #require(book.session(id))
    #expect(s.endedAt == t(900) && s.effort == 9 && s.healthWorkoutId == "HK-2")
    #expect(s.set(SetRef(item: 0, set: 0))?.done == true, "the set ticked before Save keeps its planned values")
    #expect(s.set(SetRef(item: 0, set: 0))?.kg == 40)
    #expect(book.running == nil && book.finished.map(\.id) == [id])
    let rows = StrengthStats.history(sessions: book.sessions, workouts: [navfitWorkout("HK-2", from: 3, to: 900)])
    #expect(rows.count == 1)
  }

  @Test func `with the switch off no workout is saved and the session stays unmatched`() throws {
    #expect(HealthSave.event(saveToHealth: false, id: "HK-3", heartRate: 120, energy: 100) == .healthSaved(workoutId: nil, avgHeartRate: nil, energyKcal: nil))
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    log.record(.ended(effort: 5), at: t(600))
    log.record(HealthSave.event(saveToHealth: false, id: "HK-3", heartRate: 120, energy: 100), at: t(602))
    book.receive(log.events, now: t(603))
    let s = try #require(book.session(id))
    #expect(s.healthWorkoutId == nil && s.avgHeartRate == nil && s.energyKcal == nil)
#if os(iOS) // the sync rules live in the iPhone app only
    #expect(StrengthSync.isHeldBack(s, now: t(610)), "as before the Watch app: held, then sent unmatched")
#endif
#if os(iOS) // the sync rules live in the iPhone app only
    #expect(!StrengthSync.isHeldBack(s, now: t(1300)))
#endif
  }

  @Test func `a workout discarded on the iPhone settles on the Watch`() throws {
    var (book, id) = phoneWithWorkout()
    var log = watchJoined(book, id)
    book.receive(log.events, now: t(2))
    book.deleteSession(id, now: t(30))
    let r13 = log.take(book.snapshot(for: id, now: t(31)))
    #expect(r13)
    #expect(log.shown?.isDeleted == true && log.settled)
    var loop = SetLoop()
    #expect(loop.state(log.shown!, now: t(32)) == .ended)
    #expect(loop.handle(.play, session: log.shown!, now: t(33)).isEmpty)
  }
}

// MARK: - Without a Watch

struct NoWatchTests {
  @Test func `with no Watch paired the live screen shows no Watch line`() {
    #expect(WatchHint.line(paired: false, live: nil, sessionId: "s", now: t(0)) == nil)
  }

  @Test func `with a Watch but no reading, one quiet line; a fresh reading replaces it`() {
    #expect(WatchHint.line(paired: true, live: nil, sessionId: "s", now: t(0)) == "Open NavFit on your Watch for live heart rate")
    let live = LiveStats(sessionId: "s", heartRate: 131, energyKcal: 50, at: t(0))
    #expect(WatchHint.line(paired: true, live: live, sessionId: "s", now: t(10)) == nil)
    #expect(WatchHint.fresh(live, sessionId: "s", now: t(10))?.heartRate == 131)
    #expect(WatchHint.fresh(live, sessionId: "s", now: t(16)) == nil, "older than 15 seconds is not live")
    #expect(WatchHint.fresh(live, sessionId: "other", now: t(1)) == nil, "another workout's reading is not shown")
    #expect(WatchHint.line(paired: true, live: live, sessionId: "s", now: t(16)) != nil)
  }

  @Test func `the phone's own workout works as before with the Watch link absent`() throws {
    var (book, id) = phoneWithWorkout()
    #expect(book.running?.device == "iphone")
    book.change(session: id, now: t(10)) { $0.startSet(SetRef(item: 0, set: 0), now: t(10)) }
    book.change(session: id, now: t(40)) { $0.finishSet(SetRef(item: 0, set: 0), now: t(40)) }
    book.change(session: id, now: t(600)) { $0.finish(effort: 5, now: t(600)) }
    let s = try #require(book.session(id))
    #expect(s.device == "iphone" && s.healthWorkoutId == nil)
    #expect(book.watchInbox == WatchInbox() && book.store.watchInbox == nil, "nothing about a Watch is stored")
#if os(iOS) // the sync rules live in the iPhone app only
    #expect(StrengthSync.isHeldBack(s, now: t(610)), "the ten-minute wait for a Watch workout is unchanged")
#endif
    // The store writes no Watch field at all.
#if os(iOS) // the sync rules live in the iPhone app only
    let text = String(decoding: try StrengthFile.encode(book), as: UTF8.self)
    #expect(!text.contains("watchInbox"))
#endif
  }

  @Test func `a phone with no paired Watch (the Duo) never starts the Watch and shows no Watch line`() {
    #expect(!WatchHint.canStartWatch(paired: false, installed: false))
    #expect(!WatchHint.canStartWatch(paired: true, installed: false), "a Watch without NavFit on it is not woken either")
    #expect(WatchHint.canStartWatch(paired: true, installed: true))
    let someoneElses = LiveStats(sessionId: "s", heartRate: 120, energyKcal: nil, at: t(0))
    for now in [t(0), t(5), t(60)] {
      #expect(WatchHint.line(paired: false, live: nil, sessionId: "s", now: now) == nil)
      #expect(WatchHint.line(paired: false, live: someoneElses, sessionId: "s", now: now) == nil)
    }
  }

  #if os(iOS)
  @Test func `a Watch workout from the other iPhone arrives on the Duo by sync as a normal session with heart rate`() throws {
    // Recorded with the Watch, finished and saved to Apple Health, as the server sends it back.
    var (sixteen, id) = phoneWithWorkout()
    var log = watchJoined(sixteen, id)
    var loop = SetLoop()
    act(&loop, &log, .play, at: t(10))
    act(&loop, &log, .tick, at: t(40))
    act(&loop, &log, .save, at: t(42))
    act(&loop, &log, .end(effort: 7), at: t(1200))
    log.record(HealthSave.event(saveToHealth: true, id: "HK-PHONE-1", heartRate: 118.4, energy: 240.2), at: t(1203))
    sixteen.receive(log.events, now: t(1204))
    let sent = try #require(sixteen.uploadBodies(now: t(1205)).first?.body)
    var feedJSON = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
    feedJSON["ok"] = true
    feedJSON["rev"] = 12
    let feed = try Wire.decoder().decode(FeedBody.self, from: try JSONSerialization.data(withJSONObject: feedJSON))

    var duo = StrengthBook()
    duo.take(feed)
    let s = try #require(duo.session(id))
    #expect(s.device == "watch" && s.endedAt == t(1200) && s.effort == 7)
    #expect(s.healthWorkoutId == "HK-PHONE-1" && s.avgHeartRate == 118 && s.energyKcal == 240)
    #expect(duo.running == nil && duo.finished.map(\.id) == [id])
    #expect(!StrengthSync.isHeldBack(s, now: t(1300)))
    #expect(duo.pending.isEmpty, "the Duo does not send it back")
    #expect(duo.watchInbox == WatchInbox(), "no Watch state on the Duo")
    // Apple Health on the Duo may hold the same workout through iCloud: still one History row.
    let health = WorkoutItem(id: "HK-PHONE-1", activity: 50, start: t(5), end: t(1200), sourceName: "NavFit", bundle: "com.example.navfit.watchkitapp",
                             device: "", energyKcal: 240, distanceMetres: nil, averageHeartRate: 118.4)
    #expect(StrengthStats.history(sessions: duo.sessions, workouts: [health]).count == 1)
    #expect(duo.pair(with: [health], since: t(-86_400), now: t(1400)).isEmpty)
  }
  #endif

  @Test func `heart rate zones`() {
    #expect(HeartZone.zone(nil) == nil)
    #expect(HeartZone.zone(100) == 1)
    #expect(HeartZone.zone(120) == 2)
    #expect(HeartZone.zone(135) == 3)
    #expect(HeartZone.zone(155) == 4)
    #expect(HeartZone.zone(175) == 5)
  }
}
