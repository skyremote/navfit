import Foundation
import HealthKit
import Observation
import os
import WidgetKit

/// Sample data for screenshots in the simulator, switched on with the launch argument `-NavFitSample YES`.
/// It never exists in a build for a phone, so made-up health data can never reach one.
enum SampleMode {
  static var on: Bool {
    #if targetEnvironment(simulator)
    UserDefaults.standard.bool(forKey: "NavFitSample")
    #else
    false
    #endif
  }
}

/// The Health tab's day history from the server: the last good answer opens at once, then a fresh one is fetched.
@Observable
final class HealthFeedModel {
  static let shared = HealthFeedModel()

  private let cache = HealthDaysCache.standard
  private let log = Logger(subsystem: "navfit", category: "health-days")
  private(set) var answer: HealthDays? { didSet { serverScores = ServerNightScores(feed: answer) } }
  /// NavFit recovery v2 from the server, read from the answer once.
  private(set) var serverScores = ServerNightScores(feed: nil)
  private(set) var fetchedAt: Date?
  /// One plain line when the last fetch failed. The data shown is then the kept one.
  private(set) var problem: String?
  private(set) var isLoading = false

  private init() {
    if SampleMode.on {
      answer = SampleData.days()
      serverScores = ServerNightScores(feed: answer)
      fetchedAt = Date()
      return
    }
    if let kept = cache.load() {
      answer = kept.days
      serverScores = ServerNightScores(feed: answer)
      fetchedAt = kept.fetchedAt
    }
  }

  /// The quiet line under the title: each source and when it was last fresh.
  private(set) var sourcesLine: String?

  /// A pull down: send fresh Apple Health readings, ask the server to check Oura again and fetch the days,
  /// re-read the phone's own readings, then redraw the widgets. Each step goes ahead even if one before it failed.
  func pull(day: String?, today: String?) async {
    var skipped: String?
    if !SampleMode.on {
      if TokenStore.read() == nil {
        skipped = "no token"
      } else if await SyncEngine.shared.sync() == false {
        skipped = SyncEngine.shared.lastResult.contains("Could not read Health") ? "phone locked" : "upload failed"
      }
    }
    let reached = await refresh(fresh: true)
    if let day { await PhoneModel.shared.reload(day: day, today: today ?? day) }
    await FoodModel.shared.load(nil)
    sourcesLine = SourcesLine.make(appleSentAt: SyncEngine.shared.lastSucceeded ? SyncEngine.shared.lastSyncAt : nil, appleSkipped: skipped,
                                   ouraCheckedAt: answer?.ouraCheckedAt, serverAt: fetchedAt, serverReached: reached)
    if reached { WidgetCenter.shared.reloadAllTimelines() }
  }

  /// The pull-down's work in the model's own task: the screen awaits it, but nothing the screen changes
  /// while it runs (the sync pill, placeholders, rings drawing in) can cancel it.
  func pullOwned(day: String?, today: String?) async {
    await Task { await self.pull(day: day, today: today) }.value
  }

  /// Fetches the days. True when the server answered.
  @discardableResult
  func refresh(fresh freshOura: Bool = false) async -> Bool {
    if SampleMode.on { return true }
    if isLoading { return problem == nil }
    isLoading = true
    defer { isLoading = false }
    // The fetch runs in its own task, so a pull-down or a screen that rebuilds while it runs can never
    // cancel it. A cancelled fetch still changes nothing on screen (see `FeedShown`).
    let token = TokenStore.read()
    let result = await Task.detached { () -> Result<(HealthDays, Data), FeedProblem> in
      do throws(FeedProblem) { return .success(try await HealthDaysFeed.fetch(token: token, fresh: freshOura)) } catch { return .failure(error) }
    }.value
    var shown = FeedShown(value: answer, problem: problem)
    shown.take(result.map(\.0))
    switch result {
    case .success(let (fresh, data)):
      cache.save(data)
      answer = fresh
      serverScores = ServerNightScores(feed: fresh)
      fetchedAt = Date()
      log.info("health days answered")
    case .failure(.cancelled):
      log.notice("health days fetch was cancelled; the screen keeps what it had")
    case .failure:
      log.error("health days did not answer")
    }
    problem = shown.problem
    return problem == nil
  }
}

/// What the phone reads from Apple Health for the Health tab: the nights, the "Last night" score, the
/// three night tiles and "More readings". Each day is read once and kept while the app is open.
@Observable
final class PhoneModel {
  static let shared = PhoneModel()

