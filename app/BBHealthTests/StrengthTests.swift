import Foundation
import Testing

// Strength workouts: the contract with the server, the store, the live loop, records, pairing with
// Apple Health, History and sync.

private final class BundleToken {}

private func example(_ name: String) throws -> Data {
  let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"))
  return try Data(contentsOf: url)
}

private func json(_ data: Data) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: data) }

private let t0 = Date(timeIntervalSince1970: 1_795_968_600) // 2026-11-29 17:10 in Berlin
private let berlin = TimeZone(identifier: "Europe/Berlin")!

private func at(_ seconds: Int) -> Date { t0.addingTimeInterval(TimeInterval(seconds)) }

/// A book with a custom exercise and a plan: bench press with a warm-up and two work sets, then the
/// custom press and a plank linked as a superset.
private func planBook() -> (StrengthBook, planId: String, customId: String) {
  var book = StrengthBook()
  let custom = book.saveCustom(name: "Landmine Press", equipment: .barbell, primary: [.shoulders], secondary: [.chest, .triceps],
                               kind: .weightReps, now: at(-600))
  let plan = Plan(PlanCore(id: StrengthBook.newId(), name: "Chest and triceps", note: "Slow on the way down", by: "user", updatedAt: at(-500),
                           deleted: nil, items: [
    PlanItem(PlanItemCore(id: StrengthBook.newId(), exerciseId: "ex.bench-press-barbell", exerciseName: "Bench Press", supersetGroup: nil, note: nil, sets: [
      PlanSet(PlanSetCore(kind: "warmup", kg: 40, reps: 10, seconds: nil, restSeconds: 60)),
      PlanSet(PlanSetCore(kind: "work", kg: 80, reps: 8, seconds: nil, restSeconds: 150)),
      PlanSet(PlanSetCore(kind: "work", kg: 80, reps: 8, seconds: nil, restSeconds: 150)),
    ])),
    PlanItem(PlanItemCore(id: StrengthBook.newId(), exerciseId: custom, exerciseName: "Landmine Press", supersetGroup: "A", note: nil, sets: [
      PlanSet(PlanSetCore(kind: "work", kg: 30, reps: 10, seconds: nil, restSeconds: 0)),
    ])),
    PlanItem(PlanItemCore(id: StrengthBook.newId(), exerciseId: "ex.plank", exerciseName: "Plank", supersetGroup: "A", note: nil, sets: [
      PlanSet(PlanSetCore(kind: "work", kg: nil, reps: nil, seconds: 45, restSeconds: 90)),
    ])),
  ]))
  book.savePlan(plan, now: at(-500))
  return (book, plan.id, custom)
}

/// Runs the plan's workout: warm-up, one work set at 82.5 kg, the superset; the third bench set is left.
private func finishedBook() -> (StrengthBook, sessionId: String) {
  var (book, planId, _) = planBook()
  let id = book.startSession(plan: planId, now: at(0))
  book.change(session: id, now: at(20)) { s in s.startSet(SetRef(item: 0, set: 0), now: at(20)) }
  book.change(session: id, now: at(55)) { s in s.finishSet(SetRef(item: 0, set: 0), now: at(55)) }
  book.change(session: id, now: at(60)) { s in s.setKg(SetRef(item: 0, set: 1), 82.5) }
  book.change(session: id, now: at(125)) { s in s.startSet(SetRef(item: 0, set: 1), now: at(125)) }
  book.change(session: id, now: at(170)) { s in s.finishSet(SetRef(item: 0, set: 1), now: at(170)) }
  book.change(session: id, now: at(600)) { s in s.startSet(SetRef(item: 1, set: 0), now: at(600)) }
  book.change(session: id, now: at(640)) { s in s.finishSet(SetRef(item: 1, set: 0), now: at(640)) }
  book.change(session: id, now: at(645)) { s in s.startSet(SetRef(item: 2, set: 0), now: at(645)) }
  book.change(session: id, now: at(695)) { s in s.finishSet(SetRef(item: 2, set: 0), now: at(695)) }
  book.change(session: id, now: at(2550)) { s in s.finish(effort: 7, now: at(2550)) }
  book.change(session: id, now: at(2551)) { s in s.note = "Felt strong" }
  return (book, id)
}

/// The key names at each level of a body, to compare the phone's upload with the contract's example.
private func keySets(_ value: JSONValue, path: String = "", into out: inout [String: Set<String>]) {
  switch value {
  case .object(let o):
    out[path, default: []].formUnion(o.keys)
    for (k, v) in o { keySets(v, path: path + "." + k, into: &out) }
  case .array(let a):
    for v in a { keySets(v, path: path + "[]", into: &out) }
  default: break
  }
}

// MARK: - Contract

struct StrengthContractTests {
  @Test func `the three example files decode`() throws {
    let feed = try Wire.decoder().decode(FeedBody.self, from: example("example-feed"))
    #expect(feed.ok == true && feed.rev == 3)
    #expect(feed.exercises.count == 1 && feed.plans.count == 1 && feed.sessions.count == 1)
    #expect(feed.sessions[0].items[0].sets[1].kg == 82.5)
    #expect(feed.sessions[0].extra["rev"] == .number(3))
    let upload = try Wire.decoder().decode(FeedBody.self, from: example("example-upload"))
    #expect(upload.sessions[0].items.map(\.exerciseName) == ["Bench Press", "Landmine Press", "Plank"])
    #expect(upload.sessions[0].effort == 7 && upload.sessions[0].endedAt != nil)
    #expect(upload.plans[0].items[2].sets[0].seconds == 45)
    let reply = try Wire.decoder().decode(WorkoutUploadReply.self, from: example("example-upload-reply"))
    #expect(reply.ok && reply.rev == 3 && reply.accepted?.sessions == 1 && reply.kept == [])
  }

  @Test func `the example upload comes back out exactly as it went in`() throws {
    let original = try example("example-upload")
    let decoded = try Wire.decoder().decode(FeedBody.self, from: original)
    let again = try Wire.encoder(timeZone: TimeZone(secondsFromGMT: 3600)!).encode(
      UploadBody(exercises: decoded.exercises, plans: decoded.plans, sessions: decoded.sessions))
    #expect(try json(again) == json(original))
  }

