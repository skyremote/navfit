import Charts
import SwiftUI

/// Where a push from the Health tab leads. Each page opens on the day it is given and keeps its own day after.
enum HealthRoute: Hashable {
  case sleep(String)
  case recovery(String)
  case strain(String)
  case reading(String, String)

  /// The trend on the Health tab follows the page that was last opened.
  var metric: String {
    switch self {
    case .sleep: "sleep"
    case .recovery: "recovery"
    case .strain: "strain"
    case .reading(let key, _): key
    }
  }
}

/// The page every detail route draws.
struct HealthRouteView: View {
  let route: HealthRoute

  var body: some View {
    switch route {
    case .sleep(let day): SleepPage(day: day)
    case .recovery(let day): RecoveryPage(day: day)
    case .strain(let day): StrainPage(day: day)
    case .reading(let key, let day): ReadingPage(key: key, day: day)
    }
  }
}

/// A detail page's frame: the dark page, the day switcher at the top, the title in the bar.
struct DetailScroll<Content: View>: View {
  let title: String
  @Binding var day: String
  /// The ring's colour for the soft header drawn behind the top of the page; nil for no header.
  var tint: Color? = nil
  /// The Sleep page: deep navy in both appearances.
  var night = false
  @ViewBuilder var content: Content
  var feed = HealthFeedModel.shared
  /// True while a thumb runs along a chart on the page: the page holds still.
  @State private var scrubbing = false

  var body: some View {
    let first = feed.answer?.days?.first?.d ?? day
    let last = feed.answer?.today ?? feed.answer?.days?.last?.d ?? day
    let page = ScrollViewReader { scroller in
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          DaySwitcher(day: $day, first: first, last: last)
          content
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 32)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
          if let tint { HeaderArt(colour: tint, night: night).frame(height: 420).padding(.top, -160).allowsHitTesting(false) }
        }
      }
      .scrollDisabled(scrubbing)
      .environment(\.chartScrubbing, $scrubbing)
      #if targetEnvironment(simulator)
      // Screenshots: `-NavFitPageScroll trends` opens the page scrolled to that part.
      .task {
        guard let anchor = UserDefaults.standard.string(forKey: "NavFitPageScroll") else { return }
        try? await Task.sleep(for: .milliseconds(1200))
        scroller.scrollTo(anchor, anchor: .top)
      }
      #endif
    }
    .background((night ? Palette.night : Palette.page).ignoresSafeArea())
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackground(tint == nil ? Visibility.visible : .hidden, for: .navigationBar)
    .toolbarBackground(night ? Palette.night : Palette.page, for: .navigationBar)
    if night {
      page.environment(\.colorScheme, .dark).toolbarColorScheme(.dark, for: .navigationBar)
    } else {
      page
    }
  }
}

/// The soft header at the top of a detail page, drawn in code in the ring's colour: a wash that fades
/// into the page, two gentle rolling shapes and a few blurred lights. The Sleep page gets a night sky.
struct HeaderArt: View {
  let colour: Color
  var night = false

  var body: some View {
    GeometryReader { box in
      let w = box.size.width
      let h = box.size.height
      ZStack {
        LinearGradient(colors: night ? [Palette.night, Color(red: 0.12, green: 0.14, blue: 0.32), Palette.night]
                                     : [colour.opacity(0.30), colour.opacity(0.14), Palette.page],
                       startPoint: .top, endPoint: .bottom)
        Circle().fill(colour.opacity(night ? 0.30 : 0.28)).frame(width: w * 0.7).blur(radius: 50).position(x: w * 0.82, y: h * 0.30)
        Circle().fill(colour.opacity(night ? 0.18 : 0.20)).frame(width: w * 0.55).blur(radius: 45).position(x: w * 0.12, y: h * 0.52)
        Rolling(height: 0.70, swell: 0.05, phase: 0.2).fill(colour.opacity(night ? 0.16 : 0.12))
        Rolling(height: 0.80, swell: 0.035, phase: 1.4).fill(colour.opacity(night ? 0.12 : 0.10))
        if night {
          ForEach(0..<18, id: \.self) { i in
            Circle().fill(.white.opacity(0.35 + Double(i % 3) * 0.15)).frame(width: i % 4 == 0 ? 2.6 : 1.6)
              .position(x: w * CGFloat((i * 37 % 97)) / 97, y: h * (0.32 + CGFloat((i * 53 % 41)) / 41 * 0.34))
          }
        }
        LinearGradient(colors: [.clear, night ? Palette.night : Palette.page], startPoint: .init(x: 0.5, y: 0.6), endPoint: .bottom)
      }
    }
    .accessibilityHidden(true)
  }
}

