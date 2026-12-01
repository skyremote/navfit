import Foundation

/// Made-up readings for screenshots in the simulator only (see `SampleMode`). A saved feed answer can
/// be used instead with `-NavFitSampleFile <path>`.
enum SampleData {
  private static func wobble(_ i: Int, _ base: Double, _ size: Double) -> Double { base + Double((i * 37) % 17) * size }

  private static var todayKey: String { DailySummary.dayKey(Date(), calendar: .current) }

  static func days() -> HealthDays {
    #if targetEnvironment(simulator)
    if let path = UserDefaults.standard.string(forKey: "NavFitSampleFile"),
       let data = FileManager.default.contents(atPath: path),
       let answer = try? JSONDecoder().decode(HealthDays.self, from: data) { return answer }
    #endif
    let data = Data(SampleData.json.utf8)
    var answer = try! JSONDecoder().decode(HealthDays.self, from: data)
    let today = todayKey
    var rows: [HealthDays.Day] = []
    for i in 0..<120 {
      let day = HealthDraw.shift(today, by: i - 119)
      if i == 100 || i == 101 { rows.append(HealthDays.Day(d: day, m: [:])); continue } // a gap in the trend
      var m: [String: HealthDays.Reading] = [:]
      func put(_ key: String, _ v: Double, _ t: String, _ s: String, _ p: String?, _ g: Double?) { m[key] = .init(v: v, t: t, s: s, p: p, g: g) }
      let stand = ["usual", "above", "below", "usual", "high", "usual", "low"][i % 7]
      let sleep = wobble(i, 23_400, 560)
      put("sleepLength", sleep, "\(Int(sleep) / 3600)h \((Int(sleep) % 3600) / 60)m", "O", stand, 0.6)
      put("overnightHrv", wobble(i, 26, 1.1), "\(Int(wobble(i, 26, 1.1))) ms", "O", "above", 0.8)
      put("lowestHeartRate", wobble(i, 54, 0.5), "\(Int(wobble(i, 54, 0.5))) bpm", "O", "below", 0.3)
      put("stress", wobble(i, 1200, 90), "0h \(Int(wobble(i, 1200, 90)) / 60)m", "O", "usual", 0.5)
      put("watchHrv", wobble(i, 30, 1.3), "\(Int(wobble(i, 30, 1.3))) ms", "W", "low", 0.02)
      put("watchRestingHeartRate", wobble(i, 60, 0.6), "\(Int(wobble(i, 60, 0.6))) bpm", "W", "usual", 0.5)
      put("steps", wobble(i, 3500, 480), wobble(i, 3500, 480).formatted(.number.precision(.fractionLength(0))), "W", i == 119 ? nil : "usual", 0.4)
      if i % 3 == 0 { put("workoutMinutes", wobble(i, 25, 3), "\(Int(wobble(i, 25, 3))) min", "H", "usual", 0.5) }
      put("ouraActivity", wobble(i, 70, 1.5), "\(Int(wobble(i, 70, 1.5)))", "O", "usual", 0.5)
      if i % 9 == 0 { put("vo2Max", wobble(i, 38, 0.2), String(format: "%.1f ml/kg/min", wobble(i, 38, 0.2)), "W", nil, nil) }
      if i % 11 == 0 { put("weight", wobble(i, 78, 0.15), String(format: "%.1f kg", wobble(i, 78, 0.15)), "H", nil, nil) }
      if i % 11 == 0 { put("bodyFat", wobble(i, 22, 0.1), String(format: "%.1f %%", wobble(i, 22, 0.1)), "H", nil, nil) }
      if i % 11 == 0 { put("leanMass", wobble(i, 61, 0.1), String(format: "%.1f kg", wobble(i, 61, 0.1)), "H", nil, nil) }
      if i % 20 == 0 { put("heartRateRecovery", wobble(i, 22, 0.5), "\(Int(wobble(i, 22, 0.5))) bpm", "W", nil, nil) }
      if i == 119 { m["steps"]?.so = true; m["workoutMinutes"]?.so = true }
      var row = HealthDays.Day(d: day, st: wobble(i, 25, 3), re: wobble(i, 58, 2), sl: wobble(i, 66, 1.8), m: m)
      if !old { both(&row, i) }
      rows.append(row)
    }
    answer.today = today
    answer.days = rows
    if !old {
      answer.parts = [("ts", "Total sleep"), ("ef", "Efficiency"), ("rs", "Restfulness"), ("re", "REM sleep"), ("ds", "Deep sleep"), ("la", "Latency"), ("ti", "Timing")]
        .map { HealthDays.Part(key: $0.0, of: "sleep", oura: $0.0, title: $0.1) }
    }
    return answer
  }

