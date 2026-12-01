import Foundation
import Testing

// "Add what you did, afterwards" (addendum 1 of the workouts contract): the request and answer shapes,
// sending a description once, picking up its answer when the revision moves, withdrawing it, saving
// one session from it, History, "Log a past workout", the past-workout editor, editing later, and
// matching the answer's names to the library.

private final class BundleToken {}

private func example(_ name: String) throws -> Data {
  let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"))
  return try Data(contentsOf: url)
}

private func json(_ data: Data) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: data) }

private let plusOne = TimeZone(secondsFromGMT: 3600)!
/// 2026-11-29 16:23 in Berlin, the start of the example's Cross training.
private let start = Wire.date("2026-11-29T16:23:00+01:00")!
private let end = Wire.date("2026-11-29T17:15:00+01:00")!
private let later = Wire.date("2026-11-30T05:20:00+01:00")!
private func at(_ seconds: Int) -> Date { later.addingTimeInterval(TimeInterval(seconds)) }

private let healthId = "0A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D"
private let crossTraining = WorkoutItem(id: healthId, activity: 11, start: start, end: end, sourceName: "Workout App", bundle: "com.example.workouts",
                                        device: "", energyKcal: 412.4, distanceMetres: nil, averageHeartRate: 131.6)
private let exampleText = "Cross training: 5 rounds of 10 kettlebell swings at 24 kg, 10 burpees and a 200 m row, then 3 sets of 8 pull-ups and a 2 minute plank"

private actor Calls {
  var requests: [URLRequest] = []
  func add(_ r: URLRequest) -> Int { requests.append(r); return requests.count }
}

private func answer(_ status: Int, _ body: Data, type: String = "application/json") -> (Data, URLResponse) {
  (body, HTTPURLResponse(url: URL(string: StrengthSync.address)!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])!)
}

private func reply(rev: Int, describe: Int? = 1) -> Data {
  let counts = describe.map { ", \"describe\": \($0)" } ?? ""
  return Data("{\"ok\": true, \"schema\": 1, \"rev\": \(rev), \"accepted\": {\"exercises\": 0, \"plans\": 0, \"sessions\": 0\(counts)}, \"kept\": []}".utf8)
}

/// The GET answer with one description in it: the example's ready answer, or the same record in another state.
private func feed(_ id: String, rev: Int, state: String, updatedAt: String = "2026-11-30T05:20:00+01:00", extra: (inout [String: JSONValue]) -> Void = { _ in }) throws -> Data {
  var top = try #require(try json(example("example-describe-ready")).objectValue)
  var d = try #require(top["descriptions"]?.arrayValue?.first?.objectValue)
  d["id"] = .string(id)
  d["rev"] = .number(Double(rev))
  d["state"] = .string(state)
  d["updatedAt"] = .string(updatedAt)
  if state != "ready" { d["result"] = nil }
  if state == "failed" { d["reason"] = .string("Waiting for the AI allowance; it retries by itself") }
  extra(&d)
  top["descriptions"] = .array([.object(d)])
  top["rev"] = .number(Double(rev))
  return try JSONEncoder().encode(JSONValue.object(top))
}

/// A book whose cursor belongs to this server, holding one description of the Cross training, sent or not.
private func describedBook(sent: Bool = false) -> (StrengthBook, String) {
  var book = StrengthBook()
  book.store.server = NavFitServer.host
  let id = book.describe(exampleText, target: .health(crossTraining), now: later)!
  if sent { book.sent([SentMark(kind: .describe, id: id, updatedAt: book.description(id)!.updatedAt)]) }
  return (book, id)
}

/// The book after the server answered the description with the example's ready answer.
private func readyBook() throws -> (StrengthBook, String) {
  var (book, id) = describedBook(sent: true)
  book.take(try Wire.decoder().decode(FeedBody.self, from: feed(id, rev: 9, state: "ready")))
  return (book, id)
}

private struct UploadProbe: Decodable { var describe: [WorkoutDescription] }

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

final class SpyNotifier: RestNotifier {
  var scheduled: [String] = []
  func schedule(id: String, at: Date, title: String, body: String) { scheduled.append(id) }
  func cancel(id: String) {}
}

// MARK: - Contract