/// A gentle rolling line across the header, filled below.
private nonisolated struct Rolling: Shape {
  let height: CGFloat
  let swell: CGFloat
  let phase: CGFloat

  func path(in rect: CGRect) -> Path {
    var path = Path()
    let base = rect.height * height
    path.move(to: CGPoint(x: 0, y: rect.maxY))
    path.addLine(to: CGPoint(x: 0, y: base))
    for step in 0...40 {
      let x = rect.width * CGFloat(step) / 40
      let y = base + sin(CGFloat(step) / 40 * .pi * 2 + phase) * rect.height * swell
      path.addLine(to: CGPoint(x: x, y: y))
    }
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.closeSubpath()
    return path
  }
}

/// The big ring of a detail page, on a raised disc.
struct RingDisc<Ring: View>: View {
  @ViewBuilder var ring: Ring

  var body: some View {
    ring
      .padding(12)
      .background(Circle().fill(Palette.card).shadow(color: Palette.shadow.opacity(2), radius: 18, y: 6))
      .overlay(Circle().strokeBorder(Palette.edge))
  }
}

/// The previous and next day, either side of the day's name.
struct DaySwitcher: View {
  @Binding var day: String
  let first: String
  let last: String

  var body: some View {
    let back = DayStep.move(day, by: -1, first: first, last: last)
    let on = DayStep.move(day, by: 1, first: first, last: last)
    HStack(spacing: 8) {
      step("chevron.left", to: back, label: "Previous day")
      Spacer(minLength: 4)
      VStack(spacing: 1) {
        Text(day == last ? "Today" : HealthDraw.weekday(day)).font(.caption).foregroundStyle(Palette.quiet)
        Text(HealthDraw.longLabel(day)).font(.headline).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
      }
      .accessibilityElement(children: .combine)
      Spacer(minLength: 4)
      step("chevron.right", to: on, label: "Next day")
    }
    .padding(.top, 4)
  }

  private func step(_ icon: String, to target: String?, label: String) -> some View {
    Button { if let target { withAnimation(.snappy) { day = target } } } label: {
      Image(systemName: icon).font(.subheadline.weight(.semibold)).frame(width: 40, height: 40)
        .background(Circle().fill(Palette.card)).foregroundStyle(target == nil ? Palette.quiet.opacity(0.4) : Palette.ink)
    }
    .buttonStyle(.plain)
    .disabled(target == nil)
    .accessibilityLabel(label)
  }
}

/// The standing words with their small mark, in the reading's colour. Nothing when there is too little to say.
struct StandingLabel: View {
  let standing: String?
  let colour: Color
  var font: Font = .subheadline.weight(.medium)

  var body: some View {
    if let text = HealthDraw.standingText(standing) {
      HStack(spacing: 5) {
        Image(systemName: Self.mark(standing)).font(.system(size: standing == "usual" ? 6 : 10, weight: .bold))
        Text(text).font(font)
      }
      .foregroundStyle(colour)
    }
  }

  static func mark(_ standing: String?) -> String {
    switch standing {
    case "low", "below": "arrow.down"
    case "high", "above": "arrow.up"
    default: "circle.fill"
    }
  }
}

/// A 30-day sparkline over the shaded band of the usual range, with a ringed marker on the chosen day.
struct Sparkline: View {
  let layout: SparkLayout
  let colour: Color

