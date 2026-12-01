import SwiftUI

/// NavFit's colours: the three score families of NavFit plus gold, on a near-black page.
enum Palette {
  static let blue = Color(red: 0.28, green: 0.46, blue: 0.93)
  static let violet = Color(red: 0.57, green: 0.46, blue: 0.84)
  static let green = Color(red: 0.21, green: 0.64, blue: 0.49)
  static let gold = Color(red: 0.82, green: 0.54, blue: 0.31)
  // The three macro tones, the same everywhere food is shown (and on the server's card), and the second tone
  // the Food ring takes for the part over the goal.
  static let protein = Color(red: 0.878, green: 0.451, blue: 0.353)
  static let carbs = Color(red: 0.910, green: 0.702, blue: 0.235)
  static let fat = Color(red: 0.357, green: 0.608, blue: 0.835)
  static let over = Color(red: 0.784, green: 0.255, blue: 0.294)
  static func macro(_ metric: FoodMetric) -> Color {
    switch metric {
    case .kcal: gold
    case .protein: protein
    case .carbs: carbs
    case .fat: fat
    }
  }
  // The page follows the phone's appearance: a pale grey page with white cards in light, the same
  // layout on near-black in dark. The ring colours above stay the same in both.
  static let page = adaptive(light: (0.955, 0.955, 0.970), dark: (0.055, 0.058, 0.072))
  static let card = adaptive(light: (1, 1, 1), dark: (0.118, 0.122, 0.145))
  static let well = adaptive(light: (0.925, 0.927, 0.945), dark: (0.082, 0.086, 0.106))
  /// Text and lines: near-black in light, white in dark.
  static let ink = adaptive(light: (0.075, 0.08, 0.10), dark: (1, 1, 1))
  static let quiet = adaptive(light: (0.075, 0.08, 0.10), dark: (1, 1, 1), lightAlpha: 0.55, darkAlpha: 0.58)
  /// The soft shadow under a light card; none in dark, where a faint edge does the work.
  static let shadow = adaptive(light: (0.12, 0.13, 0.2), dark: (0, 0, 0), lightAlpha: 0.07, darkAlpha: 0)
  /// The faint edge of a card in dark; none in light.
  static let edge = adaptive(light: (1, 1, 1), dark: (1, 1, 1), lightAlpha: 0, darkAlpha: 0.06)
  /// The deep navy of the Sleep page, in both appearances.
  static let night = Color(red: 0.045, green: 0.06, blue: 0.14)

  // Nonisolated: SwiftUI may resolve a colour while drawing off the main thread (an async frame), and a
  // main-actor closure there traps.
  nonisolated static func adaptive(light: (Double, Double, Double), dark: (Double, Double, Double), lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
    Color(uiColor: UIColor { traits in
      let (r, g, b) = traits.userInterfaceStyle == .dark ? dark : light
      return UIColor(red: r, green: g, blue: b, alpha: traits.userInterfaceStyle == .dark ? darkAlpha : lightAlpha)
    })
  }

  static func family(_ name: String) -> Color {
    switch name {
    case "blue": blue
    case "violet": violet
    case "gold": gold
    default: green
    }
  }

  /// Each measure's icon in the NavFit set.
  static func glyph(_ key: String) -> String {
    switch key {
    case "sleepLength", "sleep": "sleep"
    case "overnightHrv", "watchHrv": "hrv"
    case "lowestHeartRate", "watchRestingHeartRate": "resting-hr"
    case "stress": "stress"
    case "steps": "steps"
    case "workoutMinutes": "workout"
    case "ouraActivity": "oura-activity"
    case "vo2Max": "vo2max"
    case "heartRateRecovery": "hr-recovery"
    case "weight": "weight"
    case "bodyFat": "body-fat"
    case "leanMass": "lean-mass"
    case "strain": "strain"
    case "recovery": "recovery"
    default: key
    }
  }
}

/// One NavFit icon, tinted.
struct Glyph: View {
  let name: String
  var size: CGFloat = 18
  var colour: Color = Palette.ink

  var body: some View {
    Image("glyph-\(name)").renderingMode(.template).resizable().scaledToFit()
      .frame(width: size, height: size).foregroundStyle(colour).accessibilityHidden(true)
  }
}

/// A card: white with a soft shadow in light, a raised panel with a faint edge in dark, 20 pt corners.
struct CardBox<Content: View>: View {
  var padding: CGFloat = 16
  @ViewBuilder var content: Content

