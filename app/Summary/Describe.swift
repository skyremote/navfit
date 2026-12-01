import Foundation

// Plain Swift, no UI: "add what you did, afterwards". The user says or types what the user did after a
// workout; the server works it out into exercises and sets; the user checks them and saves a normal session.
// The records follow addendum 1 of the workouts contract:
// a description travels in `describe` on the usual POST and comes back in `descriptions` on the GET,
// with `state`, `reason` and `result` set by the server. Unknown fields are kept at every depth.

// MARK: - Records

nonisolated struct DescribeSetCore: KnownFields {
  var kind: String
  var kg: Double?
  var reps: Int?
  var seconds: Int?
  static let known: Set<String> = ["kind", "kg", "reps", "seconds"]
}

nonisolated struct DescribeItemCore: KnownFields {
  var exerciseName: String
  var equipment: String?
  var supersetGroup: String?
  var note: String?
  var sets: [DescribeSet]
  static let known: Set<String> = ["exerciseName", "equipment", "supersetGroup", "note", "sets"]
}

nonisolated struct DescribeResultCore: KnownFields {
  var name: String?
  var note: String?
  var confidence: String?
  var assumptions: String?
  var items: [DescribeItem]
  static let known: Set<String> = ["name", "note", "confidence", "assumptions", "items"]
}

nonisolated struct DescriptionCore: StampedCore {
  var id: String
  var text: String
  var startedAt: Date
  var endedAt: Date?
  var name: String?
  var activity: String?
  var healthWorkoutId: String?
  var by: String
  var updatedAt: Date
  var deleted: Bool?
  /// Set by the server: "working", "ready" or "failed". Missing until the server has seen it.
  var state: String?
  var reason: String?
  var result: DescribeResult?
  /// Set by the server (addendum 2): how many pictures it holds for this description, when above 0.
  var pictureCount: Int?
  /// Where the pictures came from (addendum 2): "photos", "camera", "pdf", "file" or "shared". Information only.
  var pictureFrom: String?
  static let known: Set<String> = ["id", "text", "startedAt", "endedAt", "name", "activity", "healthWorkoutId", "by", "updatedAt", "deleted",
                                   "state", "reason", "result", "pictureCount", "pictureFrom"]
  /// The fields only the server writes, and the picture bytes; they never go back up on a plain re-post.
  static let serverOnly: Set<String> = ["rev", "state", "reason", "result", "pictureCount", "pictures"]

  init(id: String, text: String, startedAt: Date, endedAt: Date?, name: String?, activity: String?, healthWorkoutId: String?, by: String,
       updatedAt: Date, deleted: Bool?, state: String?, reason: String?, result: DescribeResult?, pictureCount: Int? = nil, pictureFrom: String? = nil) {
    self.id = id; self.text = text; self.startedAt = startedAt; self.endedAt = endedAt; self.name = name; self.activity = activity
    self.healthWorkoutId = healthWorkoutId; self.by = by; self.updatedAt = updatedAt; self.deleted = deleted; self.state = state
    self.reason = reason; self.result = result; self.pictureCount = pictureCount; self.pictureFrom = pictureFrom
  }

  enum CodingKeys: String, CodingKey {
    case id, text, startedAt, endedAt, name, activity, healthWorkoutId, by, updatedAt, deleted, state, reason, result, pictureCount, pictureFrom
  }

  /// A withdrawn description comes back from the server bare: id, by, updatedAt, deleted, state and
  /// reason, with no words and no times. It still decodes (empty words, its time as the start).
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    by = try c.decodeIfPresent(String.self, forKey: .by) ?? "user"
    updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
    startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? updatedAt
    endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
    name = try c.decodeIfPresent(String.self, forKey: .name)
    activity = try c.decodeIfPresent(String.self, forKey: .activity)
    healthWorkoutId = try c.decodeIfPresent(String.self, forKey: .healthWorkoutId)
    deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted)
    state = try c.decodeIfPresent(String.self, forKey: .state)
    reason = try c.decodeIfPresent(String.self, forKey: .reason)
    result = try c.decodeIfPresent(DescribeResult.self, forKey: .result)
    pictureCount = try c.decodeIfPresent(Int.self, forKey: .pictureCount)
    pictureFrom = try c.decodeIfPresent(String.self, forKey: .pictureFrom)
  }
}

