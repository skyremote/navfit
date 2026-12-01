import Foundation
import Testing

// The NavFit widget's feed (GET /health/now on the server): decoding and refusals.

private let answer = """
{"ok":true,"updatedAt":"2026-11-29T12:00:00.000Z","day":"2026-11-29","dayLabel":"Today",
 "rings":{"strain":5,"recovery":68,"sleep":null},
 "stats":[{"key":"steps","title":"Steps","text":"991"},{"key":"weight","title":"Weight","text":"80.1 kg"}]}
"""

struct HealthNowTests {
  @Test func `an answer decodes, and a score nobody measured stays empty`() throws {
    let now = try HealthFeed.interpret(Data(answer.utf8), status: 200, contentType: "application/json")
    #expect(now.dayLabel == "Today")
    #expect(now.rings == HealthNow.Rings(strain: 5, recovery: 68, sleep: nil))
    #expect(now.stats?.map(\.text) == ["991", "80.1 kg"])
  }

  @Test func `a wrong token, a sign-in page and a missing feed are told apart`() {
    #expect(throws: FeedProblem.tokenRefused) { try HealthFeed.interpret(Data(), status: 401, contentType: "application/json") }
    #expect(throws: FeedProblem.signInPage) { try HealthFeed.interpret(Data("<html>".utf8), status: 200, contentType: "text/html") }
    #expect(throws: FeedProblem.server(status: 404, message: nil)) { try HealthFeed.interpret(Data(), status: 404, contentType: "text/plain") }
    #expect(throws: FeedProblem.unreadable) { try HealthFeed.interpret(Data("[]".utf8), status: 200, contentType: "application/json") }
  }
}
