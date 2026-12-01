import Foundation
import Testing

// A cancelled request is never a problem to show; a real failure is tried once more before the banner.

private actor Calls {
  var count = 0
  func next() -> Int { count += 1; return count }
}

private let ok: (Data, URLResponse) = (Data("{}".utf8), HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
private let request = URLRequest(url: URL(string: "https://example.com/health/days")!)

struct FeedTransportTests {
  @Test func `a cancelled request is cancelled, never a network problem, and is not tried again`() async {
    let calls = Calls()
    for error in [URLError(.cancelled) as any Error, CancellationError()] {
      await #expect(throws: FeedProblem.cancelled) {
        try await FeedTransport.load(request, pause: .milliseconds(1)) { _ in _ = await calls.next(); throw error }
      }
    }
    #expect(await calls.count == 2)
  }

  @Test func `a real transport failure is tried once more, and a second success answers`() async throws {
    let calls = Calls()
    let (data, _) = try await FeedTransport.load(request, pause: .milliseconds(1)) { _ in
      if await calls.next() == 1 { throw URLError(.networkConnectionLost) }
      return ok
    }
    #expect(data == ok.0)
    #expect(await calls.count == 2)
  }

  @Test func `two real failures become the network problem; a POST is never tried twice`() async {
    let calls = Calls()
    await #expect(throws: FeedProblem.network) {
      try await FeedTransport.load(request, pause: .milliseconds(1)) { _ in _ = await calls.next(); throw URLError(.timedOut) }
    }
    #expect(await calls.count == 2)
    let posts = Calls()
    await #expect(throws: FeedProblem.network) {
      try await FeedTransport.load(request, retry: false, pause: .milliseconds(1)) { _ in _ = await posts.next(); throw URLError(.timedOut) }
    }
    #expect(await posts.count == 1)
  }

  @Test func `a cancelled fetch leaves the last good state and shows no problem; a failure then a success clears the banner`() {
    var shown = FeedShown<Int>(value: 96, problem: nil)
    shown.take(.failure(.cancelled))
    #expect(shown.value == 96)
    #expect(shown.problem == nil)
    shown.take(.failure(.network))
    #expect(shown.value == 96)
    #expect(shown.problem == "Could not reach the server. Check the phone is online.")
    shown.take(.failure(.cancelled))
    #expect(shown.problem == "Could not reach the server. Check the phone is online.") // cancelled changes nothing either way
    shown.take(.success(97))
    #expect(shown.value == 97)
    #expect(shown.problem == nil)
  }
}