  /// The canned feed is a "both devices" server's unless `-NavFitSampleOld YES` asks for an older one.
  private static var old: Bool { UserDefaults.standard.bool(forKey: "NavFitSampleOld") }

  /// NavFit's own Sleep (s1), Strain (t2) and Recovery as a "both devices" server sends them, with the
  /// "Built from" lines and the parts on the last week.
  private static func both(_ row: inout HealthDays.Day, _ i: Int) {
    let sleep = wobble(i, 70, 1.6).rounded()
    row.ns = sleep
    row.nb = RecoveryBand.words(Int(sleep))
    row.ts = wobble(i, 38, 2.4).rounded()
    row.lv = wobble(i, 66, 1.9).rounded()
    row.lb = "u"
    row.ls = "b"
    row.sp = [84, 78, 61, 72, 90, 88, 55].map { wobble(i, $0, 0.5) }
    guard i >= 113 else { return }
    let watchless = i == 116
    row.nx = HealthDays.ScoreDetail(cv: watchless ? "Oura ring (Watch not worn all night)" : "Oura ring and Apple Watch", p: [
      .init(k: "asleep", t: "Time asleep", r: "7h 19m", u: "usual 7h 32m", s: 74, w: 0.35, ph: "A little under your usual"),
      .init(k: "stages", t: "Deep and REM sleep", r: "2h 02m", u: "usual 1h 54m", s: 81, w: 0.2, ph: "More than usual"),
      .init(k: "continuity", t: "Unbroken sleep", r: "3 wakes", u: "usual 4", s: 77, w: 0.15, ph: "Fewer wakes than usual"),
      .init(k: "heart", t: "Sleeping heart rate", r: "52 bpm", u: "usual 54 bpm", s: 79, w: 0.15, ph: "Lower than usual"),
      .init(k: "timing", t: "Bedtime", r: "23:12", u: "usual 23:05", s: 70, w: 0.15, ph: "Close to usual"),
    ])
    row.tx = HealthDays.ScoreDetail(cv: i % 2 == 0 ? "Apple Watch heart rate, steps and 1 NavFit session" : "Apple Watch heart rate and steps", p: [
      .init(k: "heart", t: "Time with a raised heart rate", r: "48 min", u: "usual 35 min", s: 62, w: 0.6, ph: "More than usual"),
      .init(k: "steps", t: "Steps", r: "6,240", u: "target 10,000", s: 31, w: 0.25, ph: "Under the target"),
      .init(k: "sessions", t: "NavFit sessions", r: "1 session, 52 min", u: "usual 1 a day", s: 55, w: 0.15, ph: "A usual day"),
    ])
    row.lx = HealthDays.RecoveryDetail(c: row.lv, cv: watchless ? "Oura ring (Watch not worn all night)" : "Oura ring and Apple Watch", ne: nil, sv: nil, p: [
      .init(k: "hrv", t: "Heart rate variability", r: "34 ms", u: "31 ms", z: 0.6, d: 0.4, w: 0.4, ph: "Above usual"),
      .init(k: "heart", t: "Sleeping heart rate", r: "52 bpm", u: "54 bpm", z: -0.5, d: 0.2, w: 0.3, ph: "Lower than usual"),
      .init(k: "sleep", t: "Sleep", r: "7h 19m", u: "7h 32m", z: -0.3, d: -0.2, w: 0.2, ph: "Near usual"),
      .init(k: "breathing", t: "Breathing rate", r: "14.4 /min", u: "14.5 /min", z: 0, d: 0, w: 0.1, ph: "Usual"),
    ], t: nil)
  }

