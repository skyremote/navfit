import Foundation
import HealthKit
import Observation
import os
import WatchConnectivity

/// The iPhone's line to NavFit on the Watch. The iPhone keeps the session record: it applies the Watch's
/// events (once each, in order), sends back its copy after every change, and shows the heart rate and
/// energy the Watch measures. Two paths, used together: the mirrored workout session (iOS 17, fast, only
/// while a Watch workout runs) and WatchConnectivity (messages when in reach, queued transfers when not,
/// and the application context for the plans and the latest copy). With no Watch, nothing here changes
/// how the phone works.
///
/// Apple documentation relied on (iOS 17 SDK headers in Xcode 27.2): HKHealthStore.workoutSessionMirroringStartHandler
/// (iOS 17), HKWorkoutSessionDelegate didReceiveDataFromRemoteWorkoutSession and
/// didDisconnectFromRemoteDeviceWithError (iOS 17), sendToRemoteWorkoutSession(data:) (iOS 17), and
/// HKHealthStore.startWatchApp(toHandle:) (async form of startWatchAppWithWorkoutConfiguration:completion:).
/// The mirrored session's own live builder needs iOS 26, so the heart rate travels as data from the Watch.
@Observable
final class WatchLink: NSObject {
  static let shared = WatchLink()

  private let log = Logger(subsystem: "navfit", category: "watch")
  private let health = HKHealthStore()
  private var mirrored: HKWorkoutSession?

  /// What the Watch side looks like right now.
  private(set) var paired = false
  private(set) var installed = false
  private(set) var reachable = false
  /// The latest heart rate and energy from the Watch.
  private(set) var live: LiveStats?

  /// The Settings switch "Save NavFit workouts to Apple Health" (on by default).
  static let saveKey = "NavFitSaveToHealth"
  var saveToHealth: Bool {
    get { access(keyPath: \.saveToHealth); return UserDefaults.standard.object(forKey: Self.saveKey) as? Bool ?? true }
    set {
      withMutation(keyPath: \.saveToHealth) { UserDefaults.standard.set(newValue, forKey: Self.saveKey) }
      sendPack()
    }
  }

  private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

  /// Called once at launch, before the app finishes launching, so a mirrored session that wakes the app
  /// finds its handler.
  func setUp() {
    if StrengthModel.testMode || SampleMode.on { return }
    health.workoutSessionMirroringStartHandler = { [weak self] mirrored in
      Task { @MainActor in self?.adopt(mirrored) }
    }
    if let session {
      session.delegate = self
      session.activate()
    }
  }

  private func adopt(_ s: HKWorkoutSession) {
    mirrored = s
    s.delegate = self
    pushRunning()
  }

  // MARK: The quiet line

  /// Heart rate on the live screen, when the Watch sent one in the last 15 seconds for this workout.
  func heartRate(for sessionId: String, now: Date) -> LiveStats? {
    #if targetEnvironment(simulator)
    // Screenshots: `-NavFitLiveHeart 128` shows a made-up reading.
    let bpm = UserDefaults.standard.double(forKey: "NavFitLiveHeart")
    if bpm > 0 { return LiveStats(sessionId: sessionId, heartRate: bpm, energyKcal: 146, at: now) }
    #endif
    return WatchHint.fresh(live, sessionId: sessionId, now: now)
  }

  func hint(for sessionId: String, now: Date) -> String? {
    WatchHint.line(paired: paired, live: live, sessionId: sessionId, now: now)
  }

  /// A Watch with NavFit on it is paired with this phone: only then is Apple Health write access asked.
  var canSaveWorkouts: Bool { WatchHint.canStartWatch(paired: paired, installed: installed) && saveToHealth }

  // MARK: Starting the Watch

  /// Start workout on the phone also opens NavFit on the Watch and starts its session there. Quiet when
  /// there is no Watch or the app is not on it: the phone works exactly as before.
  func startWatch() {
    pushRunning()
    sendPack()
    guard WatchHint.canStartWatch(paired: paired, installed: installed), !StrengthModel.testMode else { return }
    let config = HKWorkoutConfiguration()
    config.activityType = .traditionalStrengthTraining
    config.locationType = .indoor
    Task {
      // Asked here, when the user starts a workout with the user's Watch, and only once by the system.
      try? await HealthReader(store: health).requestAccess(writeWorkouts: saveToHealth)
      do {
        try await health.startWatchApp(toHandle: config)
      } catch {
        log.notice("the Watch app did not start")
      }
    }
  }