  var body: some View {
    Canvas { context, size in
      func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: 6 + x * (size.width - 12), y: 6 + (1 - y) * (size.height - 12)) }
      for run in layout.band {
        var shape = Path()
        guard let first = run.first else { continue }
        shape.move(to: at(first.x, first.high))
        for point in run.dropFirst() { shape.addLine(to: at(point.x, point.high)) }
        for point in run.reversed() { shape.addLine(to: at(point.x, point.low)) }
        shape.closeSubpath()
        context.fill(shape, with: .color(colour.opacity(0.34)))
      }
      for run in layout.runs {
        var line = Path()
        guard let first = run.first else { continue }
        line.move(to: at(first.x, first.y))
        for point in run.dropFirst() { line.addLine(to: at(point.x, point.y)) }
        // A soft fill under the line, fading to nothing at the bottom.
        if run.count > 1, let last = run.last {
          var fill = line
          fill.addLine(to: CGPoint(x: at(last.x, 0).x, y: size.height))
          fill.addLine(to: CGPoint(x: at(first.x, 0).x, y: size.height))
          fill.closeSubpath()
          context.fill(fill, with: .linearGradient(Gradient(colors: [colour.opacity(0.32), colour.opacity(0)]),
                                                   startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
        }
        if run.count == 1 {
          context.fill(Path(ellipseIn: CGRect(origin: at(first.x, first.y), size: .zero).insetBy(dx: -1.6, dy: -1.6)), with: .color(colour))
        } else {
          context.stroke(line, with: .color(colour), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
      }
      if let marker = layout.marker {
        let spot = CGRect(origin: at(marker.x, marker.y), size: .zero)
        context.fill(Path(ellipseIn: spot.insetBy(dx: -9, dy: -9)), with: .color(colour.opacity(0.25)))
        context.fill(Path(ellipseIn: spot.insetBy(dx: -5, dy: -5)), with: .color(Palette.card))
        context.stroke(Path(ellipseIn: spot.insetBy(dx: -5, dy: -5)), with: .color(colour), lineWidth: 2)
      }
    }
    .accessibilityHidden(true)
  }
}

/// One trend card: icon and name, the night's value large, its standing, and the sparkline on the right.
struct TrendCard: View {
  let series: Series
  let day: String
  /// A name for this card when the page calls the reading something else.
  var title: String? = nil

  var body: some View {
    let colour = Palette.family(series.colour)
    let value = series.values[day]
    let (figure, unit) = value.map { series.parts($0) } ?? ("–", nil)
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) {
          Glyph(name: series.glyph, size: 16, colour: colour)
          Text(title ?? series.title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.quiet).lineLimit(1).minimumScaleFactor(0.85)
        }
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          Text(figure).font(.system(size: 28, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.7)
          if let unit { Text(unit).font(.footnote.weight(.medium)).foregroundStyle(Palette.quiet) }
        }
        if value == nil {
          Text("No reading this night").font(.footnote).foregroundStyle(Palette.quiet)
        } else if let standing = series.standing(on: day) {
          StandingLabel(standing: standing, colour: colour, font: .footnote.weight(.medium))
        } else {
          Text(series.source).font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Sparkline(layout: SparkLayout.make(series.values, endingOn: day, joins: series.joins), colour: colour)
        .frame(width: 140, height: 64)
      Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.quiet)
    }
    .padding(14)
    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.card))
    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.ink.opacity(0.05)))
    .accessibilityElement(children: .combine)
  }
}

/// A small figure tile: icon and name, the value large, and a line under it.
struct StatTile: View {
  let glyph: String
  let title: String
  let value: String
  var unit: String? = nil
  let colour: Color
  var standing: String? = nil
  var line: String? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Glyph(name: glyph, size: 16, colour: colour)
        Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.quiet).lineLimit(1).minimumScaleFactor(0.85)
      }
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(value).font(.system(size: 28, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink).monospacedDigit()
          .lineLimit(1).minimumScaleFactor(0.6)
        if let unit { Text(unit).font(.footnote.weight(.medium)).foregroundStyle(Palette.quiet) }
      }
      if HealthDraw.standingText(standing) != nil {
        StandingLabel(standing: standing, colour: colour, font: .footnote.weight(.medium))
      } else if let line {
        Text(line).font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1).minimumScaleFactor(0.8)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.card))
    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.ink.opacity(0.05)))
    .accessibilityElement(children: .combine)
  }
}

/// A labelled bar from 0 to 100, for a part score.
struct PartBar: View {
  let title: String
  let value: Double?
  let colour: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(title).font(.subheadline).foregroundStyle(Palette.ink)
        Spacer()
        Text(value.map { String(Int($0.rounded())) } ?? "–").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
      }
      GeometryReader { box in
        ZStack(alignment: .leading) {
          Capsule().fill(Palette.well)
          Capsule().fill(LinearGradient(colors: [colour.opacity(0.55), colour], startPoint: .leading, endPoint: .trailing))
            .frame(width: max(6, box.size.width * min(1, max(0, (value ?? 0) / 100))))
            .opacity(value == nil ? 0 : 1)
        }
      }
      .frame(height: 7)
    }
    .accessibilityElement(children: .combine)
  }
}

