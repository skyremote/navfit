import Foundation

// Plain Swift: the strength store on disk (one JSON file, written whole and atomically after every
// change) and the sync with the server (POST the pending records, then GET from the server's cursor).

// MARK: - The file

nonisolated enum StrengthFile {
  enum Problem: Error, Equatable {
    case unreadable
    /// Written by a newer NavFit; never overwritten by this one.
    case newer(Int)
  }

  /// Reads a store. A version 1 file (the bare contract body) is moved up to version 2, with every
  /// record marked pending and the cursor at 0. Returns the book and the version it came from.
  static func decode(_ data: Data) throws(Problem) -> (book: StrengthBook, from: Int) {
    guard let top = try? Wire.decoder().decode([String: JSONValue].self, from: data) else { throw .unreadable }
    let version: Int
    switch top["storeVersion"] {
    case .number(let n)?: version = Int(n)
    case nil: version = 1
    default: throw .unreadable
    }
    if version > StrengthBook.currentVersion { throw .newer(version) }
    if version == StrengthBook.currentVersion {
      guard let store = try? Wire.decoder().decode(Kept<StoreCore>.self, from: data) else { throw .unreadable }
      return (StrengthBook(store: store), version)
    }
    // Version 1: { schema, exercises, plans, sessions } and nothing else of ours.
    guard let old = try? Wire.decoder().decode(FeedBody.self, from: data) else { throw .unreadable }
    var book = StrengthBook()
    book.store.exercises = old.exercises.filter { !ExerciseLibrary.isBuiltIn($0.id) }
    book.store.plans = old.plans
    book.store.sessions = old.sessions
    book.store.pending = PendingIds(exercises: book.store.exercises.map(\.id), plans: old.plans.map(\.id), sessions: old.sessions.map(\.id))
    let stamps = book.exercises.map(\.updatedAt) + book.plans.map(\.updatedAt) + book.sessions.map(\.updatedAt)
    book.store.lastStamp = stamps.max()
    for (key, value) in top where !["schema", "exercises", "plans", "sessions", "ok", "rev"].contains(key) { book.store.extra[key] = value }
    return (book, 1)
  }

  static func encode(_ book: StrengthBook) throws -> Data {
    try Wire.encoder().encode(book.store)
  }

  /// Opens the store at `url`. A missing file is an empty store. A file this version cannot read, or
  /// one from a newer version, is moved aside (never overwritten) and an empty store starts.
  static func load(_ url: URL, now: Date = Date()) -> (book: StrengthBook, note: String?) {
    guard let data = try? Data(contentsOf: url) else { return (StrengthBook(), nil) }
    do {
      let (book, from) = try decode(data)
      return (book, from < StrengthBook.currentVersion ? "Moved the workout store from version \(from) to \(StrengthBook.currentVersion)." : nil)
    } catch {
      let tag = switch error { case .newer(let v): "v\(v)"; case .unreadable: "unreadable" }
      let stamp = Int(now.timeIntervalSince1970)
      let aside = url.deletingLastPathComponent().appendingPathComponent("strength-\(tag)-\(stamp).json")
      try? FileManager.default.moveItem(at: url, to: aside)
      return (StrengthBook(), "The workout store could not be read; it was kept as \(aside.lastPathComponent).")
    }
  }

  static func save(_ book: StrengthBook, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encode(book).write(to: url, options: [.atomic])
  }
}

// MARK: - Bodies on the wire