typealias DescribeSet = Kept<DescribeSetCore>
typealias DescribeItem = Kept<DescribeItemCore>
typealias DescribeResult = Kept<DescribeResultCore>
typealias WorkoutDescription = Kept<DescriptionCore>

nonisolated extension WorkoutDescription {
  enum Phase: Equatable, Sendable {
    case working
    case ready(DescribeResult)
    case failed(String)
  }

  /// Working until the server says otherwise; ready only with an answer to show.
  var phase: Phase {
    switch core.state {
    case "ready":
      if let result = core.result, !result.items.isEmpty { return .ready(result) }
      return .failed("The answer came back empty.")
    case "failed": return .failed(core.reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "NavFit could not work it out.")
    default: return .working
    }
  }

  var isWorking: Bool { !isDeleted && phase == .working }

  /// The words under the History row.
  var rowLine: String {
    switch phase {
    case .working: "Working it out..."
    case .ready: "Ready to check"
    case .failed(let reason): reason
    }
  }

  /// The upload form: the server's own fields (rev, state, reason, result) left out, everything else kept.
  var forUpload: WorkoutDescription {
    var copy = self
    copy.core.state = nil
    copy.core.reason = nil
    copy.core.result = nil
    copy.core.pictureCount = nil
    for key in DescriptionCore.serverOnly { copy.extra[key] = nil }
    return copy
  }
}

nonisolated extension DescribeResult {
  /// "Fairly sure" and the like, for the review screen.
  var confidenceWords: String {
    switch core.confidence {
    case "high": "Sure"
    case "medium": "Fairly sure"
    case "low": "Not sure, check it"
    default: "Check it"
    }
  }
}

nonisolated extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - What a past workout belongs to

/// The time and Apple Health workout a past workout (described or entered) is saved against.
nonisolated struct PastTarget: Equatable, Sendable {
  var startedAt: Date
  var endedAt: Date
  var name: String?
  var activity: String?
  var healthWorkoutId: String?
  var avgHeartRate: Double?
  var energyKcal: Double?
  /// The user chose to keep it apart from an overlapping Apple Health workout.
  var keepApart = false

  /// An Apple Health workout: its times, name, heart rate and energy.
  static func health(_ w: WorkoutItem) -> PastTarget {
    let kind = WorkoutNames.kind(w.activity)
    return PastTarget(startedAt: Wire.whole(w.start), endedAt: Wire.whole(w.end), name: kind, activity: kind, healthWorkoutId: w.id,
                      avgHeartRate: w.averageHeartRate.map { $0.rounded() }, energyKcal: w.energyKcal.map { $0.rounded() })
  }

  /// A workout the user never recorded: the start and length the user picked.
  static func picked(start: Date, minutes: Int, name: String?) -> PastTarget {
    let start = Wire.whole(start)
    return PastTarget(startedAt: start, endedAt: start.addingTimeInterval(TimeInterval(max(1, minutes) * 60)), name: name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
  }

  /// Minutes this workout adds to the day's Strain on the server (the contract's rule): none when an Apple
  /// Health workout already counts it, else its length.
  var strainMinutes: Int { healthWorkoutId == nil ? Int((endedAt.timeIntervalSince(startedAt) / 60).rounded()) : 0 }

  /// An Apple Health workout that overlaps the picked time and has no NavFit session yet: offered to attach to.
  static func overlapping(start: Date, end: Date, among workouts: [WorkoutItem], sessions: [Session]) -> WorkoutItem? {
    let probe = Session(SessionCore(id: "probe", planId: nil, name: "", startedAt: start, endedAt: end, effort: nil, note: nil, device: "iphone",
                                    healthWorkoutId: nil, avgHeartRate: nil, energyKcal: nil, by: "user", updatedAt: start, deleted: nil, items: []))
    let taken = Set(sessions.filter { !$0.isDeleted }.compactMap(\.healthWorkoutId))
    return StrengthStats.match(probe, among: workouts, taken: taken)
  }
}

nonisolated extension PastTarget {
  /// Apple Health workouts of today and yesterday that have no NavFit session yet, newest first: what a
  /// file opened from another app is offered to attach to.
  static func recentForSharing(_ workouts: [WorkoutItem], sessions: [Session], now: Date, calendar: Calendar = .current) -> [WorkoutItem] {
    guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return [] }
    let taken = Set(sessions.filter { !$0.isDeleted }.compactMap(\.healthWorkoutId))
    return workouts.filter { $0.start >= yesterday && $0.start <= now && !taken.contains($0.id) }.sorted { $0.start > $1.start }
  }
}