  @Test func `fields the phone does not know are kept at every depth`() throws {
    var top = try #require(try json(example("example-upload")).objectValue)
    var session = try #require(top["sessions"]?.arrayValue?.first?.objectValue)
    var item = try #require(session["items"]?.arrayValue?.first?.objectValue)
    var set = try #require(item["sets"]?.arrayValue?.first?.objectValue)
    set["tempo"] = .string("3-1-1")
    item["sets"] = .array([.object(set)])
    item["cue"] = .object(["text": .string("Elbows in")])
    session["items"] = .array([.object(item)])
    session["trainerNote"] = .string("Good work")
    top["sessions"] = .array([.object(session)])
    let data = try JSONEncoder().encode(JSONValue.object(top))

    let decoded = try Wire.decoder().decode(FeedBody.self, from: data)
    #expect(decoded.sessions[0].extra["trainerNote"] == .string("Good work"))
    let out = try json(Wire.encoder().encode(UploadBody(sessions: decoded.sessions)))
    let s = try #require(out.objectValue?["sessions"]?.arrayValue?.first?.objectValue)
    let i = try #require(s["items"]?.arrayValue?.first?.objectValue)
    let st = try #require(i["sets"]?.arrayValue?.first?.objectValue)
    #expect(s["trainerNote"] == .string("Good work"))
    #expect(i["cue"] == .object(["text": .string("Elbows in")]))
    #expect(st["tempo"] == .string("3-1-1"))
  }

  @Test func `a missing value is left out, never sent as null, and deleted only when true`() throws {
    let (book, _) = finishedBook()
    let text = String(decoding: try #require(book.uploadBodies().first?.body), as: UTF8.self)
    #expect(!text.contains("null"))
    #expect(!text.contains("\"deleted\""))
  }

  @Test func `an upload from a finished session matches the contract's shape`() throws {
    let (book, _) = finishedBook()
    let bodies = book.uploadBodies(timeZone: berlin)
    #expect(bodies.count == 1)
    let body = try #require(bodies.first?.body)
    _ = try Wire.encoder(timeZone: berlin, pretty: true).encode(
      try Wire.decoder().decode(FeedBody.self, from: body).asUpload)

    var mine: [String: Set<String>] = [:]
    var theirs: [String: Set<String>] = [:]
    keySets(try json(body), into: &mine)
    keySets(try json(example("example-upload")), into: &theirs)
    // Every key the phone sends is one the contract's example uses at that level.
    for (path, keys) in mine { #expect(keys.isSubset(of: theirs[path] ?? []), "unexpected keys at \(path): \(keys.subtracting(theirs[path] ?? []))") }
    #expect(mine["" ] == theirs[""])
    #expect(mine[".sessions[].items[].sets[]"] == theirs[".sessions[].items[].sets[]"])

    let text = String(decoding: body, as: UTF8.self)
    // Whole seconds with the offset; weights as typed (two decimals at most).
    #expect(text.contains("\"startedAt\":\"2026-"))
    #expect(text.range(of: #"\d{2}:\d{2}:\d{2}\.\d"#, options: .regularExpression) == nil)
    #expect(text.range(of: #"[+-]\d{2}:\d{2}""#, options: .regularExpression) != nil)
    #expect(text.contains("\"kg\":82.5"))
    #expect(!text.contains("\"rev\""))
  }
}

extension FeedBody {
  var asUpload: UploadBody { UploadBody(exercises: exercises, plans: plans, sessions: sessions) }
}

extension JSONValue {
  var objectValue: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }
  var arrayValue: [JSONValue]? { if case .array(let a) = self { a } else { nil } }
}

// MARK: - Store

struct StrengthStoreTests {
  private func tempURL() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("strength-\(UUID().uuidString)").appendingPathComponent("strength.json")
  }

  @Test func `the store is saved and read back whole, unknown top-level fields included`() throws {
    var (book, _) = finishedBook()
    book.store.extra["laterFeature"] = .bool(true)
    let url = tempURL()
    try StrengthFile.save(book, to: url)
    let (back, note) = StrengthFile.load(url)
    #expect(note == nil)
    #expect(back == book)
    #expect(back.store.extra["laterFeature"] == .bool(true))
  }

  @Test func `a version 1 store (the bare contract body) moves to version 2 with everything pending`() throws {
    let url = tempURL()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try example("example-upload").write(to: url)
    let (book, note) = StrengthFile.load(url)
    #expect(note?.contains("version 1 to 2") == true)
    #expect(book.store.storeVersion == 2 && book.cursor == 0)
    #expect(book.pending.exercises.count == 1 && book.pending.plans.count == 1 && book.pending.sessions.count == 1)
    #expect(book.sessions[0].items[0].sets[1].kg == 82.5)
    // Saved again, it reads as version 2 with nothing lost.
    try StrengthFile.save(book, to: url)
    let (again, note2) = StrengthFile.load(url)
    #expect(note2 == nil && again == book)
    // A new change gets a later stamp than anything migrated.
    var b = again
    #expect(b.stamp(Date(timeIntervalSince1970: 0)) > b.sessions[0].updatedAt)
  }

  @Test(arguments: ["{\"storeVersion\": 9, \"sessions\": []}", "not json at all"])
  func `a store from a newer version or one that cannot be read is moved aside, never overwritten`(text: String) throws {
    let url = tempURL()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
    let (book, note) = StrengthFile.load(url)
    #expect(book.sessions.isEmpty && note != nil)
    let files = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
    let aside = try #require(files.first { $0 != "strength.json" })
    #expect(try String(contentsOf: url.deletingLastPathComponent().appendingPathComponent(aside), encoding: .utf8) == text)
  }

  @Test func `every change gets a whole second later than the one before`() {
    var book = StrengthBook()
    let a = book.stamp(at(0).addingTimeInterval(0.2))
    let b = book.stamp(at(0).addingTimeInterval(0.7))
    let c = book.stamp(at(10))
    #expect(a == at(0) && b == at(1) && c == at(10))
  }

