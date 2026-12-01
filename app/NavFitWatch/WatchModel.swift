import Foundation
import Observation
import os
import WatchKit

/// What the Watch shows and keeps. The iPhone keeps the session record; the Watch keeps its ordered log of
/// events the phone has not confirmed (saved to a file after every change, so a relaunch loses nothing)
/// and the plans the phone sent ahead of time.
@Observable
final class WatchModel {
  static let shared = WatchModel()

  enum Screen: Equatable {
    case start
    case countdown(until: Date)
    case workout
    case effort
    case saving
    case summary(WatchSummary)
  }

  struct WatchSummary: Codable, Equatable {
    var seconds: Int
    var sets: Int
    var heartRate: Double?
    var energy: Double?
    var saved: Bool
  }

  /// Saved between launches.
  struct Saved: Codable {
    var pack: WatchPack = .empty
    var log: WatchLog?
    var finished: [String] = []
    var summary: WatchSummary?
  }

  private let logger = Logger(subsystem: "navfit.watch", category: "model")
  private let url: URL
  private(set) var pack: WatchPack = .empty
  private(set) var log: WatchLog?
  /// Sessions already finished here: a late copy of one never starts it again.
  private var finished: [String] = []
  var loop = SetLoop()
  var screen: Screen = .start
  var heartRate: Double?
  var energy: Double?
  var paused = false
  var phoneInReach = false
  /// Started from the iPhone and still waiting for its copy of the workout.
  var waitingForPhone = false

  private let runner = WorkoutRunner.shared
  private let link = PhoneLink.shared
  private var restAlarm: Task<Void, Never>?
  private var lastLiveSent = Date.distantPast

  var session: Session? { log?.shown }

