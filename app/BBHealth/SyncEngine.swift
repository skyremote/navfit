import BackgroundTasks
import Foundation
import HealthKit
import Observation
import os
import UIKit
import WidgetKit

/// Reads Health, makes the daily summaries and sends them to the NavFit server.
/// The first sync sends the last 365 days; after that the last 7 (the server keeps the rest).
@Observable
final class SyncEngine {
  static let shared = SyncEngine()
  /// The background refresh's id: the app's bundle id with ".refresh", the same name project.yml lists
  /// under BGTaskSchedulerPermittedIdentifiers.
  static let refreshTaskID = (Bundle.main.bundleIdentifier ?? "navfit") + ".refresh"

  private let store = HKHealthStore()
  private var reader: HealthReader { HealthReader(store: store) }
  private let defaults = UserDefaults.standard
  private let log = Logger(subsystem: "navfit", category: "sync")

  private(set) var isSyncing = false
  private(set) var lastSyncAt: Date?
  private(set) var lastResult: String
  private(set) var lastSucceeded: Bool
  private(set) var daysSent: Int
  private(set) var daysOnServer: Int
  private(set) var today: HealthDay?
  /// The newest reading of each measure that Health holds only now and then (a weigh-in, a VO2 max estimate).
  private(set) var carried: [String: Carried] = [:]
  /// What the last sync did with the Watch nights and heart-rate bands, in one plain line (Settings).
  private(set) var watchLine: String?
  private(set) var backgroundNote = "Background updates start after Health access is allowed."
  private(set) var hasToken: Bool
  private(set) var hasAddress: Bool

  private var observersStarted = false

  private init() {
    lastSyncAt = defaults.object(forKey: "lastSyncAt") as? Date
    lastResult = defaults.string(forKey: "lastResult") ?? "Not synced yet."
    lastSucceeded = defaults.bool(forKey: "lastSucceeded")
    daysSent = defaults.integer(forKey: "daysSent")
    daysOnServer = defaults.integer(forKey: "daysOnServer")
    if let data = defaults.data(forKey: "today") { today = try? JSONDecoder().decode(HealthDay.self, from: data) }
    if let data = defaults.data(forKey: "carried") { carried = (try? JSONDecoder().decode([String: Carried].self, from: data)) ?? [:] }
    hasToken = TokenStore.read() != nil
    hasAddress = NavFitServer.isSet
    watchLine = defaults.string(forKey: WatchLine.key)
  }

  private var firstSyncDone: Bool {
    get { defaults.bool(forKey: "firstSyncDone") }
    set { defaults.set(newValue, forKey: "firstSyncDone") }
  }

  func saveToken(_ text: String) {
    let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !token.isEmpty else { return }
    hasToken = TokenStore.save(token)
    WidgetCenter.shared.reloadAllTimelines() // the widget reads the same token
  }

  /// Saves the server's address from what was typed. False when it is not a host name.
  func saveAddress(_ text: String) -> Bool {
    guard let host = NavFitServer.host(from: text) else { return false }
    hasAddress = ServerAddressStore.save(host)
    WidgetCenter.shared.reloadAllTimelines() // the widget reads the same address
    return hasAddress
  }

  func removeAddress() {
    ServerAddressStore.remove()
    hasAddress = false
    WidgetCenter.shared.reloadAllTimelines()
  }

  func removeToken() {
    TokenStore.remove()
    hasToken = false
    WidgetCenter.shared.reloadAllTimelines()
  }

  /// Asks for Health access (the system shows its sheet once), then starts background updates.
  func allowHealthAccess() async {
    do {
      try await reader.requestAccess(writeWorkouts: WatchLink.shared.canSaveWorkouts)
      defaults.set(true, forKey: "accessAsked")
      startObservers()
    } catch {
      record(false, "Health access could not be asked for: \(error.localizedDescription)")
    }
  }

  /// True when Health says some type NavFit reads (or writes) has never been asked for on this phone.
  private func accessNeedsAsking() async -> Bool {
    let share: Set<HKSampleType> = WatchLink.shared.canSaveWorkouts ? HealthReader.shareTypes : []
    let status = try? await store.statusForAuthorizationRequest(toShare: share, read: HealthReader.readTypes)
    return status == .shouldRequest
  }