  @Test func `a session is a snapshot: later plan and library edits never change it`() throws {
    var (book, planId, customId) = planBook()
    let id = book.startSession(plan: planId, now: at(0))
    let before = try #require(book.session(id))
    #expect(before.items.map(\.exerciseName) == ["Bench Press", "Landmine Press", "Plank"])
    #expect(before.items.map(\.equipment) == ["barbell", "barbell", "bodyweight"])
    #expect(before.items[0].sets[1].plannedKg == 80 && before.items[0].sets[1].plannedRestSeconds == 150)

    var plan = try #require(book.plan(planId))
    plan.items[0].exerciseName = "Flat Bench"
    plan.items[0].sets[1].kg = 100
    plan.items.removeLast()
    book.savePlan(plan, now: at(30))
    book.saveCustom(name: "Renamed Press", equipment: .machine, primary: [.chest], secondary: [], kind: .weightReps, id: customId, now: at(31))
    book.deleteCustom(customId, now: at(32))
    book.deletePlan(planId, now: at(33))
    #expect(book.session(id) == before)
    #expect(book.session(id)?.planId == planId)
  }

  @Test func `a plan can be copied and deleted; a delete is a tombstone`() throws {
    var (book, planId, _) = planBook()
    let copied = book.copyPlan(planId, now: at(1))
    let copy = try #require(copied)
    #expect(book.plan(copy)?.name == "Chest and triceps copy")
    #expect(Set(book.plan(copy)!.items.map(\.id)).isDisjoint(with: book.plan(planId)!.items.map(\.id)))
    book.deletePlan(planId, now: at(2))
    #expect(book.plan(planId)?.deleted == true)
    #expect(book.livePlans.map(\.id) == [copy])
    #expect(book.pending.plans.contains(planId))
  }

  @Test func `update the plan with today's numbers`() throws {
    var (book, id) = finishedBook()
    let updated = book.updatePlan(from: id, now: at(3000))
    #expect(updated)
    let planId = book.session(id)?.planId ?? ""
    let found = book.plan(planId)
    let plan = try #require(found)
    #expect(plan.items[0].sets.map(\.kg) == [40, 82.5, 80])
    #expect(plan.items[2].sets[0].seconds == 50)
    #expect(plan.items[1].supersetGroup == "A" && plan.items[2].supersetGroup == "A")
  }
}

// MARK: - Live loop

struct StrengthLiveTests {
  @Test func `a set runs, is done, and its rest starts by itself and counts down from the stored time`() throws {
    var (book, planId, _) = planBook()
    let id = book.startSession(plan: planId, now: at(0))
    book.change(session: id, now: at(10)) { $0.startSet(SetRef(item: 0, set: 0), now: at(10)) }
    var s = try #require(book.session(id))
    #expect(s.phase == .set(SetRef(item: 0, set: 0), started: at(10)))
    #expect(s.items[0].sets[0].kg == 40 && s.items[0].sets[0].reps == 10)

    book.change(session: id, now: at(40)) { $0.finishSet(SetRef(item: 0, set: 0), now: at(40)) }
    s = try #require(book.session(id))
    guard case .rest(let rest, let next) = s.phase else { Issue.record("no rest"); return }
    #expect(rest.target == 60 && rest.started == at(40) && next == SetRef(item: 0, set: 1))
    #expect(rest.left(at(70)) == 30)
    // Rest runs over: the count turns negative (the screen shows it counting up).
    #expect(rest.isOver(at(115)) && rest.left(at(115)) == -15)

    // The next set starts: the real rest taken is kept with the set before it.
    book.change(session: id, now: at(115)) { $0.startSet(SetRef(item: 0, set: 1), now: at(115)) }
    s = try #require(book.session(id))
    #expect(s.items[0].sets[0].restTakenSeconds == 75)
    #expect(s.rest == nil)
  }

  @Test func `after a kill and a relaunch the timers come back right`() throws {
    var (book, planId, _) = planBook()
    let id = book.startSession(plan: planId, now: at(0))
    book.change(session: id, now: at(5)) { $0.startSet(SetRef(item: 0, set: 0), now: at(5)) }
    book.change(session: id, now: at(35)) { $0.finishSet(SetRef(item: 0, set: 0), now: at(35)) }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("relaunch-\(UUID().uuidString).json")
    try StrengthFile.save(book, to: url)

    // The app is killed; four minutes later it opens again.
    let (back, _) = StrengthFile.load(url)
    let s = try #require(back.running)
    #expect(s.id == id)
    #expect(s.elapsed(at(275)) == 275)
    guard case .rest(let rest, _) = s.phase else { Issue.record("rest lost"); return }
    #expect(rest.left(at(275)) == -180) // 60 s planned, 240 s since the set ended
  }

