import Foundation
import OSLog

// How a request to the NavFit server can fail, the transport rules every request follows, and what a
// screen keeps after a fetch. Shared by the app, the widget and the tests.

// MARK: - Problems

/// Why the server did not answer, in plain words.
nonisolated enum FeedProblem: Error, Equatable, Sendable {
  case noToken
  case badAddress
  case tokenRefused
  case signInPage
  case server(status: Int, message: String?)
  case network
  case unreadable
  /// The request was cancelled (the screen moved on, a second load started, the app left the
  /// foreground). Never a problem to show: the screen keeps what it had and the next load decides.
  case cancelled

  /// One short line for the widget.
  var short: String {
    switch self {
    case .noToken: "Open NavFit and set the server and token"
    case .badAddress: "The server address is not valid."
    case .tokenRefused: "The server refused the token. Paste it again in NavFit."
    case .signInPage: "A sign-in page answered, not the server."
    case .server(let status, _): status == 404 ? "The server has no such page (404)." : "The server had a problem (\(status))."
    case .network: "Cannot reach the server right now."
    case .unreadable: "The server sent an answer NavFit cannot read."
    case .cancelled: ""
    }
  }

  /// A fuller line for the app.
  var message: String {
    switch self {
    case .noToken: "No token yet. Paste the token from your server below."
    case .badAddress: "The server address is not a valid https address."
    case .tokenRefused: "The server refused the token (401). Copy it again from your server."
    case .signInPage: "The server answered with a sign-in page. The phone cannot get through that way."
    case .server(let status, let message):
      status == 404
        ? "The server answered 404: there is nothing at that address yet."
        : "The server said no (\(status))" + (message.map { ": \($0)" } ?? ".")
    case .network: "Could not reach the server. Check the phone is online."
    case .unreadable: "The server answered, but not in a form NavFit can read."
    case .cancelled: ""
    }
  }
}

// MARK: - Fetching

/// Every request to the server goes through here: a cancelled request becomes `.cancelled` (never shown), a
/// real transport failure is tried once more after about a second, and only then becomes `.network`.
/// The URLError code goes to the log; the request and its token never do.
nonisolated enum FeedTransport {
  typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)
  static let live: Fetch = { try await URLSession.shared.data(for: $0) }
  private static let log = Logger(subsystem: "navfit", category: "feed")

  static func classify(_ error: any Error) -> FeedProblem {
    if error is CancellationError { return .cancelled }
    if let url = error as? URLError, url.code == .cancelled { return .cancelled }
    return .network
  }

  static func load(_ request: URLRequest, retry: Bool = true, pause: Duration = .seconds(1), fetch: Fetch = live) async throws(FeedProblem) -> (Data, URLResponse) {
    do { return try await fetch(request) } catch {
      note(error, attempt: 1)
      let problem = classify(error)
      if problem == .cancelled || Task.isCancelled { throw .cancelled }
      if !retry { throw problem }
      do { try await Task.sleep(for: pause) } catch { throw .cancelled }
      do { return try await fetch(request) } catch {
        note(error, attempt: 2)
        throw classify(error)
      }
    }
  }

  private static func note(_ error: any Error, attempt: Int) {
    let code = (error as? URLError).map { String($0.code.rawValue) } ?? (error is CancellationError ? "CancellationError" : "other")
    log.notice("feed request failed, attempt \(attempt), URLError code \(code, privacy: .public)")
  }
}

/// What a screen shows after a fetch: a new answer clears the problem; a failure keeps the last good
/// answer and sets the problem; a cancelled fetch changes nothing.
nonisolated struct FeedShown<Value> {
  var value: Value?
  var problem: String?

  mutating func take(_ result: Result<Value, FeedProblem>, message: (FeedProblem) -> String = { $0.message }) {
    switch result {
    case .success(let fresh): value = fresh; problem = nil
    case .failure(.cancelled): break
    case .failure(let error): problem = message(error)
    }
  }
}