  /// Made-up nights ending on the feed's today (or the real one), each from about 23:00 to 07:00.
  static func nights(today given: String? = nil) -> ([NightReadings], [String: Night]) {
    let today = given ?? todayKey
    var readings: [NightReadings] = []
    var stages: [String: Night] = [:]
    for i in 0..<70 {
      let day = HealthDraw.shift(today, by: i - 69)
      let asleep = wobble(i, 23_000, 600)
      let parts = day.split(separator: "-").compactMap { Int($0) }
      let midnight = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
      let start = midnight.addingTimeInterval(-3600 + wobble(i, 0, 140))
      readings.append(NightReadings(day: day, asleep: asleep, deepAndRemShare: wobble(i, 0.32, 0.006), hrv: wobble(i, 28, 1.2),
                                    sleepingHeartRate: wobble(i, 52, 0.4), breathing: wobble(i, 14.5, 0.12),
                                    oxygen: wobble(i, 95.5, 0.15), temperature: wobble(i, 35.4, 0.03),
                                    averageSleepingHeartRate: wobble(i, 58, 0.5), wakingHeartRate: wobble(i, 74, 0.7)))
      stages[day] = Night(day: day, start: start, end: start.addingTimeInterval(asleep + 1500), source: "Apple Watch", asleep: asleep,
                          deep: asleep * 0.14, rem: asleep * 0.2, core: asleep * 0.66, awake: 1500)
    }
    return (readings, stages)
  }

  static func daily() -> [String: [String: Double]] {
    let today = todayKey
    var out: [String: [String: Double]] = [:]
    for i in 0..<60 {
      let day = HealthDraw.shift(today, by: i - 59)
      out["energy", default: [:]][day] = wobble(i, 380, 22)
      out["exercise", default: [:]][day] = wobble(i, 18, 2.5)
      out["stand", default: [:]][day] = wobble(i, 8, 0.4).rounded()
      out["distance", default: [:]][day] = wobble(i, 2.6, 0.31)
      out["flights", default: [:]][day] = wobble(i, 4, 0.6).rounded()
      out["walkingHeart", default: [:]][day] = wobble(i, 98, 0.9)
      out["daylight", default: [:]][day] = wobble(i, 25, 4)
    }
    return out
  }

  static func workouts() -> [WorkoutItem] {
    let now = Date()
    let list: [(UInt, Double, String, String, Double?, Double?)] = [
      (50, 52, "Workout App", "com.example.workouts", 310, nil), (52, 34, "Apple Watch", "com.apple.health.A1", 160, 2900),
      (37, 41, "Running App", "com.example.running", 420, 7200), (63, 24, "Apple Watch", "com.apple.health.A1", 260, nil),
      (13, 75, "Running App", "com.example.running", 610, 28_400), (50, 48, "Workout App", "com.example.workouts", 290, nil),
      (57, 30, "Apple Watch", "com.apple.health.A1", 95, nil), (24, 110, "Apple Watch", "com.apple.health.A1", 720, 9800),
    ]
    return list.enumerated().map { i, w in
      let start = Calendar.current.date(byAdding: .hour, value: -(i * 31 + 3), to: now)!
      return WorkoutItem(id: "sample-\(i)", activity: w.0, start: start, end: start.addingTimeInterval(w.1 * 60), sourceName: w.2,
                         bundle: w.3, device: "", energyKcal: w.4, distanceMetres: w.5, averageHeartRate: 118 + Double(i * 3))
    }
  }

  /// The sample workouts with the newest one a Cross training from the Fitness App, for describing it afterwards.
  static func describeWorkouts() -> [WorkoutItem] {
    var list = workouts()
    if !list.isEmpty { list[0].activity = 11 }
    return list
  }