  @Test func `exercises linked as a superset take turns, and linking takes the rest out between them`() {
    var (book, planId, _) = planBook()
    let id = book.startSession(plan: planId, now: at(0))
    var s = book.session(id)!
    s.addSet(item: 1)
    s.addSet(item: 2)
    #expect(s.order == [SetRef(item: 0, set: 0), SetRef(item: 0, set: 1), SetRef(item: 0, set: 2),
                        SetRef(item: 1, set: 0), SetRef(item: 2, set: 0), SetRef(item: 1, set: 1), SetRef(item: 2, set: 1)])
    // Unlink the superset, then link bench press to the press.
    s.toggleLink(1)
    #expect(s.items.map(\.supersetGroup) == [nil, nil, nil])
    s.toggleLink(0)
    #expect(s.isLinked(0) && !s.isLinked(1))
    #expect(s.items[0].sets.allSatisfy { $0.plannedRestSeconds == 0 })
    s.toggleLink(1)
    #expect(s.isLinked(0) && s.isLinked(1))
    #expect(Set(s.items.compactMap(\.supersetGroup)).count == 1)
  }

  @Test func `finishing ends a running set, keeps the effort between 1 and 10, and leaves undone sets`() throws {
    var (book, planId, _) = planBook()
    let id = book.startSession(plan: planId, now: at(0))
    book.change(session: id, now: at(10)) { $0.startSet(SetRef(item: 0, set: 0), now: at(10)) }
    book.change(session: id, now: at(50)) { $0.finish(effort: 14, now: at(50)) }
    let s = try #require(book.session(id))
    #expect(s.endedAt == at(50) && s.effort == 10)
    #expect(s.items[0].sets[0].done && s.items[0].sets[0].endedAt == at(50))
    #expect(!s.items[0].sets[1].done)
    #expect(book.running == nil)
  }

  @Test func `a timed set records its seconds; an undone set loses its times`() throws {
    var (book, planId, _) = planBook()
    let id = book.startSession(plan: planId, now: at(0))
    book.change(session: id, now: at(10)) { $0.startSet(SetRef(item: 2, set: 0), now: at(10)) }
    book.change(session: id, now: at(58)) { $0.finishSet(SetRef(item: 2, set: 0), now: at(58)) }
    #expect(book.session(id)?.items[2].sets[0].seconds == 48)
    #expect(book.kind(of: book.session(id)!.items[2]) == .duration)
    #expect(book.kind(of: book.session(id)!.items[0]) == .weightReps)
    book.change(session: id, now: at(60)) { $0.undoSet(SetRef(item: 2, set: 0)) }
    let set = try #require(book.session(id)?.items[2].sets[0])
    #expect(!set.done && set.startedAt == nil && set.endedAt == nil)
  }

  @Test func `last time lists the done sets of the newest earlier session with that exercise`() throws {
    var (book, _) = finishedBook()
    let last = try #require(book.lastTime("ex.bench-press-barbell"))
    #expect(last.sets.map(\.kg) == [40, 82.5])
    // A new workout's bench press starts from last time's numbers.
    let id = book.startSession(plan: nil, now: at(90_000))
    let item = try #require(book.newItem(for: "ex.bench-press-barbell", in: id))
    #expect(item.sets.map(\.plannedKg) == [40, 82.5] && item.sets[0].kind == "warmup")
    let fresh = try #require(book.newItem(for: "ex.lat-pulldown", in: id))
    #expect(fresh.sets.count == 3 && fresh.sets.allSatisfy { $0.plannedRestSeconds == 90 })
  }

  @Test func `the rest alarm is set for the stored end of rest and taken away when the next set starts`() throws {
    final class Fake: RestNotifier {
      var scheduled: [String: Date] = [:]
      func schedule(id: String, at: Date, title: String, body: String) { scheduled[id] = at }
      func cancel(id: String) { scheduled[id] = nil }
    }
    let fake = Fake()
    var (book, planId, _) = planBook()
    let id = book.startSession(plan: planId, now: at(0))
    book.change(session: id, now: at(10)) { $0.startSet(SetRef(item: 0, set: 0), now: at(10)) }
    RestAlarm.update(book.session(id), now: at(10), notifier: fake)
    #expect(fake.scheduled.isEmpty)
    book.change(session: id, now: at(40)) { $0.finishSet(SetRef(item: 0, set: 0), now: at(40)) }
    RestAlarm.update(book.session(id), now: at(41), notifier: fake)
    #expect(fake.scheduled[RestAlarm.id] == at(100))
    book.change(session: id, now: at(70)) { $0.startSet(SetRef(item: 0, set: 1), now: at(70)) }
    RestAlarm.update(book.session(id), now: at(70), notifier: fake)
    #expect(fake.scheduled.isEmpty)
  }
}

// MARK: - Summary, History, Health

