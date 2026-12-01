import Foundation

// Plain Swift: everything NavFit keeps about strength training, as one versioned value that is saved
// to one file after every change. The records inside have the contract's shape, so the store and the
// upload are the same JSON. A record changed on the phone is marked pending until the server has it.

nonisolated struct PendingIds: Codable, Equatable, Sendable {
  var exercises: [String] = []
  var plans: [String] = []
  var sessions: [String] = []
  /// Descriptions of past workouts to send (addendum 1). Missing from stores written before it.
  var describe: [String] = []
  /// Descriptions whose next post carries a `pictures` field (addendum 2): the phone's own copy, or an
  /// empty list when the user took them all away. Such a post goes in a request of its own.
  var pictures: [String] = []

  init(exercises: [String] = [], plans: [String] = [], sessions: [String] = [], describe: [String] = [], pictures: [String] = []) {
    self.exercises = exercises
    self.plans = plans
    self.sessions = sessions
    self.describe = describe
    self.pictures = pictures
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    exercises = try c.decodeIfPresent([String].self, forKey: .exercises) ?? []
    plans = try c.decodeIfPresent([String].self, forKey: .plans) ?? []
    sessions = try c.decodeIfPresent([String].self, forKey: .sessions) ?? []
    describe = try c.decodeIfPresent([String].self, forKey: .describe) ?? []
    pictures = try c.decodeIfPresent([String].self, forKey: .pictures) ?? []
  }

  var isEmpty: Bool { exercises.isEmpty && plans.isEmpty && sessions.isEmpty && describe.isEmpty }
  var count: Int { exercises.count + plans.count + sessions.count + describe.count }
}

nonisolated struct StoreCore: KnownFields {
  var storeVersion: Int
  var schema: Int
  /// The server's newest revision seen by the phone (never a phone clock).
  var cursor: Int
  var pending: PendingIds
  /// The last `updatedAt` handed out, so every change gets a later whole second than the one before.
  var lastStamp: Date?
  var exercises: [Exercise]
  var plans: [Plan]
  var sessions: [Session]
  /// Which Watch events have been applied (WatchShared/WatchEvents.swift). Local only, never sent.
  var watchInbox: WatchInbox?
  /// The server the cursor and the sent marks belong to. Missing from a store last synced with the server.
  var server: String? = nil
  /// Descriptions of past workouts, as sent and as the server answered them (addendum 1).
  var describe: [WorkoutDescription]? = nil
  /// Descriptions whose swept pictures were sent again, with the stamp of that ask (addendum 2). Local only.
  var picturesResent: [String]? = nil
  static let known: Set<String> = ["storeVersion", "schema", "cursor", "pending", "lastStamp", "exercises", "plans", "sessions", "watchInbox", "server",
                                   "describe", "picturesResent"]
}

