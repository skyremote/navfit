import Foundation
import HealthKit
import Observation
import os
import UIKit
import UserNotifications

/// Strength training on the phone: the store (saved after every change), the live workout's actions,
/// the rest alarm and haptics, pairing with Apple Health (read only) and sync with the server.
@Observable
final class StrengthModel {
  static let shared = StrengthModel()

  private let log = Logger(subsystem: "navfit", category: "strength")
  private let url: URL
  /// The phone's own copy of the pictures of each open description (never the photo library).
  let pictures: PictureStore
  private(set) var book: StrengthBook
  /// One quiet line when the store had to be moved or saving failed.
  private(set) var problem: String?
  /// The last sync, in plain words, for Settings ("Sync is not open yet").
  private(set) var syncLine = "Not synced yet."
  private(set) var isSyncing = false

  // What the screens show.
  var liveShown = false
  var summaryFor: SummaryTarget?
  /// Ticks once a second while a workout runs, so rest ending is noticed (a haptic) with the app open.
  private var restWatch: Task<Void, Never>?
  private let notifier = LocalRestNotifier()
  private let health = HKHealthStore()

  struct SummaryTarget: Identifiable, Equatable { var id: String; var justFinished: Bool }

  /// The UI test and the screenshots run on their own store in the simulator.
  static var testMode: Bool {
    #if targetEnvironment(simulator)
    UserDefaults.standard.bool(forKey: "NavFitUITest")
    #else
    false
    #endif
  }

  static var fixture: String? {
    #if targetEnvironment(simulator)
    UserDefaults.standard.string(forKey: "NavFitStrength")
    #else
    nil
    #endif
  }

  private init() {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NavFit")
    var url = support.appendingPathComponent("strength.json")
    #if targetEnvironment(simulator)
    if Self.testMode || Self.fixture != nil {
      url = support.appendingPathComponent(Self.testMode ? "strength-uitest.json" : "strength-fixture.json")
      if UserDefaults.standard.bool(forKey: "NavFitFresh") || Self.fixture != nil { try? FileManager.default.removeItem(at: url) }
    }
    #endif
    self.url = url
    var pictureFolder = support.appendingPathComponent("pictures", isDirectory: true)
    #if targetEnvironment(simulator)
    if Self.testMode || Self.fixture != nil {
      pictureFolder = support.appendingPathComponent(Self.testMode ? "pictures-uitest" : "pictures-fixture", isDirectory: true)
      if UserDefaults.standard.bool(forKey: "NavFitFresh") || Self.fixture != nil { try? FileManager.default.removeItem(at: pictureFolder) }
    }
    #endif
    pictures = PictureStore(folder: pictureFolder)
    let (book, note) = StrengthFile.load(url)
    self.book = book
    problem = note
    if let note { log.notice("\(note, privacy: .public)") }
    #if targetEnvironment(simulator)
    if let name = Self.fixture {
      self.book = StrengthFixtures.book(name, now: Date())
      save()
    }
    #endif
    liveShown = self.book.running != nil
    watchRest()
  }

  // MARK: Saving

  private func save() {
    do {
      try StrengthFile.save(book, to: url)
    } catch {
      problem = "Could not save the workout on this phone."
      log.error("strength store not saved")
    }
  }

  /// Every change goes through here: saved at once, the rest alarm brought in line, and the Watch told.
  /// While the Watch records the workout it taps the wrist itself, so the phone's rest alarm stays off.
  private func update(_ change: (inout StrengthBook) -> Void) {
    let plansBefore = book.plans
    let exercisesBefore = book.exercises
    change(&book)
    save()
    // Pictures go once their description is saved, discarded or withdrawn on the other phone.
    pictures.sweep(keeping: Set(book.liveDescriptions.map(\.id)))
    let alarmFor = book.running?.device == "watch" ? nil : book.running
    if !Self.testMode { RestAlarm.update(alarmFor, now: Date(), notifier: notifier) }
    watchRest()
    let link = WatchLink.shared
    link.pushRunning()
    if book.plans != plansBefore || book.exercises != exercisesBefore { link.sendPack() }
  }

  /// The workout the Watch follows: the one running, or one recorded with the Watch that ended in the last
  /// quarter of an hour (so the Watch learns that the phone ended it).
  var watchFacingSession: String? {
    if let id = book.running?.id { return id }
    let now = Date()
    return book.sessions.filter { $0.device == "watch" && ($0.endedAt.map { now.timeIntervalSince($0) < 900 } ?? false) }
      .max { ($0.endedAt ?? .distantPast) < ($1.endedAt ?? .distantPast) }?.id
  }