  private let store = HKHealthStore()
  private var health: PhoneHealth { PhoneHealth(store: store) }
  private let calendar = Calendar.current
  private(set) var nights: [NightReadings] = []
  private(set) var stages: [String: Night] = [:]
  /// The phone's own v1, which stands in only on a day the server has no v2 for.
  private(set) var phoneScores = PhoneNightScores(nights: [])
  /// Where the "Last night" score comes from: the server's v2 first, then the phone's v1, then an earlier v2.
  var nightScores: any NightScoreSource { NightScores(mac: HealthFeedModel.shared.serverScores, phone: phoneScores) }
  /// True once the nights of a whole year are read (only when a long range is opened).
  private(set) var yearRead = false
  private var readingYear = false
  private(set) var nightTiles: [String: [PhoneReading]] = [:]
  private(set) var more: [String: [PhoneReading]] = [:]
  private var daily: [String: [String: Double]] = [:]
  private var nightsRead = false
  private var dailyRead = false

  /// A pull down: forget what was read and read the nights and "More readings" again.
  func reload(day: String, today: String) async {
    nightsRead = false
    dailyRead = false
    yearRead = false
    nightTiles = [:]
    more = [:]
    await loadNights()
    await loadMore(for: day, today: today)
  }

  /// The "Last night" score for the night that ended on `day`.
  func lastNight(on day: String) -> NightScore? { nightScores.score(on: day) }

  /// The "Last night" score of every night that has one, by day.
  var lastNightScores: [String: Int] { nightScores.history() }

  /// Reads the nights once (about 100 days, enough for 60 nights before any day in the strip).
  func loadNights() async {
    if nightsRead { return }
    nightsRead = true
    yearRead = false
    if SampleMode.on {
      (nights, stages) = SampleData.nights(today: HealthFeedModel.shared.answer?.today)
      phoneScores = PhoneNightScores(nights: nights)
      return
    }
    await readNights(days: 100)
  }

  /// A whole year of nights, for a reading's page opened on 90 days or a year. Read once, on demand.
  func loadYear() async {
    if yearRead || readingYear || SampleMode.on { return }
    readingYear = true
    defer { readingYear = false }
    await readNights(days: 366)
    yearRead = true
  }