nonisolated struct StrengthBook: Equatable, Sendable {
  /// Version 1 was the bare contract body ({ schema, exercises, plans, sessions }); version 2 adds the
  /// cursor and the pending marks.
  static let currentVersion = 2

  var store: Kept<StoreCore>

  init() {
    store = Kept(StoreCore(storeVersion: Self.currentVersion, schema: 1, cursor: 0, pending: PendingIds(), lastStamp: nil,
                           exercises: [], plans: [], sessions: [], watchInbox: nil))
  }

  init(store: Kept<StoreCore>) { self.store = store }

  var exercises: [Exercise] { store.exercises }
  var plans: [Plan] { store.plans }
  var sessions: [Session] { store.sessions }
  var pending: PendingIds { store.pending }
  var cursor: Int { store.cursor }
  var server: String? { store.server }

  // MARK: Time stamps

  /// A whole second strictly later than the last one handed out, so two quick edits never tie on the server.
  mutating func stamp(_ now: Date) -> Date {
    var t = Wire.whole(now)
    if let last = store.lastStamp, t <= last { t = last.addingTimeInterval(1) }
    store.lastStamp = t
    return t
  }

  static func newId() -> String { UUID().uuidString.lowercased() }

  // MARK: Looking things up

  /// Plans to show: not deleted, by name.
  var livePlans: [Plan] { plans.filter { !$0.isDeleted }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

  var customExercises: [Exercise] { exercises.filter { !$0.isDeleted } }

  /// A built-in or custom exercise by id (a deleted custom one still answers, for old records).
  func exercise(_ id: String) -> Exercise? {
    ExerciseLibrary.byId[id] ?? exercises.first { $0.id == id }
  }

  func plan(_ id: String) -> Plan? { plans.first { $0.id == id } }
  func session(_ id: String) -> Session? { sessions.first { $0.id == id } }

  /// The workout still running, if any: started on this phone, or on the Watch and delivered to it.
  var running: Session? { sessions.first { $0.isRunning && ($0.device == "iphone" || $0.device == "watch") } }

  /// Finished sessions, newest first.
  var finished: [Session] {
    sessions.filter { !$0.isDeleted && $0.endedAt != nil }.sorted { $0.startedAt > $1.startedAt }
  }

  // MARK: Pending marks

  mutating func markPending(exercise id: String) { if !store.pending.exercises.contains(id) { store.pending.exercises.append(id) } }
  mutating func markPending(plan id: String) { if !store.pending.plans.contains(id) { store.pending.plans.append(id) } }
  mutating func markPending(session id: String) { if !store.pending.sessions.contains(id) { store.pending.sessions.append(id) } }

  // MARK: Exercises

  /// Adds a custom exercise, or saves a change to one.
  @discardableResult
  mutating func saveCustom(name: String, equipment: Equipment, primary: [Muscle], secondary: [Muscle], kind: ExerciseKind,
                           id: String? = nil, now: Date) -> String {
    let id = id ?? Self.newId()
    let when = stamp(now)
    let core = ExerciseCore(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), equipment: equipment.rawValue,
                            primary: primary.map(\.rawValue), secondary: secondary.map(\.rawValue), kind: kind.rawValue,
                            custom: true, by: "user", updatedAt: when, deleted: nil)
    if let i = store.exercises.firstIndex(where: { $0.id == id }) {
      store.exercises[i].core = core
    } else {
      store.exercises.append(Exercise(core))
    }
    markPending(exercise: id)
    return id
  }

  /// Deleting a custom exercise leaves a tombstone. Plans and sessions keep their copy of its name.
  mutating func deleteCustom(_ id: String, now: Date) {
    guard let i = store.exercises.firstIndex(where: { $0.id == id }) else { return }
    store.exercises[i].deleted = true
    store.exercises[i].updatedAt = stamp(now)
    markPending(exercise: id)
  }

  // MARK: Plans

  /// Saves a plan (new or changed). The id stays; `updatedAt` moves on.
  mutating func savePlan(_ plan: Plan, now: Date) {
    var plan = plan
    plan.updatedAt = stamp(now)
    plan.by = "user"
    if let i = store.plans.firstIndex(where: { $0.id == plan.id }) { store.plans[i] = plan } else { store.plans.append(plan) }
    markPending(plan: plan.id)
  }

  mutating func deletePlan(_ id: String, now: Date) {
    guard let i = store.plans.firstIndex(where: { $0.id == id }) else { return }
    store.plans[i].deleted = true
    store.plans[i].updatedAt = stamp(now)
    markPending(plan: id)
  }

  /// A copy with a new id and new item ids, named "<name> copy".
  @discardableResult
  mutating func copyPlan(_ id: String, now: Date) -> String? {
    guard var copy = plan(id) else { return nil }
    copy.id = Self.newId()
    copy.name = copy.name + " copy"
    copy.deleted = nil
    copy.extra["rev"] = nil
    for i in copy.items.indices { copy.items[i].id = Self.newId() }
    savePlan(copy, now: now)
    return copy.id
  }

  // MARK: Sessions

  /// Changes one session and marks it pending. Nothing happens to a session that is not there.
  mutating func change(session id: String, now: Date, _ edit: (inout Session) -> Void) {
    guard let i = store.sessions.firstIndex(where: { $0.id == id }) else { return }
    var s = store.sessions[i]
    edit(&s)
    guard s != store.sessions[i] else { return }
    s.updatedAt = stamp(now)
    store.sessions[i] = s
    markPending(session: id)
  }

  /// Starts a workout, empty or from a plan, unless one is already running (then that one is returned).
  /// The session copies names, equipment and planned values now: later plan or library edits never reach it.
  @discardableResult
  mutating func startSession(plan planId: String?, name: String? = nil, now: Date) -> String {
    if let running { return running.id }
    let plan = planId.flatMap { self.plan($0) }
    let id = Self.newId()
    let items: [SessionItem] = (plan?.items ?? []).map { item in
      SessionItem(SessionItemCore(
        id: Self.newId(), exerciseId: item.exerciseId, exerciseName: item.exerciseName,
        equipment: exercise(item.exerciseId)?.equipment ?? Equipment.other.rawValue,
        supersetGroup: item.supersetGroup, note: item.note,
        sets: item.sets.map { set in
          SessionSet(SessionSetCore(id: Self.newId(), kind: set.kind, plannedKg: Wire.kg(set.kg), plannedReps: set.reps,
                                    plannedSeconds: set.seconds, plannedRestSeconds: set.restSeconds,
                                    kg: nil, reps: nil, seconds: nil, startedAt: nil, endedAt: nil, restTakenSeconds: nil, done: false))
        }))
    }
    let when = stamp(now)
    let session = Session(SessionCore(
      id: id, planId: plan?.id, name: name ?? plan?.name ?? Self.defaultName(now), startedAt: Wire.whole(now), endedAt: nil, effort: nil,
      note: nil, device: "iphone", healthWorkoutId: nil, avgHeartRate: nil, energyKcal: nil, by: "user", updatedAt: when,
      deleted: nil, items: items))
    store.sessions.append(session)
    markPending(session: id)
    return id
  }

  /// "Morning workout", "Afternoon workout" or "Evening workout".
  static func defaultName(_ now: Date, calendar: Calendar = .current) -> String {
    let hour = calendar.component(.hour, from: now)
    return hour < 12 ? "Morning workout" : hour < 18 ? "Afternoon workout" : "Evening workout"
  }

  mutating func deleteSession(_ id: String, now: Date) {
    change(session: id, now: now) { $0.deleted = true }
  }

  // MARK: Last time and adding exercises

  /// The sets of the last finished session that did this exercise (the done ones), with its date.
  func lastTime(_ exerciseId: String, before: Date? = nil, excluding sessionId: String? = nil) -> (date: Date, sets: [SessionSet])? {
    for s in finished where s.id != sessionId && (before.map { s.startedAt < $0 } ?? true) {
      let sets = s.items.filter { $0.exerciseId == exerciseId }.flatMap(\.sets).filter(\.done)
      if !sets.isEmpty { return (s.startedAt, sets) }
    }
    return nil
  }

  /// A new session item for an exercise: last time's sets as the plan when there is a last time,
  /// otherwise three work sets (30 seconds each for a timed exercise) with 90 seconds of rest.
  func newItem(for exerciseId: String, in sessionId: String?) -> SessionItem? {
    guard let ex = exercise(exerciseId) else { return nil }
    let sets: [SessionSet]
    if let last = lastTime(exerciseId, excluding: sessionId) {
      sets = last.sets.map { old in
        SessionSet(SessionSetCore(id: Self.newId(), kind: old.kind, plannedKg: old.kg ?? old.plannedKg, plannedReps: old.reps ?? old.plannedReps,
                                  plannedSeconds: old.seconds ?? old.plannedSeconds, plannedRestSeconds: old.plannedRestSeconds ?? 90,
                                  kg: nil, reps: nil, seconds: nil, startedAt: nil, endedAt: nil, restTakenSeconds: nil, done: false))
      }
    } else {
      let timed = ex.exerciseKind == .duration
      sets = (0..<3).map { _ in
        SessionSet(SessionSetCore(id: Self.newId(), kind: "work", plannedKg: nil, plannedReps: nil, plannedSeconds: timed ? 30 : nil,
                                  plannedRestSeconds: 90, kg: nil, reps: nil, seconds: nil, startedAt: nil, endedAt: nil,
                                  restTakenSeconds: nil, done: false))
      }
    }
    return SessionItem(SessionItemCore(id: Self.newId(), exerciseId: ex.id, exerciseName: ex.name, equipment: ex.equipment,
                                       supersetGroup: nil, note: nil, sets: sets))
  }

  /// What kind of values an item records. Sessions do not carry the kind, so it is read from the sets
  /// (any seconds means timed), then from the library.
  func kind(of item: SessionItem) -> ExerciseKind {
    if item.sets.contains(where: { $0.plannedSeconds != nil || $0.seconds != nil }) { return .duration }
    if let ex = exercise(item.exerciseId) { return ex.exerciseKind }
    return item.sets.contains(where: { $0.kg != nil || $0.plannedKg != nil }) ? .weightReps : .reps
  }

  /// Rewrites the session's plan with what was done today: each set takes the done values (or the
  /// planned ones when it was not done), exercises and supersets as in the session.
  mutating func updatePlan(from sessionId: String, now: Date) -> Bool {
    guard let s = session(sessionId), let planId = s.planId, var plan = plan(planId), !plan.isDeleted else { return false }
    let oldItems = plan.items
    plan.items = s.items.map { item in
      let old = oldItems.first { $0.exerciseId == item.exerciseId }
      var newItem = PlanItem(PlanItemCore(
        id: old?.id ?? Self.newId(), exerciseId: item.exerciseId, exerciseName: item.exerciseName, supersetGroup: item.supersetGroup,
        note: item.note ?? old?.note,
        sets: item.sets.map { set in
          PlanSet(PlanSetCore(kind: set.kind, kg: Wire.kg(set.done ? (set.kg ?? set.plannedKg) : set.plannedKg),
                              reps: set.done ? (set.reps ?? set.plannedReps) : set.plannedReps,
                              seconds: set.done ? (set.seconds ?? set.plannedSeconds) : set.plannedSeconds,
                              restSeconds: set.plannedRestSeconds ?? 90))
        }))
      if let old { newItem.extra = old.extra }
      return newItem
    }
    savePlan(plan, now: now)
    return true
  }
}

nonisolated extension SessionSet {
  /// A set as the rows show it: the done or typed value, else the planned one.
  var shownKg: Double? { core.kg ?? core.plannedKg }
  var shownReps: Int? { core.reps ?? core.plannedReps }
  var shownSeconds: Int? { core.seconds ?? core.plannedSeconds }
  var isWarmup: Bool { core.kind == "warmup" }
  var isRunning: Bool { core.startedAt != nil && core.endedAt == nil && !core.done }
}
