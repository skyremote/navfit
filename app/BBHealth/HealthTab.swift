import Charts
import SwiftUI

/// The Health tab: NavFit from the server on the phone, with the night readings and "More readings"
/// the phone reads for itself. Full shows everything; Short is the scores as one row and each group as one line.
struct HealthTab: View {
  var feed = HealthFeedModel.shared
  var phone = PhoneModel.shared
  @AppStorage("healthView") private var view = "full"
  @State private var chosen: String?
  @State private var stripLast: String?
  @State private var metric = "recovery"
  @State private var range = 30
  /// The day under the thumb on the trend chart, and whether a thumb is running along it.
  @State private var scrubDay: String?
  @State private var scrubbing = false
  @State private var path: [HealthRoute] = []
  /// A short settle on a day change: placeholders, then the rings draw in.
  @State private var settling = false
  /// The small pill under the date while pulling: "Syncing…", then "Synced at 17:02", then gone.
  @State private var syncPill: String?
  @State private var calendarOpen = false
  var feel = FeelStore.shared
  @Environment(\.openURL) private var openURL

  var body: some View {
    NavigationStack(path: $path) {
      ScrollViewReader { scroller in
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if let answer = feed.answer, let days = answer.days, let today = answer.today ?? days.last?.d {
              page(answer, days: days, today: today, scroller: scroller)
            } else {
              empty
            }
          }
          .padding(.horizontal, 16)
          .padding(.bottom, 32)
          .frame(maxWidth: 760)
          .frame(maxWidth: .infinity)
        }
        .scrollDisabled(scrubbing)
        .environment(\.chartScrubbing, $scrubbing)
        .refreshable {
          let today = feed.answer?.today
          withAnimation(.snappy) { syncPill = "Syncing…" }
          await feed.pullOwned(day: chosen ?? today, today: today)
          let time = Date().formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Self.british))
          withAnimation(.snappy) { syncPill = feed.problem == nil ? "Synced at \(time)" : "Could not reach the server" }
          Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.snappy) { syncPill = nil }
          }
        }
        #if targetEnvironment(simulator)
        // Screenshots: `-NavFitScroll group-activity` opens the page scrolled to that part.
        .task {
          guard let anchor = UserDefaults.standard.string(forKey: "NavFitScroll") else { return }
          try? await Task.sleep(for: .milliseconds(1200))
          scroller.scrollTo(anchor, anchor: .top)
        }
        #endif
      }
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle("Health")
      .navigationBarTitleDisplayMode(.inline)
      .sheet(isPresented: $calendarOpen) {
        if let answer = feed.answer, let today = answer.today ?? answer.days?.last?.d {
          MonthCalendar(answer: answer, today: today, chosen: chosen ?? today, recovery: phone.lastNightScores) { picked in
            calendarOpen = false
            choose(picked, today: today, first: answer.days?.first?.d ?? today)
          }
          .presentationDetents([.large])
          .presentationDragIndicator(.visible)
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Picker("View", selection: $view) {
            Text("Full").tag("full")
            Text("Short").tag("short")
          }
          .pickerStyle(.segmented)
          .frame(width: 130)
        }
      }
      .toolbarBackground(Palette.page, for: .navigationBar)
      .navigationDestination(for: HealthRoute.self) { HealthRouteView(route: $0) }
    }
    .onChange(of: path) { _, now in
      // The trend card follows the last page opened, when it is a score or a measure it can draw.
      guard let key = now.last?.metric, let answer = feed.answer else { return }
      if answer.scores?.contains(where: { $0.key == key }) == true || answer.measures?.contains(where: { $0.key == key }) == true { metric = key }
    }
    .task { await feed.refresh() }
    #if targetEnvironment(simulator)
    // Screenshots: `-NavFitOpen sleep` (or recovery, strain, reading:overnightHrv) opens that page on the chosen day.
    .task {
      if UserDefaults.standard.bool(forKey: "NavFitCalendar") {
        try? await Task.sleep(for: .milliseconds(900))
        calendarOpen = true
      }
      guard let open = UserDefaults.standard.string(forKey: "NavFitOpen"), let today = feed.answer?.today else { return }
      try? await Task.sleep(for: .milliseconds(600))
      let day = UserDefaults.standard.string(forKey: "NavFitDay") ?? today
      switch open {
      case "sleep": path = [.sleep(day)]
      case "recovery": path = [.recovery(day)]
      case "strain": path = [.strain(day)]
      default: if open.hasPrefix("reading:") { path = [.reading(String(open.dropFirst(8)), day)] }
      }
    }
    #endif
    .task { await phone.loadNights() }
  }

  // MARK: Page

  @ViewBuilder
  private func page(_ answer: HealthDays, days: [HealthDays.Day], today: String, scroller: ScrollViewProxy) -> some View {
    let first = days.first?.d ?? today
    let day = min(max(chosen ?? today, first), today)
    status(answer)
    header(day: day, today: today, first: first)
    if view == "short" {
      shortPage(answer, days: days, day: day, today: today)
    } else {
      strip(days: days, day: day, today: today, first: first)
      // One card: the rings, and the day in words joined under them.
      CardBox(padding: 0) {
        VStack(spacing: 0) {
          rings(answer, days: days, day: day, large: true).padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 14)
          summary(days: days, day: day)
        }
      }
      // The morning rating is one slim optional line under the rings; the scores never wait for it.
      if day == today { FeelCard(today: today, row: days.first { $0.d == today }) }
      Group {
        trend(answer, days: days, day: day, first: first).id("trend")
        groups(answer, days: days, day: day)
      }
      .redacted(reason: settling ? .placeholder : [])
      moreReadings(day: day, today: today)
    }
  }

  private var empty: some View {
    CardBox {
      VStack(alignment: .leading, spacing: 8) {
        Text(feed.isLoading ? "Asking the server for your health data…" : "No health data on this phone yet.").font(.headline).foregroundStyle(Palette.ink)
        Text(feed.problem ?? "Pull down to fetch it. The token goes in Settings.").font(.subheadline).foregroundStyle(Palette.quiet)
      }
    }
    .padding(.top, 20)
  }

  /// When the data is from, and one plain line when the server could not be reached.
  @ViewBuilder
  private func status(_ answer: HealthDays) -> some View {
    let when = feed.fetchedAt.map { $0.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "en_GB"))) } ?? "earlier"
    if let problem = feed.problem {
      Label("\(problem) Showing data from \(when).", systemImage: "wifi.exclamationmark")
        .font(.footnote).foregroundStyle(Palette.gold)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.gold.opacity(0.12)))
    } else {
      Text(feed.sourcesLine ?? "Data from \(when)").font(.footnote).foregroundStyle(Palette.quiet)
    }
  }

  /// The date title: a tap opens the month calendar. Under it, the sync pill while pulling.
  private func header(day: String, today: String, first: String) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        Button { calendarOpen = true } label: {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(MonthGrid.title(day, today: today)).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
              .lineLimit(1).minimumScaleFactor(0.8)
            Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.quiet)
          }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the month calendar")
        Spacer()
        if day != today {
          Button("Today") { choose(today, today: today, first: first) }
            .font(.subheadline.weight(.medium)).buttonStyle(.bordered).tint(Palette.ink)
        }
      }
      if let syncPill {
        HStack(spacing: 6) {
          if syncPill.hasPrefix("Syncing") { ProgressView().controlSize(.mini) } else { Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(Palette.green) }
          Text(syncPill).font(.caption.weight(.medium)).foregroundStyle(Palette.ink)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Capsule().fill(Palette.card).shadow(color: Palette.shadow, radius: 6, y: 2))
        .transition(.move(edge: .top).combined(with: .opacity))
      }
    }
  }

  private func choose(_ next: String, today: String, first: String) {
    let target = min(max(next, first), today)
    guard target != (chosen ?? today) else { return }
    let end = HealthDraw.stripEnd(chosen: chosen ?? today, end: stripLast ?? today, first: first, last: today)
    settling = true
    withAnimation(.snappy) {
      chosen = target == today ? nil : target
      stripLast = HealthDraw.stripEnd(chosen: target, end: end, first: first, last: today)
    }
    Task {
      try? await Task.sleep(for: .milliseconds(RingMotion.settleMilliseconds))
      withAnimation(.easeOut(duration: 0.2)) { settling = false }
    }
  }

  /// The day in words under the rings, from the server's summary worker. Nothing at all until one is written.
  @ViewBuilder
  private func summary(days: [HealthDays.Day], day: String) -> some View {
    if let words = days.first(where: { $0.d == day })?.sm, !words.isEmpty, !settling {
      Divider().overlay(Palette.ink.opacity(0.08)).padding(.horizontal, 16)
      DaySummary(versions: words).padding(16)
    }
  }

  // MARK: Day strip

  private func strip(days: [HealthDays.Day], day: String, today: String, first: String) -> some View {
    let end = HealthDraw.stripEnd(chosen: day, end: stripLast ?? today, first: first, last: today)
    let keys = (0..<7).map { HealthDraw.shift(end, by: $0 - 6) }
    let byDay = Dictionary(days.map { ($0.d, $0) }, uniquingKeysWith: { a, _ in a })
    return HStack(spacing: 4) {
      ForEach(keys, id: \.self) { key in
        let on = key == day
        Button { choose(key, today: today, first: first) } label: {
          VStack(spacing: 5) {
            Text(HealthDraw.weekday(key)).font(.caption2).foregroundStyle(Palette.quiet)
            Text(String(Int(key.suffix(2)) ?? 0)).font(.subheadline.weight(on ? .semibold : .regular)).foregroundStyle(Palette.ink)
              .underline(key == today)
            MiniRing(value: stripRecovery(key, row: byDay[key], today: today), colour: Palette.violet)
          }
          .frame(maxWidth: .infinity)
          .padding(.vertical, 8)
          .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Palette.card : .clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(HealthDraw.longLabel(key))\(stripRecovery(key, row: byDay[key], today: today).map { ", recovery \(Int($0))" } ?? "")")
      }
    }
    .padding(4)
    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.well))
    .gesture(DragGesture(minimumDistance: 30).onEnded { drag in
      guard abs(drag.translation.width) > 2 * abs(drag.translation.height) else { return }
      choose(HealthDraw.shift(day, by: drag.translation.width < 0 ? 1 : -1), today: today, first: first)
    })
  }

  // MARK: Rings

  /// One Recovery number: NavFit's last-night score, or an earlier night's with its date. Never Oura's.
  private func recoveryValue(_ row: HealthDays.Day?, day: String) -> Double? {
    RecoveryLead.ring(phone.lastNight(on: day))
  }

  /// The strip's small recovery ring: that night's NavFit score, else a gap.
  private func stripRecovery(_ key: String, row: HealthDays.Day?, today: String) -> Double? {
    RecoveryLead.strip(phone.lastNightScores[key])
  }

  private static func route(_ key: String, day: String) -> HealthRoute {
    switch key {
    case "sleep": .sleep(day)
    case "recovery": .recovery(day)
    default: .strain(day)
    }
  }

  private func rings(_ answer: HealthDays, days: [HealthDays.Day], day: String, large: Bool) -> some View {
    let row = days.first { $0.d == day }
    // NavFit's own Sleep and Strain from a server that sends them; the older figures from one that does not.
    let mode = answer.mode
    // Today without Recovery or Sleep on the server yet (its Oura sign-in may come later): dashes and one quiet line.
    let waiting = day == (answer.today ?? day) && !settling && RingData.waiting(recovery: recoveryValue(row, day: day), sleep: row?.score("sleep", mode: mode))
    return VStack(spacing: large ? 10 : 6) {
      HStack(alignment: .top, spacing: large ? 10 : 8) {
        ForEach(answer.scores ?? []) { score in
          let colour = Palette.family(score.colour)
          let value = score.key == "recovery" ? recoveryValue(row, day: day) : row?.score(score.key, mode: mode)
          // The "Built from" line: which devices the number was built from (the last week only).
          // Only from a server that builds the scores from both devices; an older one's coverage line is not this.
          let built = settling || !(mode.sleep || mode.strain) ? nil : row?.built(score.key)
          Button { path.append(Self.route(score.key, day: day)) } label: {
            VStack(spacing: large ? 6 : 4) {
              ScoreRing(value: value, colour: colour, line: large ? 11 : 7, numberSize: large ? 24 : 17, placeholder: settling)
                .frame(maxWidth: large ? .infinity : 74)
              // Plain names only; where each score comes from is on its own page.
              Text(score.title).font((large ? Font.subheadline : .caption).weight(.medium)).foregroundStyle(Palette.ink)
              // An earlier night's score stands in on a thin night: say whose.
              if score.key == "recovery", let night = phone.lastNight(on: day), night.day != day {
                Text(HealthDraw.weekday(night.day) + " " + HealthDraw.dayLabel(night.day)).font(.caption2).foregroundStyle(Palette.quiet)
              }
              if large, let built {
                Text(built).font(.caption2).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
                  .lineLimit(3).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                  .accessibilityIdentifier("health.built.\(score.key)")
              }
            }
            .frame(maxWidth: .infinity)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(score.title)\(value.map { " \(Int($0.rounded()))" } ?? "")\(built.map { ", built from \($0)" } ?? "")")
        }
        foodRing(day: day, large: large)
      }
      if waiting {
        Text(RingData.waitingLine).font(.footnote).foregroundStyle(Palette.quiet)
          .accessibilityIdentifier("health.waitingForRingData")
      }
    }
    .frame(maxWidth: large ? .infinity : 460)
    .task(id: day) { await FoodModel.shared.load(day == (answer.today ?? day) ? nil : day) }
  }

  /// The fourth ring: kcal eaten against that day's kcal goal, from NavFit's food log. Over the goal it
  /// stays full, the part over is in the second tone, and the line under it says by how much. No goal: a
  /// dash. A tap opens the Food tab.
  private func foodRing(day: String, large: Bool) -> some View {
    let food = FoodModel.shared.day(day)
    let eaten = FoodRules.eaten(food?.entries ?? [])
    let ring = food?.ring ?? .none
    return Button { if let url = URL(string: "navfit://food") { openURL(url) } } label: {
      VStack(spacing: large ? 6 : 4) {
        FoodRingFace(ring: ring, eaten: eaten, line: large ? 11 : 7, numberSize: large ? 24 : 17, placeholder: settling, captioned: false)
          .frame(maxWidth: large ? .infinity : 74)
        Text("Food").font((large ? Font.subheadline : .caption).weight(.medium)).foregroundStyle(Palette.ink)
        if ring.state == .over, !settling {
          Text("Over by \(FoodRules.whole(ring.over ?? 0))").font(.caption2.weight(.medium)).foregroundStyle(Palette.over)
        } else if ring.state == .none, food != nil, !settling {
          Text("No goal").font(.caption2).foregroundStyle(Palette.quiet)
        }
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(FoodRingFace.words(ring))
    .accessibilityIdentifier("health.foodRing")
  }

  // MARK: Trend

  private static let ranges = [(7, "Week"), (30, "30 days"), (90, "90 days"), (365, "1 year")]
  /// Chart dates in British style whatever the phone's region ("23 Nov").
  static let british = Locale(identifier: "en_GB")

  private func trend(_ answer: HealthDays, days: [HealthDays.Day], day: String, first: String) -> some View {
    let measure = answer.measures?.first { $0.key == metric }
    let score = answer.scores?.first { $0.key == metric }
    let name = score?.title ?? measure?.title ?? "Recovery"
    let colour = Palette.family(score?.colour ?? measure?.colour ?? "violet")
    let start = max(HealthDraw.shift(day, by: 1 - range), first)
    // Recovery's trend is the one Recovery number: NavFit's only; a day without one is a gap.
    let points: [(day: String, value: Double)] = metric == "recovery"
      ? days.filter { $0.d >= start && $0.d <= day }.compactMap { row in RecoveryLead.strip(phone.lastNightScores[row.d]).map { (row.d, $0) } }
      : HealthDraw.values(metric, from: start, to: day, in: days)
    let runs = HealthDraw.segments(points, joins: measure?.joins ?? false)
    let recent = points.filter { $0.day >= HealthDraw.shift(day, by: -29) }.map(\.value)
    let median = metric == "recovery" ? (recent.count >= 7 ? HealthDraw.median(recent) : nil) : HealthDraw.median30(metric, endingOn: day, in: days)
    let total = (HealthDraw.date(day)!.timeIntervalSince(HealthDraw.date(start)!) / 86_400).rounded() + 1
    let floor = Self.domain(points.map(\.value) + (median.map { [$0] } ?? []), fixed: score != nil || measure?.score == true).lowerBound
    let fixed = score != nil || measure?.score == true
    return CardBox {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 8) {
          Glyph(name: Palette.glyph(metric), size: 18, colour: colour)
          VStack(alignment: .leading, spacing: 2) {
            Text("\(name) trend").font(.headline).foregroundStyle(Palette.ink)
            Text("\(points.count) of \(Int(total)) days with readings" + (median.map { " · 30-day median \(HealthDraw.format($0, measure))" } ?? ""))
              .font(.caption).foregroundStyle(Palette.quiet)
          }
        }
        Picker("Range", selection: $range) {
          ForEach(Self.ranges, id: \.0) { Text($0.1).tag($0.0) }
        }
        .pickerStyle(.segmented)
        // While a thumb is on the chart, the day under it, above the plot so the thumb never covers it.
        let byDay = Dictionary(points.map { ($0.day, $0.value) }, uniquingKeysWith: { a, _ in a })
        if let scrubDay {
          ScrubReadout(text: ChartScrub.readout(scrubDay, byDay[scrubDay].map { HealthDraw.format($0, measure) }), colour: colour)
        }
        if points.isEmpty {
          Text("No \(name.lowercased()) readings from \(HealthDraw.dayLabel(start)) to \(HealthDraw.dayLabel(day)).")
            .font(.subheadline).foregroundStyle(Palette.quiet).frame(maxWidth: .infinity, minHeight: 160)
        } else {
          Chart {
            if let median {
              RuleMark(y: .value("30-day median", median))
                .foregroundStyle(Palette.ink.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            ForEach(runs.indices, id: \.self) { i in
              ForEach(runs[i], id: \.day) { point in
                AreaMark(x: .value("Day", HealthDraw.date(point.day)!), yStart: .value("Floor", floor), yEnd: .value(name, point.value), series: .value("Run", i))
                  .foregroundStyle(LinearGradient(colors: [colour.opacity(0.28), colour.opacity(0)], startPoint: .top, endPoint: .bottom))
                  .interpolationMethod(.monotone)
                LineMark(x: .value("Day", HealthDraw.date(point.day)!), y: .value(name, point.value), series: .value("Run", i))
                  .foregroundStyle(colour).interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                if runs[i].count == 1 || range <= 30 {
                  PointMark(x: .value("Day", HealthDraw.date(point.day)!), y: .value(name, point.value))
                    .foregroundStyle(colour).symbolSize(runs[i].count == 1 ? 30 : 14)
                }
              }
            }
            if let scrubDay, let date = HealthDraw.date(scrubDay) {
              RuleMark(x: .value("Day", date)).foregroundStyle(Palette.ink.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1))
              if let value = byDay[scrubDay] {
                PointMark(x: .value("Day", date), y: .value(name, value)).foregroundStyle(Palette.ink).symbolSize(110)
                PointMark(x: .value("Day", date), y: .value(name, value)).foregroundStyle(colour).symbolSize(45)
              }
            }
          }
          .scrubbable($scrubDay, first: start, last: day)
          .chartYScale(domain: Self.domain(points.map(\.value) + (median.map { [$0] } ?? []), fixed: fixed))
          .chartXScale(domain: HealthDraw.date(start)!...HealthDraw.date(day)!)
          .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
              AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
              AxisValueLabel(format: range > 90 ? .dateTime.month(.abbreviated).locale(Self.british) : .dateTime.day().month(.abbreviated).locale(Self.british)).foregroundStyle(Palette.quiet)
            }
          }
          .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
              AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
              AxisValueLabel {
                if let v = value.as(Double.self) { Text(HealthDraw.format(v, measure).replacingOccurrences(of: " " + (measure?.unit ?? "\u{0}"), with: "")) }
              }
              .foregroundStyle(Palette.quiet)
            }
          }
          .frame(height: 180)
          .accessibilityLabel("\(name) from \(HealthDraw.dayLabel(start)) to \(HealthDraw.dayLabel(day))")
        }
      }
    }
  }

  /// The trend's height: 0 to 100 for a score, otherwise the readings with a little room above and below.
  private static func domain(_ values: [Double], fixed: Bool) -> ClosedRange<Double> {
    guard !fixed, let low = values.min(), let high = values.max() else { return 0...100 }
    let pad = max(1, (high - low) / 8)
    return max(0, low - pad)...(high + pad)
  }

  // MARK: Groups

  private func groups(_ answer: HealthDays, days: [HealthDays.Day], day: String) -> some View {
    let sources = answer.sources ?? [:]
    let columns = [GridItem(.adaptive(minimum: 165), spacing: 12)]
    return ForEach(answer.groups ?? []) { group in
      Button { if group.key == "recovery" { path.append(.sleep(day)) } else if group.key == "activity" { path.append(.strain(day)) } } label: {
        HStack(alignment: .lastTextBaseline) {
          SectionTitle(text: group.title)
          if group.key != "body" { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Palette.quiet) }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(group.key == "body")
      .id("group-\(group.key)")
      LazyVGrid(columns: columns, spacing: 12) {
        ForEach((answer.measures ?? []).filter { $0.group == group.key }) { measure in
          let tile = HealthDraw.reading(measure, on: day, in: days)
          let (value, unit) = MeasureTile.split(tile?.reading.t ?? measure.none ?? "–", unit: measure.unit)
          Button { path.append(measure.key == "sleepLength" ? .sleep(day) : .reading(measure.key, day)) } label: {
            MeasureTile(glyph: Palette.glyph(measure.key), colour: Palette.family(measure.colour), title: measure.short,
                        value: value, unit: unit, line: HealthDraw.line(measure, tile, on: day, sources: sources),
                        standing: tile?.day == day && tile?.reading.so != true ? tile?.reading.p : nil,
                        gauge: tile?.day == day ? tile?.reading.g : nil, selected: metric == measure.key)
          }
          .buttonStyle(.plain)
        }
        if group.key == "recovery" {
          ForEach(phone.nightTiles(for: day)) { reading in phoneTile(reading, day: day) }
        }
      }
    }
  }

  private func phoneTile(_ reading: PhoneReading, day: String) -> some View {
    Button { path.append(reading.stages != nil ? .sleep(day) : .reading(reading.key, day)) } label: {
      MeasureTile(glyph: reading.glyph, colour: Palette.family(reading.colour), title: reading.title, value: reading.text, unit: reading.unit,
                  line: reading.stages != nil ? "Deep, REM, core, awake" : reading.soFar ? "So far today" : HealthDraw.standingText(reading.standing) ?? reading.source,
                  standing: reading.standing, gauge: reading.gauge, stages: reading.stages)
    }
    .buttonStyle(.plain)
  }

  // MARK: More readings

  @ViewBuilder
  private func moreReadings(day: String, today: String) -> some View {
    let tiles = phone.more[day] ?? []
    if !tiles.isEmpty {
      SectionTitle(text: "More readings", note: "Read on this phone from Apple Health").id("more")
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 12)], spacing: 12) {
        ForEach(tiles) { phoneTile($0, day: day) }
      }
    }
    Color.clear.frame(height: 1)
      .task(id: day) { await phone.loadMore(for: day, today: today) }
  }

  // MARK: Short

  @ViewBuilder
  private func shortPage(_ answer: HealthDays, days: [HealthDays.Day], day: String, today: String) -> some View {
    CardBox(padding: 0) {
      VStack(spacing: 0) {
        rings(answer, days: days, day: day, large: false).padding(14)
        summary(days: days, day: day)
      }
    }
    if day == today { FeelCard(today: today, row: days.first { $0.d == today }) }
    CardBox(padding: 0) {
      VStack(spacing: 0) {
        ForEach(Array((answer.groups ?? []).enumerated()), id: \.element.id) { index, group in
          if index > 0 { Divider().overlay(Palette.ink.opacity(0.08)) }
          let chips = HealthDraw.shortLine(group.key, on: day, in: answer)
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Button { if group.key == "recovery" { path.append(.sleep(day)) } else if group.key == "activity" { path.append(.strain(day)) } } label: {
                HStack(spacing: 4) {
                  Text(group.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                  if group.key != "body" { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Palette.quiet) }
                }
              }
              .buttonStyle(.plain)
              .disabled(group.key == "body")
              let moved = chips.filter { $0.moved != nil }.count
              if moved > 0 {
                Text("\(moved) moved").font(.caption2).foregroundStyle(Palette.quiet)
                  .padding(.horizontal, 6).padding(.vertical, 2).overlay(Capsule().strokeBorder(Palette.ink.opacity(0.2)))
              }
            }
            if chips.isEmpty {
              Text("No readings this day").font(.footnote).foregroundStyle(Palette.quiet)
            } else {
              FlowRow(chips: chips) { key in path.append(key == "sleepLength" ? .sleep(day) : .reading(key, day)) }
            }
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
  }
}

/// The Short view's chips, wrapping onto a second line when they do not fit.
private struct FlowRow: View {
  let chips: [ShortChip]
  var open: (String) -> Void = { _ in }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 6) { ForEach(chips) { chip($0) } }
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 6) { ForEach(chips.prefix(2)) { chip($0) } }
        HStack(spacing: 6) { ForEach(chips.dropFirst(2)) { chip($0) } }
      }
    }
  }

  private func chip(_ chip: ShortChip) -> some View {
    let colour = Palette.family(chip.colour)
    return Button { open(chip.key) } label: { chipLabel(chip, colour: colour) }.buttonStyle(.plain)
  }

  private func chipLabel(_ chip: ShortChip, colour: Color) -> some View {
    HStack(spacing: 4) {
      if let moved = chip.moved {
        Image(systemName: moved == "low" ? "arrow.down" : "arrow.up").font(.system(size: 9, weight: .bold)).foregroundStyle(colour)
      } else {
        Circle().fill(colour).frame(width: 6, height: 6)
      }
      Text(chip.name).font(.caption).foregroundStyle(Palette.quiet)
      Text(chip.text).font(.caption.weight(.semibold)).foregroundStyle(Palette.ink)
    }
    .lineLimit(1)
    .padding(.horizontal, 9).padding(.vertical, 6)
    .background(Capsule().fill(Palette.well))
  }
}
