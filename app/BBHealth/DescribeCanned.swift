#if targetEnvironment(simulator)
import Foundation

/// Simulator only (`-NavFitDescribeCanned YES`): a canned server for "add what you did, afterwards".
/// Each sync takes the pending records, answers a description "working" at first and, three seconds
/// after it was sent, "ready" with the contract's example answer (its id, words and times swapped in).
/// `-NavFitDescribeCanned new` adds one exercise the library does not have; `fail` answers with a
/// failure instead. The answer goes through the same merge as a real feed. No token, no network.
/// This file is not compiled into a build for a phone.
enum DescribeCanned {
  static var mode: String? { UserDefaults.standard.string(forKey: "NavFitDescribeCanned") }
  static var on: Bool { mode != nil && mode != "NO" }
  /// Seconds each picture step lasts (`-NavFitCannedPace 10` in a slow test run); 2 by default.
  static var pace: Double { max(2, UserDefaults.standard.double(forKey: "NavFitCannedPace")) }

  /// The example answer's result (example-describe-ready.json).
  static let exampleResult = """
  { "name": "Cross training", "confidence": "medium", "assumptions": "Rowing is kept as a timed set of about 50 seconds a round, because no time was given.",
    "items": [
     { "exerciseName": "Kettlebell Swing", "equipment": "kettlebell", "supersetGroup": "A", "sets": [ {"kind":"work","kg":24,"reps":10}, {"kind":"work","kg":24,"reps":10}, {"kind":"work","kg":24,"reps":10}, {"kind":"work","kg":24,"reps":10}, {"kind":"work","kg":24,"reps":10} ] },
     { "exerciseName": "Burpee", "equipment": "bodyweight", "supersetGroup": "A", "sets": [ {"kind":"work","reps":10}, {"kind":"work","reps":10}, {"kind":"work","reps":10}, {"kind":"work","reps":10}, {"kind":"work","reps":10} ] },
     { "exerciseName": "Rowing Machine", "equipment": "machine", "supersetGroup": "A", "note": "200 m a round", "sets": [ {"kind":"work","seconds":50}, {"kind":"work","seconds":50}, {"kind":"work","seconds":50}, {"kind":"work","seconds":50}, {"kind":"work","seconds":50} ] },
     { "exerciseName": "Pull-up", "equipment": "bodyweight", "sets": [ {"kind":"work","reps":8}, {"kind":"work","reps":8}, {"kind":"work","reps":8} ] },
     { "exerciseName": "Plank", "equipment": "bodyweight", "sets": [ {"kind":"work","seconds":120} ] }
    ] }
  """

  static let newItem = """
  { "exerciseName": "Wall Ball", "equipment": "other", "sets": [ {"kind":"work","kg":9,"reps":15}, {"kind":"work","kg":9,"reps":15} ] }
  """

  static let sampleWords = "5 rounds of 10 swings at 24 kilos, 10 burpees and a 200 metre row, then 3 sets of 8 pull-ups and a 2 minute plank"

  /// Screenshots: describes the workout and waits (up to 12 seconds) for the canned answer.
  static func seed(_ workout: WorkoutItem) async -> String? {
    let model = StrengthModel.shared
    guard let id = model.describe(sampleWords, target: .health(workout)) else { return nil }
    for _ in 0..<24 {
      if case .ready = model.book.description(id)?.phase { return id }
      try? await Task.sleep(for: .milliseconds(500))
    }
    return id
  }

  /// Screenshots: describes, waits for the answer, changes the last pull-up set to 7 and saves.
  static func seedSaved(_ workout: WorkoutItem) async -> String? {
    let model = StrengthModel.shared
    guard let id = await seed(workout), let d = model.book.description(id), case .ready(let result) = d.phase else { return nil }
    let target = PastTarget.health(workout)
    var draft = PastDraft.from(d, result: result, target: target, custom: model.book.customExercises, now: Date())
    if let i = draft.session.items.firstIndex(where: { $0.exerciseId == "ex.pull-up" }), let last = draft.session.items[i].sets.indices.last {
      draft.session.setReps(SetRef(item: i, set: last), 7)
    }
    if case .success(let sid) = model.savePast(draft, target: target, describedFrom: id) { return sid }
    return nil
  }

  static func answer(_ book: inout StrengthBook, now: Date) {
    var marks: [SentMark] = []
    // Pictures take two seconds to "send", so the row shows "Sending pictures..." first.
    var sending = Set<String>()
    for id in book.pending.describe {
      guard let d = book.description(id) else { continue }
      if book.pending.pictures.contains(id), !d.isDeleted {
        if now.timeIntervalSince(d.updatedAt) < pace { sending.insert(id); continue }
        marks.append(SentMark(kind: .pictures, id: id, updatedAt: d.updatedAt))
      } else {
        marks.append(SentMark(kind: .describe, id: id, updatedAt: d.updatedAt))
      }
    }
    for id in book.pending.sessions {
      if let s = book.session(id) { marks.append(SentMark(kind: .session, id: id, updatedAt: s.updatedAt)) }
    }
    var rev = book.cursor
    var out: [JSONValue] = []
    let encoder = Wire.encoder()
    for d in book.descriptions where !sending.contains(d.id) {
      let fresh = book.pending.describe.contains(d.id)
      // Ready no sooner than the look after the one that took it, so "Working it out..." always shows once.
      let wait = (d.pictureFrom != nil || StrengthModel.shared.pictures.count(d.id) > 0) ? 2 * pace : 3
      let due = !fresh && !d.isDeleted && d.phase == .working && now.timeIntervalSince(d.updatedAt) >= wait && mode != "working"
      guard fresh || due, let data = try? encoder.encode(d.forUpload), var record = try? JSONDecoder().decode(JSONValue.self, from: data),
            case .object(var o) = record else { continue }
      rev += 1
      o["rev"] = .number(Double(rev))
      let held = StrengthModel.shared.pictures.count(d.id)
      if held > 0 { o["pictureCount"] = .number(Double(held)) }
      if !d.isDeleted {
        if due && mode == "fail" {
          o["state"] = .string("failed")
          o["reason"] = .string("Waiting for the AI allowance; it retries by itself.")
        } else if due, var result = try? JSONDecoder().decode(JSONValue.self, from: Data(exampleResult.utf8)) {
          if mode == "new", case .object(var r) = result, case .array(var items)? = r["items"],
             let extra = try? JSONDecoder().decode(JSONValue.self, from: Data(newItem.utf8)) {
            items.insert(extra, at: 0)
            r["items"] = .array(items)
            result = .object(r)
          }
          o["state"] = .string("ready")
          o["result"] = result
        } else {
          o["state"] = .string("working")
        }
      }
      record = .object(o)
      out.append(record)
    }
    let body: JSONValue = .object(["ok": .bool(true), "schema": .number(1), "rev": .number(Double(rev)), "exercises": .array([]),
                                   "plans": .array([]), "sessions": .array([]), "descriptions": .array(out)])
    guard let data = try? JSONEncoder().encode(body), let feed = try? Wire.decoder().decode(FeedBody.self, from: data) else { return }
    book.apply(StrengthSync.Exchange(taken: [marks], feeds: [feed], outcome: .done(sent: marks.count, received: feed.count)))
  }
}
#endif
