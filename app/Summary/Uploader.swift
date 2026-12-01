import Foundation

/// Why an upload did not go through, in words for the screen.
nonisolated enum UploadError: Error, Equatable {
  case missingToken
  case badAddress
  case tokenRefused
  case signInPage
  case server(status: Int, message: String)
  case network(String)

  var message: String {
    switch self {
    case .missingToken: "Paste the token from your server first."
    case .badAddress: "The server address is not a valid https address."
    case .tokenRefused: "The server refused the token. Copy it again from your server."
    case .signInPage: "The address answered with a sign-in page, not NavFit. The phone cannot get through that way."
    case .server(let status, let message): "The server said no (\(status)): \(message)"
    case .network(let text): "Could not reach the server: \(text)"
    }
  }
}

nonisolated struct UploadReply: Decodable, Sendable {
  var ok: Bool
  var days: Int?
  var received: Int?
  var error: String?
}

nonisolated enum Uploader {
  static func send(_ days: [HealthDay], to address: String = NavFitServer.ingest, token: String?,
                   fetch: FeedTransport.Fetch = FeedTransport.live) async throws(UploadError) -> UploadReply {
    guard let token, !token.isEmpty else { throw .missingToken }
    guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https", url.host != nil
    else { throw .badAddress }

    let body: Data
    do { body = try JSONEncoder().encode(HealthUpload(days: days)) } catch { throw .network("could not write the summaries") }
    var request = NavFitServer.request(url, token: token, method: "POST", body: body, timeout: 25)
    request.cachePolicy = .useProtocolCachePolicy

    let data: Data
    let response: URLResponse
    do { (data, response) = try await fetch(request) } catch { throw .network(error.localizedDescription) }
    guard let http = response as? HTTPURLResponse else { throw .network("no answer") }
    NavFitServer.note(http)

    let type = http.value(forHTTPHeaderField: "Content-Type") ?? ""
    if !type.contains("application/json") { throw .signInPage }
    let reply = try? JSONDecoder().decode(UploadReply.self, from: data)
    if http.statusCode == 401 { throw .tokenRefused }
    guard (200..<300).contains(http.statusCode), let reply, reply.ok else {
      throw .server(status: http.statusCode, message: reply?.error ?? "no reason given")
    }
    return reply
  }
}

extension Uploader {
  /// Sends the days in as many bodies as the ingest limit needs, one after another, oldest first. Stops at
  /// the first refusal. The reply adds up what each body was taken for; the server's day count is the last one's.
  static func sendAll(_ days: [HealthDay], to address: String = NavFitServer.ingest, token: String?, limit: Int = UploadBodies.target,
                      fetch: FeedTransport.Fetch = FeedTransport.live) async throws(UploadError) -> UploadReply {
    var total = UploadReply(ok: true, days: nil, received: 0, error: nil)
    for body in UploadBodies.split(days, limit: limit) {
      let reply = try await send(body, to: address, token: token, fetch: fetch)
      total.received = (total.received ?? 0) + (reply.received ?? body.count)
      total.days = reply.days ?? total.days
    }
    return total
  }
}