nonisolated extension Session {
  /// Kept apart from Apple Health on purpose ("pairWithHealth": false): never paired automatically.
  var keepsApart: Bool { extra["pairWithHealth"] == .bool(false) }
  /// The description this session was saved from, if any.
  var describedFrom: String? { if case .string(let id)? = extra["describedFrom"] { id } else { nil } }
}

// MARK: - Matching names to the library

/// Matches a name the server gave to an exercise in the library (built-in or the user's own). In order: the
/// exact name; the name with case and punctuation folded; common variants (plurals, "kb", "db",
/// "pull up", "pull-up" and "pullup"); then the words, which must agree in the main noun and the
/// equipment and share at least two words. One shared word never matches ("press" never turns
/// "Leg Press" into "Bench Press"), and a word match that fits more than one exercise matches none.
nonisolated enum ExerciseMatch {
  enum How: String, Sendable { case exact, folded, variant, words }

  struct Found: Equatable, Sendable {
    var exercise: Exercise
    var how: How
  }

  static let equipmentWords: [String: Equipment] = [
    "barbell": .barbell, "dumbbell": .dumbbell, "kettlebell": .kettlebell, "cable": .cable, "machine": .machine,
    "band": .band, "bodyweight": .bodyweight,
  ]

  private static let short: [String: String] = [
    "kb": "kettlebell", "kbs": "kettlebell", "db": "dumbbell", "dbs": "dumbbell", "bb": "barbell", "bw": "bodyweight",
    "kettlebells": "kettlebell", "dumbbells": "dumbbell", "barbells": "barbell", "cables": "cable", "bands": "band", "machines": "machine",
  ]

  private static let joined: [(String, String)] = [("kettle bell", "kettlebell"), ("dumb bell", "dumbbell"), ("bar bell", "barbell"),
                                                   ("body weight", "bodyweight")]

  /// Names said in other words, as the library has them.
  private static let synonyms: [String: String] = [
    "rower": "rowing machine", "rowing": "rowing machine", "row erg": "rowing machine", "erg": "rowing machine", "indoor row": "rowing machine",
    "assault bike": "air bike", "skipping": "jump rope", "skipping rope": "jump rope", "pressup": "push up",
  ]

  private static let filler: Set<String> = ["a", "an", "the", "of", "with", "on"]

  /// Lower case, accents and punctuation gone, single spaces.
  static func fold(_ s: String) -> String {
    let lowered = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_GB"))
    let apostrophes = lowered.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
    let spaced = String(apostrophes.map { $0.isLetter || $0.isNumber ? $0 : " " })
    return spaced.split(separator: " ").joined(separator: " ")
  }

  private static func singular(_ w: String) -> String {
    guard w.count > 3 else { return w }
    for end in ["sses", "ches", "shes", "xes"] where w.hasSuffix(end) { return String(w.dropLast(2)) }
    if w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") { return String(w.dropLast()) }
    return w
  }

  /// The words of a name in one canonical form: folded, short forms spelt out, "x up" joined into "xup",
  /// plurals made singular, filler words dropped.
  static func tokens(_ s: String) -> [String] {
    var text = fold(s)
    for (a, b) in joined { text = text.replacingOccurrences(of: a, with: b) }
    var words = text.split(separator: " ").map { short[String($0)] ?? String($0) }
    var out: [String] = []
    for w in words.indices {
      let word = words[w]
      if (word == "up" || word == "ups"), let last = out.last, equipmentWords[last] == nil {
        out[out.count - 1] = last + "up"
        continue
      }
      out.append(word)
    }
    words = out.map(singular).filter { !filler.contains($0) }
    let line = words.joined(separator: " ")
    // A synonym is written as the library names it, so it goes through the same steps once.
    if let same = synonyms[line] { return tokens(same) }
    return words
  }

  /// The words that are not equipment, and the equipment a name carries.
  private static func split(_ words: [String]) -> (words: [String], equipment: Equipment?) {
    var rest: [String] = []
    var eq: Equipment?
    for w in words { if let e = equipmentWords[w] { eq = eq ?? e } else { rest.append(w) } }
    return (rest, eq)
  }

  static func find(_ name: String, equipment: String?, custom: [Exercise]) -> Found? {
    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty else { return nil }
    let candidates = custom.filter { !$0.isDeleted } + ExerciseLibrary.all
    let given = equipment.flatMap(Equipment.init(rawValue:)).flatMap { $0 == .other ? nil : $0 }
    let mine = tokens(clean)
    let folded = fold(clean)
    var early: Found?
    if let ex = candidates.first(where: { $0.name == clean }) { early = Found(exercise: ex, how: .exact) }
    else if let ex = candidates.first(where: { fold($0.name) == folded }) { early = Found(exercise: ex, how: .folded) }
    else if let ex = candidates.first(where: { tokens($0.name).sorted() == mine.sorted() }) { early = Found(exercise: ex, how: .variant) }
    // A name that fits, but with other equipment than the answer gave ("Bench press" with dumbbells):
    // the words decide, and the name stands only when they find nothing.
    if let early, given == nil || Equipment(rawValue: early.exercise.equipment) == given { return early }
    return words(mine, equipment: given, candidates: candidates) ?? early
  }

  /// The words step: the main noun (the last word that is not equipment) and the equipment must agree,
  /// and either all the other words are the same or at least two are shared. Only one exercise may fit.
  private static func words(_ mine: [String], equipment given: Equipment?, candidates: [Exercise]) -> Found? {
    let (words, named) = split(mine)
    guard let noun = words.last, let eq = named ?? given else { return nil }
    var same: [Exercise] = []
    var close: [Exercise] = []
    for ex in candidates {
      let (theirs, _) = split(tokens(ex.name))
      guard theirs.last == noun, Equipment(rawValue: ex.equipment) == eq else { continue }
      if Set(theirs) == Set(words) { same.append(ex) } else if Set(theirs).intersection(words).count >= 2 { close.append(ex) }
    }
    if same.count == 1 { return Found(exercise: same[0], how: .words) }
    if same.isEmpty, close.count == 1 { return Found(exercise: close[0], how: .words) }
    return nil
  }
}

