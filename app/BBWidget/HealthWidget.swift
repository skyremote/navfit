import SwiftUI
import WidgetKit

/// NavFit on the home screen: the day's three scores as rings, and the readings behind them.
struct HealthWidget: Widget {
  static let kind = "navfit.health"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: Self.kind, provider: HealthProvider()) { entry in
      HealthWidgetView(entry: entry)
    }
    .configurationDisplayName("NavFit")
    .description("Your recovery, sleep and strain for today, with steps and the other readings.")
    .supportedFamilies(Self.families)
  }

  static var families: [WidgetFamily] {
    var list: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
    // The tall size on iPhone Duo. The SDK has it from iOS 27; older systems never see it.
    if #available(iOS 27.0, *) { list.append(.systemExtraLargePortrait) }
    return list
  }
}

struct HealthEntry: TimelineEntry {
  let date: Date
  /// The scores to draw: fresh, or the last good ones when the server could not be reached.
  let now: HealthNow?
  /// One short line when there is nothing to draw.
  let problem: String?

  static let sample = HealthEntry(date: Date(), now: .sample, problem: nil)
}

struct HealthProvider: TimelineProvider {
  /// About every 30 minutes: scores move slowly. The system may stretch this to save battery.
  static let refreshInterval: TimeInterval = 30 * 60

  func placeholder(in context: Context) -> HealthEntry { .sample }

  func getSnapshot(in context: Context, completion: @escaping @Sendable (HealthEntry) -> Void) {
    if context.isPreview {
      completion(.sample)
      return
    }
    if let cached = HealthCache(defaults: .standard).loadToday() {
      completion(HealthEntry(date: Date(), now: cached, problem: nil))
    } else {
      completion(.sample)
    }
  }

  func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<HealthEntry>) -> Void) {
    Task {
      let entry = await Self.load()
      completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(Self.refreshInterval))))
    }
  }

  /// One fetch. A good answer is kept so a later failure the same day can still show scores; an answer
  /// from an earlier day is never shown as today's.
  static func load() async -> HealthEntry {
    let cache = HealthCache(defaults: .standard)
    do {
      let (answer, data) = try await HealthFeed.fetch(token: TokenStore.read())
      cache.save(data)
      return HealthEntry(date: Date(), now: answer, problem: nil)
    } catch {
      if let cached = cache.loadToday() { return HealthEntry(date: Date(), now: cached, problem: nil) }
      // A cancelled fetch is not a problem to show.
      return HealthEntry(date: Date(), now: nil, problem: error == .cancelled ? nil : error.short)
    }
  }
}

/// The three score colours of NavFit: blue for sleep, violet for recovery, green for strain.
private struct Tones {
  let sleep: Color
  let recovery: Color
  let strain: Color
  let food: Color
  /// The second tone for food over its goal.
  let over: Color
  let primary: Color
  let secondary: Color

  init(_ mode: WidgetRenderingMode) {
    if mode == .fullColor {
      food = Color(red: 0.82, green: 0.54, blue: 0.31)
      over = Color(red: 0.93, green: 0.40, blue: 0.44)
      sleep = Color(red: 0.28, green: 0.46, blue: 0.93)
      recovery = Color(red: 0.57, green: 0.46, blue: 0.84)
      strain = Color(red: 0.21, green: 0.64, blue: 0.49)
      primary = .white
      secondary = .white.opacity(0.62)
    } else {
      food = .primary
      over = .primary
      sleep = .primary
      recovery = .primary
      strain = .primary
      primary = .primary
      secondary = .secondary
    }
  }

  static let background = LinearGradient(
    colors: [Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.11, green: 0.13, blue: 0.19)],
    startPoint: .top, endPoint: .bottom)
}

private func whole(_ value: Double?) -> String { RingData.number(value) }

/// Three rings, one inside the other: sleep outside, recovery in the middle, strain inside. Recovery is the number in the centre.
private struct Rings: View {
  let rings: HealthNow.Rings
  let tones: Tones
  var line: CGFloat = 9

  var body: some View {
    GeometryReader { box in
      let size = min(box.size.width, box.size.height)
      ZStack {
        ring(rings.sleep, tones.sleep, size)
        ring(rings.recovery, tones.recovery, size - 2 * (line + 3))
        ring(rings.strain, tones.strain, size - 4 * (line + 3))
        VStack(spacing: 0) {
          Text(whole(rings.recovery)).font(.system(size: size * 0.24, weight: .semibold, design: .rounded)).foregroundStyle(tones.primary)
          Text("Recovery").font(.system(size: max(8, size * 0.085))).foregroundStyle(tones.secondary)
        }
      }
      .frame(width: box.size.width, height: box.size.height)
    }
    .aspectRatio(1, contentMode: .fit)
  }