  private init() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NavFit")
    url = support.appendingPathComponent("watch.json")
    if let data = try? Data(contentsOf: url), let saved = try? Wire.decoder().decode(Saved.self, from: data) {
      pack = saved.pack
      log = saved.log
      finished = saved.finished
      if let log, log.shown?.endedAt == nil, log.shown?.isDeleted != true { screen = .workout }
    }
    #if targetEnvironment(simulator)
    if let name = UserDefaults.standard.string(forKey: "NavFitWatchScreen") { loadFixture(name); return }
    #endif
    runner.onStats = { [weak self] hr, kcal in self?.stats(hr, kcal) }
    runner.onRemoteData = { [weak self] data in
      for d in data { if let m = LinkMessage.decode(d) { self?.receive(m) } }
    }
    runner.onMirroringChange = { [weak self] on in if on { self?.deliver() } }
    link.onMessage = { [weak self] m in self?.receive(m) }
    link.onReachable = { [weak self] on in
      self?.phoneInReach = on
      if on { self?.link.send(.hello, queue: false); self?.deliver() }
    }
  }

  func launch() {
    #if targetEnvironment(simulator)
    if UserDefaults.standard.string(forKey: "NavFitWatchScreen") != nil { return }
    #endif
    link.activate()
    for m in link.latestContext() { receive(m) }
    #if targetEnvironment(simulator)
    // The simulator run has no one to tap the Apple Health sheet: it runs without an Apple Health workout.
    if UserDefaults.standard.string(forKey: "NavFitWatchAuto") == nil { Task { await runner.requestAuthorization() } }
    Task { await autoPlay() }
    #else
    Task { await runner.requestAuthorization() }
    #endif
    armRestAlarm()
  }

  private func save() {
    #if targetEnvironment(simulator)
    if UserDefaults.standard.string(forKey: "NavFitWatchScreen") != nil { return }
    #endif
    let saved = Saved(pack: pack, log: log, finished: finished, summary: nil)
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Wire.encoder().encode(saved).write(to: url, options: [.atomic])
    } catch {
      logger.error("watch store not saved")
    }
  }

  // MARK: Starting

  /// Plans sent by the iPhone, by name.
  var plans: [Plan] { pack.plans.filter { !$0.isDeleted }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

  /// A workout started here, from a plan or empty. It works without the phone: the record travels with
  /// the first event and reaches the phone when it is in reach.
  func startAlone(plan planId: String?) {
    let now = Date()
    var book = StrengthBook()
    book.store.plans = pack.plans
    book.store.exercises = pack.exercises
    let id = book.startSession(plan: planId, now: now)
    guard var s = book.session(id) else { return }
    s.core.device = "watch"
    var log = WatchLog(sessionId: id)
    log.record(.started(s), at: now)
    self.log = log
    loop = SetLoop()
    save()
    deliver()
    countdown()
  }

  /// The iPhone pressed Start workout: the system opened this app with a workout configuration.
  func startedFromPhone() {
    if let log, log.shown?.endedAt == nil, runner.isRunning { screen = .workout; return }
    waitingForPhone = log == nil || log?.settled == true
    countdown()
    link.send(.hello, queue: false)
  }

  private func countdown() {
    heartRate = nil
    energy = nil
    paused = false
    screen = .countdown(until: Date().addingTimeInterval(3))
    Task {
      try? await Task.sleep(for: .seconds(3))
      if case .countdown = screen { screen = .workout }
      WKInterfaceDevice.current().play(.start)
      do {
        try await runner.start(at: Date())
      } catch {
        logger.error("workout session did not start")
      }
    }
  }

  // MARK: The set loop

  func state(_ now: Date) -> SetLoop.State {
    guard let s = session else { return .empty }
    return loop.state(s, now: now)
  }

  func perform(_ action: SetLoop.Action) {
    guard var log, let s = log.shown else { return }
    let now = Date()
    let kinds = loop.handle(action, session: s, now: now)
    guard !kinds.isEmpty else { return }
    for k in kinds { log.record(k, at: now) }
    self.log = log
    save()
    deliver()
    armRestAlarm()
    switch action {
    case .play: WKInterfaceDevice.current().play(.start)
    case .tick: WKInterfaceDevice.current().play(.click)
    case .save: WKInterfaceDevice.current().play(.success)
    default: break
    }
  }

  /// A tap on the wrist when rest reaches zero; the timer then counts up in the warning tone.
  private func armRestAlarm() {
    restAlarm?.cancel()
    guard let s = session, let rest = s.rest, rest.target > 0 else { return }
    let wait = rest.endsAt.timeIntervalSinceNow
    guard wait > 0 else { return }
    restAlarm = Task { [weak self] in
      try? await Task.sleep(for: .seconds(wait))
      guard !Task.isCancelled, self?.session?.rest == rest else { return }
      WKInterfaceDevice.current().play(.notification)
    }
  }

  func togglePause() {
    paused.toggle()
    if paused { runner.pause() } else { runner.resume() }
    sendLive(force: true)
  }

  // MARK: Ending

  /// "Hold to end", then the effort dial: the workout ends here.
  func finish(effort: Int) {
    perform(.end(effort: effort))
    Task { await closeHealth() }
  }

  /// Ends the Apple Health workout (saved, or discarded when the switch is off), tells the phone, and
  /// shows the short summary.
  private func closeHealth() async {
    screen = .saving
    restAlarm?.cancel()
    let result = await runner.end(save: pack.saveToHealth)
    if var log {
      log.record(HealthSave.event(saveToHealth: pack.saveToHealth, id: result.id, heartRate: result.heartRate, energy: result.energy), at: Date())
      self.log = log
      finished = Array((finished + [log.sessionId]).suffix(20))
    }
    save()
    deliver()
    WKInterfaceDevice.current().play(.success)
    let s = session
    screen = .summary(WatchSummary(
      seconds: s?.elapsed(Date()) ?? 0,
      sets: s.map { StrengthStats.totals($0).doneSets } ?? 0,
      heartRate: result.heartRate, energy: result.energy, saved: pack.saveToHealth && result.id != nil))
  }

  func closeSummary() {
    screen = .start
    loop = SetLoop()
  }

  // MARK: Talking to the iPhone

  /// Sends every event the phone has not confirmed: over the mirrored session when it runs, and through
  /// WatchConnectivity (queued when the phone is out of reach). Duplicates are harmless: the phone applies
  /// each event once.
  func deliver() {
    guard let log, !log.events.isEmpty else { return }
    let message = LinkMessage.events(log.events)
    link.send(message, queue: true)
    guard let data = try? message.encoded() else { return }
    Task { _ = await runner.send(data) }
  }

  private func stats(_ hr: Double?, _ kcal: Double?) {
    if let hr { heartRate = hr }
    if let kcal { energy = kcal }
    sendLive(force: false)
  }

  private func sendLive(force: Bool) {
    guard let log, force || Date().timeIntervalSince(lastLiveSent) >= 2 else { return }
    lastLiveSent = Date()
    let m = LinkMessage.live(LiveStats(sessionId: log.sessionId, heartRate: heartRate, energyKcal: energy, at: Date(), paused: paused))
    if let data = try? m.encoded() {
      Task {
        if await !runner.send(data), link.reachable { link.send(m, queue: false) }
      }
    }
  }

  func receive(_ message: LinkMessage) {
    switch message {
    case .pack(let p):
      if p.sentAt >= pack.sentAt { pack = p; save() }
    case .snapshot(let snap):
      take(snap)
    case .events, .live, .hello:
      break
    }
  }

  private func take(_ snap: PhoneSnapshot) {
    guard let s = snap.session else { return }
    if var log, log.sessionId == s.id {
      guard log.take(snap) else { return }
      logger.notice("phone copy taken: confirmed \(snap.applied, privacy: .public), \(log.events.count, privacy: .public) left")
      self.log = log
      save()
      armRestAlarm()
      // Ended or discarded on the iPhone while the Apple Health workout still runs here.
      if s.endedAt != nil || s.isDeleted, runner.isRunning, screen != .saving {
        if s.isDeleted {
          Task { _ = await runner.end(save: false); screen = .start }
        } else {
          Task { await closeHealth() }
        }
      }
      return
    }
    // A workout the iPhone is running: join it, unless this Watch already finished it or is busy.
    guard s.isRunning, !finished.contains(s.id) else { return }
    let busy = log.map { $0.shown?.endedAt == nil && $0.shown?.isDeleted != true && !$0.events.isEmpty } ?? false
    guard !busy else { return }
    var fresh = WatchLog(sessionId: s.id, base: s)
    fresh.confirmed = snap.applied
    fresh.nextSeq = snap.applied + 1
    fresh.record(.joined, at: Date())
    logger.notice("joined the phone's workout \(s.id, privacy: .public)")
    log = fresh
    loop = SetLoop()
    save()
    deliver()
    armRestAlarm()
    if waitingForPhone {
      waitingForPhone = false
    } else if !runner.isRunning, screen == .start {
      countdown()
    }
  }
}