  var body: some View {
    content
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .cardSurface()
  }
}

extension View {
  /// The card look on any shape of content: fill, soft shadow (light) or faint edge (dark), 20 pt corners.
  func cardSurface(radius: CGFloat = 20) -> some View {
    background(
      RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.card)
        .shadow(color: Palette.shadow, radius: 12, x: 0, y: 4)
    )
    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.edge))
  }
}

/// A score as a thick ring with a soft gradient along the stroke and the number in the middle. The
/// ring draws itself in from empty when it appears (about 0.8 s) and moves to a new value in place;
/// the number swaps in place and never counts up. With Reduce Motion it is drawn at once.
struct ScoreRing: View {
  let value: Double?
  let colour: Color
  var line: CGFloat = 13
  var numberSize: CGFloat = 30
  /// A word under the number inside the ring.
  var caption: String? = nil
  /// False for a score that is not a percentage (Last night, where 50 is a usual night).
  var percent = true
  /// Draws the ring empty, with no number (today's recovery before the morning's rating).
  var blank = false
  /// A grey placeholder while a new day's numbers settle.
  var placeholder = false
  /// How full the ring is drawn, 0 to 100, when that differs from the number shown (the Food ring is full
  /// within 5 per cent of its goal, and over it, while the number says the true share).
  var fill: Double? = nil
  /// Over a goal: the part above it (0 to 1 of the goal) drawn again on top in the second tone.
  var overArc: Double? = nil
  var overColour: Color = Palette.over
  @State private var drawn = 0.0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let share = placeholder ? 0 : min(1, max(0, (fill ?? value ?? 0) / 100))
    ZStack {
      Circle().fill(Palette.well)
      Circle().stroke(placeholder ? Palette.quiet.opacity(0.18) : colour.opacity(0.16), lineWidth: line).padding(line / 2 + 3)
      Circle().trim(from: 0, to: drawn)
        .stroke(AngularGradient(colors: [colour.opacity(0.45), colour], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * max(drawn, 0.01))),
                style: StrokeStyle(lineWidth: line, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .padding(line / 2 + 3)
        .opacity(drawn > 0.001 ? 1 : 0)
      if let overArc, !placeholder {
        Circle().trim(from: 0, to: min(1, max(0.04, overArc)) * min(1, drawn))
          .stroke(overColour, style: StrokeStyle(lineWidth: line, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .padding(line / 2 + 3)
      }
      if !blank {
      VStack(spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
          Text(placeholder ? "–" : value.map { String(Int($0.rounded())) } ?? "–").font(.system(size: numberSize, weight: .semibold, design: .rounded))
            .contentTransition(.identity)
          if value != nil, percent, !placeholder { Text("%").font(.system(size: numberSize * 0.45, weight: .semibold, design: .rounded)).foregroundStyle(Palette.quiet) }
        }
        .foregroundStyle(placeholder ? Palette.quiet : Palette.ink).monospacedDigit()
        if let caption { Text(caption).font(.system(size: numberSize * 0.36, weight: .medium)).foregroundStyle(Palette.quiet) }
      }
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .onAppear { draw(to: share, from: 0) }
    .onChange(of: share) { _, next in draw(to: next, from: drawn) }
  }

  private func draw(to share: Double, from start: Double) {
    if reduceMotion { drawn = share; return }
    drawn = start
    withAnimation(.easeOut(duration: RingMotion.drawSeconds)) { drawn = share }
  }
}

/// How the rings move: drawn in over 0.8 s, after a short settle on a day change.
nonisolated enum RingMotion {
  static let drawSeconds = 0.8
  static let settleMilliseconds = 280
}

/// A soft wash of colour behind large rings: our three score colours, blurred, never a hard shape.
struct RingGlow: View {
  var colours: [Color] = [Palette.green, Palette.violet, Palette.blue, Palette.gold]
  var strength = 0.22

  var body: some View {
    GeometryReader { box in
      HStack(spacing: 0) {
        ForEach(colours.indices, id: \.self) { i in
          Circle().fill(colours[i].opacity(strength)).frame(width: box.size.width / CGFloat(colours.count) * 1.1)
        }
      }
      .frame(width: box.size.width, height: box.size.height)
      .blur(radius: 34)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// The same wash behind one large ring on a detail page.
struct SoloGlow: View {
  let colour: Color

  var body: some View {
    Circle()
      .fill(RadialGradient(colors: [colour.opacity(0.42), colour.opacity(0.12), .clear], center: .center, startRadius: 10, endRadius: 190))
      .frame(width: 380, height: 380)
      .blur(radius: 18)
      .fixedSize()
      .frame(width: 0, height: 0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// A small ring for the day strip.
struct MiniRing: View {
  let value: Double?
  let colour: Color
  var size: CGFloat = 20
  var line: CGFloat = 3

  var body: some View {
    ZStack {
      Circle().stroke(colour.opacity(0.2), lineWidth: line)
      Circle().trim(from: 0, to: min(1, max(0, (value ?? 0) / 100)))
        .stroke(colour, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
    }
    .frame(width: size, height: size)
  }
}

/// A slim upright gauge: the 30-day low at the bottom, the high at the top, and a marker for the day.
struct UprightGauge: View {
  let position: Double?
  let colour: Color

  var body: some View {
    GeometryReader { box in
      let h = box.size.height
      ZStack(alignment: .bottom) {
        Capsule().fill(Palette.well)
        Capsule().fill(LinearGradient(colors: [colour.opacity(0.25), colour.opacity(0.75)], startPoint: .bottom, endPoint: .top))
          .padding(2)
        if let position {
          Circle().fill(Palette.card).overlay(Circle().strokeBorder(colour, lineWidth: 2.5))
            .frame(width: 13, height: 13)
            .offset(y: -(h - 13) * position)
        }
      }
      .frame(width: 11)
      .frame(maxWidth: .infinity)
    }
    .frame(width: 16)
    .accessibilityHidden(true)
  }
}

/// A stacked bar of the night: deep, REM, core and awake.
struct StagesBar: View {
  let shares: [Double]
  private let colours = [Palette.blue, Palette.violet, Palette.blue.opacity(0.45), Palette.ink.opacity(0.35)]

  var body: some View {
    GeometryReader { box in
      HStack(spacing: 2) {
        ForEach(shares.indices, id: \.self) { i in
          RoundedRectangle(cornerRadius: 3).fill(colours[i % colours.count]).frame(width: max(2, (box.size.width - 6) * shares[i]))
        }
      }
    }
    .frame(height: 8)
  }
}

/// One measure tile: icon and short name, the value large with its unit small, one quiet line, and the gauge.
struct MeasureTile: View {
  let glyph: String
  let colour: Color
  let title: String
  let value: String
  let unit: String?
  let line: String
  /// "low", "high", "below", "above", "usual" or nil: the small mark before the line.
  let standing: String?
  let gauge: Double?
  var stages: [Double]? = nil
  var selected = false

  private var mark: String? {
    switch standing {
    case "low", "below": "arrow.down"
    case "high", "above": "arrow.up"
    case "usual": "circle.fill"
    default: nil
    }
  }

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 6) {
          Glyph(name: glyph, size: 16, colour: colour)
          Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.quiet).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
        }
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink)
            .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
          if let unit { Text(unit).font(.footnote.weight(.medium)).foregroundStyle(Palette.quiet).lineLimit(1).fixedSize() }
        }
        if let stages { StagesBar(shares: stages) }
        HStack(spacing: 5) {
          if let mark {
            Image(systemName: mark).font(.system(size: mark == "circle.fill" ? 6 : 10, weight: .bold)).foregroundStyle(colour)
          }
          Text(line).font(.footnote.weight(standing == nil ? .regular : .medium)).foregroundStyle(standing == nil ? Palette.quiet : colour)
            .lineLimit(1).minimumScaleFactor(0.8)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if stages == nil, gauge != nil { UprightGauge(position: gauge, colour: colour).frame(height: 74) }
    }
    .padding(14)
    .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.card))
    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(selected ? colour.opacity(0.8) : Palette.ink.opacity(0.05), lineWidth: selected ? 1.5 : 1))
    .accessibilityElement(children: .combine)
  }

  /// Splits "7.1 ml/kg/min" into "7.1" and "ml/kg/min" when the unit is the measure's.
  static func split(_ text: String, unit: String?) -> (String, String?) {
    guard let unit, text.hasSuffix(" " + unit) else { return (text, nil) }
    return (String(text.dropLast(unit.count + 1)), unit)
  }
}

/// A section heading on the page.
struct SectionTitle: View {
  let text: String
  var note: String? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(text).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
      if let note { Text(note).font(.footnote).foregroundStyle(Palette.quiet) }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.top, 10)
  }
}
