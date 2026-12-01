import SwiftUI

/// NavFit's tones on the wrist: the same families as the iPhone (green, gold, blue, violet), on black.
/// Each state of the set loop has its own screen tone so a glance tells where you are.
enum Tone {
  static let green = Color(red: 0.21, green: 0.64, blue: 0.49)
  static let gold = Color(red: 0.82, green: 0.54, blue: 0.31)
  static let blue = Color(red: 0.28, green: 0.46, blue: 0.93)
  static let violet = Color(red: 0.57, green: 0.46, blue: 0.84)
  static let over = Color(red: 0.86, green: 0.33, blue: 0.20)
  static let quiet = Color.white.opacity(0.62)
  static let well = Color.white.opacity(0.12)

  /// The screen behind each state.
  static func background(_ state: SetLoop.State) -> LinearGradient {
    let top: Color
    let bottom: Color
    switch state {
    case .running:
      top = Color(red: 0.42, green: 0.25, blue: 0.10); bottom = Color(red: 0.16, green: 0.09, blue: 0.04)
    case .resting:
      top = Color(red: 0.10, green: 0.17, blue: 0.40); bottom = Color(red: 0.03, green: 0.05, blue: 0.14)
    case .overrun:
      top = Color(red: 0.45, green: 0.14, blue: 0.08); bottom = Color(red: 0.16, green: 0.05, blue: 0.03)
    case .saving, .ended, .complete:
      top = .black; bottom = .black
    case .ready, .empty:
      top = Color(red: 0.06, green: 0.18, blue: 0.14); bottom = Color(red: 0.02, green: 0.06, blue: 0.05)
    }
    return LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom)
  }

  /// The colour of the timer in the corner.
  static func accent(_ state: SetLoop.State) -> Color {
    switch state {
    case .running: gold
    case .resting: Color(red: 0.55, green: 0.68, blue: 1)
    case .overrun: Color(red: 1, green: 0.55, blue: 0.42)
    default: green
    }
  }

  /// Heart rate zones, 1 to 5.
  static func zone(_ zone: Int) -> Color {
    switch zone {
    case 1: Color(red: 0.55, green: 0.60, blue: 0.68)
    case 2: blue
    case 3: green
    case 4: gold
    default: over
    }
  }
}

/// One NavFit icon, tinted (the same catalogue as the iPhone app).
struct Glyph: View {
  let name: String
  var size: CGFloat = 16
  var colour: Color = .white

  var body: some View {
    Image("glyph-\(name)").renderingMode(.template).resizable().scaledToFit()
      .frame(width: size, height: size).foregroundStyle(colour).accessibilityHidden(true)
  }
}

/// The live heart rate with its icon, "– bpm" until the first reading.
struct HeartLine: View {
  let bpm: Double?
  var size: CGFloat = 17

  var body: some View {
    HStack(spacing: 4) {
      Glyph(name: "heart", size: size * 0.9, colour: Tone.over)
      Text(bpm.map { "\(Int($0.rounded()))" } ?? "–").font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
      Text("bpm").font(.system(size: size * 0.62, weight: .medium)).foregroundStyle(Tone.quiet)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(bpm.map { "Heart rate \(Int($0.rounded())) beats a minute" } ?? "Heart rate not read yet")
  }
}