  /// One sync. `automatic` syncs skip when one ran in the last five minutes. A `quiet` sync (after a
  /// morning rating) runs at once but never asks for Health access, so no system sheet appears.
  @discardableResult
  func sync(automatic: Bool = false, quiet: Bool = false) async -> Bool {
    if isSyncing { return true }
    if automatic, let last = lastSyncAt, lastSucceeded, Date().timeIntervalSince(last) < 300 { return true }
    guard NavFitServer.isSet else {
      record(false, "Type your server's address in Settings first.")
      return false
    }
    guard let token = TokenStore.read() else {
      hasToken = false
      record(false, UploadError.missingToken.message)
      return false
    }
    guard HKHealthStore.isHealthDataAvailable() else {
      record(false, "Apple Health is not available on this device.")
      return false
    }
    isSyncing = true
    defer { isSyncing = false }

    // Health's sheet on a sync the user started: the first time, and again whenever a type NavFit reads was never
    // asked for on this phone (types added in a later build). The sheet lists only those.
    if !automatic && !quiet {
      if !defaults.bool(forKey: "accessAsked") { await allowHealthAccess() } else if await accessNeedsAsking() { await allowHealthAccess() }
    }

    let calendar = Calendar.current
    let now = Date()
    // The Watch nights and heart-rate bands go up only once the server says it reads them; the first
    // time, with 120 days of history (see IngestGate).
    let gate = IngestGate(defaults: defaults)
    let base = NavFitServer.base
    let foreground = UIApplication.shared.applicationState == .active
    let plan = await gate.plan(base: base, foreground: foreground)
    // A full year once more after an update that has never looked for the now-and-then readings; a week from then on.
    let lookedBack = defaults.bool(forKey: "carriedLookedBack")
    var windowDays = firstSyncDone && lookedBack ? 7 : 365
    if let resend = plan.resendDays { windowDays = max(windowDays, resend) }
    let start = DailySummary.firstDay(endingOn: now, days: windowDays, calendar: calendar)
    var days: [HealthDay]
    do {
      let records = try await reader.records(from: start)
      let firstKey = DailySummary.dayKey(start, calendar: calendar)
      let todayKey = DailySummary.dayKey(now, calendar: calendar)
      let summarised = DailySummary.summarise(records, firstDay: firstKey, today: todayKey, calendar: calendar)
      // Energy burned comes from Health's daily totals, which merge the Watch and the phone without counting twice.
      let phone = PhoneHealth(store: store)
      async let active = phone.daily(.activeEnergyBurned, .kilocalorie(), sum: true, from: start, calendar: calendar)
      async let resting = phone.daily(.basalEnergyBurned, .kilocalorie(), sum: true, from: start, calendar: calendar)
      days = DailySummary.addEnergy(summarised, active: await active, resting: await resting, firstDay: firstKey, today: todayKey)
    } catch {
      // Health is locked while the phone is locked: send nothing rather than a part.
      record(false, "Could not read Health: \(error.localizedDescription)")
      return false
    }

    let todayKey = DailySummary.dayKey(now, calendar: calendar)
    // The Watch nights and bands. If they cannot be read, the old fields still go up as before, and a
    // history re-send waits for the next sync.
    var watchAdded = false
    var line = WatchLine.waiting
    if plan.newFields {
      // At most 120 days of the new fields, even on a first sync of a year. The night that ends on the
      // first day began the evening before, so the pieces are read from a day earlier.
      let newStart = DailySummary.firstDay(endingOn: now, days: min(windowDays, WatchNights.historyDays), calendar: calendar)
      let readFrom = calendar.date(byAdding: .day, value: -1, to: newStart) ?? newStart
      do {
        let (watch, notAllowed) = try await WatchReader(store: store).readings(from: readFrom, calendar: calendar)
        let legacy = days
        let first = DailySummary.dayKey(newStart, calendar: calendar)
        // Off the main thread: a 120-day history holds many heart-rate readings.
        days = await Task.detached(priority: .utility) {
          WatchNights.add(legacy, readings: watch, firstDay: first, today: todayKey, calendar: calendar)
        }.value
        // A type not allowed yet leaves the history unsent, so it goes again whole once it is allowed.
        watchAdded = notAllowed.isEmpty
        line = WatchLine.sent(days, firstDay: first, foreground: foreground, history: plan.resendDays != nil, notAllowed: notAllowed)
      } catch {
        line = WatchLine.failed(error)
        log.error("watch nights could not be read; sending the old fields only: \(line, privacy: .public)")
      }
    }
    watchLine = line
    defaults.set(line, forKey: WatchLine.key)
    log.notice("\(line, privacy: .public)")
    today = days.last { $0.day == todayKey }
    defaults.set(try? JSONEncoder().encode(today), forKey: "today")
    // Remember the newest reading of each now-and-then measure, so the screen shows it with its date on a day without one.
    for (name, path) in Carried.measures {
      guard let hit = days.last(where: { $0[keyPath: path] != nil }), let value = hit[keyPath: path] else { continue }
      if hit.day >= (carried[name]?.day ?? "") { carried[name] = Carried(value: value, day: hit.day) }
    }
    defaults.set(try? JSONEncoder().encode(carried), forKey: "carried")
    defaults.set(true, forKey: "carriedLookedBack")

    // "How do you feel today?" goes inside the same upload, with any older day whose rating changed.
    let feelings = FeelStore.shared.ratings
    let firstKey = DailySummary.dayKey(start, calendar: calendar)
    days = DailySummary.addFeel(days, ratings: feelings, changed: FeelStore.shared.changed, firstDay: firstKey, today: todayKey)

    guard !days.isEmpty else {
      record(true, "No Health readings to send for the last \(windowDays) days.")
      return true
    }
    do {
      let reply = try await Uploader.sendAll(days, token: token)
      // Every body was taken: the history with the new fields is never sent again to this server.
      if plan.resendDays != nil && watchAdded { gate.markHistorySent(base) }
      FeelStore.shared.sent(feelings)
      firstSyncDone = true
      daysSent = reply.received ?? days.count
      daysOnServer = reply.days ?? 0
      defaults.set(daysSent, forKey: "daysSent")
      defaults.set(daysOnServer, forKey: "daysOnServer")
      record(true, "Sent \(daysSent) days. The server now holds \(daysOnServer) days.")
      return true
    } catch {
      if error == .tokenRefused { hasToken = TokenStore.read() != nil }
      record(false, error.message)
      return false
    }
  }