struct DescribeContractTests {
  @Test func `the two new example files decode`() throws {
    let upload = try Wire.decoder().decode(UploadProbe.self, from: example("example-describe-upload"))
    #expect(upload.describe.count == 1)
    #expect(upload.describe[0].healthWorkoutId == healthId && upload.describe[0].activity == "Cross Training")
    #expect(upload.describe[0].startedAt == start && upload.describe[0].endedAt == end)

    let ready = try Wire.decoder().decode(FeedBody.self, from: example("example-describe-ready"))
    #expect(ready.rev == 9 && ready.descriptions.count == 1)
    let d = ready.descriptions[0]
    #expect(d.extra["rev"] == .number(9))
    guard case .ready(let result) = d.phase else { Issue.record("not ready"); return }
    #expect(result.items.map(\.exerciseName) == ["Kettlebell Swing", "Burpee", "Rowing Machine", "Pull-up", "Plank"])
    #expect(result.items[0].sets.count == 5 && result.items[0].sets[0].kg == 24 && result.items[0].sets[0].reps == 10)
    #expect(result.items[2].sets[0].seconds == 50 && result.items[2].note == "200 m a round")
    #expect(result.confidenceWords == "Fairly sure")
    #expect(d.rowLine == "Ready to check")
  }

  @Test func `the three old example files still decode, and an old upload goes out exactly as before`() throws {
    let old = try Wire.decoder().decode(FeedBody.self, from: example("example-feed"))
    #expect(old.descriptions.isEmpty && old.sessions.count == 1)
    let upload = try Wire.decoder().decode(FeedBody.self, from: example("example-upload"))
    let again = try Wire.encoder(timeZone: plusOne).encode(UploadBody(exercises: upload.exercises, plans: upload.plans, sessions: upload.sessions))
    #expect(try json(again) == json(example("example-upload")))
    #expect(!String(decoding: again, as: UTF8.self).contains("describe"))
    let r = try Wire.decoder().decode(WorkoutUploadReply.self, from: example("example-upload-reply"))
    #expect(r.ok && r.accepted?.describe == nil)
  }

  @Test func `the example upload comes back out exactly as it went in`() throws {
    let original = try example("example-describe-upload")
    let decoded = try Wire.decoder().decode(UploadProbe.self, from: original)
    let again = try Wire.encoder(timeZone: plusOne).encode(UploadBody(describe: decoded.describe))
    #expect(try json(again) == json(original))
  }

  @Test func `the phone's own description upload has the example's shape`() throws {
    let (book, id) = describedBook()
    let bodies = book.uploadBodies(timeZone: plusOne, now: later)
    #expect(bodies.count == 1)
    let body = try #require(bodies.first?.body)
    var mine: [String: Set<String>] = [:]
    var theirs: [String: Set<String>] = [:]
    keySets(try json(body), into: &mine)
    keySets(try json(example("example-describe-upload")), into: &theirs)
    #expect(mine == theirs, "keys differ: \(mine) against \(theirs)")
    let text = String(decoding: body, as: UTF8.self)
    #expect(text.contains("\"startedAt\":\"2026-11-29T16:23:00+01:00\""))
    #expect(text.contains("\"endedAt\":\"2026-11-29T17:15:00+01:00\""))
    #expect(text.contains("\"healthWorkoutId\":\"\(healthId)\""))
    #expect(text.contains("\"id\":\"\(id)\""))
    #expect(!text.contains("null") && !text.contains("\"state\"") && !text.contains("\"rev\""))
  }