// MARK: - From an answer to a session the user can check

/// An exercise the answer named that is not in the library yet. Saving keeps it as the user's own exercise.
nonisolated struct NewExercise: Equatable, Sendable {
  var name: String
  var equipment: Equipment
  var kind: ExerciseKind
  /// The user chose "Keep as my own" (saving makes it the user's own exercise either way).
  var kept = false
}

/// A past workout being checked or entered: the session as it will be saved, and the exercises in it
/// that are new (by item id).
nonisolated struct PastDraft: Equatable, Sendable {
  var session: Session
  var newExercises: [String: NewExercise] = [:]

  /// An empty past workout for "Enter it myself".
  static func empty(_ target: PastTarget, now: Date) -> PastDraft {
    PastDraft(session: Session(SessionCore(
      id: StrengthBook.newId(), planId: nil, name: target.name ?? StrengthBook.defaultName(target.startedAt), startedAt: target.startedAt,
      endedAt: target.endedAt, effort: nil, note: nil, device: "iphone", healthWorkoutId: target.healthWorkoutId,
      avgHeartRate: target.avgHeartRate, energyKcal: target.energyKcal, by: "user", updatedAt: now, deleted: nil, items: [])))
  }

  /// The answer as a session: each exercise matched to the library, the ones it cannot match marked
  /// new, every set done. At most 30 exercises and 20 sets each, values inside the contract's limits.
  static func from(_ d: WorkoutDescription, result: DescribeResult, target: PastTarget, custom: [Exercise], now: Date) -> PastDraft {
    var draft = empty(target, now: now)
    if let name = result.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty { draft.session.name = String(name.prefix(120)) }
    for item in result.items.prefix(30) {
      let sets = item.sets.prefix(20).map { s in
        SessionSet(SessionSetCore(id: StrengthBook.newId(), kind: s.kind == "warmup" ? "warmup" : "work", plannedKg: nil, plannedReps: nil,
                                  plannedSeconds: nil, plannedRestSeconds: nil, kg: Wire.kg(s.kg), reps: s.reps.map { min(1000, max(0, $0)) },
                                  seconds: s.seconds.map { min(86_400, max(0, $0)) }, startedAt: nil, endedAt: nil, restTakenSeconds: nil, done: true))
      }
      let itemId = StrengthBook.newId()
      let name = String(item.exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
      var core = SessionItemCore(id: itemId, exerciseId: "", exerciseName: name, equipment: Equipment.other.rawValue,
                                 supersetGroup: item.supersetGroup, note: item.note, sets: Array(sets))
      if let found = ExerciseMatch.find(name, equipment: item.equipment, custom: custom) {
        core.exerciseId = found.exercise.id
        core.exerciseName = found.exercise.name
        core.equipment = found.exercise.equipment
      } else {
        let eq = item.equipment.flatMap(Equipment.init(rawValue:)) ?? .other
        core.exerciseId = "new." + itemId
        core.equipment = eq.rawValue
        draft.newExercises[itemId] = NewExercise(name: name.isEmpty ? "Exercise" : name, equipment: eq, kind: PastDraft.kind(of: core.sets))
      }
      draft.session.items.append(SessionItem(core))
    }
    draft.session.items.tidySupersets()
    return draft
  }

  /// What a new exercise records, from its sets: any seconds means time, any weight means weight and reps.
  static func kind(of sets: [SessionSet]) -> ExerciseKind {
    if sets.contains(where: { $0.seconds != nil }) { return .duration }
    if sets.contains(where: { ($0.kg ?? 0) > 0 }) { return .weightReps }
    return .reps
  }

  /// The user picked a library exercise for a new one.
  mutating func pick(_ ex: Exercise, forItem itemId: String) {
    guard let i = session.items.firstIndex(where: { $0.id == itemId }) else { return }
    session.items[i].exerciseId = ex.id
    session.items[i].exerciseName = ex.name
    session.items[i].equipment = ex.equipment
    newExercises[itemId] = nil
  }

  /// An exercise added from the library in the past-workout editor: last time's numbers (or none) as
  /// done values, no rest and no times.
  mutating func add(_ item: SessionItem) {
    var item = item
    for j in item.sets.indices { item.sets[j] = PastDraft.done(item.sets[j]) }
    session.items.append(item)
  }

  /// A set as a past workout keeps it: the values (the planned ones when none were typed), done, no times.
  static func done(_ s: SessionSet) -> SessionSet {
    var s = s
    s.kg = s.kg ?? s.plannedKg
    s.reps = s.reps ?? s.plannedReps
    s.seconds = s.seconds ?? s.plannedSeconds
    s.plannedKg = nil
    s.plannedReps = nil
    s.plannedSeconds = nil
    s.plannedRestSeconds = nil
    s.done = true
    return s
  }

  mutating func removeItem(_ index: Int) {
    guard session.items.indices.contains(index) else { return }
    newExercises[session.items[index].id] = nil
    session.removeItem(index)
  }
}

nonisolated extension Session {
  /// A new set at the end of an exercise in a past workout: the last set's values, done, no times or rest.
  mutating func addPastSet(item: Int) {
    guard core.items.indices.contains(item) else { return }
    let last = core.items[item].sets.last
    core.items[item].sets.append(SessionSet(SessionSetCore(
      id: StrengthBook.newId(), kind: "work", plannedKg: nil, plannedReps: nil, plannedSeconds: nil, plannedRestSeconds: nil,
      kg: last?.kg ?? last?.plannedKg, reps: last?.reps ?? last?.plannedReps, seconds: last?.seconds ?? last?.plannedSeconds,
      startedAt: nil, endedAt: nil, restTakenSeconds: nil, done: true)))
  }

  /// A set left undone in a recorded workout, counted as done when the user edits it later.
  mutating func countDone(_ ref: SetRef) {
    guard set(ref) != nil else { return }
    core.items[ref.item].sets[ref.set] = PastDraft.done(core.items[ref.item].sets[ref.set])
  }
}

// MARK: - The book

nonisolated extension StrengthBook {
  var descriptions: [WorkoutDescription] { store.describe ?? [] }
  func description(_ id: String) -> WorkoutDescription? { descriptions.first { $0.id == id } }

  /// Descriptions not withdrawn, newest first.
  var liveDescriptions: [WorkoutDescription] {
    descriptions.filter { !$0.isDeleted }.sorted { $0.startedAt > $1.startedAt }
  }

  /// The live description of an Apple Health workout, if the user has described it.
  func description(forHealth id: String) -> WorkoutDescription? {
    liveDescriptions.first { $0.healthWorkoutId == id }
  }

  /// Any description still being worked out (the phone polls while there is one).
  var hasWorkingDescription: Bool { descriptions.contains(where: \.isWorking) }

  /// A non-deleted session already holding this Apple Health workout.
  func session(forHealth id: String) -> Session? { sessions.first { !$0.isDeleted && $0.healthWorkoutId == id } }

  mutating func markPending(describe id: String) { if !store.pending.describe.contains(id) { store.pending.describe.append(id) } }

  /// Sends what the user said to be worked out. Words are cut to 2,000 characters; empty words send nothing.
  /// A Health workout already described gets the same description again, with the new words.
  @discardableResult
  mutating func describe(_ text: String, target: PastTarget, pictures: PictureChange = .keep, pictureFrom: String? = nil, now: Date) -> String? {
    var words = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
    // With pictures and no words, the fixed line goes (the words stay required on the wire).
    if words.isEmpty, pictures == .replace { words = "See the attached pictures." }
    guard !words.isEmpty else { return nil }
    if let id = target.healthWorkoutId, let old = description(forHealth: id) {
      retry(old.id, text: words, pictures: pictures, pictureFrom: pictureFrom, now: now)
      return old.id
    }
    let id = Self.newId()
    let record = WorkoutDescription(DescriptionCore(
      id: id, text: words, startedAt: target.startedAt, endedAt: target.endedAt, name: target.name, activity: target.activity,
      healthWorkoutId: target.healthWorkoutId, by: "user", updatedAt: stamp(now), deleted: nil, state: nil, reason: nil, result: nil,
      pictureFrom: pictures == .replace ? pictureFrom : nil))
    var all = descriptions
    all.append(record)
    store.describe = all
    markPending(describe: id)
    // A new description without pictures never sends a `pictures` field.
    if pictures == .replace { markPending(pictures: id) }
    return id
  }

  /// What the next post of a description does with its pictures (addendum 2).
  enum PictureChange: Equatable, Sendable {
    /// No `pictures` field: the server keeps the ones it holds ("Try again" uploads no bytes).
    case keep
    /// The phone's own copy goes up and replaces the server's (new pictures, or sent again after a sweep).
    case replace
    /// `"pictures": []`: the server removes its pictures and answers from the words alone.
    case remove
  }

  mutating func markPending(pictures id: String) { if !store.pending.pictures.contains(id) { store.pending.pictures.append(id) } }

  /// Asks again (after a failure, or with new words or pictures): the same id with a later `updatedAt`.
  mutating func retry(_ id: String, text: String? = nil, pictures: PictureChange = .keep, pictureFrom: String? = nil, now: Date) {
    guard var all = store.describe, let i = all.firstIndex(where: { $0.id == id }) else { return }
    if let text, !text.isEmpty { all[i].text = String(text.prefix(2000)) }
    all[i].state = nil
    all[i].reason = nil
    all[i].result = nil
    all[i].deleted = nil
    if pictures == .replace, let pictureFrom { all[i].pictureFrom = pictureFrom }
    if pictures == .remove { all[i].pictureFrom = nil; all[i].pictureCount = nil }
    all[i].updatedAt = stamp(now)
    store.describe = all
    markPending(describe: id)
    switch pictures {
    case .keep: store.pending.pictures.removeAll { $0 == id }
    case .replace, .remove: markPending(pictures: id)
    }
  }

  /// Withdraws a description (Discard, or after Save): a tombstone, so the server stops and forgets it.
  mutating func withdraw(_ id: String, now: Date) {
    guard var all = store.describe, let i = all.firstIndex(where: { $0.id == id }), !all[i].isDeleted else { return }
    // A tombstone carries no pictures; the server deletes its copy at once.
    store.pending.pictures.removeAll { $0 == id }
    all[i].deleted = true
    all[i].updatedAt = stamp(now)
    store.describe = all
    markPending(describe: id)
  }

  enum PastProblem: Error, Equatable {
    /// This Apple Health workout already has a NavFit session (saved on the other phone, perhaps).
    case alreadySaved(String)
    case empty
  }

  /// Saves a past workout as a normal session: its times, Apple Health workout, heart rate and energy
  /// from the target, every set done, `describedFrom` when it came from a description (which is then
  /// withdrawn). New exercises become the user's own. Saving the same draft again changes the same session.
  @discardableResult
  mutating func savePast(_ draft: PastDraft, target: PastTarget, describedFrom: String? = nil, now: Date) throws(PastProblem) -> String {
    guard !draft.session.items.isEmpty else { throw .empty }
    if let hid = target.healthWorkoutId, let other = session(forHealth: hid), other.id != draft.session.id { throw .alreadySaved(other.id) }
    var s = draft.session
    s.items = resolveNew(s.items, draft.newExercises, now: now)
    for i in s.items.indices { for j in s.items[i].sets.indices { s.items[i].sets[j] = PastDraft.done(s.items[i].sets[j]) } }
    s.items.tidySupersets()
    let name = s.name.trimmingCharacters(in: .whitespacesAndNewlines)
    s.name = String((name.nilIfEmpty ?? target.name ?? Self.defaultName(target.startedAt)).prefix(120))
    s.startedAt = Wire.whole(target.startedAt)
    s.endedAt = max(Wire.whole(target.endedAt), s.startedAt)
    s.device = "iphone"
    s.planId = nil
    s.healthWorkoutId = target.healthWorkoutId
    s.avgHeartRate = target.healthWorkoutId == nil ? nil : target.avgHeartRate
    s.energyKcal = target.healthWorkoutId == nil ? nil : target.energyKcal
    s.by = "user"
    s.deleted = nil
    if let describedFrom { s.extra["describedFrom"] = .string(describedFrom) }
    if target.keepApart && target.healthWorkoutId == nil { s.extra["pairWithHealth"] = .bool(false) }
    s.extra["rev"] = nil
    s.updatedAt = stamp(now)
    if let i = store.sessions.firstIndex(where: { $0.id == s.id }) { store.sessions[i] = s } else { store.sessions.append(s) }
    markPending(session: s.id)
    if let describedFrom { withdraw(describedFrom, now: now) }
    return s.id
  }

  /// Saves the user's changes to a saved session's exercises and sets (Edit from History). Added sets are done.
  mutating func saveEdit(_ draft: PastDraft, now: Date) {
    let items = resolveNew(draft.session.items, draft.newExercises, now: now)
    let name = draft.session.name.trimmingCharacters(in: .whitespacesAndNewlines)
    change(session: draft.session.id, now: now) { s in
      s.items = items
      s.items.tidySupersets()
      if !name.isEmpty { s.name = String(name.prefix(120)) }
    }
  }

  /// New exercises become custom exercises, and their items point at them.
  private mutating func resolveNew(_ items: [SessionItem], _ new: [String: NewExercise], now: Date) -> [SessionItem] {
    var items = items
    for i in items.indices {
      guard let n = new[items[i].id] else { continue }
      let existing = customExercises.first { ExerciseMatch.fold($0.name) == ExerciseMatch.fold(n.name) }
      let id = existing?.id ?? saveCustom(name: n.name, equipment: n.equipment, primary: [], secondary: [], kind: n.kind, now: now)
      items[i].exerciseId = id
      items[i].exerciseName = exercise(id)?.name ?? n.name
      items[i].equipment = exercise(id)?.equipment ?? n.equipment.rawValue
    }
    return items
  }
}