  private func record(_ ok: Bool, _ text: String) {
    lastSucceeded = ok
    lastResult = text
    lastSyncAt = Date()
    defaults.set(ok, forKey: "lastSucceeded")
    defaults.set(text, forKey: "lastResult")
    defaults.set(lastSyncAt, forKey: "lastSyncAt")
    if ok { log.info("sync finished") } else { log.error("sync failed") }
  }

  // MARK: Background

  /// Called at every launch: Health wakes the app when new readings arrive.
  func startObservers() {
    guard HKHealthStore.isHealthDataAvailable(), defaults.bool(forKey: "accessAsked"), !observersStarted else { return }
    observersStarted = true
    for type in HealthReader.sampleTypes {
      store.execute(Self.observer(for: type))
    }
    Task {
      do {
        for type in HealthReader.sampleTypes {
          try await store.enableBackgroundDelivery(for: type, frequency: .hourly)
        }
        backgroundNote = "Health wakes the app about once an hour with new readings."
      } catch {
        backgroundNote = "Health cannot wake the app (\(error.localizedDescription)). The app still syncs on its refresh slot and when opened."
      }
    }
  }

  nonisolated private static func observer(for type: HKSampleType) -> HKObserverQuery {
    let isWorkout = type == HKWorkoutType.workoutType()
    return HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
      let done = HealthDone(call: completion)
      guard error == nil else { done.call(); return }
      Task { @MainActor in
        await SyncEngine.shared.sync(automatic: true)
        // A workout reached Apple Health (often a Watch workout saved after Finish in NavFit):
        // pair it with its NavFit session, then send that session.
        if isWorkout { await StrengthModel.shared.refresh() }
        done.call() // Always tell Health we are done, or it stops waking the app.
      }
    }
  }

  func scheduleRefresh() {
    let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
    do { try BGTaskScheduler.shared.submit(request) } catch { log.error("refresh not scheduled") }
  }

  func handleRefresh(_ task: BGAppRefreshTask) {
    scheduleRefresh()
    let work = Task { @MainActor in
      let ok = await SyncEngine.shared.sync(automatic: true)
      task.setTaskCompleted(success: ok)
    }
    task.expirationHandler = { work.cancel() }
  }
}

/// Health's "done" callback may be called from any thread, so it is safe to carry to the main actor.
nonisolated private struct HealthDone: @unchecked Sendable {
  let call: HKObserverQueryCompletionHandler
}

/// One reading and the day it was taken, kept for measures that do not come every day.
struct Carried: Codable, Equatable {
  var value: Double
  var day: String

  static let measures: [(String, KeyPath<HealthDay, Double?>)] = [
    ("vo2Max", \.vo2Max), ("heartRateRecovery", \.heartRateRecovery), ("weightKg", \.weightKg),
    ("bodyFatPercent", \.bodyFatPercent), ("leanMassKg", \.leanMassKg),
  ]

  /// "13 Nov" from "2026-11-13".
  var dayText: String {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return day }
    return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_GB")))
  }
}
