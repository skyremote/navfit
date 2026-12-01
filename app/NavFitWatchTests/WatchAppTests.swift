import Foundation
import Testing
@testable import NavFitWatch

// The Watch app's own words. The shared rules are tested in WatchSharedTests (compiled in here too).

struct WatchAppTests {
  @Test @MainActor func `the plan list says how much is in each plan`() {
    let plan = NavFitWatch.Plan(NavFitWatch.PlanCore(id: "p", name: "Legs", note: nil, by: "user", updatedAt: Date(), deleted: nil, items: [
      NavFitWatch.PlanItem(NavFitWatch.PlanItemCore(id: "i", exerciseId: "ex.plank", exerciseName: "Plank", supersetGroup: nil, note: nil, sets: [
        NavFitWatch.PlanSet(NavFitWatch.PlanSetCore(kind: "work", kg: nil, reps: nil, seconds: 45, restSeconds: 60)),
      ])),
    ]))
    #expect(StartList.facts(plan) == "1 exercise · 1 set")
  }

  @Test func `the effort words are the iPhone's`() {
    #expect(NavFitWatch.StrengthText.effort(7).word == "Hard")
  }
}