struct StrengthStatsTests {
  @Test func `totals add up the done sets`() throws {
    let (book, id) = finishedBook()
    let t = StrengthStats.totals(try #require(book.session(id)))
    #expect(t.doneSets == 4)
    #expect(t.reps == 10 + 8 + 10)
    let lifted: Double = 400 + 660 + 300
    #expect(t.kg == lifted)
    #expect(t.activeSeconds == 35 + 45 + 40 + 50)
    #expect(t.totalSeconds == 2550)
  }

  @Test func `records compare with the user's earlier best, and a first time sets none`() throws {
    var (book, first) = finishedBook()
    #expect(StrengthStats.records(book.session(first)!, history: book.sessions).isEmpty)
    // A second workout: 85 kg for 8, and 40 kg for 12.
    let id = book.startSession(plan: book.session(first)!.planId, now: at(90_000))
    book.change(session: id, now: at(90_010)) { s in
      s.setKg(SetRef(item: 0, set: 0), 40); s.setReps(SetRef(item: 0, set: 0), 12)
      s.finishSet(SetRef(item: 0, set: 0), now: at(90_010))
      s.setKg(SetRef(item: 0, set: 1), 85)
      s.finishSet(SetRef(item: 0, set: 1), now: at(90_100))
      s.finish(effort: 8, now: at(91_000))
    }
    let records = StrengthStats.records(book.session(id)!, history: book.sessions)
    let kinds = Dictionary(uniqueKeysWithValues: records.map { ($0.kind, $0) })
    #expect(kinds[.heaviest]?.value == 85 && kinds[.heaviest]?.previous == 82.5)
    #expect(kinds[.heaviest]?.gainText == "up 2.5 kg")
    #expect(kinds[.oneRepMax].map { $0.value > $0.previous } == true)
    #expect(kinds[.repsAtWeight]?.atKg == 40 && kinds[.repsAtWeight]?.value == 12 && kinds[.repsAtWeight]?.previous == 10)
  }

  @Test func `the Apple Health workout that overlaps the session is found; others are not`() throws {
    let (book, id) = finishedBook()
    let s = try #require(book.session(id))
    func w(_ id: String, _ from: Int, _ to: Int) -> WorkoutItem {
      WorkoutItem(id: id, activity: 50, start: at(from), end: at(to), sourceName: "Workout", bundle: "com.apple.health", device: "",
                  energyKcal: 250, distanceMetres: nil, averageHeartRate: 112)
    }
    let walk = w("walk", -3600, -600), watch = w("watch", 30, 2600), small = w("small", 2500, 4000)
    #expect(StrengthStats.match(s, among: [walk, small, watch])?.id == "watch")
    #expect(StrengthStats.match(s, among: [walk, small]) == nil)
    #expect(StrengthStats.match(s, among: [watch], taken: ["watch"]) == nil)
  }

  @Test func `History holds sessions and Health workouts by date, a paired pair as one row`() throws {
    var (book, id) = finishedBook()
    let watch = WorkoutItem(id: "watch", activity: 50, start: at(30), end: at(2600), sourceName: "Workout", bundle: "com.apple.health",
                            device: "", energyKcal: 250, distanceMetres: nil, averageHeartRate: 112)
    let run = WorkoutItem(id: "run", activity: 37, start: at(-86_400), end: at(-84_000), sourceName: "Workout", bundle: "com.apple.health",
                          device: "", energyKcal: 400, distanceMetres: 8000, averageHeartRate: 150)
    #expect(StrengthStats.history(sessions: book.sessions, workouts: [watch, run]).map(\.id) == ["h-watch", "s-" + id, "h-run"])
    book.change(session: id, now: at(3000)) { s in
      s.healthWorkoutId = "watch"; s.avgHeartRate = 112; s.energyKcal = 250
    }
    let rows = StrengthStats.history(sessions: book.sessions, workouts: [watch, run])
    #expect(rows.map(\.id) == ["s-" + id, "h-run"])
    #expect(rows.first == .session(book.session(id)!, health: watch))
  }

  @Test func `progress gives the best set and the volume of each session over time`() throws {
    var (book, first) = finishedBook()
    let id = book.startSession(plan: book.session(first)!.planId, now: at(90_000))
    book.change(session: id, now: at(90_100)) { s in
      s.setKg(SetRef(item: 0, set: 1), 85)
      s.finishSet(SetRef(item: 0, set: 1), now: at(90_100))
      s.finish(effort: 6, now: at(91_000))
    }
    let points = StrengthStats.progress("ex.bench-press-barbell", sessions: book.sessions)
    #expect(points.map(\.sessionId) == [first, id])
    let firstVolume: Double = 400 + 660
    #expect(points[0].volume == firstVolume)
    #expect(points[1].volume == 680)
    #expect(points[1].best > points[0].best && points[1].bestText == "85 kg x 8")
    #expect(StrengthStats.progress("ex.plank", sessions: book.sessions).first?.bestText == "0:50")
  }

  @Test func `every effort has a word and a meaning`() {
    for v in 1...10 {
      let e = StrengthText.effort(v)
      #expect(!e.word.isEmpty && e.meaning.hasSuffix("."))
    }
    #expect(StrengthText.clock(75) == "1:15" && StrengthText.clock(3725) == "1:02:05")
    #expect(StrengthText.kg(82.5) == "82.5" && StrengthText.kg(80) == "80" && StrengthText.kg(81.25) == "81.25")
    #expect(Wire.kg(81.25) == 81.25 && Wire.kg(81.254) == 81.25 && Wire.kg(1200) == 1000 && Wire.kg(-3) == 0)
  }
}

// MARK: - Library

struct ExerciseLibraryTests {
  @Test func `at least 120 built-in exercises with fixed, unique, well-formed ids`() {
    let all = ExerciseLibrary.all
    #expect(all.count >= 120)
    #expect(Set(all.map(\.id)).count == all.count)
    #expect(Set(all.map(\.name)).count == all.count)
    for ex in all {
      #expect(ex.id.range(of: #"^ex\.[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil, "\(ex.id)")
      #expect(Equipment(rawValue: ex.equipment) != nil && ExerciseKind(rawValue: ex.kind) != nil)
      #expect(!ex.primary.isEmpty && (ex.primary + ex.secondary).allSatisfy { Muscle(rawValue: $0) != nil })
    }
    #expect(ExerciseLibrary.byId["ex.bench-press-barbell"]?.name == "Bench Press")
    #expect(ExerciseLibrary.byId["ex.plank"]?.exerciseKind == .duration)
  }

  @Test func `search by name, muscle and equipment, custom exercises included`() {
    var book = StrengthBook()
    book.saveCustom(name: "Zercher Squat", equipment: .barbell, primary: [.quads], secondary: [.core], kind: .weightReps, now: at(0))
    #expect(ExerciseLibrary.search("bench", muscle: nil, equipment: .dumbbell, custom: []).map(\.name).contains("Dumbbell Bench Press"))
    #expect(ExerciseLibrary.search("bench", muscle: nil, equipment: .dumbbell, custom: []).allSatisfy { $0.equipment == "dumbbell" })
    #expect(ExerciseLibrary.search("", muscle: .calves, equipment: nil, custom: []).count >= 4)
    #expect(ExerciseLibrary.search("zerch", muscle: .quads, equipment: nil, custom: book.customExercises).map(\.name) == ["Zercher Squat"])
  }
}

// MARK: - Sync

private actor Calls {
  var requests: [URLRequest] = []
  func add(_ r: URLRequest) -> Int { requests.append(r); return requests.count }
}

private func answer(_ status: Int, _ body: Data, type: String = "application/json") -> (Data, URLResponse) {
  (body, HTTPURLResponse(url: URL(string: StrengthSync.address)!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])!)
}

struct StrengthSyncTests {
  @Test func `404 means sync is not open yet: quiet, and everything stays pending on the phone`() async {
    let (book, _) = finishedBook()
    let calls = Calls()
    let ex = await StrengthSync.exchange(book: book, token: "t") { r in
      _ = await calls.add(r)
      return answer(404, Data("<html>Not found</html>".utf8), type: "text/html")
    }
    #expect(ex.outcome == .notOpen)
    #expect(ex.taken.isEmpty && ex.feeds.isEmpty)
    #expect(await calls.requests.count == 1)
    var after = book
    after.apply(ex)
    #expect(after.pending == book.pending)
  }

  @Test func `no token: nothing is sent`() async {
    let (book, _) = finishedBook()
    let ex = await StrengthSync.exchange(book: book, token: nil) { _ in Issue.record("sent"); throw URLError(.badURL) }
    #expect(ex.outcome == .noToken)
  }

