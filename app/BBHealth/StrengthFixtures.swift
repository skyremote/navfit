#if targetEnvironment(simulator)
import Foundation

/// Made-up workouts for screenshots in the simulator only (`-NavFitStrength <name>`), on their own store.
/// This file is not compiled into a build for a phone.
enum StrengthFixtures {
  static func book(_ name: String, now: Date) -> StrengthBook {
    var book = StrengthBook()
    let push = pushPlan(&book, now: now)
    legsPlan(&book, now: now)
    // Five weeks of push days, the bench press creeping up.
    let benches: [Double] = [75, 77.5, 77.5, 80, 82.5]
    for (week, kg) in benches.enumerated() {
      let start = now.addingTimeInterval(-Double(5 - week) * 7 * 86_400 - 2 * 3600)
      past(&book, plan: push, start: start, bench: kg, now: now)
    }
    // The newest one was recorded with a Watch workout open: paired with Health's sample workout.
    if name != "summary" {
      // Health's sample workout 1 is an Apple Watch workout 34 hours ago.
      let start = now.addingTimeInterval(-34 * 3600 + 60)
      let id = past(&book, plan: push, start: start, bench: 85, now: now)
      book.change(session: id, now: now) { s in
        s.healthWorkoutId = "sample-1"; s.avgHeartRate = 121; s.energyKcal = 160
      }
    }
    switch name {
    case "set", "rest", "overrun":
      // The fourth bench set (work set 2) is running, resting 40 s, or 25 s over its 2:30 rest.
      let end: Double = name == "set" ? 0 : name == "rest" ? -40 : -175
      let last = name == "set" ? now.addingTimeInterval(-32) : now.addingTimeInterval(end - 45)
      let id = book.startSession(plan: push, now: last.addingTimeInterval(-11 * 60))
      book.change(session: id, now: now) { s in
        var t = last.addingTimeInterval(-(40 + 166) - (40 + 128) - (35 + 96))
        for j in 0..<3 {
          if j == 1 { s.setKg(SetRef(item: 0, set: 1), 60); s.setReps(SetRef(item: 0, set: 1), 5) }
          s.startSet(SetRef(item: 0, set: j), now: t)
          let length: Double = j == 0 ? 35 : 40
          s.finishSet(SetRef(item: 0, set: j), now: t.addingTimeInterval(length))
          t = t.addingTimeInterval(length + [96, 128, 166][j])
        }
        s.startSet(SetRef(item: 0, set: 3), now: last)
        if name != "set" { s.finishSet(SetRef(item: 0, set: 3), now: now.addingTimeInterval(end)) }
      }
    case "superset":
      let id = book.startSession(plan: push, now: now.addingTimeInterval(-36 * 60))
      book.change(session: id, now: now) { s in
        // Bench press done; now on the superset of pushdown and overhead extension.
        for j in s.items[0].sets.indices {
          s.startSet(SetRef(item: 0, set: j), now: now.addingTimeInterval(-Double(30 - j * 4) * 60))
          s.finishSet(SetRef(item: 0, set: j), now: now.addingTimeInterval(-Double(30 - j * 4) * 60 + 40))
        }
        s.items.remove(at: 1)
        s.items.remove(at: 0)
        s.startSet(SetRef(item: 0, set: 0), now: now.addingTimeInterval(-32))
      }
    case "summary":
      let start = now.addingTimeInterval(-55 * 60)
      let id = past(&book, plan: push, start: start, bench: 85, now: now)
      book.change(session: id, now: now) { s in s.healthWorkoutId = "sample-0"; s.avgHeartRate = 124; s.energyKcal = 312 }
    default: break
    }
    book.store.pending = PendingIds()
    return book
  }

  private static func set(_ kind: String, _ kg: Double?, _ reps: Int?, _ seconds: Int? = nil, rest: Int) -> PlanSet {
    PlanSet(PlanSetCore(kind: kind, kg: kg, reps: reps, seconds: seconds, restSeconds: rest))
  }