/// The server's GET answer (and, without `ok` and `rev`, the shape of a POST body).
nonisolated struct FeedBody: Decodable, Sendable {
  var ok: Bool?
  var schema: Int?
  var rev: Int?
  var error: String?
  var exercises: [Exercise]
  var plans: [Plan]
  var sessions: [Session]
  /// Descriptions of past workouts with the server's state and answer (addendum 1); missing from older servers.
  var descriptions: [WorkoutDescription] = []

  enum CodingKeys: String, CodingKey { case ok, schema, rev, error, exercises, plans, sessions, descriptions }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
    schema = try c.decodeIfPresent(Int.self, forKey: .schema)
    rev = try c.decodeIfPresent(Int.self, forKey: .rev)
    error = try c.decodeIfPresent(String.self, forKey: .error)
    // One malformed record never loses the rest.
    exercises = (try c.decodeIfPresent([LenientItem<Exercise>].self, forKey: .exercises) ?? []).compactMap(\.value)
    plans = (try c.decodeIfPresent([LenientItem<Plan>].self, forKey: .plans) ?? []).compactMap(\.value)
    sessions = (try c.decodeIfPresent([LenientItem<Session>].self, forKey: .sessions) ?? []).compactMap(\.value)
    descriptions = (try c.decodeIfPresent([LenientItem<WorkoutDescription>].self, forKey: .descriptions) ?? []).compactMap(\.value)
  }

  var count: Int { exercises.count + plans.count + sessions.count + descriptions.count }
  var ids: [String] { exercises.map(\.id) + plans.map(\.id) + sessions.map(\.id) + descriptions.map(\.id) }
}

nonisolated struct UploadBody: Encodable, Sendable {
  var schema = 1
  var exercises: [Exercise] = []
  var plans: [Plan] = []
  var sessions: [Session] = []
  /// Left out of the body when there is nothing to describe, so older bodies stay exactly as they were.
  var describe: [WorkoutDescription]? = nil

  var isEmpty: Bool { exercises.isEmpty && plans.isEmpty && sessions.isEmpty && (describe ?? []).isEmpty }
}

nonisolated struct WorkoutUploadReply: Decodable, Sendable {
  struct Accepted: Decodable, Sendable { var exercises: Int?; var plans: Int?; var sessions: Int?; var describe: Int? }
  var ok: Bool
  var schema: Int?
  var rev: Int?
  var accepted: Accepted?
  var kept: [String]?
  var error: String?
}

/// Which record went in a body, and the `updatedAt` it went with.
nonisolated struct SentMark: Equatable, Hashable, Sendable {
  enum Kind: Sendable { case exercise, plan, session, describe, pictures }
  var kind: Kind
  var id: String
  var updatedAt: Date
}