// MARK: - Screens for the simulator

#if targetEnvironment(simulator)
extension WatchModel {
  /// `-NavFitWatchAuto join` waits for the workout the iPhone starts; `-NavFitWatchAuto alone` starts the
  /// first plan here. Then it plays two sets (the second at 62.5 kg with one rep fewer), lets one rest run
  /// over, skips the plank and ends with effort 7, a few seconds apart, so a whole workout runs across a
  /// paired iPhone and Watch simulator. Each step is logged.
  func autoPlay() async {
    guard let mode = UserDefaults.standard.string(forKey: "NavFitWatchAuto") else { return }
    func step(_ name: String, _ action: SetLoop.Action, wait: Double) async {
      try? await Task.sleep(for: .seconds(wait))
      perform(action)
      logger.notice("auto \(name, privacy: .public): \(self.state(Date()).name, privacy: .public), \(self.log?.events.count ?? 0, privacy: .public) unconfirmed, hr \(self.heartRate ?? -1, privacy: .public)")
    }
    if mode == "alone" {
      for _ in 0..<30 where plans.isEmpty { try? await Task.sleep(for: .seconds(1)) }
      startAlone(plan: plans.first?.id)
    } else {
      for _ in 0..<60 where log == nil || log?.settled == true { try? await Task.sleep(for: .seconds(1)) }
    }
    logger.notice("auto start: \(self.log?.sessionId ?? "none", privacy: .public)")
    try? await Task.sleep(for: .seconds(4))
    await step("play 1", .play, wait: 1)
    await step("tick 1", .tick, wait: 5)
    await step("save 1", .save, wait: 2)
    await step("play 2", .play, wait: 20)
    await step("tick 2", .tick, wait: 5)
    await step("kg up", .step(.kg, up: true), wait: 1)
    await step("reps down", .step(.reps, up: false), wait: 1)
    await step("save 2", .save, wait: 1)
    await step("skip plank", .skipExercise, wait: 3)
    try? await Task.sleep(for: .seconds(3))
    finish(effort: 7)
    try? await Task.sleep(for: .seconds(6))
    logger.notice("auto end: \(String(describing: self.screen), privacy: .public), \(self.log?.events.count ?? 0, privacy: .public) unconfirmed")
  }

