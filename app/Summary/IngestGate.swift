import Foundation

// When the phone sends the Watch nights and heart-rate bands (contract v1, "both devices"). A server that
// does not read them drops unknown keys, so the phone sends them only once the server's unauthenticated
// `GET /healthz` says `"ingest": {"watchNight": 1, "hrBands": 1}`. The first time it sees that, it sends the
// last 120 days with the new fields, once per server base address, in bodies under the ingest limit.

/// The part of `/healthz` the phone reads.
nonisolated struct IngestFlags: Decodable, Equatable, Sendable {
  struct Ingest: Decodable, Equatable, Sendable {
    var watchNight: Int?
    var hrBands: Int?
  }
  var ingest: Ingest?

  /// Both flags at 1 or more.
  var ready: Bool { (ingest?.watchNight ?? 0) >= 1 && (ingest?.hrBands ?? 0) >= 1 }
}

nonisolated struct IngestGate {
  /// What one sync sends.
  struct Plan: Equatable, Sendable {
    /// The Watch night and band fields go in the upload.
    var newFields: Bool
    /// Days of history to send once with the new fields, or nil.
    var resendDays: Int?
    static let legacy = Plan(newFields: false, resendDays: nil)
  }

  let defaults: UserDefaults

  private static func seenKey(_ base: String) -> String { "navfit.ingest.flagsSeen." + base }
  private static func sentKey(_ base: String) -> String { "navfit.ingest.historySent." + base }

  func flagsSeen(_ base: String) -> Bool { defaults.bool(forKey: Self.seenKey(base)) }
  func historySent(_ base: String) -> Bool { defaults.bool(forKey: Self.sentKey(base)) }
  /// Called only when every body of the history re-send was taken by the server.
  func markHistorySent(_ base: String) { defaults.set(true, forKey: Self.sentKey(base)) }

  /// Decides one sync. Until the server has shown both flags the upload is exactly as before; once it has
  /// (remembered per base address), the new fields go in every upload, and the 120-day history goes once,
  /// only while the app is on screen (a background wake is too short for it). A failed `/healthz` changes nothing.
  func plan(base: String, foreground: Bool, fetch: FeedTransport.Fetch = FeedTransport.live) async -> Plan {
    if !flagsSeen(base) {
      guard await Self.check(base: base, fetch: fetch) else { return .legacy }
      defaults.set(true, forKey: Self.seenKey(base))
    }
    let resend = !historySent(base) && foreground
    return Plan(newFields: true, resendDays: resend ? WatchNights.historyDays : nil)
  }

  /// True when `<base>/healthz` answers with both flags. No token: the address is open.
  static func check(base: String, fetch: FeedTransport.Fetch = FeedTransport.live) async -> Bool {
    guard let url = URL(string: base + "/healthz"), url.scheme == "https" else { return false }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    guard let (data, response) = try? await fetch(request), let http = response as? HTTPURLResponse,
          (200..<300).contains(http.statusCode), let flags = try? JSONDecoder().decode(IngestFlags.self, from: data) else { return false }
    return flags.ready
  }
}

/// Splits the days into upload bodies, each under the server's ingest limit, oldest first, every day once.
nonisolated enum UploadBodies {
  /// The server refuses a body of 1,000,000 bytes or more; the phone keeps a margin under it.
  static let serverLimit = 1_000_000
  static let target = 950_000

  static func split(_ days: [HealthDay], limit: Int = target) -> [[HealthDay]] {
    let encoder = JSONEncoder()
    let wrapper = (try? encoder.encode(HealthUpload(days: [])).count) ?? 11 // {"days":[]}
    var bodies: [[HealthDay]] = []
    var current: [HealthDay] = []
    var size = wrapper
    for day in days {
      let row = (try? encoder.encode(day).count) ?? 0
      let added = row + (current.isEmpty ? 0 : 1) // the comma
      if !current.isEmpty && size + added >= limit {
        bodies.append(current)
        current = []
        size = wrapper
      }
      size += row + (current.isEmpty ? 0 : 1)
      current.append(day)
    }
    if !current.isEmpty { bodies.append(current) }
    return bodies
  }
}

/// One plain line about the Watch nights in the last sync, kept on the phone and shown in Settings, so a
/// sync that went up with the old fields only says why.
nonisolated enum WatchLine {
  static let key = "navfit.watch.lastLine"

  static let waiting = "Watch nights: not sent, the server does not read them yet."

  static func sent(_ days: [HealthDay], firstDay: String, foreground: Bool, history: Bool, notAllowed: [String] = []) -> String {
    let rows = days.filter { $0.day >= firstDay }
    let nights = rows.filter { $0.watchNightStart != nil }.count
    let bands = rows.filter { $0.hrCoveredMinutes != nil }.count
    let when = history ? "with the 120-day history" : foreground ? "with the app open" : "in the background, without the history"
    var line = "Watch nights: \(nights) \(nights == 1 ? "night" : "nights") and \(bands) \(bands == 1 ? "day" : "days") of heart rate, \(when)."
    if !notAllowed.isEmpty {
      line += " Not allowed in Health on this phone yet: \(notAllowed.joined(separator: ", ")). Pull down on the Health tab to allow them."
    }
    return line
  }

  static func failed(_ error: any Error) -> String {
    let e = error as NSError
    return "Watch nights: not sent, Health said \"\(e.localizedDescription)\" (\(e.domain) \(e.code))."
  }
}

/// Health's "never asked for on this phone" (HKError 5) and "refused" (HKError 4). A read of such a type is
/// empty, never a failure; anything else (6, the phone is locked) still fails the read.
nonisolated enum HealthAccess {
  static let domain = "com.apple.healthkit"

  static func notAllowed(_ error: any Error) -> Bool {
    let e = error as NSError
    return e.domain == domain && (e.code == 4 || e.code == 5)
  }

  /// HKError 6: protected Health data while the phone is locked.
  static func locked(_ error: any Error) -> Bool {
    let e = error as NSError
    return e.domain == domain && e.code == 6
  }
}