  private static func item(_ ex: String, group: String? = nil, _ sets: [PlanSet]) -> PlanItem {
    PlanItem(PlanItemCore(id: StrengthBook.newId(), exerciseId: ex, exerciseName: ExerciseLibrary.byId[ex]!.name, supersetGroup: group, note: nil, sets: sets))
  }

  @discardableResult
  private static func pushPlan(_ book: inout StrengthBook, now: Date) -> String {
    let plan = Plan(PlanCore(id: StrengthBook.newId(), name: "Push day", note: "Slow on the way down, pause at the chest.", by: "user",
                             updatedAt: now, deleted: nil, items: [
      item("ex.bench-press-barbell", [set("warmup", 40, 10, rest: 90), set("warmup", 60, 5, rest: 120), set("work", 80, 8, rest: 150),
                                      set("work", 80, 8, rest: 150), set("work", 80, 8, rest: 150)]),
      item("ex.incline-bench-press-dumbbell", [set("work", 26, 10, rest: 120), set("work", 26, 10, rest: 120), set("work", 26, 10, rest: 120)]),
      item("ex.triceps-pushdown-rope", group: "A", [set("work", 27.5, 12, rest: 0), set("work", 27.5, 12, rest: 0), set("work", 27.5, 12, rest: 0)]),
      item("ex.overhead-triceps-extension-dumbbell", group: "A", [set("work", 17.5, 10, rest: 90), set("work", 17.5, 10, rest: 90), set("work", 17.5, 10, rest: 90)]),
      item("ex.plank", [set("work", nil, nil, 60, rest: 60), set("work", nil, nil, 60, rest: 60)]),
    ]))
    book.savePlan(plan, now: now)
    return plan.id
  }

  private static func legsPlan(_ book: inout StrengthBook, now: Date) {
    let plan = Plan(PlanCore(id: StrengthBook.newId(), name: "Legs", note: nil, by: "user", updatedAt: now, deleted: nil, items: [
      item("ex.back-squat-barbell", [set("warmup", 60, 8, rest: 90), set("work", 100, 5, rest: 180), set("work", 100, 5, rest: 180), set("work", 100, 5, rest: 180)]),
      item("ex.romanian-deadlift-barbell", [set("work", 80, 8, rest: 120), set("work", 80, 8, rest: 120), set("work", 80, 8, rest: 120)]),
      item("ex.leg-extension", [set("work", 55, 12, rest: 90), set("work", 55, 12, rest: 90)]),
      item("ex.standing-calf-raise", [set("work", 70, 15, rest: 60), set("work", 70, 15, rest: 60)]),
    ]))
    book.savePlan(plan, now: now)
  }

  /// A finished push day: every set done, the bench work sets at `bench` kg, rests a little over plan.
  @discardableResult
  private static func past(_ book: inout StrengthBook, plan: String, start: Date, bench: Double, now: Date) -> String {
    var id = ""
    // `startSession` returns the running one if there is one; fixtures add history before any live workout.
    id = book.startSession(plan: plan, now: start)
    book.change(session: id, now: start) { s in
      var t = start.addingTimeInterval(90)
      for ref in s.order {
        let item = ref.item
        if item == 0, s.items[0].sets[ref.set].kind == "work" { s.setKg(ref, bench) }
        if item == 0, ref.set == 4, bench >= 82.5 { s.setReps(ref, 7) }
        s.startSet(ref, now: t)
        let length: Double = s.items[item].sets[ref.set].plannedSeconds.map(Double.init) ?? 40
        t = t.addingTimeInterval(length)
        s.finishSet(ref, now: t)
        t = t.addingTimeInterval(Double(s.items[item].sets[ref.set].plannedRestSeconds ?? 60) + 14)
      }
      s.finish(effort: 7, now: t.addingTimeInterval(60))
    }
    return id
  }
}
#endif