  @Test func `a full exchange: the upload is taken, the feed is read from the cursor, and the cursor becomes the server's rev`() async throws {
    let (book, _) = finishedBook()
    let calls = Calls()
    let reply = try example("example-upload-reply"), feed = try example("example-feed")
    let ex = await StrengthSync.exchange(book: book, token: "secret") { r in
      _ = await calls.add(r)
      return r.httpMethod == "POST" ? answer(200, reply) : answer(200, feed)
    }
    #expect(ex.outcome == .done(sent: 3, received: 3))
    let requests = await calls.requests
    #expect(requests.map(\.httpMethod) == ["POST", "GET"])
    #expect(requests[1].url?.query == "after=0")
    #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    var after = book
    after.apply(ex)
    #expect(after.pending.isEmpty)
    #expect(after.cursor == 3)
    // The server's example records are older than the phone's own, so the phone keeps its copies...
    #expect(after.session(book.sessions[0].id) == book.sessions[0])
    // ...and adds the ones it did not have.
    #expect(after.sessions.count == 2 && after.plans.count == 2)
  }

  @Test func `a record changed while its upload was on the way stays pending`() {
    var (book, id) = finishedBook()
    let marks = book.uploadBodies()[0].sent
    book.change(session: id, now: at(5000)) { $0.note = "Changed later" }
    book.sent(marks)
    #expect(book.pending.sessions == [id])
    #expect(book.pending.plans.isEmpty && book.pending.exercises.isEmpty)
  }

