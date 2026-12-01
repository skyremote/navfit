import Foundation

// The built-in exercise library that ships inside the app.
//
// Source and licence: written for NavFit by hand in November 2026 from common gym practice (exercise
// names, the equipment they use and the muscles they mainly work). No list, text or image was copied
// from any app, book or database. It is part of NavFit and carries the same terms as the rest of this
// repository.
//
// Ids are fixed and written out by hand (`ex.<slug>`), never derived from the name, so renaming an
// exercise here never breaks a plan, a past session or the server's records. Never reuse or change an id.

nonisolated enum ExerciseLibrary {
  /// One built-in exercise: id, name, equipment, primary muscles, secondary muscles, kind.
  private typealias Row = (String, String, Equipment, [Muscle], [Muscle], ExerciseKind)

  private static let rows: [Row] = [
    // Chest
    ("ex.bench-press-barbell", "Bench Press", .barbell, [.chest], [.triceps, .shoulders], .weightReps),
    ("ex.bench-press-dumbbell", "Dumbbell Bench Press", .dumbbell, [.chest], [.triceps, .shoulders], .weightReps),
    ("ex.incline-bench-press-barbell", "Incline Bench Press", .barbell, [.chest], [.shoulders, .triceps], .weightReps),
    ("ex.incline-bench-press-dumbbell", "Incline Dumbbell Press", .dumbbell, [.chest], [.shoulders, .triceps], .weightReps),
    ("ex.decline-bench-press-barbell", "Decline Bench Press", .barbell, [.chest], [.triceps], .weightReps),
    ("ex.close-grip-bench-press", "Close Grip Bench Press", .barbell, [.triceps], [.chest, .shoulders], .weightReps),
    ("ex.chest-press-machine", "Chest Press Machine", .machine, [.chest], [.triceps, .shoulders], .weightReps),
    ("ex.incline-chest-press-machine", "Incline Chest Press Machine", .machine, [.chest], [.shoulders, .triceps], .weightReps),
    ("ex.chest-fly-dumbbell", "Dumbbell Fly", .dumbbell, [.chest], [.shoulders], .weightReps),
    ("ex.chest-fly-machine", "Chest Fly Machine", .machine, [.chest], [.shoulders], .weightReps),
    ("ex.cable-crossover", "Cable Crossover", .cable, [.chest], [.shoulders], .weightReps),
    ("ex.low-cable-fly", "Low to High Cable Fly", .cable, [.chest], [.shoulders], .weightReps),
    ("ex.push-up", "Push-up", .bodyweight, [.chest], [.triceps, .shoulders, .core], .reps),
    ("ex.incline-push-up", "Incline Push-up", .bodyweight, [.chest], [.triceps, .shoulders], .reps),
    ("ex.dips-chest", "Chest Dip", .bodyweight, [.chest], [.triceps, .shoulders], .reps),
    ("ex.pullover-dumbbell", "Dumbbell Pullover", .dumbbell, [.chest], [.back, .triceps], .weightReps),
    ("ex.smith-bench-press", "Smith Machine Bench Press", .machine, [.chest], [.triceps, .shoulders], .weightReps),
    // Back
    ("ex.deadlift-barbell", "Deadlift", .barbell, [.back, .hamstrings, .glutes], [.forearms, .core, .quads], .weightReps),
    ("ex.romanian-deadlift-barbell", "Romanian Deadlift", .barbell, [.hamstrings, .glutes], [.back, .forearms], .weightReps),
    ("ex.romanian-deadlift-dumbbell", "Dumbbell Romanian Deadlift", .dumbbell, [.hamstrings, .glutes], [.back, .forearms], .weightReps),
    ("ex.sumo-deadlift", "Sumo Deadlift", .barbell, [.glutes, .quads, .back], [.hamstrings, .forearms], .weightReps),
    ("ex.trap-bar-deadlift", "Trap Bar Deadlift", .barbell, [.quads, .glutes, .back], [.hamstrings, .forearms], .weightReps),
    ("ex.rack-pull", "Rack Pull", .barbell, [.back], [.glutes, .forearms], .weightReps),
    ("ex.bent-over-row-barbell", "Bent Over Row", .barbell, [.back], [.biceps, .forearms], .weightReps),
    ("ex.pendlay-row", "Pendlay Row", .barbell, [.back], [.biceps], .weightReps),
    ("ex.one-arm-row-dumbbell", "One Arm Dumbbell Row", .dumbbell, [.back], [.biceps, .forearms], .weightReps),
    ("ex.chest-supported-row", "Chest Supported Row", .dumbbell, [.back], [.biceps], .weightReps),
    ("ex.t-bar-row", "T-Bar Row", .barbell, [.back], [.biceps, .forearms], .weightReps),
    ("ex.seated-cable-row", "Seated Cable Row", .cable, [.back], [.biceps], .weightReps),
    ("ex.machine-row", "Seated Row Machine", .machine, [.back], [.biceps], .weightReps),
    ("ex.lat-pulldown", "Lat Pulldown", .cable, [.back], [.biceps], .weightReps),
    ("ex.close-grip-pulldown", "Close Grip Pulldown", .cable, [.back], [.biceps], .weightReps),
    ("ex.straight-arm-pulldown", "Straight Arm Pulldown", .cable, [.back], [.triceps, .core], .weightReps),
    ("ex.pull-up", "Pull-up", .bodyweight, [.back], [.biceps, .forearms], .reps),
    ("ex.chin-up", "Chin-up", .bodyweight, [.back, .biceps], [.forearms], .reps),
    ("ex.assisted-pull-up", "Assisted Pull-up Machine", .machine, [.back], [.biceps], .weightReps),
    ("ex.weighted-pull-up", "Weighted Pull-up", .bodyweight, [.back], [.biceps, .forearms], .weightReps),
    ("ex.inverted-row", "Inverted Row", .bodyweight, [.back], [.biceps, .core], .reps),
    ("ex.back-extension", "Back Extension", .bodyweight, [.back], [.glutes, .hamstrings], .reps),
    ("ex.good-morning", "Good Morning", .barbell, [.hamstrings, .back], [.glutes], .weightReps),
    ("ex.shrug-barbell", "Barbell Shrug", .barbell, [.back], [.forearms], .weightReps),
    ("ex.shrug-dumbbell", "Dumbbell Shrug", .dumbbell, [.back], [.forearms], .weightReps),
    ("ex.kettlebell-row", "Kettlebell Row", .kettlebell, [.back], [.biceps], .weightReps),
    ("ex.band-pull-apart", "Band Pull-apart", .band, [.shoulders, .back], [], .reps),
    // Shoulders
    ("ex.overhead-press-barbell", "Overhead Press", .barbell, [.shoulders], [.triceps, .core], .weightReps),
    ("ex.shoulder-press-dumbbell", "Dumbbell Shoulder Press", .dumbbell, [.shoulders], [.triceps], .weightReps),
    ("ex.arnold-press", "Arnold Press", .dumbbell, [.shoulders], [.triceps], .weightReps),
    ("ex.shoulder-press-machine", "Shoulder Press Machine", .machine, [.shoulders], [.triceps], .weightReps),
    ("ex.push-press", "Push Press", .barbell, [.shoulders], [.triceps, .quads, .core], .weightReps),
    ("ex.lateral-raise-dumbbell", "Lateral Raise", .dumbbell, [.shoulders], [], .weightReps),
    ("ex.lateral-raise-cable", "Cable Lateral Raise", .cable, [.shoulders], [], .weightReps),
    ("ex.lateral-raise-machine", "Lateral Raise Machine", .machine, [.shoulders], [], .weightReps),
    ("ex.front-raise-dumbbell", "Front Raise", .dumbbell, [.shoulders], [.chest], .weightReps),
    ("ex.rear-delt-fly-dumbbell", "Rear Delt Fly", .dumbbell, [.shoulders], [.back], .weightReps),
    ("ex.reverse-fly-machine", "Reverse Fly Machine", .machine, [.shoulders], [.back], .weightReps),
    ("ex.face-pull", "Face Pull", .cable, [.shoulders], [.back], .weightReps),
    ("ex.upright-row", "Upright Row", .barbell, [.shoulders], [.back, .biceps], .weightReps),
    ("ex.landmine-press", "Landmine Press", .barbell, [.shoulders], [.chest, .triceps], .weightReps),
    ("ex.kettlebell-press", "Kettlebell Press", .kettlebell, [.shoulders], [.triceps], .weightReps),
    ("ex.pike-push-up", "Pike Push-up", .bodyweight, [.shoulders], [.triceps], .reps),
    // Biceps
    ("ex.curl-barbell", "Barbell Curl", .barbell, [.biceps], [.forearms], .weightReps),
    ("ex.curl-ez-bar", "EZ Bar Curl", .barbell, [.biceps], [.forearms], .weightReps),
    ("ex.curl-dumbbell", "Dumbbell Curl", .dumbbell, [.biceps], [.forearms], .weightReps),
    ("ex.hammer-curl", "Hammer Curl", .dumbbell, [.biceps, .forearms], [], .weightReps),
    ("ex.incline-curl-dumbbell", "Incline Dumbbell Curl", .dumbbell, [.biceps], [], .weightReps),
    ("ex.preacher-curl", "Preacher Curl", .barbell, [.biceps], [], .weightReps),
    ("ex.preacher-curl-machine", "Preacher Curl Machine", .machine, [.biceps], [], .weightReps),
    ("ex.concentration-curl", "Concentration Curl", .dumbbell, [.biceps], [], .weightReps),
    ("ex.cable-curl", "Cable Curl", .cable, [.biceps], [.forearms], .weightReps),
    ("ex.spider-curl", "Spider Curl", .dumbbell, [.biceps], [], .weightReps),
    ("ex.band-curl", "Band Curl", .band, [.biceps], [], .reps),
    // Triceps
    ("ex.triceps-pushdown-rope", "Rope Triceps Pushdown", .cable, [.triceps], [], .weightReps),
    ("ex.triceps-pushdown-bar", "Bar Triceps Pushdown", .cable, [.triceps], [], .weightReps),
    ("ex.overhead-triceps-extension-cable", "Cable Overhead Triceps Extension", .cable, [.triceps], [], .weightReps),
    ("ex.overhead-triceps-extension-dumbbell", "Dumbbell Overhead Triceps Extension", .dumbbell, [.triceps], [], .weightReps),
    ("ex.skull-crusher", "Skull Crusher", .barbell, [.triceps], [], .weightReps),
    ("ex.triceps-kickback", "Triceps Kickback", .dumbbell, [.triceps], [], .weightReps),
    ("ex.dips-triceps", "Triceps Dip", .bodyweight, [.triceps], [.chest, .shoulders], .reps),
    ("ex.bench-dip", "Bench Dip", .bodyweight, [.triceps], [.shoulders], .reps),
    ("ex.triceps-extension-machine", "Triceps Extension Machine", .machine, [.triceps], [], .weightReps),
    ("ex.diamond-push-up", "Diamond Push-up", .bodyweight, [.triceps], [.chest], .reps),
    // Forearms
    ("ex.wrist-curl", "Wrist Curl", .dumbbell, [.forearms], [], .weightReps),
    ("ex.reverse-wrist-curl", "Reverse Wrist Curl", .dumbbell, [.forearms], [], .weightReps),
    ("ex.reverse-curl", "Reverse Curl", .barbell, [.forearms], [.biceps], .weightReps),
    ("ex.farmers-carry", "Farmer's Carry", .dumbbell, [.forearms], [.back, .core], .duration),
    ("ex.dead-hang", "Dead Hang", .bodyweight, [.forearms], [.back], .duration),
    // Quads and legs
    ("ex.back-squat-barbell", "Back Squat", .barbell, [.quads, .glutes], [.hamstrings, .core], .weightReps),
    ("ex.front-squat-barbell", "Front Squat", .barbell, [.quads], [.glutes, .core], .weightReps),
    ("ex.goblet-squat", "Goblet Squat", .dumbbell, [.quads, .glutes], [.core], .weightReps),
    ("ex.smith-squat", "Smith Machine Squat", .machine, [.quads, .glutes], [.hamstrings], .weightReps),
    ("ex.hack-squat", "Hack Squat", .machine, [.quads], [.glutes], .weightReps),
    ("ex.leg-press", "Leg Press", .machine, [.quads, .glutes], [.hamstrings], .weightReps),
    ("ex.leg-extension", "Leg Extension", .machine, [.quads], [], .weightReps),
    ("ex.bulgarian-split-squat", "Bulgarian Split Squat", .dumbbell, [.quads, .glutes], [.hamstrings], .weightReps),
    ("ex.walking-lunge-dumbbell", "Walking Lunge", .dumbbell, [.quads, .glutes], [.hamstrings], .weightReps),
    ("ex.reverse-lunge", "Reverse Lunge", .dumbbell, [.quads, .glutes], [.hamstrings], .weightReps),
    ("ex.step-up", "Step-up", .dumbbell, [.quads, .glutes], [], .weightReps),
    ("ex.bodyweight-squat", "Bodyweight Squat", .bodyweight, [.quads, .glutes], [], .reps),
    ("ex.jump-squat", "Jump Squat", .bodyweight, [.quads, .glutes], [.calves], .reps),
    ("ex.wall-sit", "Wall Sit", .bodyweight, [.quads], [.glutes], .duration),
    ("ex.sissy-squat", "Sissy Squat", .bodyweight, [.quads], [], .reps),
    ("ex.kettlebell-goblet-squat", "Kettlebell Goblet Squat", .kettlebell, [.quads, .glutes], [.core], .weightReps),
    // Hamstrings and glutes
    ("ex.lying-leg-curl", "Lying Leg Curl", .machine, [.hamstrings], [.calves], .weightReps),
    ("ex.seated-leg-curl", "Seated Leg Curl", .machine, [.hamstrings], [], .weightReps),
    ("ex.nordic-curl", "Nordic Curl", .bodyweight, [.hamstrings], [], .reps),
    ("ex.hip-thrust-barbell", "Hip Thrust", .barbell, [.glutes], [.hamstrings], .weightReps),
    ("ex.hip-thrust-machine", "Hip Thrust Machine", .machine, [.glutes], [.hamstrings], .weightReps),
    ("ex.glute-bridge", "Glute Bridge", .bodyweight, [.glutes], [.hamstrings], .reps),
    ("ex.cable-kickback", "Cable Glute Kickback", .cable, [.glutes], [.hamstrings], .weightReps),
    ("ex.hip-abduction-machine", "Hip Abduction Machine", .machine, [.glutes], [], .weightReps),
    ("ex.hip-adduction-machine", "Hip Adduction Machine", .machine, [.quads], [], .weightReps),
    ("ex.kettlebell-swing", "Kettlebell Swing", .kettlebell, [.glutes, .hamstrings], [.back, .core], .weightReps),
    ("ex.single-leg-rdl", "Single Leg Romanian Deadlift", .dumbbell, [.hamstrings, .glutes], [.core], .weightReps),
    ("ex.cable-pull-through", "Cable Pull-through", .cable, [.glutes, .hamstrings], [], .weightReps),
    // Calves
    ("ex.standing-calf-raise", "Standing Calf Raise", .machine, [.calves], [], .weightReps),
    ("ex.seated-calf-raise", "Seated Calf Raise", .machine, [.calves], [], .weightReps),
    ("ex.calf-raise-leg-press", "Leg Press Calf Raise", .machine, [.calves], [], .weightReps),
    ("ex.calf-raise-bodyweight", "Bodyweight Calf Raise", .bodyweight, [.calves], [], .reps),
    // Core
    ("ex.plank", "Plank", .bodyweight, [.core], [.shoulders], .duration),
    ("ex.side-plank", "Side Plank", .bodyweight, [.core], [.shoulders], .duration),
    ("ex.crunch", "Crunch", .bodyweight, [.core], [], .reps),
    ("ex.cable-crunch", "Cable Crunch", .cable, [.core], [], .weightReps),
    ("ex.hanging-leg-raise", "Hanging Leg Raise", .bodyweight, [.core], [.forearms], .reps),
    ("ex.hanging-knee-raise", "Hanging Knee Raise", .bodyweight, [.core], [.forearms], .reps),
    ("ex.lying-leg-raise", "Lying Leg Raise", .bodyweight, [.core], [], .reps),
    ("ex.russian-twist", "Russian Twist", .bodyweight, [.core], [], .reps),
    ("ex.ab-wheel-rollout", "Ab Wheel Rollout", .other, [.core], [.shoulders, .back], .reps),
    ("ex.dead-bug", "Dead Bug", .bodyweight, [.core], [], .reps),
    ("ex.pallof-press", "Pallof Press", .cable, [.core], [], .weightReps),
    ("ex.woodchopper-cable", "Cable Woodchopper", .cable, [.core], [.shoulders], .weightReps),
    ("ex.mountain-climber", "Mountain Climber", .bodyweight, [.core], [.shoulders, .quads], .duration),
    ("ex.hollow-hold", "Hollow Hold", .bodyweight, [.core], [], .duration),
    ("ex.ab-crunch-machine", "Ab Crunch Machine", .machine, [.core], [], .weightReps),
    ("ex.sit-up", "Sit-up", .bodyweight, [.core], [], .reps),
    // Full body and conditioning
    ("ex.clean-barbell", "Power Clean", .barbell, [.full], [.back, .quads, .shoulders], .weightReps),
    ("ex.clean-and-jerk", "Clean and Jerk", .barbell, [.full], [.shoulders, .quads], .weightReps),
    ("ex.snatch", "Snatch", .barbell, [.full], [.shoulders, .back], .weightReps),
    ("ex.thruster", "Thruster", .barbell, [.full], [.quads, .shoulders], .weightReps),
    ("ex.burpee", "Burpee", .bodyweight, [.full], [.chest, .quads], .reps),
    ("ex.kettlebell-clean", "Kettlebell Clean", .kettlebell, [.full], [.back, .glutes], .weightReps),
    ("ex.turkish-get-up", "Turkish Get-up", .kettlebell, [.full], [.shoulders, .core], .weightReps),
    ("ex.sled-push", "Sled Push", .other, [.full], [.quads, .glutes], .duration),
    ("ex.battle-ropes", "Battle Ropes", .other, [.full], [.shoulders, .core], .duration),
    ("ex.box-jump", "Box Jump", .bodyweight, [.quads, .glutes], [.calves], .reps),
    ("ex.rowing-machine", "Rowing Machine", .machine, [.full], [.back, .quads], .duration),
    ("ex.assault-bike", "Air Bike", .machine, [.full], [.quads], .duration),
    ("ex.jump-rope", "Jump Rope", .other, [.calves], [.shoulders], .duration),
  ]

  /// Every built-in exercise. Their `updatedAt` is fixed: they never travel and never change by date.
  static let all: [Exercise] = rows.map { row in
    Exercise(ExerciseCore(id: row.0, name: row.1, equipment: row.2.rawValue, primary: row.3.map(\.rawValue),
                          secondary: row.4.map(\.rawValue), kind: row.5.rawValue, custom: nil, by: "user",
                          updatedAt: Date(timeIntervalSince1970: 1_796_000_000), deleted: nil))
  }

  static let byId: [String: Exercise] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

  static func isBuiltIn(_ id: String) -> Bool { id.hasPrefix("ex.") }

  /// The library as the pickers show it: built-in and custom together, deleted ones left out,
  /// filtered by words in the name, a muscle and equipment.
  static func search(_ text: String, muscle: Muscle?, equipment: Equipment?, custom: [Exercise]) -> [Exercise] {
    let words = text.lowercased().split(separator: " ").map(String.init)
    return (custom.filter { !$0.isDeleted } + all).filter { ex in
      let name = ex.name.lowercased()
      if !words.allSatisfy({ name.contains($0) }) { return false }
      if let muscle, !(ex.primary + ex.secondary).contains(muscle.rawValue) { return false }
      if let equipment, ex.equipment != equipment.rawValue { return false }
      return true
    }
    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }
}
