import Foundation

/// The app's own link: where a tap on the NavFit widget goes (the app's Health tab, on today).
nonisolated enum AppLink {
  static let healthTab = "navfit://health"
}

/// The NavFit server: one base address, typed once in Settings, and the five paths built from it. The
/// data lives in one place only.
nonisolated enum NavFitServer {
  /// Used until an address is saved in Settings. The `.invalid` name never resolves (RFC 6761), so no
  /// request, and no token, can leave the phone for it.
  static let placeholder = "navfit.invalid"
  /// The host name saved in Settings, or the placeholder.
  static var host: String { ServerAddressStore.read() ?? placeholder }
  /// True once an address has been saved in Settings.
  static var isSet: Bool { ServerAddressStore.read() != nil }
  static var base: String { "https://\(host)" }
  /// Where the app posts the daily Health summaries.
  static var ingest: String { base + "/health/ingest" }
  /// What the NavFit widget reads: the three scores of the day and a few readings.
  static var now: String { base + "/health/now" }
  /// What the app's Health tab reads: every day of the Health card.
  static var days: String { base + "/health/days" }
  /// NavFit's food log: a day's meals, and adding, correcting or deleting one.
  static var food: String { base + "/health/food" }
  /// Plans, custom exercises and sessions, sent and fetched by revision.
  static var workouts: String { base + "/health/workouts" }
  static var all: [String] { [ingest, now, days, food, workouts] }

  /// What was typed in Settings as a host name, with a port if one was given: "https://navfit.example.com/"
  /// and "navfit.example.com" both give "navfit.example.com". Nil for anything that is not one
  /// (a path, a query, a user name, http).
  static func host(from text: String) -> String? {
    var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if typed.lowercased().hasPrefix("https://") { typed = String(typed.dropFirst(8)) }
    while typed.hasSuffix("/") { typed.removeLast() }
    guard !typed.isEmpty, !typed.contains("://"), !typed.contains("/"), !typed.contains("?"), !typed.contains("#"),
          !typed.contains("@"), !typed.contains(" "),
          let url = URL(string: "https://" + typed), let name = url.host, !name.isEmpty, name.contains(".") || name == "localhost"
    else { return nil }
    return url.port.map { "\(name.lowercased()):\($0)" } ?? name.lowercased()
  }

  /// The phone's own time zone, so "today" on the server follows the user when they travel.
  static let zoneHeader = "X-NavFit-Zone"

  /// One request to the server: JSON, the token in the Authorization header (and nowhere else), and the
  /// phone's current IANA zone name ("Europe/Berlin").
  static func request(_ url: URL, token: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval,
                      zone: TimeZone = .current) -> URLRequest {
    var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    r.httpMethod = method
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    r.setValue(zone.identifier, forHTTPHeaderField: zoneHeader)
    if let body {
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r.httpBody = body
    }
    return r
  }

  /// Sends one request through the transport rules and remembers the time of a good answer (2xx, JSON).
  static func load(_ request: URLRequest, retry: Bool = true, fetch: FeedTransport.Fetch = FeedTransport.live,
                   defaults: UserDefaults = .standard) async throws(FeedProblem) -> (Data, URLResponse) {
    let (data, response) = try await FeedTransport.load(request, retry: retry, fetch: fetch)
    note(response, defaults: defaults)
    return (data, response)
  }

  // MARK: The last good answer, for the Settings line

  static let lastGoodKey = "navfit.server.lastGoodAt"

  static func note(_ response: URLResponse, defaults: UserDefaults = .standard, at date: Date = Date()) {
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
          (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased().contains("json") else { return }
    defaults.set(date.timeIntervalSince1970, forKey: lastGoodKey)
  }

  static func lastGoodAt(_ defaults: UserDefaults = .standard) -> Date? {
    let seconds = defaults.double(forKey: lastGoodKey)
    return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
  }

  /// The build's short commit, written into Info.plist at build time ("dev" when built without git).
  static var commit: String { Bundle.main.object(forInfoDictionaryKey: "NavFitCommit") as? String ?? "dev" }
}