  @Test func `the server's newer copy replaces the phone's; an older one does not; the running workout is never replaced`() throws {
    var (book, id) = finishedBook()
    var theirs = try #require(book.session(id))
    theirs.note = "Trainer's note"
    theirs.updatedAt = at(9000)
    theirs.extra["rev"] = .number(12)
    var older = try #require(book.plans.first)
    older.name = "Old name"
    older.updatedAt = at(-9000)
    let runId = book.startSession(plan: nil, now: at(10_000))
    var runTheirs = try #require(book.session(runId))
    runTheirs.name = "From elsewhere"
    runTheirs.updatedAt = at(20_000)
    var feed = try Wire.decoder().decode(FeedBody.self, from: Data(#"{"ok":true,"schema":1,"rev":12,"exercises":[],"plans":[],"sessions":[]}"#.utf8))
    feed.sessions = [theirs, runTheirs]
    feed.plans = [older]
    book.take(feed)
    #expect(book.session(id)?.note == "Trainer's note")
    #expect(!book.pending.sessions.contains(id))
    #expect(book.plans.first?.name == "Chest and triceps")
    #expect(book.session(runId)?.name != "From elsewhere")
    #expect(book.cursor == 12)
    // The server's rev is not sent back.
    #expect(!String(decoding: book.uploadBodies()[0].body, as: UTF8.self).contains("\"rev\""))
  }

  @Test func `bodies stay under the size limit by splitting`() {
    var book = StrengthBook()
    for i in 0..<30 { book.saveCustom(name: "Exercise \(i)", equipment: .other, primary: [.full], secondary: [], kind: .reps, now: at(i)) }
    let bodies = book.uploadBodies(limit: 1200)
    #expect(bodies.count > 1)
    #expect(bodies.allSatisfy { $0.body.count <= 1200 })
    #expect(bodies.flatMap(\.sent).count == 30)
  }

  @Test func `a kept record that does not come back from the cursor is fetched again from 0`() async throws {
    var (book, id) = finishedBook()
    book.store.cursor = 50
    book.store.server = NavFitServer.host
    let calls = Calls()
    let empty = Data(#"{"ok":true,"schema":1,"rev":51,"exercises":[],"plans":[],"sessions":[]}"#.utf8)
    let keptReply = Data(#"{"ok":true,"schema":1,"rev":51,"accepted":{"exercises":1,"plans":1,"sessions":0},"kept":["\#(id)"]}"#.utf8)
    let ex = await StrengthSync.exchange(book: book, token: "t") { r in
      _ = await calls.add(r)
      if r.httpMethod == "POST" { return answer(200, keptReply) }
      return answer(200, empty)
    }
    let urls = await calls.requests.map { $0.url?.query }
    #expect(urls == [nil, "after=50", "after=0"])
    #expect(ex.feeds.count == 2)
  }

  @Test func `an upload is sent once more after a real failure, with the same body`() async throws {
    let (book, _) = finishedBook()
    let calls = Calls()
    let reply = try example("example-upload-reply"), feed = try example("example-feed")
    let ex = await StrengthSync.exchange(book: book, token: "t") { r in
      let n = await calls.add(r)
      if n == 1 { throw URLError(.networkConnectionLost) }
      return r.httpMethod == "POST" ? answer(200, reply) : answer(200, feed)
    }
    #expect(ex.outcome == .done(sent: 3, received: 3))
    let requests = await calls.requests
    #expect(requests.map(\.httpMethod) == ["POST", "POST", "GET"])
    #expect(requests[0].httpBody == requests[1].httpBody)
  }

  @Test(arguments: [(401, FeedProblem.tokenRefused), (413, FeedProblem.server(status: 413, message: nil)),
                    (400, FeedProblem.server(status: 400, message: "bad body"))])
  func `other answers keep the changes on the phone for later`(status: Int, problem: FeedProblem) async {
    let (book, _) = finishedBook()
    let ex = await StrengthSync.exchange(book: book, token: "t") { _ in
      answer(status, Data(#"{"ok":false,"error":"bad body"}"#.utf8))
    }
    if status == 413 {
      #expect(ex.outcome == .failed(.server(status: 413, message: "bad body")))
    } else {
      #expect(ex.outcome == .failed(problem))
    }
    #expect(ex.taken.isEmpty)
  }
}

// MARK: - A Watch workout never counts twice; a server with a new store never strands the phone

private func watchWorkout(_ id: String = "watch", from: Int = 30, to: Int = 2600) -> WorkoutItem {
  WorkoutItem(id: id, activity: 50, start: at(from), end: at(to), sourceName: "Workout", bundle: "com.apple.health.A1",
              device: "", energyKcal: 250.4, distanceMetres: nil, averageHeartRate: 112.3)
}

private func sessions(in body: Data) throws -> [Session] { try Wire.decoder().decode(FeedBody.self, from: body).sessions }

struct StrengthWatchPairingTests {
  // finishedBook() ends its session at at(2550).

  @Test func `a session finished before its Health workout exists is held back during the grace period`() throws {
    let (book, id) = finishedBook()
    #expect(book.waitingForWatch(book.session(id)!, now: at(2610)))
    let bodies = book.uploadBodies(now: at(2550 + 60))
    #expect(try bodies.flatMap { try sessions(in: $0.body) }.isEmpty)
    #expect(bodies.flatMap(\.sent).allSatisfy { $0.kind != .session })
    var after = book
    for b in bodies { after.sent(b.sent) }
    #expect(after.pending.sessions == [id])
  }

  @Test func `when the Watch workout appears the session is matched and sent with it`() throws {
    var (book, id) = finishedBook()
    let changed = book.pair(with: [watchWorkout()], since: at(-86_400), now: at(2620))
    #expect(changed == [id])
    let bodies = book.uploadBodies(now: at(2630))
    let sent = try #require(try bodies.flatMap { try sessions(in: $0.body) }.first)
    #expect(sent.healthWorkoutId == "watch" && sent.avgHeartRate == 112 && sent.energyKcal == 250)
    #expect(!book.waitingForWatch(book.session(id)!, now: at(2630)))
    // History shows the pair as one row at once.
    #expect(StrengthStats.history(sessions: book.sessions, workouts: [watchWorkout()]).map(\.id) == ["s-" + id])
  }

  @Test func `an unmatched session is sent once the grace period is over`() throws {
    let (book, _) = finishedBook()
    let sent = try book.uploadBodies(now: at(2550 + 601)).flatMap { try sessions(in: $0.body) }
    #expect(sent.count == 1 && sent[0].healthWorkoutId == nil)
  }

  @Test func `a late match updates the session and sends it again`() throws {
    var (book, id) = finishedBook()
    for b in book.uploadBodies(now: at(4000)) { book.sent(b.sent) }
    #expect(book.pending.isEmpty)
    // The Watch workout reaches Apple Health an hour later.
    book.pair(with: [watchWorkout()], since: at(-86_400), now: at(6000))
    #expect(book.pending.sessions == [id])
    let again = try book.uploadBodies(now: at(6010)).flatMap { try sessions(in: $0.body) }
    #expect(again.count == 1 && again[0].healthWorkoutId == "watch" && again[0].updatedAt > at(2551))
  }

  @Test func `a sync during the grace period sends the rest but not the session`() async throws {
    let (book, id) = finishedBook()
    let calls = Calls()
    let reply = try example("example-upload-reply"), feed = try example("example-feed")
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(2600)) { r in
      _ = await calls.add(r)
      return r.httpMethod == "POST" ? answer(200, reply) : answer(200, feed)
    }
    let posted = try #require(await calls.requests.first?.httpBody)
    #expect(try sessions(in: posted).isEmpty)
    var after = book
    after.apply(ex)
    #expect(after.pending.sessions == [id])
    #expect(after.pending.plans.isEmpty && after.pending.exercises.isEmpty)
  }
}

struct StrengthServerResetTests {
  private func syncedBook() -> StrengthBook {
    var (book, _) = finishedBook()
    for b in book.uploadBodies(now: at(9000)) { book.sent(b.sent) }
    book.store.cursor = 40
    book.store.server = NavFitServer.host
    return book
  }

  @Test func `a feed below the cursor: everything is sent again and read from 0, nothing local lost`() async throws {
    let book = syncedBook()
    #expect(book.pending.isEmpty)
    let calls = Calls()
    let low = Data(#"{"ok":true,"schema":1,"rev":3,"exercises":[],"plans":[],"sessions":[]}"#.utf8)
    let ok = Data(#"{"ok":true,"schema":1,"rev":3,"accepted":{"exercises":1,"plans":1,"sessions":1},"kept":[]}"#.utf8)
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(9000)) { r in
      _ = await calls.add(r)
      return r.httpMethod == "POST" ? answer(200, ok) : answer(200, low)
    }
    #expect(ex.reset)
    let requests = await calls.requests
    #expect(requests.map { "\($0.httpMethod ?? "") \($0.url?.query ?? "")" } == ["GET after=40", "POST ", "GET after=0"])
    let resent = try Wire.decoder().decode(FeedBody.self, from: try #require(requests[1].httpBody))
    #expect(resent.exercises.count == 1 && resent.plans.count == 1 && resent.sessions.count == 1)
    var after = book
    after.apply(ex)
    #expect(after.cursor == 3)
    #expect(after.pending.isEmpty)
    #expect(after.sessions == book.sessions && after.plans == book.plans && after.exercises == book.exercises)
  }

  @Test func `an upload reply below the cursor does the same`() async throws {
    var book = syncedBook()
    book.change(session: book.sessions[0].id, now: at(9100)) { $0.note = "Changed" }
    let calls = Calls()
    let low = Data(#"{"ok":true,"schema":1,"rev":3,"exercises":[],"plans":[],"sessions":[]}"#.utf8)
    let ok = Data(#"{"ok":true,"schema":1,"rev":3,"accepted":{"exercises":0,"plans":0,"sessions":1},"kept":[]}"#.utf8)
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(9200)) { r in
      _ = await calls.add(r)
      return r.httpMethod == "POST" ? answer(200, ok) : answer(200, low)
    }
    #expect(ex.reset)
    #expect(await calls.requests.map { $0.httpMethod ?? "" } == ["POST", "POST", "GET"])
    var after = book
    after.apply(ex)
    #expect(after.cursor == 3 && after.pending.isEmpty)
    #expect(after.session(book.sessions[0].id)?.note == "Changed")
  }

  @Test func `a record changed while everything was being sent again stays pending`() async {
    let book = syncedBook()
    let low = Data(#"{"ok":true,"schema":1,"rev":3,"exercises":[],"plans":[],"sessions":[]}"#.utf8)
    let ok = Data(#"{"ok":true,"schema":1,"rev":3,"kept":[]}"#.utf8)
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(9000)) { r in
      r.httpMethod == "POST" ? answer(200, ok) : answer(200, low)
    }
    var now = book
    now.change(session: now.sessions[0].id, now: at(9500)) { $0.note = "Typed meanwhile" }
    now.apply(ex)
    #expect(now.pending.sessions == [now.sessions[0].id])
    #expect(now.pending.plans.isEmpty)
  }
}

// MARK: - First contact with a new server: its workouts store starts empty

/// A workouts store like the server's (packages/core/src/workouts.ts): each stored record takes the next
/// revision, in the order exercises, plans, sessions; a GET returns every record above `after`.
private actor EmptyServer {
  private(set) var rev = 0
  private var records: [String: [String: [String: Any]]] = ["exercises": [:], "plans": [:], "sessions": [:]]
  private(set) var methods: [String] = []

  func handle(_ r: URLRequest) throws -> (Data, URLResponse) {
    methods.append("\(r.httpMethod ?? "") \(r.url?.query ?? "")")
    if r.httpMethod == "POST" {
      let body = try JSONSerialization.jsonObject(with: r.httpBody ?? Data()) as? [String: Any] ?? [:]
      var count = 0
      for kind in ["exercises", "plans", "sessions"] {
        for case var record as [String: Any] in body[kind] as? [Any] ?? [] {
          rev += 1
          record["rev"] = rev
          records[kind]?[record["id"] as? String ?? ""] = record
          count += 1
        }
      }
      return answer(200, try JSONSerialization.data(withJSONObject: ["ok": true, "schema": 1, "rev": rev, "kept": [String]()]))
    }
    let after = Int(URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "after" }?.value ?? "0") ?? 0
    var out: [String: Any] = ["ok": true, "schema": 1, "rev": rev]
    for kind in ["exercises", "plans", "sessions"] {
      out[kind] = (records[kind] ?? [:]).values.filter { ($0["rev"] as? Int ?? 0) > after }.sorted { ($0["rev"] as? Int ?? 0) < ($1["rev"] as? Int ?? 0) }
    }
    return answer(200, try JSONSerialization.data(withJSONObject: out))
  }

  func ids(_ kind: String) -> Set<String> { Set(records[kind]?.keys.map { $0 } ?? []) }
}

struct StrengthFirstContactTests {
  /// Two plans, two custom exercises and two finished sessions, every one of them sent to the server long ago.
  private func bookFromTheMac(cursor: Int) -> StrengthBook {
    var (book, planId, _) = planBook()
    _ = book.saveCustom(name: "Zercher Squat", equipment: .barbell, primary: [.quads], secondary: [.core], kind: .weightReps, now: at(-400))
    var second = book.plans[0]
    second.core.id = StrengthBook.newId()
    second.name = "Legs"
    book.savePlan(second, now: at(-300))
    for start in [0, 4000] {
      let id = book.startSession(plan: planId, now: at(start))
      book.change(session: id, now: at(start + 1800)) { s in s.finish(effort: 6, now: at(start + 1800)) }
    }
    for b in book.uploadBodies(now: at(90_000)) { book.sent(b.sent) }
    book.store.cursor = cursor
    return book
  }

  private func expectEverything(on server: EmptyServer, from book: StrengthBook) async {
    #expect(await server.ids("plans") == Set(book.plans.map(\.id)))
    #expect(await server.ids("exercises") == Set(book.customExercises.map(\.id)))
    #expect(await server.ids("sessions") == Set(book.sessions.map(\.id)))
  }

  @Test(arguments: [0, 1, 2, 40])
  func `first contact with an empty store uploads every plan, custom exercise and session`(cursor: Int) async throws {
    let book = bookFromTheMac(cursor: cursor)
    #expect(book.pending.isEmpty && book.server == nil)
    #expect(book.plans.count == 2 && book.customExercises.count == 2 && book.sessions.count == 2)
    let server = EmptyServer()
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(90_000)) { try await server.handle($0) }
    #expect(ex.outcome == .done(sent: 6, received: 6))
    #expect(ex.reset)
    await expectEverything(on: server, from: book)
    var after = book
    after.apply(ex)
    #expect(after.pending.isEmpty)
    #expect(after.cursor == 6)
    #expect(after.server == NavFitServer.host)
    // Nothing local was lost or doubled.
    #expect(after.plans.count == 2 && after.customExercises.count == 2 && after.sessions.count == 2)

    // The next sync is an ordinary one: nothing to send, the feed read from the new cursor.
    let next = await StrengthSync.exchange(book: after, token: "t", now: at(90_100)) { try await server.handle($0) }
    #expect(next.outcome == .done(sent: 0, received: 0))
    #expect(!next.reset)
    #expect(await server.methods.last == "GET after=6")
  }

  @Test func `a phone that never synced sends everything on first contact too`() async throws {
    let (book, _) = finishedBook()
    #expect(book.cursor == 0 && !book.pending.isEmpty)
    let server = EmptyServer()
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(9000)) { try await server.handle($0) }
    #expect(ex.outcome == .done(sent: 3, received: 3))
    await expectEverything(on: server, from: book)
  }

  @Test func `a 404 from the server stays quiet and leaves the store unmarked, so the next sync starts over`() async {
    let book = bookFromTheMac(cursor: 40)
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(90_000)) { _ in
      answer(404, Data("Not found".utf8), type: "text/plain")
    }
    #expect(ex.outcome == .notOpen)
    var after = book
    after.apply(ex)
    #expect(after.server == nil && after.cursor == 40)
  }

  @Test func `the server mark is saved with the store and read back`() throws {
    var book = bookFromTheMac(cursor: 6)
    book.store.server = NavFitServer.host
    let (back, _) = try StrengthFile.decode(try StrengthFile.encode(book))
    #expect(back.server == NavFitServer.host)
    #expect(back == book)
  }
}
