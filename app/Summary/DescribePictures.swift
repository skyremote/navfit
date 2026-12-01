import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

// Plain Swift, no UI: pictures and PDFs for a described workout (addendum 2 of the workouts
// contract). Everything becomes JPEG before it leaves the
// phone: long edge at most 1,568 px, drawn again into a fresh bitmap (so location, camera data and any
// other metadata are gone, and HEIC or PNG becomes JPEG), quality lowered until under 900,000 bytes.
// A PDF becomes one picture per page, the first 6 pages.

nonisolated enum DescribePictures {
  /// At most this many pictures go with one description.
  static let maxCount = 6
  static let maxEdge = 1568
  static let byteLimit = 900_000
  /// The words sent when the user typed nothing (text stays required on the wire).
  static let noWords = "See the attached pictures."
  /// The server's reason when it no longer holds the pictures: the phone sends its own copy again.
  static let sweptReason = "The pictures are no longer kept; send them again."
  static let noWorkoutReason = "NavFit found no workout in the pictures."

  enum Problem: Error, Equatable {
    /// Not a picture or a PDF the phone can read.
    case unreadable
    /// A PDF with a password.
    case locked
    /// Could not be made small enough (it never happens with a real picture).
    case tooLarge

    var message: String {
      switch self {
      case .unreadable: "NavFit could not read that file. Try a picture or a PDF."
      case .locked: "That PDF has a password, so NavFit cannot read it. Take a screenshot of it instead."
      case .tooLarge: "That picture could not be made small enough to send."
      }
    }
  }

  // MARK: Shrinking

  /// Any picture the phone can read (JPEG, HEIC, PNG, a screenshot) as a JPEG for the wire.
  static func jpeg(_ data: Data, maxEdge: Int = maxEdge, limit: Int = byteLimit) throws(Problem) -> Data {
    guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          CGImageSourceGetCount(source) > 0 else { throw .unreadable }
    // The thumbnail call applies the orientation and scales in one go; it never makes a picture larger.
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxEdge,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw .unreadable }
    return try jpeg(image, maxEdge: maxEdge, limit: limit)
  }

  /// A drawn image as a JPEG for the wire: redrawn on white into a fresh sRGB bitmap (no metadata goes
  /// with it), then encoded with falling quality, and smaller again if even the lowest quality is too big.
  static func jpeg(_ image: CGImage, maxEdge: Int = maxEdge, limit: Int = byteLimit) throws(Problem) -> Data {
    var scale = min(1, Double(maxEdge) / Double(max(image.width, image.height)))
    for _ in 0..<6 {
      let w = max(1, Int((Double(image.width) * scale).rounded()))
      let h = max(1, Int((Double(image.height) * scale).rounded()))
      guard let drawn = redraw(image, width: w, height: h) else { throw .unreadable }
      for quality in [0.82, 0.72, 0.62, 0.52, 0.42, 0.32] {
        if let data = encode(drawn, quality: quality), data.count < limit { return data }
      }
      scale *= 0.75
    }
    throw .tooLarge
  }

  private static func redraw(_ image: CGImage, width: Int, height: Int) -> CGImage? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()
  }

  private static func encode(_ image: CGImage, quality: Double) -> Data? {
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    // Only the quality: no EXIF, no GPS, no TIFF block.
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
  }

  // MARK: PDF

  /// A PDF as pictures, one per page, the first `max` pages. `pages` is how many the PDF has.
  static func pdf(_ data: Data, max: Int = maxCount) throws(Problem) -> (pictures: [Data], pages: Int) {
    guard let doc = PDFDocument(data: data) else { throw .unreadable }
    if doc.isLocked || doc.isEncrypted && !doc.allowsCopying { throw .locked }
    guard doc.pageCount > 0 else { throw .unreadable }
    var out: [Data] = []
    for i in 0..<min(max, doc.pageCount) {
      guard let page = doc.page(at: i), let image = render(page) else { throw .unreadable }
      out.append(try jpeg(image))
    }
    return (out, doc.pageCount)
  }

  /// One page drawn on white, its long edge 1,568 px.
  private static func render(_ page: PDFPage) -> CGImage? {
    let box = page.bounds(for: .mediaBox)
    let turned = page.rotation % 180 != 0
    let size = turned ? CGSize(width: box.height, height: box.width) : box.size
    guard size.width > 0, size.height > 0 else { return nil }
    let scale = Double(maxEdge) / Double(max(size.width, size.height))
    let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.scaleBy(x: scale, y: scale)
    page.draw(with: .mediaBox, to: ctx)
    return ctx.makeImage()
  }

  /// What the review shows above the answer: the user's own pictures, or a line when they were added on the
  /// other phone (which keeps the only copy), or nothing.
  enum Strip: Equatable, Sendable {
    case none
    case local(Int)
    case otherPhone(Int)

    var line: String? {
      switch self {
      case .none: nil
      case .local(let n): n == 1 ? "Your picture" : "Your \(n) pictures"
      case .otherPhone(let n): n == 1 ? "1 picture, added on the other phone" : "\(n) pictures, added on the other phone"
      }
    }
  }

  static func strip(local: Int, pictureCount: Int?) -> Strip {
    if local > 0 { return .local(local) }
    if let n = pictureCount, n > 0 { return .otherPhone(n) }
    return .none
  }

  /// Whether the bytes are a PDF (by their first bytes, whatever the file is called).
  static func isPDF(_ data: Data) -> Bool { data.prefix(5) == Data("%PDF-".utf8) }

  /// Whether the bytes are a JPEG as the wire wants it (FF D8 FF).
  static func isJPEG(_ data: Data) -> Bool { data.prefix(3) == Data([0xFF, 0xD8, 0xFF]) }
}

// MARK: - The phone's own copy

/// The pictures of each description, kept in the app's own storage (never the photo library) until the
/// description is saved or discarded. One folder per description id, the pictures in order.
nonisolated struct PictureStore: Sendable {
  let folder: URL

  private func dir(_ id: String) -> URL { folder.appendingPathComponent(Self.safe(id), isDirectory: true) }

  /// An id as a folder name: letters, digits and dashes only.
  static func safe(_ id: String) -> String { String(id.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(80)) }

  /// Replaces the pictures of a description.
  func save(_ id: String, _ pictures: [Data]) throws {
    let d = dir(id)
    try? FileManager.default.removeItem(at: d)
    guard !pictures.isEmpty else { return }
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    for (i, data) in pictures.enumerated() { try data.write(to: d.appendingPathComponent("\(i + 1).jpg"), options: [.atomic, .completeFileProtection]) }
  }

  /// The pictures of a description, in order (none when there are none).
  func load(_ id: String) -> [Data] {
    let d = dir(id)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return [] }
    return names.compactMap { name -> (Int, String)? in Int(name.replacingOccurrences(of: ".jpg", with: "")).map { ($0, name) } }
      .sorted { $0.0 < $1.0 }
      .compactMap { try? Data(contentsOf: d.appendingPathComponent($0.1)) }
  }

  func count(_ id: String) -> Int {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir(id).path)) ?? []).filter { $0.hasSuffix(".jpg") }.count
  }

  func delete(_ id: String) { try? FileManager.default.removeItem(at: dir(id)) }

  /// Deletes the pictures of every description not in `keeping` (saved, discarded or withdrawn elsewhere).
  @discardableResult
  func sweep(keeping: Set<String>) -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    let live = Set(keeping.map(Self.safe))
    var gone: [String] = []
    for name in names where !live.contains(name) {
      try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
      gone.append(name)
    }
    return gone
  }
}
