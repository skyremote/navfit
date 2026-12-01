import Foundation
import Testing

// NavFit talks to the user's own server (the address typed in Settings) and to nothing else: every
// request carries the token and the phone's time zone.

/// A made-up token for these tests only.
private let token = "test-token-not-real"

private actor Seen {
  var requests: [URLRequest] = []
  func add(_ r: URLRequest) { requests.append(r) }
}

private func reply(_ status: Int, _ body: String, type: String = "application/json", url: String = NavFitServer.base) -> (Data, URLResponse) {
  (Data(body.utf8), HTTPURLResponse(url: URL(string: url)!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])!)
}

/// Runs every NavFit client once against a recording transport and returns what was sent.
private func everyRequest() async -> [URLRequest] {
  let seen = Seen()
  let fetch: FeedTransport.Fetch = { r in
    await seen.add(r)
    return reply(200, #"{"ok":true,"schema":1,"rev":0,"days":0,"received":0,"exercises":[],"plans":[],"sessions":[],"entries":[]}"#)
  }
  _ = try? await HealthFeed.fetch(token: token, fetch: fetch)
  _ = try? await HealthDaysFeed.fetch(token: token, fresh: true, fetch: fetch)
  _ = try? await FoodFeed.get(token: token, day: "2026-11-30", fetch: fetch)
  _ = try? await FoodFeed.post(token: token, body: ["action": "add", "text": "Porridge"], fetch: fetch)
  _ = try? await Uploader.send([HealthDay(day: "2026-11-30")], token: token, fetch: fetch)
  var book = StrengthBook()
  _ = book.saveCustom(name: "Landmine Press", equipment: .barbell, primary: [.shoulders], secondary: [], kind: .weightReps, now: Date())
  _ = await StrengthSync.exchange(book: book, token: token, fetch: fetch)
  return await seen.requests
}

struct NavFitServerTests {
  @Test func `one base address, and the five paths are built from it`() {
    let base = NavFitServer.base
    #expect(base == "https://\(NavFitServer.host)")
    #expect(NavFitServer.all == [
      base + "/health/ingest", base + "/health/now", base + "/health/days", base + "/health/food", base + "/health/workouts",
    ])
    #expect(StrengthSync.address == NavFitServer.workouts)
  }

  @Test func `until an address is saved, the placeholder is a name that never resolves`() {
    #expect(NavFitServer.placeholder == "navfit.invalid")
    #expect(NavFitServer.placeholder.hasSuffix(".invalid"))
  }

  @Test(arguments: [
    ("navfit.example.com", "navfit.example.com"), ("https://navfit.example.com/", "navfit.example.com"),
    ("  NavFit.Example.com  ", "navfit.example.com"), ("home.example.net:8443", "home.example.net:8443"),
  ])
  func `a typed address becomes a host name`(typed: String, host: String) {
    #expect(NavFitServer.host(from: typed) == host)
  }

  @Test(arguments: ["", "http://navfit.example.com", "navfit.example.com/health", "user@navfit.example.com", "navfit", "a b.com", "navfit.example.com?x=1"])
  func `anything else is refused`(typed: String) {
    #expect(NavFitServer.host(from: typed) == nil)
  }

  @Test func `every NavFit request goes to the new host with the token and the phone's zone`() async throws {
    let requests = await everyRequest()
    // now, days, food GET, food POST, ingest, workouts POST and GET.
    #expect(requests.count == 7)
    let paths = Set(requests.compactMap { $0.url?.path })
    #expect(paths == ["/health/now", "/health/days", "/health/food", "/health/ingest", "/health/workouts"])
    for r in requests {
      let url = try #require(r.url)
      #expect(url.scheme == "https")
      #expect(url.host == NavFitServer.host)
      #expect(!url.absoluteString.contains("plugins"))
      #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)")
      #expect(r.value(forHTTPHeaderField: "X-NavFit-Zone") == TimeZone.current.identifier)
    }
    #expect(requests.filter { $0.httpMethod == "POST" }.allSatisfy { $0.value(forHTTPHeaderField: "Content-Type") == "application/json" })
  }

  @Test(arguments: ["Europe/Berlin", "America/Chicago", "Asia/Tokyo"])
  func `the zone header follows the phone when the user travels`(zone: String) throws {
    let tz = try #require(TimeZone(identifier: zone))
    let r = NavFitServer.request(URL(string: NavFitServer.now)!, token: token, timeout: 20, zone: tz)
    #expect(r.value(forHTTPHeaderField: NavFitServer.zoneHeader) == zone)
    #expect(NavFitServer.zoneHeader == "X-NavFit-Zone")
  }

  @Test func `no source file still names the old NavFit paths`() throws {
    // This file sits in BBHealthTests; the app's sources are its neighbours.
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let old = "/api/v1/" + "plugins/"
    let folders = ["BBHealth", "BBWidget", "Shared", "Summary", "WatchShared", "NavFitWatch"]
    var checked = 0
    for folder in folders {
      let dir = root.appendingPathComponent(folder)
      guard let walk = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { continue }
      for case let file as URL in walk where file.pathExtension == "swift" {
        let text = try String(contentsOf: file, encoding: .utf8)
        checked += 1
        #expect(!text.contains(old), "\(file.lastPathComponent) still names the old NavFit address")
      }
    }
    #expect(checked > 20)
  }

  @Test func `a good answer is remembered for Settings; a refusal or a proxy's error page is not`() async throws {
    let defaults = try #require(UserDefaults(suiteName: "navfit.server.tests"))
    defaults.removePersistentDomain(forName: "navfit.server.tests")
    let request = NavFitServer.request(URL(string: NavFitServer.now)!, token: token, timeout: 20)
    _ = try await NavFitServer.load(request, fetch: { _ in reply(530, "<html>Origin unreachable</html>", type: "text/html") }, defaults: defaults)
    #expect(NavFitServer.lastGoodAt(defaults) == nil)
    _ = try await NavFitServer.load(request, fetch: { _ in reply(401, #"{"ok":false}"#) }, defaults: defaults)
    #expect(NavFitServer.lastGoodAt(defaults) == nil)
    _ = try await NavFitServer.load(request, fetch: { _ in reply(200, #"{"ok":true}"#) }, defaults: defaults)
    let at = try #require(NavFitServer.lastGoodAt(defaults))
    #expect(abs(at.timeIntervalSinceNow) < 5)
  }
}

// MARK: - The server has no ring data yet

private func now(_ rings: String) throws -> HealthNow {
  let body = #"{"ok":true,"dayLabel":"Today","# + rings + #","stats":[{"key":"steps","title":"Steps","text":"991"}]}"#
  return try HealthFeed.interpret(Data(body.utf8), status: 200, contentType: "application/json")
}

struct RingDataTests {
  @Test func `no Recovery and no Sleep yet: dashes and the quiet line`() throws {
    let answer = try now(#""rings":{"strain":12,"recovery":null,"sleep":null,"readiness":null}"#)
    #expect(answer.waitingForRingData)
    #expect(RingData.number(answer.shownRings.recovery) == "–")
    #expect(RingData.number(answer.shownRings.sleep) == "–")
    #expect(RingData.number(answer.shownRings.strain) == "12")
    #expect(RingData.waitingLine == "Waiting for your ring data on the server")
  }

  @Test func `an answer without any rings draws three dashes, not a spinner and not an error`() throws {
    let answer = try now(#""summary":[]"#)
    #expect(answer.rings == nil)
    #expect(answer.waitingForRingData)
    #expect(answer.shownRings == HealthNow.Rings())
  }

  @Test func `either one missing is still waiting; both there is not`() throws {
    #expect(try now(#""rings":{"strain":5,"recovery":68,"sleep":null}"#).waitingForRingData)
    #expect(try now(#""rings":{"strain":5,"recovery":null,"sleep":80}"#).waitingForRingData)
    #expect(!(try now(#""rings":{"strain":5,"recovery":68,"sleep":80}"#).waitingForRingData))
  }

  @Test func `yesterday's saved answer is never shown as today's`() throws {
    let defaults = try #require(UserDefaults(suiteName: "navfit.ringdata.tests"))
    defaults.removePersistentDomain(forName: "navfit.ringdata.tests")
    let cache = HealthCache(defaults: defaults)
    let calendar = Calendar(identifier: .gregorian)
    let morning = Date(timeIntervalSince1970: 1_796_025_600) // 30 Nov 2026, early
    let data = Data(#"{"ok":true,"dayLabel":"Today","rings":{"strain":40,"recovery":70,"sleep":81}}"#.utf8)
    cache.save(data, at: morning.addingTimeInterval(-86_400))
    #expect(cache.loadToday(now: morning, calendar: calendar) == nil)
    cache.save(data, at: morning)
    #expect(cache.loadToday(now: morning.addingTimeInterval(3600), calendar: calendar)?.rings?.recovery == 70)
  }
}
