import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

// Pictures and PDFs for a described workout (addendum 2): shrinking, PDF pages, the request of its own,
// the four re-posts, the phone's own copy, and what the review shows.

private final class BundleToken {}

private func fixture(_ name: String, _ ext: String) throws -> Data {
  let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: ext))
  return try Data(contentsOf: url)
}

private func json(_ data: Data) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: data) }

private let start = Wire.date("2026-11-29T16:23:00+01:00")!
private let later = Wire.date("2026-11-30T05:20:00+01:00")!
private func at(_ s: Int) -> Date { later.addingTimeInterval(TimeInterval(s)) }
private let workout = WorkoutItem(id: "0A1B2C3D-4E5F-4A6B-8C7D-9E0F1A2B3C4D", activity: 11, start: start, end: start.addingTimeInterval(3120),
                                  sourceName: "Workout App", bundle: "com.example.workouts", device: "", energyKcal: 400, distanceMetres: nil,
                                  averageHeartRate: 130)

private actor Calls {
  var requests: [URLRequest] = []
  func add(_ r: URLRequest) { requests.append(r) }
}

private func answer(_ status: Int, _ body: Data) -> (Data, URLResponse) {
  (body, HTTPURLResponse(url: URL(string: StrengthSync.address)!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
}

/// A noisy picture (noise does not compress, so its JPEG is large), with or without a GPS block.
private func noisy(width: Int, height: Int, type: UTType = .jpeg, gps: Bool = true) throws -> Data {
  let space = CGColorSpace(name: CGColorSpace.sRGB)!
  let ctx = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
  let buffer = try #require(ctx.data).bindMemory(to: UInt32.self, capacity: width * height)
  var seed: UInt32 = 2463534242
  for i in 0..<(ctx.bytesPerRow / 4 * height) { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; buffer[i] = seed }
  let image = try #require(ctx.makeImage())
  let out = NSMutableData()
  let dest = try #require(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
  var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 1.0]
  if gps {
    props[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 48.7665, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 11.4258, kCGImagePropertyGPSLongitudeRef: "E"]
    props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifLensModel: "Test lens"]
  }
  CGImageDestinationAddImage(dest, image, props as CFDictionary)
  #expect(CGImageDestinationFinalize(dest))
  return out as Data
}

/// Size and metadata of a JPEG as ImageIO reads it. `exif` is true when the EXIF block holds anything
/// beyond the colour space and the size, which ImageIO writes into every JPEG it makes; `camera` when a
/// TIFF block (maker, model) is there.
private func inspect(_ data: Data) throws -> (width: Int, height: Int, gps: Bool, exif: Bool, camera: Bool) {
  let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
  let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
  let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
  let exif = (props[kCGImagePropertyExifDictionary] as? [CFString: Any]) ?? [:]
  let plain: Set<String> = [kCGImagePropertyExifColorSpace as String, kCGImagePropertyExifPixelXDimension as String,
                            kCGImagePropertyExifPixelYDimension as String]
  return (w, h, props[kCGImagePropertyGPSDictionary] != nil, !Set(exif.keys.map { $0 as String }).isSubset(of: plain),
          props[kCGImagePropertyTIFFDictionary] != nil)
}

/// A PDF of `pages` pages, each with its number written large; with a password when `password` is set.
private func pdf(pages: Int, password: String? = nil) throws -> Data {
  let out = NSMutableData()
  var box = CGRect(x: 0, y: 0, width: 595, height: 842)
  var info: [CFString: Any] = [kCGPDFContextTitle: "Coach plan"]
  if let password { info[kCGPDFContextUserPassword] = password; info[kCGPDFContextOwnerPassword] = password }
  let consumer = try #require(CGDataConsumer(data: out as CFMutableData))
  let ctx = try #require(CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary))
  for i in 0..<pages {
    ctx.beginPDFPage(nil)
    ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
    ctx.fill(CGRect(x: 60, y: 600, width: 60 + 40 * Double(i), height: 80))
    ctx.endPDFPage()
  }
  ctx.closePDF()
  return out as Data
}