/// A 24-hour dial with midnight at the top and the slept arc from falling asleep to waking.
struct BedtimeClock: View {
  /// Minutes from midnight (below zero the evening before).
  let start: Double
  let end: Double
  let colour: Color

  var body: some View {
    GeometryReader { box in
      let side = min(box.size.width, box.size.height)
      let line = side * 0.11
      let radius = side / 2 - line / 2 - 4
      let centre = CGPoint(x: box.size.width / 2, y: box.size.height / 2)
      let arc = ClockArc.of(start: start, end: end)
      ZStack {
        Circle().fill(Palette.well).frame(width: side, height: side)
        Circle().stroke(colour.opacity(0.14), lineWidth: line).frame(width: radius * 2, height: radius * 2)
        if let arc {
          Circle().trim(from: 0, to: arc.to - arc.from)
            .stroke(AngularGradient(colors: [colour.opacity(0.55), colour], center: .center, startAngle: .degrees(0), endAngle: .degrees(360 * (arc.to - arc.from))),
                    style: StrokeStyle(lineWidth: line, lineCap: .round))
            .frame(width: radius * 2, height: radius * 2)
            .rotationEffect(.degrees(-90 + 360 * arc.from))
          marker(at: arc.from, icon: "fell-asleep", radius: radius, centre: centre, size: line)
          marker(at: arc.to, icon: "woke", radius: radius, centre: centre, size: line)
        }
        ForEach(0..<48, id: \.self) { tick in
          let major = tick % 12 == 0
          let hour = tick % 2 == 0
          Capsule().fill(Palette.ink.opacity(major ? 0.7 : hour ? 0.35 : 0.18))
            .frame(width: major ? 2 : 1.2, height: major ? 9 : hour ? 6 : 3)
            .offset(y: -(radius - line / 2 - 10))
            .rotationEffect(.degrees(Double(tick) * 7.5))
            .position(centre)
        }
        ForEach([0, 6, 12, 18], id: \.self) { hour in
          let angle = Double(hour) / 24 * 2 * .pi
          let r = radius - line / 2 - 30
          Text(String(format: "%02d:00", hour)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
            .position(x: centre.x + r * sin(angle), y: centre.y - r * cos(angle))
        }
        ForEach([3, 9, 15, 21], id: \.self) { hour in
          let angle = Double(hour) / 24 * 2 * .pi
          let r = radius - line / 2 - 28
          Text(String(hour)).font(.caption2.monospacedDigit()).foregroundStyle(Palette.quiet)
            .position(x: centre.x + r * sin(angle), y: centre.y - r * cos(angle))
        }
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityElement()
    .accessibilityLabel("Asleep from \(Series.clock(start)) to \(Series.clock(end))")
  }

  private func marker(at share: Double, icon: String, radius: CGFloat, centre: CGPoint, size: CGFloat) -> some View {
    let angle = share * 2 * .pi
    return Glyph(name: icon, size: size * 0.62, colour: .white)
      .frame(width: size * 0.95, height: size * 0.95)
      .background(Circle().fill(colour))
      .position(x: centre.x + radius * sin(angle), y: centre.y - radius * cos(angle))
  }
}

/// The full chart of one reading: Week, 30 days, 90 days or a year, the usual band shaded day by day,
/// a gap where there is no reading, and the chosen day marked.
struct ReadingChart: View {
  let series: Series
  let day: String
  let first: String
  @Binding var range: Int
  /// The day under the thumb while it runs along the chart.
  @State private var selected: String?

  static let ranges = [(7, "Week"), (30, "30 days"), (90, "90 days"), (365, "1 year")]
  /// Chart dates in British style whatever the phone's region ("23 Nov").
  static let british = Locale(identifier: "en_GB")

  var body: some View {
    let colour = Palette.family(series.colour)
    let start = max(HealthDraw.shift(day, by: 1 - range), first)
    let points = series.values.filter { $0.key >= start && $0.key <= day }.sorted { $0.key < $1.key }.map { (day: $0.key, value: $0.value) }
    let runs = HealthDraw.segments(points, joins: series.joins)
    let keys = (0..<range).map { HealthDraw.shift(day, by: -$0) }.filter { $0 >= start }
    let bands = keys.compactMap { key in UsualBand.on(key, in: series.values).map { (day: key, low: $0.low, high: $0.high) } }
    let summary = RangeSummary.of(series.values, from: start, to: day)
    let floor = domain(points.map(\.value) + bands.flatMap { [$0.low, $0.high] }).lowerBound
    VStack(alignment: .leading, spacing: 12) {
      Picker("Range", selection: $range) {
        ForEach(Self.ranges, id: \.0) { Text($0.1).tag($0.0) }
      }
      .pickerStyle(.segmented)
      // While a thumb is on the chart, its day takes the place of the low, median and high.
      ZStack {
        HStack(spacing: 8) {
          stat("Low", summary?.low)
          stat("Median", summary?.median)
          stat("High", summary?.high)
        }
        .opacity(selected == nil ? 1 : 0)
        if let selected {
          ScrubReadout(text: ChartScrub.readout(selected, series.values[selected].map { series.write($0) }),
                       band: UsualBand.on(selected, in: series.values).map { "usual \(series.parts($0.low).0) to \(series.write($0.high))" },
                       colour: colour)
        }
      }
      Text("\(summary?.count ?? 0) of \(keys.count) days with a reading. The shaded band is your usual range: the middle half of the 30 days up to each day.")
        .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
      if points.isEmpty {
        Text("No readings from \(HealthDraw.dayLabel(start)) to \(HealthDraw.dayLabel(day)).")
          .font(.subheadline).foregroundStyle(Palette.quiet).frame(maxWidth: .infinity, minHeight: 200)
      } else {
        Chart {
          ForEach(bands, id: \.day) { band in
            RectangleMark(xStart: .value("From", HealthDraw.date(band.day)!.addingTimeInterval(-43_200)),
                          xEnd: .value("To", HealthDraw.date(band.day)!.addingTimeInterval(43_200)),
                          yStart: .value("Usual low", band.low), yEnd: .value("Usual high", band.high))
              .foregroundStyle(colour.opacity(0.16))
          }
          ForEach(runs.indices, id: \.self) { i in
            ForEach(runs[i], id: \.day) { point in
              AreaMark(x: .value("Day", HealthDraw.date(point.day)!), yStart: .value("Floor", floor), yEnd: .value(series.title, point.value), series: .value("Run", i))
                .foregroundStyle(LinearGradient(colors: [colour.opacity(0.28), colour.opacity(0)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
              LineMark(x: .value("Day", HealthDraw.date(point.day)!), y: .value(series.title, point.value), series: .value("Run", i))
                .foregroundStyle(colour).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round))
              if runs[i].count == 1 || range <= 30 {
                PointMark(x: .value("Day", HealthDraw.date(point.day)!), y: .value(series.title, point.value))
                  .foregroundStyle(colour).symbolSize(runs[i].count == 1 ? 30 : 12)
              }
            }
          }
          if let value = series.values[day], selected == nil {
            PointMark(x: .value("Day", HealthDraw.date(day)!), y: .value(series.title, value))
              .foregroundStyle(Palette.ink).symbolSize(70)
          }
          if let selected, let date = HealthDraw.date(selected) {
            RuleMark(x: .value("Day", date)).foregroundStyle(Palette.ink.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1))
            if let value = series.values[selected] {
              PointMark(x: .value("Day", date), y: .value(series.title, value)).foregroundStyle(Palette.ink).symbolSize(110)
              PointMark(x: .value("Day", date), y: .value(series.title, value)).foregroundStyle(colour).symbolSize(45)
            }
          }
        }
        .scrubbable($selected, first: start, last: day)
        #if targetEnvironment(simulator)
        // Screenshots: `-NavFitScrub 2026-11-20` shows the thumb's line resting on that day.
        .onAppear { selected = UserDefaults.standard.string(forKey: "NavFitScrub") }
        #endif
        .chartYScale(domain: domain(points.map(\.value) + bands.flatMap { [$0.low, $0.high] }))
        .chartXScale(domain: HealthDraw.date(start)!.addingTimeInterval(-43_200)...HealthDraw.date(day)!.addingTimeInterval(43_200))
        .chartXAxis {
          AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
            AxisValueLabel(format: range > 90 ? .dateTime.month(.abbreviated).locale(Self.british) : .dateTime.day().month(.abbreviated).locale(Self.british)).foregroundStyle(Palette.quiet)
          }
        }
        .chartYAxis {
          AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
            AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
            AxisValueLabel { if let v = value.as(Double.self) { Text(series.parts(v).0) } }.foregroundStyle(Palette.quiet)
          }
        }
        .frame(height: 220)
        .accessibilityLabel("\(series.title) from \(HealthDraw.dayLabel(start)) to \(HealthDraw.dayLabel(day))")
      }
    }
  }

  private func stat(_ name: String, _ value: Double?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(name).font(.caption).foregroundStyle(Palette.quiet)
      Text(value.map { series.write($0) } ?? "–").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
        .lineLimit(1).minimumScaleFactor(0.7)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.well))
  }

  private func domain(_ values: [Double]) -> ClosedRange<Double> {
    guard !series.fixed, let low = values.min(), let high = values.max() else { return 0...100 }
    let pad = max(series.figure == .clock ? 15 : 1, (high - low) / 8)
    let bottom = series.figure == .clock ? low - pad : max(0, low - pad)
    return bottom...(high + pad)
  }
}