  @Test func `fields the phone does not know are kept at every depth of a description`() throws {
    var (book, id) = describedBook(sent: true)
    book.take(try Wire.decoder().decode(FeedBody.self, from: feed(id, rev: 9, state: "ready") { d in
      d["workerVersion"] = .string("w2")
      guard case .object(var result)? = d["result"], case .array(var items)? = result["items"], case .object(var item) = items[0],
            case .array(var sets)? = item["sets"], case .object(var set) = sets[0] else { return }
      set["tempo"] = .string("fast")
      sets[0] = .object(set)
      item["sets"] = .array(sets)
      item["cue"] = .string("hips")
      items[0] = .object(item)
      result["items"] = .array(items)
      result["model"] = .string("opus")
      d["result"] = .object(result)
    }))
    // Through the store on disk and back.
    let again = try StrengthFile.decode(StrengthFile.encode(book)).book
    let d = try #require(again.description(id))
    #expect(d.extra["workerVersion"] == .string("w2"))
    guard case .ready(let result) = d.phase else { Issue.record("not ready"); return }
    #expect(result.extra["model"] == .string("opus"))
    #expect(result.items[0].extra["cue"] == .string("hips"))
    #expect(result.items[0].sets[0].extra["tempo"] == .string("fast"))
    // Going back up, the server's own fields stay behind and the user's own unknown ones go with it.
    var withdrawn = again
    withdrawn.withdraw(id, now: at(60))
    let up = try json(try #require(withdrawn.uploadBodies(timeZone: plusOne, now: at(60)).first?.body))
    let sent = try #require(up.objectValue?["describe"]?.arrayValue?.first?.objectValue)
    #expect(sent["workerVersion"] == .string("w2") && sent["deleted"] == .bool(true))
    #expect(sent["state"] == nil && sent["result"] == nil && sent["rev"] == nil && sent["reason"] == nil)
  }
}

// MARK: - Sending and the answer

struct DescribeSyncTests {
  @Test func `a description is sent once, then only read from the cursor`() async throws {
    let (book, id) = describedBook()
    let calls = Calls()
    let working = try feed(id, rev: 8, state: "working")
    let ex = await StrengthSync.exchange(book: book, token: "t", now: later) { r in
      _ = await calls.add(r)
      return r.httpMethod == "POST" ? answer(200, reply(rev: 8)) : answer(200, working)
    }
    #expect(ex.outcome == .done(sent: 1, received: 1))
    var after = book
    after.apply(ex)
    #expect(after.pending.isEmpty)
    #expect(after.cursor == 8)
    #expect(after.description(id)?.phase == .working && after.description(id)?.core.state == "working")
    #expect(after.description(id)?.text == exampleText)
    let first = await calls.requests
    #expect(first.map(\.httpMethod) == ["POST", "GET"])
    let posted = try json(try #require(first[0].httpBody))
    #expect(posted.objectValue?["describe"]?.arrayValue?.count == 1)

    // The next look sends nothing and reads from 8.
    let again = Calls()
    let ex2 = await StrengthSync.exchange(book: after, token: "t", now: at(10)) { r in
      _ = await again.add(r)
      return answer(200, working)
    }
    var after2 = after
    after2.apply(ex2)
    #expect(await again.requests.map(\.httpMethod) == ["GET"])
    #expect(await again.requests.first?.url?.query == "after=8")
    #expect(after2.description(id)?.phase == .working)
  }

  @Test func `a description survives a kill and a relaunch as working`() throws {
    let (book, id) = describedBook()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("describe-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try StrengthFile.save(book, to: url)
    let (back, note) = StrengthFile.load(url)
    #expect(note == nil)
    #expect(back == book)
    #expect(back.description(id)?.phase == .working && back.hasWorkingDescription)
    #expect(back.pending.describe == [id])
    #expect(back.description(id)?.rowLine == "Working it out...")
  }

  @Test func `a store written before descriptions existed still opens`() throws {
    let old = Data(#"{"storeVersion": 2, "schema": 1, "cursor": 3, "pending": {"exercises": [], "plans": [], "sessions": ["a"]}, "exercises": [], "plans": [], "sessions": []}"#.utf8)
    let book = try StrengthFile.decode(old).book
    #expect(book.descriptions.isEmpty && book.pending.sessions == ["a"] && book.pending.describe.isEmpty && book.cursor == 3)
  }

  @Test func `its answer is picked up when the revision moves`() async throws {
    var (book, id) = describedBook(sent: true)
    book.take(try Wire.decoder().decode(FeedBody.self, from: feed(id, rev: 8, state: "working")))
    #expect(book.cursor == 8 && book.hasWorkingDescription)
    let calls = Calls()
    let ready = try feed(id, rev: 9, state: "ready")
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(30)) { r in
      _ = await calls.add(r)
      return answer(200, ready)
    }
    book.apply(ex)
    #expect(await calls.requests.first?.url?.query == "after=8")
    #expect(book.cursor == 9)
    #expect(!book.hasWorkingDescription)
    guard case .ready(let result) = book.description(id)?.phase else { Issue.record("not ready"); return }
    #expect(result.items.count == 5)
    #expect(book.description(id)?.rowLine == "Ready to check")
  }

  @Test func `a failure gives its plain reason, and Try again asks once more with the same id`() throws {
    var (book, id) = describedBook(sent: true)
    book.take(try Wire.decoder().decode(FeedBody.self, from: feed(id, rev: 8, state: "failed")))
    #expect(book.description(id)?.phase == .failed("Waiting for the AI allowance; it retries by itself"))
    let before = try #require(book.description(id)?.updatedAt)
    book.retry(id, now: at(100))
    #expect(book.description(id)?.phase == .working)
    #expect(try #require(book.description(id)?.updatedAt) > before)
    #expect(book.pending.describe == [id])
    // The server's older failed copy does not undo the new ask.
    book.take(try Wire.decoder().decode(FeedBody.self, from: feed(id, rev: 8, state: "failed")))
    #expect(book.description(id)?.phase == .working)
  }

  @Test func `a withdrawn description disappears and the server's older copy does not bring it back`() throws {
    var (book, id) = try readyBook()
    book.withdraw(id, now: at(60))
    #expect(book.liveDescriptions.isEmpty && !book.hasWorkingDescription)
    #expect(StrengthStats.history(sessions: book.sessions, workouts: [crossTraining], descriptions: book.descriptions)
      == [.health(crossTraining, described: nil)])
    let body = try json(try #require(book.uploadBodies(timeZone: plusOne, now: at(60)).first?.body))
    #expect(body.objectValue?["describe"]?.arrayValue?.first?.objectValue?["deleted"] == .bool(true))
    book.take(try Wire.decoder().decode(FeedBody.self, from: feed(id, rev: 10, state: "ready")))
    #expect(book.description(id)?.isDeleted == true)
    #expect(book.pending.describe == [id])
  }

  @Test func `a server that does not count describe has not taken it: it stays pending`() async throws {
    let (book, id) = describedBook()
    let ex = await StrengthSync.exchange(book: book, token: "t", now: later) { r in
      r.httpMethod == "POST" ? answer(200, reply(rev: 8, describe: nil)) : answer(200, Data(#"{"ok": true, "schema": 1, "rev": 8, "exercises": [], "plans": [], "sessions": []}"#.utf8))
    }
    var after = book
    after.apply(ex)
    #expect(after.pending.describe == [id])
    #expect(after.description(id)?.phase == .working)
  }

  @Test func `at most five descriptions go in one body`() throws {
    var book = StrengthBook()
    for i in 0..<7 {
      book.describe("\(i) sets of push-ups", target: .picked(start: start.addingTimeInterval(Double(i) * -86_400), minutes: 30, name: nil), now: later)
    }
    let bodies = book.uploadBodies(now: later)
    let counts = try bodies.map { try json($0.body).objectValue?["describe"]?.arrayValue?.count ?? 0 }
    #expect(counts == [5, 2])
  }
}

// MARK: - Saving, discarding, History

struct DescribeSaveTests {
  @Test func `Save makes exactly one session with the Health workout's times, every set done, and withdraws the description`() throws {
    var (book, id) = try readyBook()
    guard case .ready(let result) = book.description(id)!.phase else { Issue.record("not ready"); return }
    let target = PastTarget.health(crossTraining)
    var draft = PastDraft.from(book.description(id)!, result: result, target: target, custom: book.customExercises, now: at(100))
    draft.session.setReps(SetRef(item: 3, set: 2), 7)
    let sid = try book.savePast(draft, target: target, describedFrom: id, now: at(120))
    #expect(book.sessions.count == 1)
    let s = try #require(book.session(sid))
    #expect(s.startedAt == start && s.endedAt == end)
    #expect(s.healthWorkoutId == healthId && s.avgHeartRate == 132 && s.energyKcal == 412)
    #expect(s.describedFrom == id && s.extra["describedFrom"] == .string(id))
    #expect(s.items.flatMap(\.sets).allSatisfy { $0.done })
    #expect(s.items.flatMap(\.sets).count == 19)
    #expect(s.items[3].sets[2].reps == 7)
    #expect(s.name == "Cross training" && s.device == "iphone" && s.isRunning == false)
    #expect(s.items.map(\.exerciseId) == ["ex.kettlebell-swing", "ex.burpee", "ex.rowing-machine", "ex.pull-up", "ex.plank"])
    #expect(s.items.prefix(3).allSatisfy { $0.supersetGroup == "A" } && s.items[3].supersetGroup == nil)
    #expect(book.description(id)?.isDeleted == true)
    #expect(book.pending.sessions == [sid] && book.pending.describe == [id])
    // Saving the same draft again changes the same session, never a second one.
    _ = try book.savePast(draft, target: target, describedFrom: id, now: at(130))
    #expect(book.sessions.count == 1)
    // The session and the withdrawal travel in one body; the session carries describedFrom.
    let body = try json(try #require(book.uploadBodies(timeZone: plusOne, now: at(200)).first?.body)).objectValue
    #expect(body?["sessions"]?.arrayValue?.first?.objectValue?["describedFrom"] == .string(id))
    #expect(body?["describe"]?.arrayValue?.first?.objectValue?["deleted"] == .bool(true))
    // A session with an Apple Health workout is sent at once (never held back) and adds nothing to Strain.
    #expect(!StrengthSync.isHeldBack(s, now: end.addingTimeInterval(60)))
    #expect(target.strainMinutes == 0)
  }

  @Test func `Discard withdraws the description and saves nothing`() throws {
    var (book, id) = try readyBook()
    book.withdraw(id, now: at(60))
    #expect(book.sessions.isEmpty)
    #expect(book.description(id)?.isDeleted == true && book.pending.describe == [id])
  }

  @Test func `a workout already saved on the other phone is not saved twice`() throws {
    var (book, id) = try readyBook()
    var other = PastDraft.empty(.health(crossTraining), now: at(0))
    other.add(book.newItem(for: "ex.plank", in: nil)!)
    _ = try book.savePast(other, target: .health(crossTraining), now: at(10))
    guard case .ready(let result) = book.description(id)!.phase else { Issue.record("not ready"); return }
    let draft = PastDraft.from(book.description(id)!, result: result, target: .health(crossTraining), custom: [], now: at(20))
    #expect(throws: StrengthBook.PastProblem.alreadySaved(other.session.id)) {
      try book.savePast(draft, target: .health(crossTraining), describedFrom: id, now: at(30))
    }
    #expect(book.sessions.count == 1)
  }

  @Test func `one History row for the Health workout with its session, before and after sync from the other phone`() throws {
    // This phone: the answer is ready, so the Health workout's row carries it.
    var (phone, id) = try readyBook()
    let ready = try #require(phone.description(id))
    #expect(StrengthStats.history(sessions: phone.sessions, workouts: [crossTraining], descriptions: phone.descriptions)
      == [.health(crossTraining, described: ready)])
    // The other phone saves it.
    var other = phone
    guard case .ready(let result) = ready.phase else { Issue.record("not ready"); return }
    let draft = PastDraft.from(ready, result: result, target: .health(crossTraining), custom: [], now: at(100))
    let sid = try other.savePast(draft, target: .health(crossTraining), describedFrom: id, now: at(120))
    let rows = StrengthStats.history(sessions: other.sessions, workouts: [crossTraining], descriptions: other.descriptions)
    #expect(rows.count == 1 && rows.first == .session(other.session(sid)!, health: crossTraining))

    // Its session reaches this phone before the withdrawal does: still one row, the session's.
    let session = try #require(other.session(sid))
    let sessionJSON = try JSONDecoder().decode(JSONValue.self, from: Wire.encoder().encode(session))
    let onlySession = try JSONEncoder().encode(JSONValue.object(["ok": .bool(true), "schema": .number(1), "rev": .number(10), "exercises": .array([]),
                                                                  "plans": .array([]), "sessions": .array([sessionJSON])]))
    phone.take(try Wire.decoder().decode(FeedBody.self, from: onlySession))
    var mine = StrengthStats.history(sessions: phone.sessions, workouts: [crossTraining], descriptions: phone.descriptions)
    #expect(mine.count == 1 && mine.first?.id == "s-" + sid)
    // Then the withdrawal: still one row.
    let tomb = try feed(id, rev: 11, state: "ready", updatedAt: Wire.text(try #require(other.description(id)?.updatedAt), timeZone: plusOne)) { $0["deleted"] = .bool(true) }
    phone.take(try Wire.decoder().decode(FeedBody.self, from: tomb))
    mine = StrengthStats.history(sessions: phone.sessions, workouts: [crossTraining], descriptions: phone.descriptions)
    #expect(mine.count == 1 && mine.first?.id == "s-" + sid)
    #expect(phone.liveDescriptions.isEmpty)
  }

  @Test func `a past workout described without a Health workout has its own row until it is saved`() throws {
    var book = StrengthBook()
    let target = PastTarget.picked(start: start, minutes: 45, name: "Garage session")
    let described = book.describe("3 sets of 10 goblet squats at 20 kg", target: target, now: later)
    let id = try #require(described)
    let rows = StrengthStats.history(sessions: book.sessions, workouts: [], descriptions: book.descriptions)
    #expect(rows.map(\.id) == ["d-" + id])
    var draft = PastDraft.empty(target, now: at(0))
    draft.add(book.newItem(for: "ex.goblet-squat", in: nil)!)
    let sid = try book.savePast(draft, target: target, describedFrom: id, now: at(10))
    #expect(StrengthStats.history(sessions: book.sessions, workouts: [], descriptions: book.descriptions).map(\.id) == ["s-" + sid])
  }
}

// MARK: - Log a past workout

struct LogPastTests {
  @Test func `a past workout with no Health workout counts towards Strain by its length`() throws {
    var book = StrengthBook()
    let target = PastTarget.picked(start: start, minutes: 50, name: "  ")
    #expect(target.healthWorkoutId == nil && target.strainMinutes == 50)
    #expect(PastTarget.overlapping(start: target.startedAt, end: target.endedAt, among: [], sessions: []) == nil)
    var draft = PastDraft.empty(target, now: at(0))
    draft.add(book.newItem(for: "ex.bench-press-barbell", in: nil)!)
    let sid = try book.savePast(draft, target: target, now: at(10))
    let s = try #require(book.session(sid))
    #expect(s.healthWorkoutId == nil && s.avgHeartRate == nil)
    #expect(s.endedAt!.timeIntervalSince(s.startedAt) == 50 * 60)
    #expect(s.name == "Afternoon workout")
    #expect(StrengthStats.totals(s).totalSeconds == 3000)
  }

  @Test func `an overlapping Health workout is offered, and attaching sets its id, times, heart rate and energy`() throws {
    var book = StrengthBook()
    // The user picked 16:30 for 45 minutes; the Cross training ran 16:23 to 17:15.
    let offer = try #require(PastTarget.overlapping(start: start.addingTimeInterval(420), end: start.addingTimeInterval(420 + 2700),
                                                    among: [crossTraining], sessions: []))
    #expect(offer.id == healthId)
    var target = PastTarget.health(offer)
    target.name = "Garage circuit"
    var draft = PastDraft.empty(target, now: at(0))
    draft.add(book.newItem(for: "ex.burpee", in: nil)!)
    let sid = try book.savePast(draft, target: target, now: at(10))
    let s = try #require(book.session(sid))
    #expect(s.healthWorkoutId == healthId && s.startedAt == start && s.endedAt == end && s.avgHeartRate == 132)
    #expect(target.strainMinutes == 0)
    // A Health workout that already has a session is not offered again.
    #expect(PastTarget.overlapping(start: start, end: end, among: [crossTraining], sessions: book.sessions) == nil)
  }

  @Test func `kept apart from an overlapping Health workout, it is never paired with it later`() throws {
    var book = StrengthBook()
    var target = PastTarget.picked(start: start, minutes: 52, name: "Garage")
    target.keepApart = true
    var draft = PastDraft.empty(target, now: at(0))
    draft.add(book.newItem(for: "ex.burpee", in: nil)!)
    let sid = try book.savePast(draft, target: target, now: at(10))
    #expect(book.session(sid)?.keepsApart == true)
    #expect(book.pair(with: [crossTraining], since: start.addingTimeInterval(-86_400), now: at(20)).isEmpty)
    #expect(book.session(sid)?.healthWorkoutId == nil)
    #expect(!StrengthSync.isHeldBack(book.session(sid)!, now: end.addingTimeInterval(30)))
  }
}

// MARK: - The past-workout editor

struct PastEditorTests {
  @Test func `the past-workout editor never starts a timer, a rest alarm or a Watch session`() throws {
    var book = StrengthBook()
    let target = PastTarget.health(crossTraining)
    var draft = PastDraft.empty(target, now: at(0))
    draft.add(book.newItem(for: "ex.kettlebell-swing", in: nil)!)
    draft.add(book.newItem(for: "ex.plank", in: nil)!)
    draft.session.setKg(SetRef(item: 0, set: 2), 24)
    draft.session.setReps(SetRef(item: 0, set: 2), 10)
    draft.session.addPastSet(item: 0)
    draft.session.setSeconds(SetRef(item: 1, set: 0), 120)
    draft.session.toggleLink(0)
    draft.session.toggleWarmup(SetRef(item: 0, set: 1))
    // Nothing in the draft ever runs.
    #expect(draft.session.runningSet == nil && draft.session.rest == nil)
    #expect(draft.session.items.flatMap(\.sets).allSatisfy { $0.done && $0.startedAt == nil && $0.endedAt == nil && $0.restTakenSeconds == nil })
    #expect(draft.session.items[0].sets[3].kg == 24 && draft.session.items[0].sets[3].reps == 10)
    let sid = try book.savePast(draft, target: target, now: at(10))
    let s = try #require(book.session(sid))
    #expect(book.running == nil)
    #expect(s.phase == .complete && s.rest == nil)
    let spy = SpyNotifier()
    RestAlarm.update(s, now: start.addingTimeInterval(60), notifier: spy)
    #expect(spy.scheduled.isEmpty)
    #expect(RestAlarm.wanted(s, now: start) == nil)
    // A Watch workout follows only a running session; this one is finished and was never started.
    #expect(!s.isRunning && s.device == "iphone")
  }

  @Test func `editing a saved workout changes its sets, sends it again, and the records follow`() throws {
    var book = StrengthBook()
    let first = PastTarget.picked(start: start.addingTimeInterval(-7 * 86_400), minutes: 40, name: nil)
    var a = PastDraft.empty(first, now: at(0))
    a.add(book.newItem(for: "ex.bench-press-barbell", in: nil)!)
    for j in 0..<3 { a.session.setKg(SetRef(item: 0, set: j), 80); a.session.setReps(SetRef(item: 0, set: j), 8) }
    _ = try book.savePast(a, target: first, now: at(0))
    let second = PastTarget.picked(start: start, minutes: 40, name: nil)
    var b = PastDraft.empty(second, now: at(10))
    b.add(book.newItem(for: "ex.bench-press-barbell", in: nil)!)
    let sid = try book.savePast(b, target: second, now: at(10))
    #expect(StrengthStats.records(book.session(sid)!, history: book.sessions).isEmpty)
    book.sent([SentMark(kind: .session, id: sid, updatedAt: book.session(sid)!.updatedAt)])
    let before = book.session(sid)!.updatedAt

    var edit = PastDraft(session: book.session(sid)!)
    edit.session.setKg(SetRef(item: 0, set: 0), 85)
    edit.session.addPastSet(item: 0)
    book.saveEdit(edit, now: at(100))
    let s = try #require(book.session(sid))
    #expect(s.updatedAt > before && book.pending.sessions.contains(sid))
    #expect(s.items[0].sets.count == 4 && s.items[0].sets[3].done && s.items[0].sets[3].startedAt == nil)
    #expect(StrengthStats.records(s, history: book.sessions).contains { $0.kind == .heaviest && $0.value == 85 })
    #expect(StrengthStats.progress("ex.bench-press-barbell", sessions: book.sessions).last?.bestText == "85 kg x 8")
  }

  @Test func `an exercise NavFit could not match is new: pick one from the library, or keep it as the user's own`() throws {
    var (book, id) = try readyBook()
    guard case .ready(var result) = book.description(id)!.phase else { Issue.record("not ready"); return }
    result.items.append(DescribeItem(DescribeItemCore(exerciseName: "Wall Ball", equipment: "other", supersetGroup: nil, note: nil, sets: [
      DescribeSet(DescribeSetCore(kind: "work", kg: 9, reps: 15, seconds: nil)), DescribeSet(DescribeSetCore(kind: "work", kg: 9, reps: 15, seconds: nil)),
    ])))
    result.items.append(DescribeItem(DescribeItemCore(exerciseName: "Sandbag Carry", equipment: "other", supersetGroup: nil, note: nil, sets: [
      DescribeSet(DescribeSetCore(kind: "work", kg: nil, reps: nil, seconds: 40)),
    ])))
    let target = PastTarget.health(crossTraining)
    var draft = PastDraft.from(book.description(id)!, result: result, target: target, custom: book.customExercises, now: at(0))
    #expect(draft.newExercises.count == 2)
    let wall = draft.session.items[5], carry = draft.session.items[6]
    #expect(draft.newExercises[wall.id] == NewExercise(name: "Wall Ball", equipment: .other, kind: .weightReps))
    #expect(draft.newExercises[carry.id]?.kind == .duration)
    // The carry is picked from the library; the wall ball is kept as the user's own.
    draft.pick(ExerciseLibrary.byId["ex.farmers-carry"]!, forItem: carry.id)
    draft.newExercises[wall.id]?.kept = true
    let sid = try book.savePast(draft, target: target, describedFrom: id, now: at(10))
    let s = try #require(book.session(sid))
    #expect(s.items[6].exerciseId == "ex.farmers-carry" && s.items[6].exerciseName == "Farmer's Carry")
    let custom = try #require(book.customExercises.first)
    #expect(book.customExercises.count == 1)
    #expect(custom.name == "Wall Ball" && custom.equipment == "other" && custom.exerciseKind == .weightReps && custom.custom == true)
    #expect(s.items[5].exerciseId == custom.id && s.items[5].equipment == "other")
    #expect(book.pending.exercises == [custom.id])
  }
}

// MARK: - Matching names to the library

struct ExerciseMatchTests {
  @Test func `the five items of the example answer match the library, written out for main`() throws {
    let ready = try Wire.decoder().decode(FeedBody.self, from: example("example-describe-ready"))
    guard case .ready(let result) = ready.descriptions[0].phase else { Issue.record("not ready"); return }
    let found = result.items.map { ExerciseMatch.find($0.exerciseName, equipment: $0.equipment, custom: []) }
    #expect(found.map { $0?.exercise.id } == ["ex.kettlebell-swing", "ex.burpee", "ex.rowing-machine", "ex.pull-up", "ex.plank"])
    #expect(found.map { $0?.how } == [.exact, .exact, .exact, .exact, .exact])
    let lines = zip(result.items, found).map { item, f in
      "\(item.exerciseName) (\(item.equipment ?? "-")) -> \(f.map { "\($0.exercise.id) \"\($0.exercise.name)\" by \($0.how.rawValue)" } ?? "no match: New exercise")"
    }
    #expect(lines.count == result.items.count)
  }

  @Test(arguments: [
    ("Kettlebell Swing", nil, "ex.kettlebell-swing", ExerciseMatch.How.exact),
    ("kettlebell swing", nil, "ex.kettlebell-swing", .folded),
    ("Kettlebell Swings", nil, "ex.kettlebell-swing", .variant),
    ("KB swings", nil, "ex.kettlebell-swing", .variant),
    ("Swings", "kettlebell", "ex.kettlebell-swing", .words),
    ("pull up", nil, "ex.pull-up", .folded),
    ("Pull ups", nil, "ex.pull-up", .variant),
    ("pullups", nil, "ex.pull-up", .variant),
    ("PULL-UP", nil, "ex.pull-up", .folded),
    ("Push-ups", "bodyweight", "ex.push-up", .variant),
    ("press ups", nil, "ex.push-up", .variant),
    ("DB bench press", nil, "ex.bench-press-dumbbell", .variant),
    ("Bench press", "dumbbell", "ex.bench-press-dumbbell", .words),
    ("Bench press", "barbell", "ex.bench-press-barbell", .folded),
    ("Romanian deadlifts", "dumbbell", "ex.romanian-deadlift-dumbbell", .words),
    ("Farmers carry", nil, "ex.farmers-carry", .folded),
    ("Rower", "machine", "ex.rowing-machine", .variant),
    ("Burpees", "bodyweight", "ex.burpee", .variant),
  ] as [(String, String?, String, ExerciseMatch.How)])
  func `names in other words find the library exercise`(name: String, equipment: String?, id: String, how: ExerciseMatch.How) {
    let found = ExerciseMatch.find(name, equipment: equipment, custom: [])
    #expect(found?.exercise.id == id, "\(name) found \(found?.exercise.id ?? "nothing")")
    #expect(found?.how == how, "\(name) matched by \(found?.how.rawValue ?? "nothing")")
  }

  @Test(arguments: [
    ("Press", "machine"), ("Press", "barbell"), ("Leg Press", "barbell"), ("Chest Press", "barbell"), ("Row", "machine"),
    ("Wall Ball", "other"), ("Curl", nil), ("Swings", nil), ("Squat", "barbell"),
  ] as [(String, String?)])
  func `one shared word never matches`(name: String, equipment: String?) {
    let found = ExerciseMatch.find(name, equipment: equipment, custom: [])
    // "Leg Press" with a barbell may only be the Leg Press itself, never the Bench Press.
    if name == "Leg Press" { #expect(found?.exercise.id == "ex.leg-press"); return }
    #expect(found == nil, "\(name) (\(equipment ?? "-")) matched \(found?.exercise.name ?? "")")
  }

  @Test func `the user's own exercises match too, and a deleted one does not`() {
    var book = StrengthBook()
    let id = book.saveCustom(name: "Landmine Rotation", equipment: .barbell, primary: [.core], secondary: [], kind: .weightReps, now: later)
    #expect(ExerciseMatch.find("landmine rotations", equipment: nil, custom: book.customExercises)?.exercise.id == id)
    book.deleteCustom(id, now: at(1))
    #expect(ExerciseMatch.find("Landmine Rotation", equipment: nil, custom: book.exercises) == nil)
  }
}
