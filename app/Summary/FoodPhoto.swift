import UIKit

/// Makes a meal photo small enough to send: at most 1,600 pixels on its long side, and a JPEG under 1.5 MB.
nonisolated enum FoodPhoto {
  static let limit = 1_500_000

  static func jpeg(_ image: UIImage, longSide: CGFloat = 1600, limit: Int = FoodPhoto.limit) -> Data? {
    var side = longSide
    while side >= 400 {
      let scaled = resized(image, longSide: side)
      for quality in stride(from: 0.8, through: 0.35, by: -0.15) {
        if let data = scaled.jpegData(compressionQuality: quality), data.count <= limit { return data }
      }
      side *= 0.75
    }
    return nil
  }

  static func resized(_ image: UIImage, longSide: CGFloat) -> UIImage {
    let size = image.size
    let long = max(size.width, size.height)
    guard long > longSide, long > 0 else { return image }
    let scale = longSide / long
    let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
  }
}
