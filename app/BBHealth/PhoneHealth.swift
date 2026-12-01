import Foundation
import HealthKit

/// What the phone reads from Apple Health for itself, read only: the nights and the readings taken
/// during them, the extra readings under "More readings", and the workouts. Nothing here is sent anywhere.
nonisolated struct PhoneHealth: Sendable {
  let store: HKHealthStore

  /// The extra types the Health and Workouts tabs read. Asked for with the sync types, never written.
  static var extraReadTypes: Set<HKObjectType> {
    var types: Set<HKObjectType> = Set([
      HKQuantityTypeIdentifier.heartRate, .activeEnergyBurned, .basalEnergyBurned, .distanceWalkingRunning, .distanceCycling, .distanceSwimming,
      .respiratoryRate, .oxygenSaturation, .appleSleepingWristTemperature, .appleExerciseTime, .flightsClimbed,
      .walkingHeartRateAverage, .timeInDaylight,
    ].map { HKQuantityType($0) })
    types.insert(HKCategoryType(.appleStandHour))
    return types
  }

  // MARK: Nights

  /// Every sleep piece (not "in bed") that overlaps the days from `start`.
  func sleepPieces(from start: Date) async throws -> [SleepPiece] {
    let query = HKSampleQueryDescriptor(
      predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
      sortDescriptors: [SortDescriptor(\.startDate)])
    return try await query.result(for: store).compactMap { sample in
      let stage: SleepPiece.Stage
      switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
      case .asleepDeep: stage = .deep
      case .asleepREM: stage = .rem
      case .asleepCore: stage = .core
      case .asleepUnspecified: stage = .asleep
      case .awake: stage = .awake
      default: return nil
      }
      return SleepPiece(start: sample.startDate, end: sample.endDate, stage: stage, source: sample.sourceRevision.source.name)
    }
  }

  /// The readings taken during one night. Readings from the Watch and the ring are averaged together.
  func readings(during night: Night) async -> NightReadings {
    async let hrv = statistic(.heartRateVariabilitySDNN, .secondUnit(with: .milli), .discreteAverage, night)
    async let heart = statistic(.heartRate, .count().unitDivided(by: .minute()), .discreteMin, night)
    async let breathing = statistic(.respiratoryRate, .count().unitDivided(by: .minute()), .discreteAverage, night)
    async let oxygen = statistic(.oxygenSaturation, .percent(), .discreteAverage, night)
    // The wrist temperature sample covers the sleep, so a wider window finds it.
    async let temperature = statistic(.appleSleepingWristTemperature, .degreeCelsius(), .discreteAverage, night, widen: 3 * 3600)
    // The heart rate dip: the average during the sleep against the average in the 12 hours before it.
    let perMinute = HKUnit.count().unitDivided(by: .minute())
    async let sleepingAverage = statistic(.heartRate, perMinute, .discreteAverage, night)
    async let waking = statistic(.heartRate, perMinute, .discreteAverage, from: night.start.addingTimeInterval(-12 * 3600), to: night.start)
    return NightReadings(
      day: night.day, asleep: night.asleep, deepAndRemShare: night.deepAndRemShare, hrv: await hrv,
      sleepingHeartRate: await heart, breathing: await breathing, oxygen: await oxygen.map { $0 * 100 }, temperature: await temperature,
      averageSleepingHeartRate: await sleepingAverage, wakingHeartRate: await waking)
  }

  private func statistic(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ option: HKStatisticsOptions, _ night: Night, widen: TimeInterval = 0) async -> Double? {
    await statistic(id, unit, option, from: night.start.addingTimeInterval(-widen), to: night.end.addingTimeInterval(widen))
  }

  private func statistic(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ option: HKStatisticsOptions, from start: Date, to end: Date) async -> Double? {
    let window = HKQuery.predicateForSamples(withStart: start, end: end)
    let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: window), options: option)
    guard let stats = try? await query.result(for: store) else { return nil }
    let quantity = option == .discreteMin ? stats.minimumQuantity() : stats.averageQuantity()
    return quantity?.doubleValue(for: unit)
  }

  // MARK: More readings

  /// One figure a day from `start`, keyed "yyyy-mm-dd". Empty when Health holds none or access was refused.
  func daily(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, sum: Bool, from start: Date, calendar: Calendar) async -> [String: Double] {
    let query = HKStatisticsCollectionQueryDescriptor(
      predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: start, end: nil)),
      options: sum ? .cumulativeSum : .discreteAverage, anchorDate: start, intervalComponents: DateComponents(day: 1))
    guard let collection = try? await query.result(for: store) else { return [:] }
    var out: [String: Double] = [:]
    collection.enumerateStatistics(from: start, to: Date()) { stats, _ in
      let quantity = sum ? stats.sumQuantity() : stats.averageQuantity()
      if let value = quantity?.doubleValue(for: unit) { out[DailySummary.dayKey(stats.startDate, calendar: calendar)] = value }
    }
    return out
  }

  /// Hours with a stand, a day each, from `start`.
  func standHours(from start: Date, calendar: Calendar) async -> [String: Double] {
    let query = HKSampleQueryDescriptor(
      predicates: [.categorySample(type: HKCategoryType(.appleStandHour), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
      sortDescriptors: [])
    guard let samples = try? await query.result(for: store) else { return [:] }
    var out: [String: Double] = [:]
    for sample in samples where sample.value == HKCategoryValueAppleStandHour.stood.rawValue {
      out[DailySummary.dayKey(sample.startDate, calendar: calendar), default: 0] += 1
    }
    return out
  }

  // MARK: Workouts

  func workouts(from start: Date) async throws -> [WorkoutItem] {
    let query = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: nil))],
                                        sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
    let distances: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
    return try await query.result(for: store).map { workout in
      let distance = distances.lazy.compactMap { workout.statistics(for: HKQuantityType($0))?.sumQuantity()?.doubleValue(for: .meter()) }.first
      return WorkoutItem(
        id: workout.uuid.uuidString, activity: workout.workoutActivityType.rawValue, start: workout.startDate, end: workout.endDate,
        sourceName: workout.sourceRevision.source.name, bundle: workout.sourceRevision.source.bundleIdentifier,
        device: HealthReader.describe(workout.device),
        energyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
        distanceMetres: distance,
        averageHeartRate: workout.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())))
    }
  }
}
