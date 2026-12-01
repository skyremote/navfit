import Foundation
import HealthKit

/// Reads, read only, what the Watch night and heart-rate band fields are made from: sleep pieces with
/// their stages (in bed and awake too), heart rate, heart rate variability, breathing rate, blood oxygen
/// and sleeping wrist temperature. Every type was already allowed for the phone's own screens; no new
/// permission is asked for. The Watch-only rule is applied in `WatchNights`, so it is tested in plain Swift.
nonisolated struct WatchReader: Sendable {
  let store: HKHealthStore

  /// Heart rate is read this many days at a time, so a 120-day history never holds every sample object at once.
  static let heartRateDays = 10

  /// Everything from `start` to now, and the names of the types Health has not been asked for (or was
  /// refused) on this phone: those are read as empty, so one of them never stops the rest. Any other
  /// failure (the phone is locked) fails the whole read.
  func readings(from start: Date, calendar: Calendar) async throws -> (WatchReadings, notAllowed: [String]) {
    async let sleep = allowed("sleep") { try await sleepPieces(from: start) }
    async let hrv = allowed("heart rate variability") { try await values(.heartRateVariabilitySDNN, .secondUnit(with: .milli), from: start) }
    async let breathing = allowed("breathing rate") { try await values(.respiratoryRate, .count().unitDivided(by: .minute()), from: start) }
    async let oxygen = allowed("blood oxygen") { try await values(.oxygenSaturation, .percent(), from: start) }
    // The temperature sample covers the sleep, so it may start the evening before the first day.
    async let temperature = allowed("wrist temperature") {
      try await values(.appleSleepingWristTemperature, .degreeCelsius(), from: start.addingTimeInterval(-WatchNights.temperatureReach))
    }
    let heart = try await allowed("heart rate") { try await heartRate(from: start, calendar: calendar) }
    let parts = [try await sleep.missing, heart.missing, try await hrv.missing, try await breathing.missing,
                 try await oxygen.missing, try await temperature.missing].compactMap { $0 }
    let readings = WatchReadings(
      sleep: try await sleep.value, heartRate: heart.value, hrv: try await hrv.value, breathing: try await breathing.value,
      oxygen: try await oxygen.value.map { reading in
        var r = reading
        r.value = reading.value <= 1 ? reading.value * 100 : reading.value // Health keeps a fraction
        return r
      },
      wristTemperature: try await temperature.value)
    return (readings, parts)
  }

  /// Runs one read; a type Health was never asked for, or that was refused, gives an empty list and its name.
  private func allowed<T: Sendable>(_ name: String, _ read: () async throws -> [T]) async throws -> (value: [T], missing: String?) {
    do {
      return (try await read(), nil)
    } catch where HealthAccess.notAllowed(error) {
      return ([], name)
    }
  }

  private func sleepPieces(from start: Date) async throws -> [WatchPiece] {
    let query = HKSampleQueryDescriptor(
      predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HealthReader.window(start))],
      sortDescriptors: [SortDescriptor(\.startDate)])
    return try await query.result(for: store).compactMap { sample in
      let stage: WatchPiece.Stage
      switch HKCategoryValueSleepAnalysis(rawValue: sample.value) {
      case .inBed: stage = .inBed
      case .awake: stage = .awake
      case .asleepCore: stage = .core
      case .asleepDeep: stage = .deep
      case .asleepREM: stage = .rem
      case .asleepUnspecified: stage = .asleep
      default: return nil
      }
      return WatchPiece(start: sample.startDate, end: sample.endDate, stage: stage,
                        sourceName: sample.sourceRevision.source.name, device: HealthReader.describe(sample.device))
    }
  }

  private func values(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, from start: Date) async throws -> [WatchValue] {
    let query = HKSampleQueryDescriptor(
      predicates: [.quantitySample(type: HKQuantityType(id), predicate: HealthReader.window(start))],
      sortDescriptors: [SortDescriptor(\.startDate)])
    return try await query.result(for: store).map { sample in
      WatchValue(start: sample.startDate, end: sample.endDate, value: sample.quantity.doubleValue(for: unit),
                 sourceName: sample.sourceRevision.source.name, device: HealthReader.describe(sample.device))
    }
  }

  /// Watch heart rate only (other sources are dropped as they are read), each reading on its own: a sample
  /// that holds a series (a workout stores many readings in one sample) is opened into its readings, so a
  /// 40-minute workout counts for 40 minutes, not five.
  private func heartRate(from start: Date, calendar: Calendar) async throws -> [WatchValue] {
    let unit = HKUnit.count().unitDivided(by: .minute())
    let type = HKQuantityType(.heartRate)
    let now = Date()
    var out: [WatchValue] = []
    var test = WatchNights.WatchTest()
    var from = start
    while from < now {
      let to = min(now, calendar.date(byAdding: .day, value: Self.heartRateDays, to: from) ?? now)
      // Each sample belongs to the window it starts in, so none is read twice.
      let window = HKQuery.predicateForSamples(withStart: from, end: to, options: [.strictStartDate])
      let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: window)], sortDescriptors: [SortDescriptor(\.startDate)])
      for sample in try await query.result(for: store) {
        let source = sample.sourceRevision.source.name
        let device = HealthReader.describe(sample.device)
        guard test(source, device) else { continue }
        if sample.count > 1 {
          let series = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForObject(with: sample.uuid)))
          var opened: [WatchValue] = []
          do {
            for try await reading in series.results(for: store) {
              opened.append(WatchValue(start: reading.dateInterval.start, end: reading.dateInterval.end,
                                       value: reading.quantity.doubleValue(for: unit), sourceName: source, device: device))
            }
          } catch where !HealthAccess.locked(error) {
            // A series Health will not open (a copy from another device): the sample counts as one reading.
            opened = [WatchValue(start: sample.startDate, end: sample.endDate, value: sample.quantity.doubleValue(for: unit),
                                 sourceName: source, device: device)]
          }
          out += opened
        } else {
          out.append(WatchValue(start: sample.startDate, end: sample.endDate, value: sample.quantity.doubleValue(for: unit),
                                sourceName: source, device: device))
        }
      }
      from = to
    }
    return out
  }
}