// MARK: - Shrinking

struct PictureShrinkTests {
  @Test(arguments: ["pic-known-1", "pic-known-2"])
  func `the fixture screenshots come out as JPEGs under the limit with no location`(name: String) throws {
    let out = try DescribePictures.jpeg(try fixture(name, "jpg"))
    #expect(DescribePictures.isJPEG(out))
    #expect(out.count < 900_000)
    let i = try inspect(out)
    #expect(max(i.width, i.height) <= 1568)
    #expect(!i.gps && !i.exif && !i.camera)
  }

  @Test func `a large photo with a GPS block is shrunk to 1,568 px, under 900,000 bytes, with no GPS or EXIF left`() throws {
    let big = try noisy(width: 6000, height: 4000)
    #expect(big.count > 5_000_000)
    #expect(try inspect(big).gps)
    let out = try DescribePictures.jpeg(big)
    #expect(DescribePictures.isJPEG(out))
    #expect(out.count < 900_000, "came out at \(out.count) bytes")
    let i = try inspect(out)
    #expect(max(i.width, i.height) <= 1568 && i.width > i.height)
    #expect(!i.gps, "a GPS block is left")
    #expect(!i.exif, "EXIF holds more than the colour space and size")
    #expect(!i.camera, "a camera block is left")
    #expect(out.range(of: Data("Test lens".utf8)) == nil)
  }

  @Test func `a HEIC or a PNG becomes a JPEG, and a small picture is never made larger`() throws {
    for type in [UTType.heic, UTType.png] {
      guard let data = try? noisy(width: 800, height: 600, type: type, gps: false) else { continue }
      let out = try DescribePictures.jpeg(data)
      #expect(DescribePictures.isJPEG(out))
      let i = try inspect(out)
      #expect(i.width == 800 && i.height == 600)
    }
  }

  @Test func `something that is not a picture is refused plainly`() {
    #expect(throws: DescribePictures.Problem.unreadable) { try DescribePictures.jpeg(Data("hello".utf8)) }
  }
}

// MARK: - PDF

struct PicturePDFTests {
  @Test func `the fixture PDF gives two pictures for its two pages`() throws {
    let data = try fixture("doc-known", "pdf")
    #expect(DescribePictures.isPDF(data))
    let (pictures, pages) = try DescribePictures.pdf(data)
    #expect(pages == 2 && pictures.count == 2)
    for p in pictures {
      #expect(DescribePictures.isJPEG(p) && p.count < 900_000)
      let i = try inspect(p)
      #expect(max(i.width, i.height) == 1568)
    }
  }

  @Test func `an 8-page PDF gives the first 6 pages, and says it has 8`() throws {
    let (pictures, pages) = try DescribePictures.pdf(try pdf(pages: 8))
    #expect(pictures.count == 6 && pages == 8)
    #expect(Set(pictures).count == 6)
  }

  @Test func `a PDF with a password is refused with a plain message, and so is a broken one`() throws {
    #expect(throws: DescribePictures.Problem.locked) { try DescribePictures.pdf(try pdf(pages: 2, password: "coach")) }
    #expect(throws: DescribePictures.Problem.unreadable) { try DescribePictures.pdf(Data("%PDF-1.7 broken".utf8)) }
    #expect(DescribePictures.Problem.locked.message.contains("password"))
  }
}

// MARK: - Sending

struct PictureUploadTests {
  private func two() throws -> [Data] { [try DescribePictures.jpeg(fixture("pic-known-1", "jpg")), try DescribePictures.jpeg(fixture("pic-known-2", "jpg"))] }