  private func readNights(days: Int) async {
    guard HKHealthStore.isHealthDataAvailable() else { return }
    let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: Date()))!
    guard let pieces = try? await health.sleepPieces(from: start) else { return }
    let built = Nights.build(pieces, calendar: calendar)
    var read: [NightReadings] = []
    for night in built { read.append(await health.readings(during: night)) }
    stages = Dictionary(uniqueKeysWithValues: built.map { ($0.day, $0) })
    nights = read
    phoneScores = PhoneNightScores(nights: read)
  }

  /// The readings of the night that ended on `day`.
  func readings(on day: String) -> NightReadings? { nights.last { $0.day == day } }

  /// One of the phone's own daily figures ("energy", "exercise" ...) by day, read with "More readings".
  func dailyValues(_ key: String) -> [String: Double] { daily[key] ?? [:] }

  /// Reads the phone's daily figures if they have not been read yet.
  func loadDaily() async {
    if dailyRead { return }
    dailyRead = true
    daily = SampleMode.on ? SampleData.daily() : await readDaily()
  }

  /// The three night tiles for `day`: breathing rate, blood oxygen and wrist temperature during sleep.
  func nightTiles(for day: String) -> [PhoneReading] {
    if let kept = nightTiles[day] { return kept }
    let source = "Apple Watch"
    func values(_ read: (NightReadings) -> Double?) -> [String: Double] {
      Dictionary(nights.compactMap { n in read(n).map { (n.day, $0) } }, uniquingKeysWith: { a, _ in a })
    }
    let tiles = [
      PhoneReading.make(key: "breathing", title: "Breathing rate", glyph: "breathing", colour: "violet", unit: "/min", source: source,
                        day: day, values: values(\.breathing)) { tenth($0) },
      PhoneReading.make(key: "oxygen", title: "Blood oxygen", glyph: "oxygen", colour: "violet", unit: "%", source: source,
                        day: day, values: values(\.oxygen)) { tenth($0) },
      PhoneReading.make(key: "temperature", title: "Wrist temperature", glyph: "temperature", colour: "violet", unit: "°C", source: source,
                        day: day, values: values(\.temperature)) { tenth($0) },
    ].compactMap { $0 }
    if !nights.isEmpty { nightTiles[day] = tiles }
    return tiles
  }

  /// "More readings" for `day`. Read after the rings and the groups are on screen.
  func loadMore(for day: String, today: String) async {
    if more[day] != nil { return }
    await loadDaily()
    var tiles: [PhoneReading] = []
    let growing = day == today
    func add(_ key: String, _ title: String, _ glyph: String, _ colour: String, _ unit: String?, running: Bool, _ write: (Double) -> String) {
      guard let values = daily[key],
            let tile = PhoneReading.make(key: key, title: title, glyph: glyph, colour: colour, unit: unit, source: "Apple Health",
                                         day: day, values: values, partDay: running && growing, write: write) else { return }
      tiles.append(tile)
    }
    add("energy", "Active energy", "energy", "green", "kcal", running: true) { whole($0) }
    add("exercise", "Exercise minutes", "exercise", "green", "min", running: true) { whole($0) }
    add("stand", "Stand hours", "stand", "green", "h", running: true) { whole($0) }
    add("distance", "Distance", "distance", "green", "km", running: true) { $0.formatted(.number.precision(.fractionLength(1))) }
    add("flights", "Flights climbed", "flights", "green", nil, running: true) { whole($0) }
    add("walkingHeart", "Walking heart rate", "walking-hr", "violet", "bpm", running: false) { whole($0) }
    add("daylight", "Time in daylight", "daylight", "gold", "min", running: true) { whole($0) }
    if let night = stages[day], night.hasStages, night.asleep > 0 {
      let whole = night.asleep + night.awake
      let minutes = Int((night.asleep / 60).rounded())
      tiles.append(PhoneReading(key: "stages", title: "Sleep stages", glyph: "sleep-stages", colour: "blue", value: night.asleep,
                                text: "\(minutes / 60)h \(minutes % 60)m", unit: nil, standing: nil, gauge: nil, source: night.source,
                                stages: [night.deep / whole, night.rem / whole, night.core / whole, night.awake / whole]))
    }
    more[day] = tiles
  }

  private func readDaily() async -> [String: [String: Double]] {
    guard HKHealthStore.isHealthDataAvailable() else { return [:] }
    let start = calendar.date(byAdding: .day, value: -400, to: calendar.startOfDay(for: Date()))!
    let h = health
    let c = calendar
    async let energy = h.daily(.activeEnergyBurned, .kilocalorie(), sum: true, from: start, calendar: c)
    async let exercise = h.daily(.appleExerciseTime, .minute(), sum: true, from: start, calendar: c)
    async let distance = h.daily(.distanceWalkingRunning, .meterUnit(with: .kilo), sum: true, from: start, calendar: c)
    async let flights = h.daily(.flightsClimbed, .count(), sum: true, from: start, calendar: c)
    async let walking = h.daily(.walkingHeartRateAverage, .count().unitDivided(by: .minute()), sum: false, from: start, calendar: c)
    async let daylight = h.daily(.timeInDaylight, .minute(), sum: true, from: start, calendar: c)
    async let stand = h.standHours(from: start, calendar: c)
    let all: [String: [String: Double]] = [
      "energy": await energy, "exercise": await exercise, "distance": await distance, "flights": await flights,
      "walkingHeart": await walking, "daylight": await daylight, "stand": await stand,
    ]
    return all.filter { !$0.value.isEmpty }
  }

  /// Which of the phone's own readings Health returned, for the report and the Settings tab.
  var found: [String] {
    var names = daily.keys.sorted()
    if nights.contains(where: { $0.hrv != nil }) { names.append("hrvDuringSleep") }
    if nights.contains(where: { $0.sleepingHeartRate != nil }) { names.append("heartRateDuringSleep") }
    if nights.contains(where: { $0.breathing != nil }) { names.append("breathing") }
    if nights.contains(where: { $0.oxygen != nil }) { names.append("oxygen") }
    if nights.contains(where: { $0.temperature != nil }) { names.append("temperature") }
    if stages.values.contains(where: \.hasStages) { names.append("stages") }
    return names
  }
}

/// The last 90 days of workouts from Apple Health, newest first.
@Observable
final class WorkoutModel {
  static let shared = WorkoutModel()

  private let store = HKHealthStore()
  private(set) var workouts: [WorkoutItem] = []
  private(set) var loaded = false
  private(set) var problem: String?

  func load() async {
    if StrengthModel.testMode {
      // The past-workout UI test lists the sample Health workouts, the newest a 52-minute Cross training.
      workouts = UserDefaults.standard.bool(forKey: "NavFitTestWorkouts") ? SampleData.describeWorkouts() : []
      loaded = true
      return
    }
    if SampleMode.on {
      workouts = SampleData.workouts()
      loaded = true
      return
    }
    guard HKHealthStore.isHealthDataAvailable() else {
      problem = "Apple Health is not available on this device."
      loaded = true
      return
    }
    let start = Calendar.current.date(byAdding: .day, value: -90, to: Date())!
    do {
      workouts = try await PhoneHealth(store: store).workouts(from: start)
      problem = nil
    } catch {
      problem = "Could not read workouts from Health. Unlock the phone and try again."
    }
    loaded = true
  }

  /// Asks for Health access again (the system sheet shows only types not asked for before), then reads.
  func allowAccess() async {
    try? await HealthReader(store: store).requestAccess(writeWorkouts: WatchLink.shared.canSaveWorkouts)
    await load()
  }
}

private func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_GB"))) }
private func tenth(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_GB"))) }