  /// Events from the Watch, applied once each and in order (WatchShared/WatchEvents.swift). A workout
  /// started on the Watch opens the live screen; one ended there opens its summary and syncs at once:
  /// it carries its Apple Health workout, so it never waits the ten minutes.
  @discardableResult
  func receiveWatch(_ events: [WatchEvent]) -> [String] {
    let runningBefore = book.running?.id
    var changed: [String] = []
    update { changed = $0.receive(events, now: Date()) }
    if runningBefore == nil, book.running != nil, summaryFor == nil { liveShown = true }
    for id in changed {
      guard let s = book.session(id), s.endedAt != nil, !s.isDeleted else { continue }
      if runningBefore == id {
        liveShown = false
        summaryFor = SummaryTarget(id: id, justFinished: true)
      }
      Task { await refresh() }
    }
    return changed
  }

  var running: Session? { book.running }

  // MARK: Live workout

  func start(plan: String?) {
    if !Self.testMode { notifier.askOnce() }
    update { _ = $0.startSession(plan: plan, now: Date()) }
    summaryFor = nil
    liveShown = true
    WatchLink.shared.startWatch()
  }

  private func live(_ edit: (inout Session) -> Void) {
    guard let id = book.running?.id else { return }
    update { $0.change(session: id, now: Date(), edit) }
  }

  func startSet(_ ref: SetRef) {
    live { $0.startSet(ref, now: Date()) }
    Haptic.light()
  }

  func finishSet(_ ref: SetRef) {
    live { $0.finishSet(ref, now: Date()) }
    Haptic.light()
  }

  /// The row's button: play starts, tick finishes, a done tick takes the set back.
  func tapSetButton(_ ref: SetRef) {
    guard let s = running?.set(ref) else { return }
    if s.done { live { $0.undoSet(ref) } } else if s.isRunning { finishSet(ref) } else { startSet(ref) }
  }

  func setKg(_ ref: SetRef, _ v: Double?) { live { $0.setKg(ref, v) } }
  func setReps(_ ref: SetRef, _ v: Int?) { live { $0.setReps(ref, v) } }
  func setSeconds(_ ref: SetRef, _ v: Int?) { live { $0.setSeconds(ref, v) } }
  func setRest(_ ref: SetRef, _ v: Int) { live { $0.setRest(ref, v) } }
  func toggleWarmup(_ ref: SetRef) { live { $0.toggleWarmup(ref) } }
  func addSet(item: Int) { live { $0.addSet(item: item) } }
  func removeSet(_ ref: SetRef) { live { $0.removeSet(ref) } }
  func removeItem(_ index: Int) { live { $0.removeItem(index) } }
  func toggleLink(_ index: Int) { live { $0.toggleLink(index) } }
  func rename(_ name: String) {
    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !clean.isEmpty else { return }
    live { $0.name = clean }
  }

  func addExercise(_ exerciseId: String) {
    guard let id = book.running?.id, let item = book.newItem(for: exerciseId, in: id) else { return }
    live { $0.items.append(item) }
  }

  /// Ends the workout with the effort picked, saves, and opens its summary. Then pairs and syncs.
  func finish(effort: Int) {
    guard let id = book.running?.id else { return }
    update { $0.change(session: id, now: Date()) { $0.finish(effort: effort, now: Date()) } }
    Haptic.success()
    liveShown = false
    summaryFor = SummaryTarget(id: id, justFinished: true)
    Task { await refresh() }
  }

  /// Throws the running workout away (a tombstone, so the server learns of it too).
  func discard() {
    guard let id = book.running?.id else { return }
    update { $0.deleteSession(id, now: Date()) }
    liveShown = false
  }

  func deleteSession(_ id: String) { update { $0.deleteSession(id, now: Date()) } }

  // MARK: Plans and exercises

  func savePlan(_ plan: Plan) { update { $0.savePlan(plan, now: Date()) } }
  func deletePlan(_ id: String) { update { $0.deletePlan(id, now: Date()) } }
  @discardableResult func copyPlan(_ id: String) -> String? {
    var copy: String?
    update { copy = $0.copyPlan(id, now: Date()) }
    return copy
  }

  func updatePlan(from sessionId: String) -> Bool {
    var done = false
    update { done = $0.updatePlan(from: sessionId, now: Date()) }
    return done
  }

  @discardableResult
  func saveCustom(name: String, equipment: Equipment, primary: [Muscle], secondary: [Muscle], kind: ExerciseKind) -> String {
    var id = ""
    update { id = $0.saveCustom(name: name, equipment: equipment, primary: primary, secondary: secondary, kind: kind, now: Date()) }
    return id
  }

  func deleteCustom(_ id: String) { update { $0.deleteCustom(id, now: Date()) } }

  // MARK: Rest