  // MARK: Sending

  /// The plans and the user's own exercises, so the Watch can start a workout with the phone out of reach.
  func sendPack() {
    guard paired, installed else { return }
    let book = StrengthModel.shared.book
    let pack = WatchPack(plans: book.livePlans, exercises: book.customExercises, saveToHealth: saveToHealth, sentAt: Date())
    send(.pack(pack), context: "pack")
  }

  /// The running workout (or the one just finished) as the phone keeps it, after every change.
  func pushRunning() {
    guard let id = StrengthModel.shared.watchFacingSession else { return }
    push(id)
  }

  func push(_ sessionId: String) {
    guard paired else { return }
    let snap = StrengthModel.shared.book.snapshot(for: sessionId, now: Date())
    let message = LinkMessage.snapshot(snap)
    send(message, context: "snapshot")
    if let mirrored, let data = try? message.encoded() {
      Task { try? await mirrored.sendToRemoteWorkoutSession(data: data) }
    }
  }

  /// A message now when the Watch is in reach, and always the application context (latest wins), so
  /// the Watch finds it the next time it wakes.
  private func send(_ message: LinkMessage, context key: String) {
    guard let session, session.activationState == .activated, let data = try? message.encoded() else { return }
    var ctx = session.applicationContext
    ctx[key] = data
    do { try session.updateApplicationContext(ctx) } catch { log.notice("context not updated: \(error.localizedDescription, privacy: .public)") }
    if session.isReachable {
      session.sendMessage([LinkMessage.key: data], replyHandler: nil) { [log] error in log.notice("message not sent: \(error.localizedDescription, privacy: .public)") }
    }
  }

  // MARK: Receiving

  private func receive(_ messages: [LinkMessage]) {
    for m in messages {
      switch m {
      case .events(let events):
        let changed = StrengthModel.shared.receiveWatch(events)
        log.notice("watch events \(events.count, privacy: .public) received, sessions changed \(changed.count, privacy: .public)")
        // Always answer, so the Watch can drop what is confirmed (even for duplicates).
        for id in Set(changed + events.map(\.sessionId)) { push(id) }
      case .live(let stats):
        if live == nil { log.notice("first live reading from the Watch") }
        live = stats
      case .hello:
        sendPack()
        pushRunning()
      case .snapshot, .pack:
        break
      }
    }
  }

  private func refreshState(_ state: (paired: Bool, installed: Bool, reachable: Bool)) {
    if (paired, installed, reachable) != state { log.notice("watch paired \(state.paired, privacy: .public), app installed \(state.installed, privacy: .public), in reach \(state.reachable, privacy: .public)") }
    paired = state.paired
    installed = state.installed
    reachable = state.reachable
  }
}

extension WatchLink: WCSessionDelegate {
  /// Read on the delegate's own queue, so only plain values cross to the main actor.
  nonisolated static func state(_ s: WCSession) -> (paired: Bool, installed: Bool, reachable: Bool) {
    (s.isPaired, s.isWatchAppInstalled, s.isReachable)
  }

  nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    let state = Self.state(session)
    Task { @MainActor in
      self.refreshState(state)
      self.sendPack()
      self.pushRunning()
    }
  }

  nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

  nonisolated func sessionDidDeactivate(_ session: WCSession) {
    session.activate()
  }

  nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
    let state = Self.state(session)
    Task { @MainActor in
      self.refreshState(state)
      self.sendPack()
    }
  }

  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    let state = Self.state(session)
    Task { @MainActor in self.refreshState(state) }
  }

  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    let ms = Self.messages(message)
    Task { @MainActor in self.receive(ms) }
  }

  nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    let ms = Self.messages(userInfo)
    Task { @MainActor in self.receive(ms) }
  }

  nonisolated static func messages(_ dictionary: [String: Any]) -> [LinkMessage] {
    guard let data = dictionary[LinkMessage.key] as? Data, let m = LinkMessage.decode(data) else { return [] }
    return [m]
  }
}

extension WatchLink: HKWorkoutSessionDelegate {
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {}

  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
    let ms = data.compactMap(LinkMessage.decode)
    Task { @MainActor in self.receive(ms) }
  }

  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
    Task { @MainActor in self.mirrored = nil }
  }
}