  private func ring(_ value: Double?, _ colour: Color, _ diameter: CGFloat) -> some View {
    ZStack {
      Circle().stroke(colour.opacity(0.22), lineWidth: line)
      Circle().trim(from: 0, to: min(1, max(0, (value ?? 0) / 100)))
        .stroke(colour, style: StrokeStyle(lineWidth: line, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .widgetAccentable()
    }
    .frame(width: max(0, diameter - line), height: max(0, diameter - line))
  }
}

private struct ScoreRow: View {
  let name: String
  let value: Double?
  let colour: Color
  let tones: Tones

  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(colour).frame(width: 7, height: 7)
      Text(name).font(.caption).foregroundStyle(tones.secondary)
      Spacer(minLength: 4)
      Text(whole(value)).font(.system(.callout, design: .rounded).weight(.semibold)).foregroundStyle(tones.primary)
    }
  }
}

/// Today's food against today's kcal goal, in one line: "Food 1,840 / 2,450", and "+500" in the second
/// tone when over. No goal: "No goal". Burned is not shown here.
private struct FoodRow: View {
  let food: FoodNow
  let tones: Tones

  private static func whole(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_GB"))) }

  var body: some View {
    let ring = food.ring
    HStack(spacing: 6) {
      Circle().fill(tones.food).frame(width: 7, height: 7)
      Text("Food").font(.caption).foregroundStyle(tones.secondary)
      Spacer(minLength: 4)
      if let goal = food.kcalGoal {
        Text(food.eaten.map(Self.whole) ?? "0").font(.system(.callout, design: .rounded).weight(.semibold)).foregroundStyle(tones.primary)
        Text("/ \(Self.whole(goal))").font(.caption2).foregroundStyle(tones.secondary)
        if ring.state == .over, let over = ring.over {
          // Said in words too, because the accented widget has one colour.
          Text("over \(Self.whole(over))").font(.caption2.weight(.semibold)).foregroundStyle(tones.over)
        }
      } else {
        Text("No goal").font(.caption2).foregroundStyle(tones.secondary)
      }
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
  }
}

private struct StatCell: View {
  let stat: HealthNow.Stat
  let tones: Tones
  /// The large sizes show each reading's NavFit icon beside it.
  var icon = false

  /// Each reading's icon and colour family, as in the app.
  private var glyph: (name: String, colour: Color)? {
    switch stat.key {
    case "steps": ("glyph-steps", tones.strain)
    case "sleep": ("glyph-sleep", tones.sleep)
    case "hrv": ("glyph-hrv", tones.recovery)
    case "restingHeartRate": ("glyph-resting-hr", tones.recovery)
    case "vo2Max": ("glyph-vo2max", tones.strain)
    case "weight": ("glyph-weight", tones.sleep)
    case "bodyFat": ("glyph-body-fat", tones.sleep)
    default: nil
    }
  }

  var body: some View {
    HStack(spacing: 7) {
      if icon, let glyph {
        Image(glyph.name).renderingMode(.template).resizable().scaledToFit()
          .frame(width: 15, height: 15).padding(5)
          .foregroundStyle(glyph.colour)
          .background(Circle().fill(glyph.colour.opacity(0.16)))
          .widgetAccentable()
      }
      VStack(alignment: .leading, spacing: 1) {
        Text(stat.title).font(.caption2).foregroundStyle(tones.secondary)
        Text(stat.text).font(.system(.footnote, design: .rounded).weight(.semibold)).foregroundStyle(tones.primary).lineLimit(1).minimumScaleFactor(0.7)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct HealthWidgetView: View {
  let entry: HealthEntry
  /// Set only by the app's simulator preview, which has no widget around it.
  var fixedFamily: WidgetFamily? = nil
  @Environment(\.widgetFamily) private var environmentFamily
  private var family: WidgetFamily { fixedFamily ?? environmentFamily }
  @Environment(\.widgetRenderingMode) private var mode

  var body: some View {
    content
      .widgetURL(URL(string: AppLink.healthTab)) // opens the app on the Health tab, on today
      .containerBackground(for: .widget) { background }
  }

  @ViewBuilder private var background: some View {
    switch family {
    case .accessoryCircular: AccessoryWidgetBackground()
    case .accessoryRectangular, .accessoryInline: Color.clear
    default: Tones.background
    }
  }

  @ViewBuilder private var content: some View {
    let tones = Tones(mode)
    if let now = entry.now {
      let rings = now.shownRings
      let stats = now.stats ?? []
      let waiting = now.waitingForRingData
      switch family {
      case .systemSmall:
        VStack(spacing: 6) {
          Rings(rings: rings, tones: tones)
          if waiting {
            waitingText(tones).font(.system(size: 9)).lineLimit(2).multilineTextAlignment(.center)
          } else {
            HStack(spacing: 10) {
              label("Sleep", rings.sleep, tones.sleep, tones)
              label("Strain", rings.strain, tones.strain, tones)
            }
          }
        }
      case .systemMedium:
        HStack(spacing: 14) {
          Rings(rings: rings, tones: tones, line: 10)
          VStack(alignment: .leading, spacing: 5) {
            // The day in words as one line: the title of the server's latest summary, when there is one.
            if waiting {
              waitingText(tones).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            } else if let words = now.summary?.last, now.recoveryNote == nil {
              Text(words.h).font(.caption2.weight(.semibold)).foregroundStyle(tones.primary).lineLimit(1).minimumScaleFactor(0.85)
            } else {
              Text(now.recoveryNote.map { "\(now.dayLabel ?? "Today") · Recovery \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? now.dayLabel ?? "Today")
                .font(.caption2).foregroundStyle(tones.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            ScoreRow(name: "Recovery", value: rings.recovery, colour: tones.recovery, tones: tones)
            ScoreRow(name: "Sleep", value: rings.sleep, colour: tones.sleep, tones: tones)
            ScoreRow(name: "Strain", value: rings.strain, colour: tones.strain, tones: tones)
            if let food = now.food {
              FoodRow(food: food, tones: tones)
            } else {
              HStack(spacing: 8) { ForEach(stats.prefix(2)) { StatCell(stat: $0, tones: tones) } }
            }
          }
        }
      case .accessoryCircular:
        Gauge(value: min(100, max(0, rings.recovery ?? 0)), in: 0...100) { Text("Rec") } currentValueLabel: { Text(whole(rings.recovery)) }
          .gaugeStyle(.accessoryCircular)
      case .accessoryRectangular:
        VStack(alignment: .leading, spacing: 1) {
          Text("Recovery \(whole(rings.recovery))").font(.headline).widgetAccentable()
          Text("Sleep \(whole(rings.sleep)) · Strain \(whole(rings.strain))").font(.caption)
          if waiting {
            Text(RingData.waitingLine).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
          } else if let steps = stats.first(where: { $0.key == "steps" }) { Text("Steps \(steps.text)").font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      case .accessoryInline:
        Text("Recovery \(whole(rings.recovery)) · Sleep \(whole(rings.sleep))")
      default: // systemLarge and the tall Duo size
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 16) {
            Rings(rings: rings, tones: tones, line: 12).frame(maxHeight: 150)
            VStack(alignment: .leading, spacing: 7) {
              Text("NavFit").font(.headline).foregroundStyle(tones.primary)
              if waiting {
                waitingText(tones).font(.caption)
              } else {
              Text(now.recoveryNote.map { "\(now.dayLabel ?? "Today") · Recovery \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? now.dayLabel ?? "Today")
                .font(.caption).foregroundStyle(tones.secondary)
              }
              ScoreRow(name: "Recovery", value: rings.recovery, colour: tones.recovery, tones: tones)
              ScoreRow(name: "Sleep", value: rings.sleep, colour: tones.sleep, tones: tones)
              ScoreRow(name: "Strain", value: rings.strain, colour: tones.strain, tones: tones)
              if let food = now.food { FoodRow(food: food, tones: tones) }
            }
          }
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
            ForEach(stats) { StatCell(stat: $0, tones: tones, icon: true) }
          }
          Spacer(minLength: 0)
        }
      }
    } else {
      VStack(alignment: .leading, spacing: 4) {
        Text("NavFit").font(.headline).foregroundStyle(tones.primary)
        Text(entry.problem ?? "No scores yet.").font(.caption).foregroundStyle(tones.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private func waitingText(_ tones: Tones) -> some View {
    Text(RingData.waitingLine).foregroundStyle(tones.secondary)
  }

  private func label(_ name: String, _ value: Double?, _ colour: Color, _ tones: Tones) -> some View {
    HStack(spacing: 4) {
      Circle().fill(colour).frame(width: 6, height: 6)
      Text("\(name) \(whole(value))").font(.caption2.weight(.medium)).foregroundStyle(tones.primary)
    }
  }
}