  /// A day of the food log with three worked-out meals and one still being worked out, against goals of
  /// 2,450 kcal, 160 g protein, 260 g carbs and 70 g fat (2,150 kcal and 135 g protein until three days ago).
  /// `kind`: "empty" (nothing logged yet), "at" (2,520 kcal, within 5 per cent of the goal), "over" (a large dinner,
  /// over the kcal goal) or "nogoal".
  static func food(_ kind: String? = nil) -> FoodDay {
    let today = todayKey
    func at(_ hour: Int, _ minute: Int) -> String {
      let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
      return FoodFeed.localISO(date)
    }
    func item(_ name: String, _ g: Double, _ kcal: Double, _ p: Double, _ c: Double, _ f: Double) -> FoodItem {
      FoodItem(name: name, grams: g, kcal: kcal, protein: p, carbs: c, fat: f)
    }
    func entry(_ id: String, _ meal: String, _ time: String, _ text: String, _ items: [FoodItem], state: String = "ready", note: String? = nil) -> FoodEntry {
      let totals = FoodTotals(kcal: items.reduce(0) { $0 + $1.kcal }, protein: items.reduce(0) { $0 + $1.protein },
                              carbs: items.reduce(0) { $0 + $1.carbs }, fat: items.reduce(0) { $0 + $1.fat })
      return FoodEntry(id: id, day: today, time: time, meal: meal, text: text, photo: nil, state: state, items: items, totals: totals,
                       confidence: state == "ready" ? "medium" : nil, note: note, reason: nil, source: "phone",
                       createdAt: FoodFeed.localISO(Date().addingTimeInterval(-20)))
    }
    let entries = [
      entry("food_s1", "breakfast", at(7, 40), "two boiled eggs and a slice of buttered toast",
            [item("Boiled egg", 100, 155, 12.6, 1.1, 10.6), item("White toast", 30, 80, 2.7, 14.5, 1), item("Butter", 7, 50, 0.1, 0, 5.7)],
            note: "Assumed two medium eggs, one medium slice of toast and about 7 g of butter."),
      entry("food_s2", "lunch", at(12, 50), "chicken wrap and a flat white",
            [item("Chicken wrap", 230, 480, 32, 46, 17), item("Flat white", 180, 110, 6, 9, 6)],
            note: "Assumed a shop-bought wrap and whole milk."),
      entry("food_s3", "snack", at(15, 30), "an apple", [item("Apple", 180, 94, 0.5, 25, 0.3)], note: "Assumed one medium apple."),
      kind == "at"
        ? entry("food_s4", "dinner", at(19, 5), "salmon, rice and broccoli, garlic bread and a cheesecake",
                [item("Salmon fillet", 180, 375, 39, 0, 24), item("White rice", 300, 390, 8, 85, 1), item("Broccoli", 120, 41, 3, 7, 0.5),
                 item("Garlic bread", 90, 400, 9, 45, 20), item("Cheesecake", 100, 345, 6, 30, 22)], note: "Assumed a shop-bought cheesecake slice.")
        : kind == "over"
        ? entry("food_s4", "dinner", at(19, 5), "salmon, rice and broccoli, and a pudding",
                [item("Salmon fillet", 180, 375, 39, 0, 24), item("White rice", 300, 390, 8, 85, 1), item("Broccoli", 120, 41, 3, 7, 0.5),
                 item("Sticky toffee pudding", 220, 960, 9, 140, 41), item("Custard", 150, 180, 4, 25, 7)], note: "Assumed a restaurant portion of pudding.")
        : entry("food_s4", "dinner", at(19, 5), "salmon, rice and broccoli", [], state: "working"),
    ].filter { _ in kind != "empty" }
    let ready = entries.filter(\.ready)
    let totals = FoodTotals(kcal: ready.reduce(0) { $0 + $1.totals.kcal }, protein: ready.reduce(0) { $0 + $1.totals.protein },
                            carbs: ready.reduce(0) { $0 + $1.totals.carbs }, fat: ready.reduce(0) { $0 + $1.totals.fat })
    let goals = kind == "nogoal" ? FoodGoals.none : FoodGoals(kcal: 2450, protein: 160, carbs: 260, fat: 70)
    let older = kind == "nogoal" ? FoodGoals.none : FoodGoals(kcal: 2150, protein: 135, carbs: nil, fat: nil)
    let history = (0..<14).map { i -> FoodDay.History in
      let d = HealthDraw.shift(today, by: i - 13)
      let g = i >= 11 ? goals : older
      if i == 13 {
        let any = !ready.isEmpty
        return FoodDay.History(d: d, eaten: any ? totals.kcal : nil, burned: 1840, protein: any ? totals.protein : nil, carbs: any ? totals.carbs : nil,
                               fat: any ? totals.fat : nil, goal: FoodGoalRules.kcalGoal(g), pg: g.protein, cg: g.carbs, fg: g.fat)
      }
      return FoodDay.History(d: d, eaten: wobble(i, 2000, 40), burned: wobble(i, 2700, 20), protein: wobble(i, 150, 4), carbs: wobble(i, 230, 6),
                             fat: wobble(i, 55, 2), goal: FoodGoalRules.kcalGoal(g), pg: g.protein, cg: g.carbs, fg: g.fat)
    }
    let settings = FoodSettings(proteinGoal: goals.protein, kcalOffset: 0, kcalGoal: goals.kcal, carbsGoal: goals.carbs, fatGoal: goals.fat)
    return FoodDay(ok: true, day: today, today: today, entries: entries, totals: totals, burned: 1840, burnedPartial: true,
                   activeKcal: 310, restingKcal: 1530, target: FoodGoalRules.kcalGoal(goals), settings: settings, history: history,
                   goals: goals, kcalGoal: FoodGoalRules.kcalGoal(goals))
  }