  @Test func `pictures with no words: the fixed line, a request of its own, base64 JPEGs and pictureFrom`() throws {
    var book = StrengthBook()
    // A finished session is pending too: it must not ride with the pictures.
    var draft = PastDraft.empty(.picked(start: start.addingTimeInterval(-86_400), minutes: 30, name: nil), now: later)
    draft.add(book.newItem(for: "ex.plank", in: nil)!)
    let sid = try book.savePast(draft, target: .picked(start: start.addingTimeInterval(-86_400), minutes: 30, name: nil), now: later)
    let idMade = book.describe("  ", target: .health(workout), pictures: .replace, pictureFrom: "photos", now: at(10))
    let id = try #require(idMade)
    #expect(book.description(id)?.text == "See the attached pictures.")

    // The normal body holds the session and no description.
    let normal = try json(try #require(book.uploadBodies(now: at(20)).first?.body)).objectValue
    #expect(normal?["sessions"]?.arrayValue?.first?.objectValue?["id"] == .string(sid))
    #expect(normal?["describe"] == nil)

    let pictures = try two()
    let bodies = book.pictureBodies(load: { $0 == id ? pictures : [] })
    #expect(bodies.count == 1)
    let body = try #require(bodies.first?.body)
    #expect(body.count < 9_000_000)
    let top = try #require(try json(body).objectValue)
    #expect(Set(top.keys) == ["schema", "exercises", "plans", "sessions", "describe"])
    #expect(top["exercises"] == .array([]) && top["plans"] == .array([]) && top["sessions"] == .array([]))
    let entries = try #require(top["describe"]?.arrayValue)
    #expect(entries.count == 1)
    let d = try #require(entries.first?.objectValue)
    #expect(d["text"] == .string("See the attached pictures.") && d["pictureFrom"] == .string("photos") && d["id"] == .string(id))
    #expect(d["pictureCount"] == nil && d["state"] == nil)
    let sent = try #require(d["pictures"]?.arrayValue)
    #expect(sent.count == 2)
    for (i, p) in sent.enumerated() {
      guard case .string(let b64) = p, let bytes = Data(base64Encoded: b64) else { Issue.record("not base64"); continue }
      #expect(bytes == pictures[i] && bytes.prefix(3) == Data([0xFF, 0xD8, 0xFF]) && bytes.count <= 1_048_576)
    }
  }

  @Test func `at most six pictures go, JPEG only`() throws {
    var book = StrengthBook()
    let idMade = book.describe("circuit", target: .health(workout), pictures: .replace, pictureFrom: "pdf", now: later)
    let id = try #require(idMade)
    let jpeg = try DescribePictures.jpeg(fixture("pic-known-1", "jpg"))
    let load: (String) -> [Data] = { _ in Array(repeating: jpeg, count: 8) + [Data("not a jpeg".utf8)] }
    let d = try json(try #require(book.pictureBodies(load: load).first?.body)).objectValue?["describe"]?.arrayValue?.first?.objectValue
    #expect(d?["pictures"]?.arrayValue?.count == 6)
    #expect(d?["text"] == .string("circuit"))
    _ = id
  }

  @Test func `the four re-posts: Try again sends no bytes, a sweep sends the phone's copy once, new pictures replace, none removes, and a withdrawal carries none`() throws {
    var book = StrengthBook()
    let idMade = book.describe("", target: .health(workout), pictures: .replace, pictureFrom: "camera", now: later)
    let id = try #require(idMade)
    book.sent([SentMark(kind: .pictures, id: id, updatedAt: book.description(id)!.updatedAt)])
    #expect(book.pending.isEmpty && book.pending.pictures.isEmpty)
    // The server answers that it found no workout; pictureCount comes with it.
    func feed(_ state: String, _ reason: String?, rev: Int) throws -> FeedBody {
      var d = try #require(try json(Wire.encoder().encode(book.description(id)!)).objectValue)
      d["state"] = .string(state); d["rev"] = .number(Double(rev)); d["pictureCount"] = .number(2)
      if let reason { d["reason"] = .string(reason) }
      let body = JSONValue.object(["ok": .bool(true), "schema": .number(1), "rev": .number(Double(rev)), "exercises": .array([]),
                                   "plans": .array([]), "sessions": .array([]), "descriptions": .array([.object(d)])])
      return try Wire.decoder().decode(FeedBody.self, from: JSONEncoder().encode(body))
    }
    book.take(try feed("failed", DescribePictures.noWorkoutReason, rev: 3))
    #expect(book.description(id)?.pictureCount == 2)
    #expect(book.description(id)?.phase == .failed(DescribePictures.noWorkoutReason))

    // 1. Try again: the plain body, no `pictures`, no `pictureCount`.
    book.retry(id, now: at(10))
    #expect(book.pictureBodies(load: { _ in [Data([0xFF, 0xD8, 0xFF])] }).isEmpty)
    var d = try json(try #require(book.uploadBodies(now: at(11)).first?.body)).objectValue?["describe"]?.arrayValue?.first?.objectValue
    #expect(d?["pictures"] == nil && d?["pictureCount"] == nil)
    book.sent([SentMark(kind: .describe, id: id, updatedAt: book.description(id)!.updatedAt)])

    // 2. The server swept them: the phone's own copy goes again, once.
    book.take(try feed("failed", DescribePictures.sweptReason, rev: 4))
    #expect(book.resendSwept(now: at(20), hasPictures: { _ in false }).isEmpty)
    #expect(book.resendSwept(now: at(21), hasPictures: { _ in true }) == [id])
    #expect(book.pending.pictures == [id])
    let mine = try DescribePictures.jpeg(fixture("pic-known-2", "jpg"))
    d = try json(try #require(book.pictureBodies(load: { _ in [mine] }).first?.body)).objectValue?["describe"]?.arrayValue?.first?.objectValue
    #expect(d?["pictures"]?.arrayValue?.count == 1)
    book.sent([SentMark(kind: .pictures, id: id, updatedAt: book.description(id)!.updatedAt)])
    // A second sweep answer to that same ask is shown, not sent again in a loop.
    book.take(try feed("failed", DescribePictures.sweptReason, rev: 5))
    #expect(book.resendSwept(now: at(30), hasPictures: { _ in true }).isEmpty)
    #expect(book.description(id)?.phase == .failed(DescribePictures.sweptReason))

    // 3. The user changed the pictures: they go with a later updatedAt.
    let before = book.description(id)!.updatedAt
    book.retry(id, pictures: .replace, pictureFrom: "photos", now: at(40))
    #expect(book.description(id)!.updatedAt > before && book.pending.pictures == [id])
    d = try json(try #require(book.pictureBodies(load: { _ in [mine, mine] }).first?.body)).objectValue?["describe"]?.arrayValue?.first?.objectValue
    #expect(d?["pictures"]?.arrayValue?.count == 2 && d?["pictureFrom"] == .string("photos"))
    book.sent([SentMark(kind: .pictures, id: id, updatedAt: book.description(id)!.updatedAt)])

    // 4. The user took them all away: `"pictures": []`.
    book.retry(id, text: "3 sets of 10 swings", pictures: .remove, now: at(50))
    d = try json(try #require(book.pictureBodies(load: { _ in [] }).first?.body)).objectValue?["describe"]?.arrayValue?.first?.objectValue
    #expect(d?["pictures"] == .array([]) && d?["text"] == .string("3 sets of 10 swings"))

    // Withdrawn: a plain tombstone in the normal body, no pictures, nothing left for the picture request.
    book.withdraw(id, now: at(60))
    #expect(book.pending.pictures.isEmpty && book.pictureBodies(load: { _ in [mine] }).isEmpty)
    d = try json(try #require(book.uploadBodies(now: at(61)).first?.body)).objectValue?["describe"]?.arrayValue?.first?.objectValue
    #expect(d?["deleted"] == .bool(true) && d?["pictures"] == nil)
  }

  @Test func `a failed picture upload keeps the pictures and does not hold up the rest of the sync`() async throws {
    var book = StrengthBook()
    book.store.server = NavFitServer.host
    var draft = PastDraft.empty(.picked(start: start.addingTimeInterval(-86_400), minutes: 30, name: nil), now: later)
    draft.add(book.newItem(for: "ex.plank", in: nil)!)
    let sid = try book.savePast(draft, target: .picked(start: start.addingTimeInterval(-86_400), minutes: 30, name: nil), now: later)
    let idMade = book.describe("", target: .health(workout), pictures: .replace, pictureFrom: "photos", now: at(1))
    let id = try #require(idMade)
    let jpeg = try DescribePictures.jpeg(fixture("pic-known-1", "jpg"))
    let calls = Calls()
    let ok = Data(#"{"ok":true,"schema":1,"rev":5,"accepted":{"exercises":0,"plans":0,"sessions":1,"describe":0},"kept":[]}"#.utf8)
    let feed = Data(#"{"ok":true,"schema":1,"rev":5,"exercises":[],"plans":[],"sessions":[]}"#.utf8)
    let ex = await StrengthSync.exchange(book: book, token: "t", now: at(2), pictures: PictureSource { _ in [jpeg] }) { r in
      await calls.add(r)
      guard r.httpMethod == "POST" else { return answer(200, feed) }
      let text = String(decoding: r.httpBody ?? Data(), as: UTF8.self)
      return text.contains("\"pictures\"") ? answer(500, Data(#"{"ok":false,"error":"busy"}"#.utf8)) : answer(200, ok)
    }
    let requests = await calls.requests
    #expect(requests.map(\.httpMethod) == ["POST", "POST", "GET"])
    #expect(String(decoding: requests[0].httpBody ?? Data(), as: UTF8.self).contains(sid))
    #expect(!String(decoding: requests[0].httpBody ?? Data(), as: UTF8.self).contains("\"describe\""))
    #expect(ex.pictureProblem != nil)
    #expect(ex.outcome == .done(sent: 1, received: 0))
    var after = book
    after.apply(ex)
    #expect(after.pending.sessions.isEmpty && after.cursor == 5)
    #expect(after.pending.pictures == [id] && after.pending.describe == [id])
  }

  @Test func `pictureCount from the feed is kept, and never posted back on a later plain upload`() throws {
    var book = StrengthBook()
    let idMade = book.describe("", target: .health(workout), pictures: .replace, pictureFrom: "photos", now: later)
    let id = try #require(idMade)
    book.sent([SentMark(kind: .pictures, id: id, updatedAt: book.description(id)!.updatedAt)])
    var d = try #require(try json(Wire.encoder().encode(book.description(id)!)).objectValue)
    d["state"] = .string("working"); d["rev"] = .number(3); d["pictureCount"] = .number(3)
    let body = JSONValue.object(["ok": .bool(true), "schema": .number(1), "rev": .number(3), "exercises": .array([]), "plans": .array([]),
                                 "sessions": .array([]), "descriptions": .array([.object(d)])])
    book.take(try Wire.decoder().decode(FeedBody.self, from: JSONEncoder().encode(body)))
    #expect(book.description(id)?.pictureCount == 3)
    // Through the store on disk and back.
    let again = try StrengthFile.decode(StrengthFile.encode(book)).book
    #expect(again.description(id)?.pictureCount == 3)
    var b2 = again
    b2.withdraw(id, now: at(5))
    let up = try json(try #require(b2.uploadBodies(now: at(6)).first?.body)).objectValue?["describe"]?.arrayValue?.first?.objectValue
    #expect(up?["pictureCount"] == nil && up?["pictures"] == nil)
  }
}

// MARK: - The phone's own copy

struct PictureStoreTests {
  private func store() -> PictureStore {
    PictureStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("pictures-\(UUID().uuidString)", isDirectory: true))
  }

  @Test func `kept across a kill and a relaunch, in order`() throws {
    let s = store()
    defer { try? FileManager.default.removeItem(at: s.folder) }
    let a = try DescribePictures.jpeg(fixture("pic-known-1", "jpg")), b = try DescribePictures.jpeg(fixture("pic-known-2", "jpg"))
    try s.save("d-1", [a, b])
    let relaunched = PictureStore(folder: s.folder)
    #expect(relaunched.load("d-1") == [a, b] && relaunched.count("d-1") == 2)
  }

  @Test func `deleted on Save and on Discard, kept while the description is open`() throws {
    let s = store()
    defer { try? FileManager.default.removeItem(at: s.folder) }
    var book = StrengthBook()
    let jpeg = try DescribePictures.jpeg(fixture("pic-known-1", "jpg"))
    let savedMade = book.describe("", target: .health(workout), pictures: .replace, pictureFrom: "photos", now: later)
    let saved = try #require(savedMade)
    let discardedMade = book.describe("", target: .picked(start: start.addingTimeInterval(-86_400), minutes: 40, name: nil),
                                      pictures: .replace, pictureFrom: "pdf", now: at(1))
    let discarded = try #require(discardedMade)
    let openMade = book.describe("", target: .picked(start: start.addingTimeInterval(-172_800), minutes: 40, name: nil),
                                 pictures: .replace, pictureFrom: "camera", now: at(2))
    let open = try #require(openMade)
    for id in [saved, discarded, open] { try s.save(id, [jpeg]) }
    #expect(s.sweep(keeping: Set(book.liveDescriptions.map(\.id))).isEmpty)

    // Save one (it withdraws its description), discard another.
    var draft = PastDraft.empty(.health(workout), now: at(3))
    draft.add(book.newItem(for: "ex.burpee", in: nil)!)
    _ = try book.savePast(draft, target: .health(workout), describedFrom: saved, now: at(4))
    book.withdraw(discarded, now: at(5))
    s.sweep(keeping: Set(book.liveDescriptions.map(\.id)))
    #expect(s.count(saved) == 0 && s.count(discarded) == 0 && s.count(open) == 1)
  }

  @Test func `the review strip: the user's own pictures, or a line for the other phone's`() {
    #expect(DescribePictures.strip(local: 2, pictureCount: 2) == .local(2))
    #expect(DescribePictures.strip(local: 0, pictureCount: 2) == .otherPhone(2))
    #expect(DescribePictures.strip(local: 0, pictureCount: 2).line == "2 pictures, added on the other phone")
    #expect(DescribePictures.strip(local: 0, pictureCount: nil) == .none)
  }
}

// MARK: - Opened from another app

struct SharedFileTests {
  @Test func `a file opened in NavFit leads to Log a past workout; other addresses are as before`() {
    let file = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/X/Documents/Inbox/plan.pdf")
    #expect(AppRoute.from(file) == .file(file))
    #expect(AppRoute.from(URL(string: "navfit://workouts")!) == .workouts)
    #expect(AppRoute.from(URL(string: "https://example.com/chat")!) == .outside(URL(string: "https://example.com/chat")!))
  }

  @Test func `a shared file is offered today's and yesterday's Health workouts that have no session`() throws {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Europe/Berlin")!
    let now = Wire.date("2026-11-30T18:00:00+01:00")!
    func w(_ id: String, _ text: String) -> WorkoutItem {
      let s = Wire.date(text)!
      return WorkoutItem(id: id, activity: 11, start: s, end: s.addingTimeInterval(3000), sourceName: "Workout App", bundle: "com.example.workouts",
                         device: "", energyKcal: nil, distanceMetres: nil, averageHeartRate: nil)
    }
    let today = w("today", "2026-11-30T07:00:00+01:00"), yesterday = w("yesterday", "2026-11-29T06:30:00+01:00")
    let older = w("older", "2026-11-28T23:00:00+01:00"), saved = w("saved", "2026-11-30T12:00:00+01:00")
    var book = StrengthBook()
    var draft = PastDraft.empty(.health(saved), now: now)
    draft.add(book.newItem(for: "ex.plank", in: nil)!)
    _ = try book.savePast(draft, target: .health(saved), now: now)
    let offered = PastTarget.recentForSharing([older, yesterday, today, saved], sessions: book.sessions, now: now, calendar: cal)
    #expect(offered.map(\.id) == ["today", "yesterday"])
  }
}