  /// A light haptic when rest runs out with the app open (a local notification does it in the background).
  private func watchRest() {
    restWatch?.cancel()
    guard let session = book.running, session.device != "watch", case .rest(let rest, _) = session.phase else { return }
    let wait = rest.endsAt.timeIntervalSinceNow
    guard wait > 0 else { return }
    restWatch = Task { [weak self] in
      try? await Task.sleep(for: .seconds(wait))
      guard !Task.isCancelled, self?.book.running?.rest == rest else { return }
      Haptic.light()
    }
  }

  // MARK: Pairing with Apple Health, then sync

  private var refreshing = false
  private var refreshAgain = false
  private var graceCheck: Task<Void, Never>?

  /// Pairs recent sessions with Apple Health, then syncs: always in that order, so a session is sent
  /// with its Health workout whenever one exists. Runs at launch, on return to the foreground, when a
  /// workout arrives in Apple Health, when the Workouts tab or a summary opens, after each workout, and
  /// when a just-finished session's grace period ends. A call while one runs makes it run once more.
  func refresh() async {
    if Self.testMode || SampleMode.on || Self.fixture != nil { return }
    if refreshing { refreshAgain = true; return }
    refreshing = true
    defer { refreshing = false }
    repeat {
      refreshAgain = false
      await pairWithHealth()
      await sync()
    } while refreshAgain
    scheduleGraceCheck()
  }