nonisolated extension StrengthBook {
  /// At most this many descriptions go in one body (addendum 1).
  static let describePerBody = 5

  /// The pending records as POST bodies, each under `limit` bytes. `rev` is the server's own number and
  /// is not sent back. Built-in exercises never travel. A session that ended less than the grace period
  /// ago without an Apple Health match is held back (it stays pending): its Watch workout may still be
  /// on the way, and the server must not count its minutes on top of Apple's.
  func uploadBodies(limit: Int = 900_000, timeZone: TimeZone = .current, now: Date = Date()) -> [(body: Data, sent: [SentMark])] {
    let encoder = Wire.encoder(timeZone: timeZone)
    func strip<C>(_ r: Kept<C>) -> Kept<C> { var r = r; r.extra["rev"] = nil; return r }
    var out: [(Data, [SentMark])] = []
    var body = UploadBody()
    var marks: [SentMark] = []
    var size = 64
    func flush() {
      guard !body.isEmpty, let data = try? encoder.encode(body) else { return }
      out.append((data, marks))
      body = UploadBody(); marks = []; size = 64
    }
    func room(_ n: Int) { if size + n > limit, !body.isEmpty { flush() }; size += n + 1 }
    for id in pending.exercises where !ExerciseLibrary.isBuiltIn(id) {
      guard let r = exercises.first(where: { $0.id == id }) else { continue }
      let r2 = strip(r)
      room((try? encoder.encode(r2).count) ?? 0)
      body.exercises.append(r2); marks.append(SentMark(kind: .exercise, id: id, updatedAt: r.updatedAt))
    }
    for id in pending.plans {
      guard let r = plans.first(where: { $0.id == id }) else { continue }
      let r2 = strip(r)
      room((try? encoder.encode(r2).count) ?? 0)
      body.plans.append(r2); marks.append(SentMark(kind: .plan, id: id, updatedAt: r.updatedAt))
    }
    for id in pending.sessions {
      guard let r = sessions.first(where: { $0.id == id }), !StrengthSync.isHeldBack(r, now: now) else { continue }
      let r2 = strip(r)
      room((try? encoder.encode(r2).count) ?? 0)
      body.sessions.append(r2); marks.append(SentMark(kind: .session, id: id, updatedAt: r.updatedAt))
    }
    // Descriptions after sessions, so a saved session and the withdrawal of its description travel together.
    for id in pending.describe {
      guard let r = descriptions.first(where: { $0.id == id }) else { continue }
      // A description whose pictures are to go travels alone (`pictureBodies`), never in this body.
      if pending.pictures.contains(id), !r.isDeleted { continue }
      let r2 = r.forUpload
      if (body.describe?.count ?? 0) >= Self.describePerBody { flush() }
      room((try? encoder.encode(r2).count) ?? 0)
      body.describe = (body.describe ?? []) + [r2]; marks.append(SentMark(kind: .describe, id: id, updatedAt: r.updatedAt))
    }
    flush()
    return out
  }

  /// The descriptions whose pictures are to go, each as a request of its own (addendum 2): exactly one
  /// `describe` entry, empty `exercises`, `plans` and `sessions`, and `pictures` as base64 JPEGs from
  /// the phone's own copy (an empty list when the user took them all away). At most 6, JPEG only.
  func pictureBodies(timeZone: TimeZone = .current, load: (String) -> [Data]) -> [(body: Data, sent: [SentMark])] {
    let encoder = Wire.encoder(timeZone: timeZone)
    var out: [(Data, [SentMark])] = []
    for id in pending.pictures {
      guard let r = descriptions.first(where: { $0.id == id }), !r.isDeleted else { continue }
      let pictures = load(id).filter(DescribePictures.isJPEG).prefix(DescribePictures.maxCount)
      var up = r.forUpload
      up.extra["pictures"] = .array(pictures.map { .string($0.base64EncodedString()) })
      guard let data = try? encoder.encode(UploadBody(describe: [up])) else { continue }
      out.append((data, [SentMark(kind: .pictures, id: id, updatedAt: r.updatedAt)]))
    }
    return out
  }

  /// "Try again" after the server swept the user's pictures: when it answers "The pictures are no longer kept;
  /// send them again." and this phone still has its copy, the description is asked again with them,
  /// once. Returns the ids sent again.
  @discardableResult
  mutating func resendSwept(now: Date, hasPictures: (String) -> Bool) -> [String] {
    var again: [String] = []
    var done = Set(store.picturesResent ?? [])
    for d in liveDescriptions where d.core.state == "failed" && d.core.reason == DescribePictures.sweptReason {
      guard hasPictures(d.id), !done.contains(d.id + "@" + Wire.text(d.updatedAt, timeZone: TimeZone(secondsFromGMT: 0)!)) else { continue }
      retry(d.id, pictures: .replace, now: now)
      // Marked by the new stamp, so a second sweep answer to this same ask is shown, not looped.
      if let stamp = description(d.id)?.updatedAt { done.insert(d.id + "@" + Wire.text(stamp, timeZone: TimeZone(secondsFromGMT: 0)!)) }
      again.append(d.id)
    }
    if !again.isEmpty { store.picturesResent = Array(done) }
    return again
  }

  /// After a body was taken: a record's pending mark goes only if it has not changed since it was sent.
  mutating func sent(_ marks: [SentMark]) {
    for m in marks {
      switch m.kind {
      case .exercise:
        if exercises.first(where: { $0.id == m.id })?.updatedAt == m.updatedAt { store.pending.exercises.removeAll { $0 == m.id } }
      case .plan:
        if plans.first(where: { $0.id == m.id })?.updatedAt == m.updatedAt { store.pending.plans.removeAll { $0 == m.id } }
      case .session:
        if sessions.first(where: { $0.id == m.id })?.updatedAt == m.updatedAt { store.pending.sessions.removeAll { $0 == m.id } }
      case .describe:
        if descriptions.first(where: { $0.id == m.id })?.updatedAt == m.updatedAt { store.pending.describe.removeAll { $0 == m.id } }
      case .pictures:
        if descriptions.first(where: { $0.id == m.id })?.updatedAt == m.updatedAt {
          store.pending.describe.removeAll { $0 == m.id }
          store.pending.pictures.removeAll { $0 == m.id }
        }
      }
    }
  }

  /// Takes the server's records: each one replaces the phone's copy when the phone has none or the server's
  /// is newer. The workout running on this phone is never replaced. The cursor becomes the server's `rev`.
  /// Returns how many records changed.
  @discardableResult
  mutating func take(_ feed: FeedBody) -> Int {
    var changed = 0
    func merge<C: StampedCore>(_ incoming: [Kept<C>], into list: inout [Kept<C>], pending: inout [String], protect: (Kept<C>) -> Bool) {
      for r in incoming {
        if let i = list.firstIndex(where: { $0.id == r.id }) {
          if protect(list[i]) { continue }
          guard r.core.updatedAt > list[i].core.updatedAt else { continue }
          list[i] = r
          pending.removeAll { $0 == r.id }
        } else {
          list.append(r)
        }
        changed += 1
      }
    }
    merge(feed.exercises.filter { !ExerciseLibrary.isBuiltIn($0.id) }, into: &store.core.exercises, pending: &store.core.pending.exercises) { _ in false }
    merge(feed.plans, into: &store.core.plans, pending: &store.core.pending.plans) { _ in false }
    let runningId = running?.id
    merge(feed.sessions, into: &store.core.sessions, pending: &store.core.pending.sessions) { $0.id == runningId }
    // A description changes state on the server without a later `updatedAt` (only its rev moves), so the
    // server's copy is taken unless the phone holds a later one of its own (new words, or withdrawn).
    if !feed.descriptions.isEmpty {
      var mine = store.describe ?? []
      for r in feed.descriptions {
        if let i = mine.firstIndex(where: { $0.id == r.id }) {
          guard r.updatedAt >= mine[i].updatedAt, r != mine[i] else { continue }
          if r.updatedAt > mine[i].updatedAt { store.core.pending.describe.removeAll { $0 == r.id } }
          if r.isDeleted {
            // The server's tombstone is bare: keep this phone's words and times, take the withdrawal.
            var gone = mine[i]
            gone.deleted = true
            gone.updatedAt = r.updatedAt
            gone.state = r.state
            gone.reason = r.reason
            gone.extra["rev"] = r.extra["rev"]
            mine[i] = gone
            store.core.pending.pictures.removeAll { $0 == r.id }
          } else {
            mine[i] = r
          }
        } else {
          mine.append(r)
        }
        changed += 1
      }
      store.describe = mine
    }
    if let rev = feed.rev { store.cursor = rev }
    let newest = (feed.exercises.map(\.updatedAt) + feed.plans.map(\.updatedAt) + feed.sessions.map(\.updatedAt) + feed.descriptions.map(\.updatedAt)).max()
    if let newest, newest > (store.lastStamp ?? .distantPast) { store.lastStamp = newest }
    return changed
  }
}