  /// `-NavFitWatchScreen ready` (running, saving, resting, overrun, metrics, controls, effort, summary,
  /// plans, countdown, empty) draws one screen with made-up data, for screenshots.
  fileprivate func loadFixture(_ name: String) {
    let now = Date()
    var book = StrengthBook()
    let plan = Plan(PlanCore(id: "plan-1", name: "Chest and triceps", note: nil, by: "user", updatedAt: now, deleted: nil, items: [
      PlanItem(PlanItemCore(id: "pi-1", exerciseId: "ex.bench-press-barbell", exerciseName: "Bench Press", supersetGroup: nil, note: nil, sets: [
        PlanSet(PlanSetCore(kind: "warmup", kg: 40, reps: 10, seconds: nil, restSeconds: 60)),
        PlanSet(PlanSetCore(kind: "work", kg: 60, reps: 8, seconds: nil, restSeconds: 90)),
        PlanSet(PlanSetCore(kind: "work", kg: 62.5, reps: 8, seconds: nil, restSeconds: 90)),
        PlanSet(PlanSetCore(kind: "work", kg: 62.5, reps: 6, seconds: nil, restSeconds: 90)),
      ])),
      PlanItem(PlanItemCore(id: "pi-2", exerciseId: "ex.plank", exerciseName: "Plank", supersetGroup: nil, note: nil, sets: [
        PlanSet(PlanSetCore(kind: "work", kg: nil, reps: nil, seconds: 45, restSeconds: 60)),
      ])),
    ]))
    let legs = Plan(PlanCore(id: "plan-2", name: "Legs and core", note: nil, by: "user", updatedAt: now, deleted: nil, items: [
      PlanItem(PlanItemCore(id: "pi-3", exerciseId: "ex.bench-press-barbell", exerciseName: "Back Squat", supersetGroup: nil, note: nil, sets: [
        PlanSet(PlanSetCore(kind: "work", kg: 80, reps: 5, seconds: nil, restSeconds: 120)),
      ])),
    ]))
    book.store.plans = [plan, legs]
    pack = WatchPack(plans: [plan, legs], exercises: [], saveToHealth: true, sentAt: now)
    heartRate = name == "resting" || name == "overrun" ? 118 : 132
    energy = 146
    phoneInReach = true
    let start = now.addingTimeInterval(-24 * 60 - 13)
    let id = book.startSession(plan: "plan-1", now: start)
    var log = WatchLog(sessionId: id, base: book.session(id))
    // The warm-up done, set 1 ready.
    let s0 = book.session(id)!
    let warm = s0.items[0].sets[0].id
    let set1 = s0.items[0].sets[1].id
    log.record(.setStarted(setId: warm), at: now.addingTimeInterval(-300))
    log.record(.setSaved(setId: warm, kg: 40, reps: 10, seconds: nil), at: now.addingTimeInterval(-260))
    log.record(.restTaken(setId: warm, seconds: 70), at: now.addingTimeInterval(-190))
    switch name {
    case "running":
      log.record(.setStarted(setId: set1), at: now.addingTimeInterval(-23))
    case "saving":
      log.record(.setStarted(setId: set1), at: now.addingTimeInterval(-40))
      self.log = log
      loop = SetLoop()
      _ = loop.handle(.tick, session: log.shown!, now: now.addingTimeInterval(-6))
      log.record(.setDone(setId: set1), at: now.addingTimeInterval(-6))
    case "resting", "metrics", "alwayson":
      log.record(.setStarted(setId: set1), at: now.addingTimeInterval(-80))
      log.record(.setSaved(setId: set1, kg: 60, reps: 8, seconds: nil), at: now.addingTimeInterval(-38))
    case "overrun":
      log.record(.setStarted(setId: set1), at: now.addingTimeInterval(-160))
      log.record(.setSaved(setId: set1, kg: 60, reps: 8, seconds: nil), at: now.addingTimeInterval(-112))
    default:
      break
    }
    self.log = log
    switch name {
    case "plans": screen = .start; self.log = nil
    case "countdown": screen = .countdown(until: now.addingTimeInterval(2.4))
    case "effort": screen = .effort
    case "saving-health": screen = .saving
    case "summary": screen = .summary(WatchSummary(seconds: 52 * 60 + 8, sets: 14, heartRate: 124, energy: 312, saved: true))
    case "empty":
      var b = StrengthBook()
      let e = b.startSession(plan: nil, now: start)
      self.log = WatchLog(sessionId: e, base: b.session(e))
      screen = .workout
    default: screen = .workout
    }
  }

  /// Which page the workout opens on, for screenshots.
  static var fixturePage: Int {
    switch UserDefaults.standard.string(forKey: "NavFitWatchScreen") {
    case "metrics": 2
    case "controls": 0
    default: 1
    }
  }
}
#endif