  /// While a finished session is held back for its Watch workout, look again when its grace period ends,
  /// so it is sent (matched or not) without waiting for the next launch.
  private func scheduleGraceCheck() {
    graceCheck?.cancel()
    let now = Date()
    let ends = book.finished.filter { StrengthSync.isHeldBack($0, now: now) }.compactMap(\.endedAt)
    guard let first = ends.min() else { return }
    let wait = first.addingTimeInterval(StrengthSync.graceSeconds + 2).timeIntervalSince(now)
    graceCheck = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(1, wait)))
      guard !Task.isCancelled else { return }
      await self?.refresh()
    }
  }

  /// Looks for an Apple Health workout (perhaps recorded on the Watch) that overlaps each session of the
  /// last 14 days that has none yet. Watch workouts can arrive after Finish is tapped, so this runs
  /// again on every trigger above; a match marks the session to be sent again.
  func pairWithHealth(now: Date = Date()) async {
    if Self.testMode || SampleMode.on || Self.fixture != nil { return }
    let since = now.addingTimeInterval(-14 * 86_400)
    guard book.finished.contains(where: { $0.healthWorkoutId == nil && $0.startedAt > since }),
          HKHealthStore.isHealthDataAvailable() else { return }
    guard let workouts = try? await PhoneHealth(store: health).workouts(from: since.addingTimeInterval(-3 * 3600)) else { return }
    var changed: [String] = []
    update { changed = $0.pair(with: workouts, since: since, now: Date()) }
    if !changed.isEmpty { log.notice("paired \(changed.count, privacy: .public) workout(s) with Apple Health") }
  }

  /// Sends pending records and fetches the server's. A 404 means sync is not open yet: quiet.
  func sync() async {
    #if targetEnvironment(simulator)
    // The UI test and the screenshots: a canned server answers descriptions, through the same merge.
    if DescribeCanned.on {
      update { DescribeCanned.answer(&$0, now: Date()) }
      lastSyncWorked = true
      return
    }
    #endif
    if Self.testMode || SampleMode.on || Self.fixture != nil || isSyncing { return }
    isSyncing = true
    defer { isSyncing = false }
    let snapshot = book
    let token = TokenStore.read()
    let store = pictures
    let source = PictureSource { store.load($0) }
    let ex = await Task.detached { await StrengthSync.exchange(book: snapshot, token: token, now: Date(), pictures: source) }.value
    update { $0.apply(ex) }
    pictureProblem = ex.pictureProblem
    // The server swept the user's pictures after a Try again: this phone's own copy goes again, once.
    update { $0.resendSwept(now: Date(), hasPictures: { store.count($0) > 0 }) }
    if case .done = ex.outcome { lastSyncWorked = true } else { lastSyncWorked = false }
    switch ex.outcome {
    case .done(let sent, let received):
      syncLine = ex.reset ? "The server had a new store: sent everything again (\(sent)), \(received) received." : "Synced: \(sent) sent, \(received) received."
    case .notOpen: syncLine = "Sync with the server is not open yet. Workouts stay on this phone."
    case .noToken: syncLine = "No token yet."
    case .failed(.cancelled): break
    case .failed(let problem):
      syncLine = "Workouts will sync later (\(problem.short))."
      log.notice("strength sync failed")
    }
  }

  // MARK: Past workouts: described or entered afterwards

  /// Whether the last sync reached the server, so a description not yet sent can say so.
  private(set) var lastSyncWorked = true
  private var describePoll: Task<Void, Never>?
  /// Seconds between looks at the server while a description is being worked out and the app is open.
  static let pollSeconds: Double = 4

  /// Sends what the user said, with the user's pictures when the user added some (already shrunk to JPEG); the sheet closes
  /// at once and the answer arrives through the workouts sync. The pictures are kept on the phone until
  /// the description is saved or discarded.
  @discardableResult
  func describe(_ text: String, target: PastTarget, pictures shots: [Data] = [], pictureFrom: String? = nil) -> String? {
    var id: String?
    let change: StrengthBook.PictureChange = shots.isEmpty ? .keep : .replace
    // The files first, under the id the book will use, so a sync never finds the mark without the pictures.
    if !shots.isEmpty, let hid = target.healthWorkoutId, let old = book.description(forHealth: hid) { try? pictures.save(old.id, shots) }
    update { id = $0.describe(text, target: target, pictures: change, pictureFrom: pictureFrom, now: Date()) }
    if let id, !shots.isEmpty, pictures.count(id) != shots.count {
      do { try pictures.save(id, shots) } catch {
        problem = "Could not keep the pictures on this phone."
        update { $0.retry(id, pictures: .keep, now: Date()) }
      }
    }
    pollDescriptions()
    return id
  }

  /// A picture or PDF opened in NavFit from another app, read and waiting for "Log a past workout".
  var shared: SharedFile?

  struct SharedFile: Identifiable, Equatable {
    let id = UUID()
    let data: Data
  }

  /// Reads a file another app handed over (a copy the system made for NavFit), then lets it go.
  func receiveShared(_ url: URL) {
    let opened = url.startAccessingSecurityScopedResource()
    defer { if opened { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url), !data.isEmpty else {
      problem = "NavFit could not read that file."
      return
    }
    // The system's copy in this app's Inbox is no longer needed.
    if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
    shared = SharedFile(data: data)
  }

  /// Why the last request with pictures did not go through, while it is being tried again.
  private(set) var pictureProblem: FeedProblem?

  /// "Try again" after a failure: the same words, asked again.
  func retryDescription(_ id: String) {
    update { $0.retry(id, now: Date()) }
    pollDescriptions()
  }

  /// Discard: the description is withdrawn and nothing is saved.
  func withdrawDescription(_ id: String) {
    update { $0.withdraw(id, now: Date()) }
    Task { await sync() }
  }

  /// Saves a past workout as a session (and withdraws its description), then sends it. Nothing runs:
  /// no timer, no rest alarm, no Watch.
  func savePast(_ draft: PastDraft, target: PastTarget, describedFrom: String?) -> Result<String, StrengthBook.PastProblem> {
    var result: Result<String, StrengthBook.PastProblem> = .failure(.empty)
    update { book in
      do throws(StrengthBook.PastProblem) {
        result = .success(try book.savePast(draft, target: target, describedFrom: describedFrom, now: Date()))
      } catch {
        result = .failure(error)
      }
    }
    if case .success = result {
      Haptic.success()
      Task { await refresh() }
    }
    return result
  }

  /// Saves the user's changes to a saved session's exercises and sets, then sends it again.
  func saveEdit(_ draft: PastDraft) {
    update { $0.saveEdit(draft, now: Date()) }
    Task { await refresh() }
  }

  /// While a description is being worked out (or waits to be sent) and the app is open, look at the
  /// server every few seconds; more slowly while the server cannot be reached. Never blocks a screen.
  func pollDescriptions() {
    guard describePoll == nil, shouldPoll else { return }
    describePoll = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, self.shouldPoll else { break }
        await self.sync()
        let wait = self.lastSyncWorked ? Self.pollSeconds : 30
        try? await Task.sleep(for: .seconds(wait))
      }
      self?.describePoll = nil
    }
  }

  func stopPolling() {
    describePoll?.cancel()
    describePoll = nil
  }

  private var shouldPoll: Bool {
    #if targetEnvironment(simulator)
    if DescribeCanned.on { return book.hasWorkingDescription || !book.pending.describe.isEmpty }
    #endif
    if Self.testMode || SampleMode.on || Self.fixture != nil { return false }
    return book.hasWorkingDescription || !book.pending.describe.isEmpty
  }

  // MARK: Reading

  func exercise(_ id: String) -> Exercise? { book.exercise(id) }
}

// MARK: - Haptics

enum Haptic {
  static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
  static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

// MARK: - The rest alarm as a local notification

final class LocalRestNotifier: RestNotifier {
  private var asked = false

  func askOnce() {
    guard !asked else { return }
    asked = true
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
  }

  nonisolated func schedule(id: String, at: Date, title: String, body: String) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    let wait = max(1, at.timeIntervalSinceNow)
    let request = UNNotificationRequest(identifier: id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))
    UNUserNotificationCenter.current().add(request)
  }

  nonisolated func cancel(id: String) {
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
  }
}