  /// The describing part of a feed answer, as the server sends it.
  private static let json = """
  {"ok":true,"updatedAt":"2026-11-29T12:00:00.000Z","today":"2026-11-29","ouraCheckedAt":"2026-11-29T11:58:00.000Z","appleAt":"2026-11-29T11:40:00.000Z",
   "sources":{"O":"Oura","W":"Apple Watch","H":"Apple Health"},
   "scores":[{"key":"strain","title":"Strain","note":"Our own figure from steps and workout minutes","colour":"green"},
             {"key":"recovery","title":"Recovery","note":"Oura readiness score","colour":"violet"},
             {"key":"sleep","title":"Sleep","note":"Oura sleep score","colour":"blue"}],
   "groups":[{"key":"recovery","title":"Sleep and recovery"},{"key":"activity","title":"Activity"},{"key":"body","title":"Body and fitness"}],
   "measures":[
    {"key":"sleepLength","title":"Sleep duration","short":"Sleep","group":"recovery","unit":null,"taken":"daily","colour":"blue","format":"duration","joins":false,"score":false,"none":null},
    {"key":"overnightHrv","title":"Overnight HRV (RMSSD)","short":"Overnight HRV","group":"recovery","unit":"ms","taken":"daily","colour":"violet","format":"tenth","joins":false,"score":false,"none":null},
    {"key":"lowestHeartRate","title":"Lowest overnight heart rate","short":"Lowest heart rate","group":"recovery","unit":"bpm","taken":"daily","colour":"violet","format":"tenth","joins":false,"score":false,"none":null},
    {"key":"stress","title":"Time stressed","short":"Time stressed","group":"recovery","unit":null,"taken":"daily","colour":"gold","format":"duration","joins":false,"score":false,"none":null},
    {"key":"watchHrv","title":"Watch HRV (SDNN)","short":"Watch HRV","group":"recovery","unit":"ms","taken":"daily","colour":"violet","format":"tenth","joins":false,"score":false,"none":null},
    {"key":"watchRestingHeartRate","title":"Watch resting heart rate","short":"Watch resting HR","group":"recovery","unit":"bpm","taken":"daily","colour":"violet","format":"tenth","joins":false,"score":false,"none":null},
    {"key":"steps","title":"Steps","short":"Steps","group":"activity","unit":null,"taken":"daily","colour":"green","format":"whole","joins":false,"score":false,"none":null},
    {"key":"workoutMinutes","title":"Workout duration","short":"Workout","group":"activity","unit":"min","taken":"daily","colour":"green","format":"tenth","joins":true,"score":false,"none":"No workout"},
    {"key":"ouraActivity","title":"Oura activity score","short":"Oura activity","group":"activity","unit":null,"taken":"daily","colour":"green","format":"tenth","joins":false,"score":true,"none":null},
    {"key":"vo2Max","title":"VO₂ max","short":"VO₂ max","group":"body","unit":"ml/kg/min","taken":"sometimes","colour":"green","format":"tenth","joins":true,"score":false,"none":null},
    {"key":"heartRateRecovery","title":"Heart rate recovery","short":"Heart rate recovery","group":"body","unit":"bpm","taken":"sometimes","colour":"green","format":"tenth","joins":true,"score":false,"none":null},
    {"key":"weight","title":"Weight","short":"Weight","group":"body","unit":"kg","taken":"sometimes","colour":"blue","format":"tenth","joins":true,"score":false,"none":null},
    {"key":"bodyFat","title":"Body fat","short":"Body fat","group":"body","unit":"%","taken":"sometimes","colour":"blue","format":"tenth","joins":true,"score":false,"none":null},
    {"key":"leanMass","title":"Lean body mass","short":"Lean mass","group":"body","unit":"kg","taken":"sometimes","colour":"blue","format":"tenth","joins":true,"score":false,"none":null}],
   "days":[]}
  """
}