// MARK: - Talking to the server

/// Where the exchange reads the phone's own copy of a description's pictures.
nonisolated struct PictureSource: Sendable {
  var load: @Sendable (String) -> [Data]
  static let none = PictureSource { _ in [] }
}

nonisolated enum StrengthSync {
  static var address: String { NavFitServer.workouts }

  /// How a sync ended.
  enum Outcome: Equatable, Sendable {
    case done(sent: Int, received: Int)
    /// The route answered 404: sync is not open yet. Quiet; everything stays on the phone.
    case notOpen
    case noToken
    case failed(FeedProblem)
  }

  /// What came back from one exchange, for the model to apply to its current book.
  struct Exchange: Sendable {
    var taken: [[SentMark]] = []
    var kept: [String] = []
    var feeds: [FeedBody] = []
    /// The server answered with a revision below the phone's cursor (its store is new or was replaced),
    /// or this is the first exchange with this server: every local record was sent again and the feed read from 0.
    var reset = false
    /// The server this exchange went to, marked on the book once the exchange is done.
    var server: String? = nil
    /// Why a request with pictures did not go through, when one did not (the rest of the sync still ran).
    var pictureProblem: FeedProblem? = nil
    var outcome: Outcome
  }

  /// Ten minutes after a workout ends: long enough for a Watch workout to reach Apple Health.
  static let graceSeconds: TimeInterval = 600

  /// A finished session with no Apple Health match yet, ended less than the grace period ago.
  static func isHeldBack(_ s: Session, now: Date) -> Bool {
    guard let end = s.endedAt, s.healthWorkoutId == nil, !s.isDeleted, !s.keepsApart else { return false }
    return now.timeIntervalSince(end) < graceSeconds
  }

  /// Sends every pending body, then fetches from the cursor. A `kept` id that does not come back in
  /// that fetch (its rev at or below the cursor) is fetched once more from 0. If any answer carries a
  /// revision below the cursor, the server has a new or replaced store: every local record is sent again
  /// (uploads are idempotent by id, so the phone backs the server up) and the feed is read from 0. Nothing
  /// local is ever deleted because the server lacks it.
  ///
  /// A book whose cursor belongs to another server (an earlier server) starts the same
  /// way: everything is sent and the feed is read from 0, so the new server gets every record even when
  /// its fresh revisions happen to climb past the old cursor.
  static func exchange(book original: StrengthBook, token: String?, address: String = address, server: String = NavFitServer.host,
                       now: Date = Date(), pictures: PictureSource = .none,
                       fetch: @escaping FeedTransport.Fetch = FeedTransport.live) async -> Exchange {
    guard let token, !token.isEmpty else { return Exchange(outcome: .noToken) }
    var ex = Exchange(outcome: .done(sent: 0, received: 0))
    var book = original
    let moved = book.server != server
    if moved { book.resetForNewMac() }
    var sent = 0
    var received = 0
    let cursor = book.cursor
    func lower(_ rev: Int?) -> Bool { cursor > 0 && (rev ?? cursor) < cursor }
    do throws(FeedProblem) {
      for (body, marks) in book.uploadBodies(now: now) {
        let reply = try await post(body, token: token, address: address, fetch: fetch)
        ex.taken.append(Self.taken(marks, reply: reply))
        ex.kept += reply.kept ?? []
        sent += marks.count
        if lower(reply.rev) { ex.reset = true; break }
      }
      // Pictures go after the normal records, each in a request of its own. A failure here is kept
      // for the row and tried again later; it never stops the rest of the sync.
      if !ex.reset {
        for (body, marks) in book.pictureBodies(load: pictures.load) {
          do throws(FeedProblem) {
            let reply = try await post(body, token: token, address: address, fetch: fetch)
            ex.taken.append(Self.taken(marks, reply: reply))
            sent += marks.count
          } catch {
            if error == .cancelled { throw error }
            if error == .server(status: 404, message: nil) || error == .tokenRefused { throw error }
            ex.pictureProblem = error
          }
        }
      }
      if !ex.reset {
        let feed = try await get(after: cursor, token: token, address: address, fetch: fetch)
        if lower(feed.rev) {
          ex.reset = true
        } else {
          ex.feeds.append(feed)
          received += feed.count
          let back = Set(feed.ids)
          if !ex.kept.allSatisfy(back.contains) {
            let all = try await get(after: 0, token: token, address: address, fetch: fetch)
            ex.feeds.append(all)
            received += all.count
          }
        }
      }
      if ex.reset {
        var everything = book
        everything.resetForNewMac()
        for (body, marks) in everything.uploadBodies(now: now) {
          let reply = try await post(body, token: token, address: address, fetch: fetch)
          ex.taken.append(Self.taken(marks, reply: reply))
          sent += marks.count
        }
        let all = try await get(after: 0, token: token, address: address, fetch: fetch)
        ex.feeds.append(all)
        received += all.count
      }
      if moved { ex.reset = true }
      ex.server = server
      ex.outcome = .done(sent: sent, received: received)
    } catch {
      ex.outcome = error == .server(status: 404, message: nil) ? .notOpen : .failed(error)
    }
    return ex
  }

  /// The marks a reply clears. A server that does not count `describe` in its reply has not taken the
  /// descriptions (it predates addendum 1): they stay pending and go again next time.
  static func taken(_ marks: [SentMark], reply: WorkoutUploadReply) -> [SentMark] {
    reply.accepted?.describe != nil ? marks : marks.filter { $0.kind != .describe }
  }

  static func request(_ url: URL, token: String, method: String, body: Data?) -> URLRequest {
    NavFitServer.request(url, token: token, method: method, body: body, timeout: body == nil ? 20 : 60)
  }

  /// Uploads are idempotent by id, so the same body may be sent once more after a real failure.
  static func post(_ body: Data, token: String, address: String, fetch: @escaping FeedTransport.Fetch) async throws(FeedProblem) -> WorkoutUploadReply {
    guard let url = URL(string: address), url.scheme == "https" else { throw .badAddress }
    let (data, response) = try await NavFitServer.load(request(url, token: token, method: "POST", body: body), retry: true, fetch: fetch)
    guard let http = response as? HTTPURLResponse else { throw .network }
    let reply: WorkoutUploadReply = try interpret(data, status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    guard reply.ok else { throw .server(status: http.statusCode, message: reply.error) }
    return reply
  }

  static func get(after rev: Int, token: String, address: String, fetch: @escaping FeedTransport.Fetch) async throws(FeedProblem) -> FeedBody {
    var parts = URLComponents(string: address)
    parts?.queryItems = [URLQueryItem(name: "after", value: String(rev))]
    guard let url = parts?.url, url.scheme == "https" else { throw .badAddress }
    let (data, response) = try await NavFitServer.load(request(url, token: token, method: "GET", body: nil), fetch: fetch)
    guard let http = response as? HTTPURLResponse else { throw .network }
    let feed: FeedBody = try interpret(data, status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    guard feed.ok == true else { throw .server(status: http.statusCode, message: feed.error) }
    return feed
  }

  struct Failure: Decodable { var error: String? }

  /// 404 in any form means the route is not open yet; 401 the token; anything not JSON a sign-in page.
  static func interpret<T: Decodable>(_ data: Data, status: Int, contentType: String?) throws(FeedProblem) -> T {
    if status == 404 { throw .server(status: 404, message: nil) }
    if status == 401 { throw .tokenRefused }
    guard (contentType ?? "").lowercased().contains("json") else { throw .signInPage }
    guard (200..<300).contains(status) else { throw .server(status: status, message: (try? JSONDecoder().decode(Failure.self, from: data))?.error) }
    guard let decoded = try? Wire.decoder().decode(T.self, from: data) else { throw .unreadable }
    return decoded
  }
}

nonisolated extension StrengthBook {
  /// Applies one exchange to the book as it is now (it may have changed while the network was busy).
  mutating func apply(_ ex: StrengthSync.Exchange) {
    if ex.reset { resetForNewMac() }
    for marks in ex.taken { sent(marks) }
    for feed in ex.feeds { take(feed) }
    if let server = ex.server { store.server = server }
  }
}

nonisolated extension StrengthBook {
  /// The server's store is new or was replaced: every local record (tombstones included) becomes pending
  /// and the cursor goes back to 0. Nothing local is removed.
  mutating func resetForNewMac() {
    store.cursor = 0
    store.pending = PendingIds(exercises: exercises.map(\.id).filter { !ExerciseLibrary.isBuiltIn($0) },
                               plans: plans.map(\.id), sessions: sessions.map(\.id), describe: descriptions.map(\.id))
  }

  /// Pairs finished sessions since `since` that have no Apple Health workout yet with the one that
  /// overlaps them, setting its id, heart rate and energy. Each Health workout pairs with one session.
  /// Returns the ids of the sessions that changed (each is now pending, to be sent again).
  @discardableResult
  mutating func pair(with workouts: [WorkoutItem], since: Date, now: Date) -> [String] {
    var taken = Set(sessions.compactMap(\.healthWorkoutId))
    var changed: [String] = []
    for s in finished where s.healthWorkoutId == nil && !s.keepsApart && s.startedAt > since {
      guard let w = StrengthStats.match(s, among: workouts, taken: taken) else { continue }
      taken.insert(w.id)
      change(session: s.id, now: now) { s in
        s.healthWorkoutId = w.id
        s.avgHeartRate = w.averageHeartRate.map { $0.rounded() }
        s.energyKcal = w.energyKcal.map { $0.rounded() }
      }
      changed.append(s.id)
    }
    return changed
  }

  /// Finished in the last few minutes with no Health workout yet: a Watch workout may still be saving.
  func waitingForWatch(_ s: Session, now: Date) -> Bool { StrengthSync.isHeldBack(s, now: now) }
}
