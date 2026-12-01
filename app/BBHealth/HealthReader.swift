import Foundation
import HealthKit

/// Reads Apple Health (read only) and hands back plain `HealthRecord`s for `DailySummary`.
///
/// Why sample queries and not statistics queries: `HKStatisticsCollectionQuery` gives a
/// different number from the server's importer for every measure here. For steps it merges all
/// sources by priority and splits a sample across midnight, where the server keeps the busiest Watch
/// and puts a sample on the day it starts. For sleep there is no statistics query. For the
/// single readings, `.mostRecent` cannot drop Oura or non-Watch heart readings. So the raw
/// samples are read and reduced the same way the importer reduces the export.
nonisolated struct HealthReader: Sendable {
  let store: HKHealthStore

  static let quantityTypes: [(HKQuantityTypeIdentifier, HKUnit, HealthRecord.Kind)] = [
    (.stepCount, .count(), .steps),
    (.heartRateVariabilitySDNN, .secondUnit(with: .milli), .quantity(.watchHrv)),
    (.restingHeartRate, .count().unitDivided(by: .minute()), .quantity(.watchRestingHeartRate)),
    (.vo2Max, HKUnit(from: "ml/kg*min"), .quantity(.vo2Max)),
    (.heartRateRecoveryOneMinute, .count().unitDivided(by: .minute()), .quantity(.heartRateRecovery)),
    (.bodyMass, .gramUnit(with: .kilo), .quantity(.weightKg)),
    (.bodyFatPercentage, .percent(), .quantity(.bodyFatPercent)), // a fraction, 0.2 for 20 %
    (.leanBodyMass, .gramUnit(with: .kilo), .quantity(.leanMassKg)),
  ]

  /// The types the summaries need, and the ones the Health and Workouts tabs show on the phone.
  static var readTypes: Set<HKObjectType> {
    var types: Set<HKObjectType> = Set(quantityTypes.map { HKQuantityType($0.0) })
    types.insert(HKCategoryType(.sleepAnalysis))
    types.insert(HKWorkoutType.workoutType())
    // What the Health and Workouts tabs read for themselves. These are never sent and never drive a sync.
    types.formUnion(PhoneHealth.extraReadTypes)
    return types
  }

  static var sampleTypes: [HKSampleType] {
    quantityTypes.map { HKQuantityType($0.0) } + [HKCategoryType(.sleepAnalysis), HKWorkoutType.workoutType()]
  }

  /// The only things NavFit writes: the strength workouts recorded with NavFit on the Watch, with the
  /// heart rate and active energy its live builder records. Everything else is read only.
  static let shareTypes: Set<HKSampleType> = [HKWorkoutType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]

  /// Read access always; write access only when `writeWorkouts` (a Watch with NavFit is paired), so a
  /// phone without a Watch is never asked for something it cannot use.
  func requestAccess(writeWorkouts: Bool = false) async throws {
    try await store.requestAuthorization(toShare: writeWorkouts ? Self.shareTypes : [], read: Self.readTypes)
  }

  /// Every sample that overlaps the time from `start` onwards. If any query fails
  /// (for example while the phone is locked) the whole read fails, so nothing half-read is sent.
  func records(from start: Date) async throws -> [HealthRecord] {
    return try await withThrowingTaskGroup(of: [HealthRecord].self) { group in
      for index in Self.quantityTypes.indices {
        group.addTask {
          let (identifier, unit, kind) = Self.quantityTypes[index]
          let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier), predicate: Self.window(start))],
            sortDescriptors: [SortDescriptor(\.startDate)])
          return try await query.result(for: store).map { sample in
            HealthRecord(kind: kind, start: sample.startDate, end: sample.endDate,
                         value: sample.quantity.doubleValue(for: unit),
                         sourceName: sample.sourceRevision.source.name, device: Self.describe(sample.device))
          }
        }
      }
      group.addTask {
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let query = HKSampleQueryDescriptor(
          predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: Self.window(start))],
          sortDescriptors: [SortDescriptor(\.startDate)])
        return try await query.result(for: store).compactMap { sample in
          guard asleep.contains(sample.value) else { return nil }
          return HealthRecord(kind: .asleep, start: sample.startDate, end: sample.endDate,
                              sourceName: sample.sourceRevision.source.name, device: Self.describe(sample.device))
        }
      }
      group.addTask {
        let query = HKSampleQueryDescriptor(predicates: [.workout(Self.window(start))], sortDescriptors: [SortDescriptor(\.startDate)])
        // Minutes come from the start and end times, as in the export, not from `duration`.
        return try await query.result(for: store).map { sample in
          HealthRecord(kind: .workout(activity: String(sample.workoutActivityType.rawValue)),
                       start: sample.startDate, end: sample.endDate,
                       sourceName: sample.sourceRevision.source.name, device: Self.describe(sample.device))
        }
      }
      var all: [HealthRecord] = []
      for try await part in group { all += part }
      return all.sorted { $0.start < $1.start }
    }
  }

  /// Samples that overlap the time from `start` onwards. Each query makes its own,
  /// because an NSPredicate cannot be shared between tasks.
  static func window(_ start: Date) -> NSPredicate {
    HKQuery.predicateForSamples(withStart: start, end: nil, options: [])
  }

  /// Writes the device the way the Health export does, so the same Watch test applies.
  static func describe(_ device: HKDevice?) -> String {
    guard let device else { return "" }
    let parts: [(String, String?)] = [
      ("name", device.name), ("manufacturer", device.manufacturer), ("model", device.model),
      ("hardware", device.hardwareVersion), ("software", device.softwareVersion),
    ]
    let text = parts.compactMap { key, value in value.map { "\(key):\($0)" } }.joined(separator: ", ")
    return "<<HKDevice>, \(text)>"
  }
}
