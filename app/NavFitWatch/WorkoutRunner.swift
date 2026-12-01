import Foundation
import HealthKit
import os

/// The Apple Health side of a workout on the Watch: one HKWorkoutSession (traditional strength training,
/// indoors) with its live builder, mirrored to the iPhone so the phone can follow it. Heart rate and active
/// energy come from the builder as they are measured. At the end the builder is finished (one workout
/// saved to Apple Health, with its heart-rate and energy samples) or discarded when the Settings switch
/// is off.
///
/// Apple documentation relied on (watchOS 10 / iOS 17 SDK headers in Xcode 27.2):
/// HKWorkoutSession(healthStore:configuration:), associatedWorkoutBuilder(), HKLiveWorkoutDataSource,
/// startActivity(with:), beginCollection(at:), startMirroringToCompanionDevice() (watchOS 10),
/// sendToRemoteWorkoutSession(data:) (watchOS 10 / iOS 17, at most 100 KB in any 10 seconds),
/// endCollection(at:), finishWorkout(), discardWorkout(), HKHealthStore.recoverActiveWorkoutSession().
@MainActor
final class WorkoutRunner: NSObject {
  static let shared = WorkoutRunner()

  let store = HKHealthStore()
  private let log = Logger(subsystem: "navfit.watch", category: "workout")
  private(set) var session: HKWorkoutSession?
  private(set) var builder: HKLiveWorkoutBuilder?
  private(set) var mirroring = false

  /// Heart rate (beats a minute) and active energy (kcal) as they arrive.
  var onStats: ((Double?, Double?) -> Void)?
  /// Data from the iPhone over the mirrored session.
  var onRemoteData: (([Data]) -> Void)?
  var onMirroringChange: ((Bool) -> Void)?

  var isRunning: Bool { session != nil }

  static let configuration: HKWorkoutConfiguration = {
    let c = HKWorkoutConfiguration()
    c.activityType = .traditionalStrengthTraining
    c.locationType = .indoor
    return c
  }()

  /// Exactly what NavFit asks for: to save its workouts (with the heart rate and energy the builder
  /// records), and to read heart rate, active energy and workouts.
  static let shareTypes: Set<HKSampleType> = [HKWorkoutType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
  static let readTypes: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKWorkoutType.workoutType()]

  func requestAuthorization() async {
    guard HKHealthStore.isHealthDataAvailable() else { return }
    try? await store.requestAuthorization(toShare: Self.shareTypes, read: Self.readTypes)
  }

  /// Starts the Apple Health workout and mirrors it to the iPhone.
  func start(at date: Date) async throws {
    guard session == nil else { return }
    let s = try HKWorkoutSession(healthStore: store, configuration: Self.configuration)
    let b = s.associatedWorkoutBuilder()
    b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: Self.configuration)
    s.delegate = self
    b.delegate = self
    session = s
    builder = b
    s.startActivity(with: date)
    try await b.beginCollection(at: date)
    await startMirroring()
  }

  /// After the Watch app was relaunched in the middle of a workout.
  func recover() async {
    guard session == nil, let s = try? await store.recoverActiveWorkoutSession() else { return }
    let b = s.associatedWorkoutBuilder()
    s.delegate = self
    b.delegate = self
    session = s
    builder = b
    await startMirroring()
  }

  func startMirroring() async {
    guard let session, !mirroring else { return }
    do {
      try await session.startMirroringToCompanionDevice()
      setMirroring(true)
    } catch {
      log.notice("mirroring did not start")
    }
  }

  private func setMirroring(_ on: Bool) {
    mirroring = on
    onMirroringChange?(on)
  }

  /// Sends to the iPhone over the mirrored session. False when not mirroring or the send failed.
  func send(_ data: Data) async -> Bool {
    guard let session, mirroring else { return false }
    do {
      try await session.sendToRemoteWorkoutSession(data: data)
      return true
    } catch {
      return false
    }
  }

  func pause() { session?.pause() }
  func resume() { session?.resume() }

  /// Ends the workout. With `save`, the builder is finished: one workout in Apple Health, whose id, average
  /// heart rate and energy come back. Without it, nothing is saved.
  func end(save: Bool) async -> (id: String?, heartRate: Double?, energy: Double?) {
    guard let session, let builder else { return (nil, nil, nil) }
    let now = Date()
    session.end()
    defer { self.session = nil; self.builder = nil; setMirroring(false) }
    do {
      try await builder.endCollection(at: now)
    } catch {
      log.error("end collection failed")
    }
    guard save else {
      builder.discardWorkout()
      return (nil, nil, nil)
    }
    do {
      guard let workout = try await builder.finishWorkout() else { return (nil, nil, nil) }
      let hr = workout.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
      let kcal = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
      return (workout.uuid.uuidString, hr, kcal)
    } catch {
      log.error("finish workout failed")
      return (nil, nil, nil)
    }
  }

  fileprivate func collected() {
    guard let builder else { return }
    let hr = builder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
    let kcal = builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
    onStats?(hr, kcal)
  }
}

extension WorkoutRunner: HKWorkoutSessionDelegate {
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {}

  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
    Task { @MainActor in self.onRemoteData?(data) }
  }

  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
    Task { @MainActor in self.setMirroring(false) }
  }
}

extension WorkoutRunner: HKLiveWorkoutBuilderDelegate {
  nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
    Task { @MainActor in self.collected() }
  }

  nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