/// The night's stages across the hours: awake at the top, then REM, light and deep, from going to bed
/// to getting up, with the clock times under it.
struct HypnogramView: View {
  let runs: [Hypnogram.Run]
  /// Minutes from midnight when the user went to bed.
  let start: Double

  private static let rows: [(Hypnogram.Stage, String, Color)] = [
    (.awake, "Awake", Palette.ink.opacity(0.45)), (.rem, "REM", Palette.violet), (.light, "Light", Palette.blue.opacity(0.55)), (.deep, "Deep", Palette.blue),
  ]

  var body: some View {
    let steps = max(1, (runs.last.map { $0.start + $0.length }) ?? 1)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(Self.rows, id: \.1) { row in
            Text(row.1).font(.caption2).foregroundStyle(Palette.quiet).frame(height: 26, alignment: .center)
          }
        }
        .frame(width: 40, alignment: .leading)
        Canvas { context, size in
          let rowHeight = size.height / 4
          func y(_ stage: Hypnogram.Stage) -> CGFloat {
            let index = Self.rows.firstIndex { $0.0 == stage } ?? 0
            return CGFloat(index) * rowHeight + rowHeight / 2
          }
          for line in 0..<4 {
            var guide = Path()
            guide.move(to: CGPoint(x: 0, y: CGFloat(line) * rowHeight + rowHeight / 2))
            guide.addLine(to: CGPoint(x: size.width, y: CGFloat(line) * rowHeight + rowHeight / 2))
            context.stroke(guide, with: .color(Palette.ink.opacity(0.05)), lineWidth: 1)
          }
          let unit = size.width / CGFloat(steps)
          for (i, run) in runs.enumerated() {
            let colour = Self.rows.first { $0.0 == run.stage }?.2 ?? .white
            let rect = CGRect(x: CGFloat(run.start) * unit, y: y(run.stage) - rowHeight * 0.32, width: max(2, CGFloat(run.length) * unit), height: rowHeight * 0.64)
            context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(colour))
            if i + 1 < runs.count {
              var join = Path()
              let x = CGFloat(run.start + run.length) * unit
              join.move(to: CGPoint(x: x, y: y(run.stage)))
              join.addLine(to: CGPoint(x: x, y: y(runs[i + 1].stage)))
              context.stroke(join, with: .color(Palette.ink.opacity(0.18)), lineWidth: 1)
            }
          }
        }
        .frame(height: 104)
      }
      HStack {
        Text(Series.clock(start)).font(.caption2.monospacedDigit()).foregroundStyle(Palette.quiet)
        Spacer()
        Text(Series.clock(start + Double(steps) * 5 / 2)).font(.caption2.monospacedDigit()).foregroundStyle(Palette.quiet)
        Spacer()
        Text(Series.clock(start + Double(steps) * 5)).font(.caption2.monospacedDigit()).foregroundStyle(Palette.quiet)
      }
      .padding(.leading, 48)
    }
    .accessibilityElement()
    .accessibilityLabel("The night's stages from \(Series.clock(start)) to \(Series.clock(start + Double(steps) * 5))")
  }
}
