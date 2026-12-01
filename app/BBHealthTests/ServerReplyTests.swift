import Foundation
import Testing

// The server's replies to one described workout, in the shape the server sends them (made-up record):
// posted, working, ready, withdrawn, and nothing new.

private final class BundleToken {}

private func reply(_ name: String) throws -> Data {
  let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json"))
  return try Data(contentsOf: url)
}

private let id = "5b1c2d3e-4f50-4a61-8b72-9c8d7e6f5a40"

/// This phone as it was when it posted: the description sent, its stamp the one the server echoes.
private func sentBook() -> StrengthBook {
  var book = StrengthBook()
  book.store.server = NavFitServer.host
  let w = WorkoutItem(id: "0A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D", activity: 11, start: Wire.date("2026-11-12T18:05:00+01:00")!,
                      end: Wire.date("2026-11-12T18:57:00+01:00")!, sourceName: "Workout App", bundle: "com.example.workouts", device: "",
                      energyKcal: 400, distanceMetres: nil, averageHeartRate: 130)
  let mine = book.describe("Cross training", target: .health(w), now: Wire.date("2026-11-13T09:12:07+01:00")!)!
  // The server's record has another id: give this phone's copy that one.
  var all = book.store.describe!
  all[0].id = id
  book.store.describe = all
  book.store.pending.describe = []
  _ = mine
  return book
}

struct ServerReplyTests {
  @Test func `the POST reply decodes and counts the description`() throws {
    let reply = try Wire.decoder().decode(WorkoutUploadReply.self, from: reply("server-post-reply"))
    #expect(reply.ok && reply.rev == 5 && reply.accepted?.describe == 1 && reply.kept == [])
  }

  @Test func `nothing new: no descriptions key at all, the cursor still moves, nothing changes`() throws {
    var book = sentBook()
    let feed = try Wire.decoder().decode(FeedBody.self, from: reply("server-feed-nothing-new"))
    #expect(feed.ok == true && feed.rev == 7 && feed.descriptions.isEmpty)
    let before = book.descriptions
    book.take(feed)
    #expect(book.cursor == 7 && book.descriptions == before)
  }

  @Test func `working then ready: a state change with the same updatedAt is taken`() throws {
    var book = sentBook()
    let working = try Wire.decoder().decode(FeedBody.self, from: reply("server-feed-working"))
    #expect(working.descriptions.count == 1)
    book.take(working)
    #expect(book.description(id)?.phase == .working && book.description(id)?.core.state == "working")
    let ready = try Wire.decoder().decode(FeedBody.self, from: reply("server-feed-ready"))
    #expect(ready.descriptions.first?.updatedAt == working.descriptions.first?.updatedAt)
    book.take(ready)
    #expect(book.cursor == 6)
    guard case .ready(let result) = book.description(id)?.phase else { Issue.record("not ready"); return }
    #expect(result.items.map(\.exerciseName) == ["Kettlebell Swing", "Burpee", "Rowing Machine", "Pull-up", "Plank"])
    // The live answer keeps the row as one rep a round; the draft keeps that as it is.
    let draft = PastDraft.from(book.description(id)!, result: result, target: .picked(start: Date(), minutes: 52, name: nil), custom: [], now: Date())
    #expect(draft.session.items[2].sets.allSatisfy { $0.reps == 1 && $0.seconds == nil })
    #expect(draft.newExercises.isEmpty)
  }

  @Test func `withdrawn on the other phone: the bare tombstone is taken and the description disappears here`() throws {
    var book = sentBook()
    book.take(try Wire.decoder().decode(FeedBody.self, from: reply("server-feed-ready")))
    let withdrawn = try Wire.decoder().decode(FeedBody.self, from: reply("server-feed-withdrawn"))
    // The tombstone carries only id, rev, by, updatedAt, deleted, state and reason: no text, no times.
    #expect(withdrawn.descriptions.count == 1, "the tombstone was dropped while decoding")
    book.take(withdrawn)
    #expect(book.cursor == 7)
    #expect(book.description(id)?.isDeleted == true)
    #expect(book.liveDescriptions.isEmpty && !book.hasWorkingDescription)
    // The words and times this phone had are kept on its copy.
    #expect(book.description(id)?.startedAt == Wire.date("2026-11-12T18:05:00+01:00"))
  }
}
