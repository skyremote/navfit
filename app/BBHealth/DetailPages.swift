import SwiftUI

// The Sleep, Recovery and Strain pages. Each opens on the day the Health tab had chosen and keeps its
// own day after that. A tap on any card opens that reading's own page.

// MARK: - Sleep

struct SleepPage: View {
  @State var day: String
  @State private var ouraOpen = false
  var feed = HealthFeedModel.shared
  var phone = PhoneModel.shared

  /// The Sleep page's own names for two readings the Health tab names differently.
  static let names = ["sleep": "Sleep score", "sleepLength": "Time asleep"]

  static let trendKeys = ["sleep", "sleepLength", "night.rem", "night.deep", "night.dip", "night.fellAsleep", "night.woke", "night.latency", "night.breathing"]

  var body: some View {
    DetailScroll(title: "Sleep", day: $day, tint: Palette.blue, night: true) {
      if let answer = feed.answer { content(answer) }
    }
    .task { await phone.loadNights() }
  }

  @ViewBuilder
  private func content(_ answer: HealthDays) -> some View {
    let row = answer.days?.first { $0.d == day }
    let night = SeriesBook.nights(feed: answer, phone: phone)[day]
    let inBed = SeriesBook.series("night.inBed", feed: answer, phone: phone)
    let asleep = SeriesBook.series("sleepLength", feed: answer, phone: phone)
    // NavFit's own Sleep (s1) from a server that sends it; Oura's sleep score from one that does not.
    let navfit = answer.mode.sleep

    if navfit {
      VStack(spacing: 10) {
        RingDisc { ScoreRing(value: row?.ns, colour: Palette.blue, line: 18, numberSize: 52, caption: row?.nb ?? "Sleep") }
          .frame(width: 214)
          .padding(.vertical, 8)
        if let built = row?.built("sleep") {
          Text(built).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.85)).multilineTextAlignment(.center)
            .accessibilityIdentifier("sleep.built")
        }
        Text(row?.ns == nil ? "NavFit has no Sleep score for this night." : "NavFit's own score · formula s1")
          .font(.footnote).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
      }
      .frame(maxWidth: .infinity)
    } else {
      RingDisc { ScoreRing(value: row?.sl, colour: Palette.blue, line: 18, numberSize: 52, caption: "Sleep score") }
        .frame(width: 214)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }

    HStack(spacing: 12) {
      NavigationLink(value: HealthRoute.reading("night.inBed", day)) {
        StatTile(glyph: "bed", title: "Time in bed", value: night?.inBed.map { Series.hoursAndMinutes($0 / 60) } ?? "–", colour: Palette.blue,
                 standing: inBed?.standing(on: day), line: night?.source ?? "No night")
      }
      NavigationLink(value: HealthRoute.reading("sleepLength", day)) {
        StatTile(glyph: "sleep", title: "Time asleep", value: night?.asleep.map { Series.hoursAndMinutes($0 / 60) } ?? "–", colour: Palette.blue,
                 standing: asleep?.standing(on: day), line: asleep?.source ?? "No night")
      }
    }
    .buttonStyle(.plain)

    PageWords(words: row?.sm, fallback: navfit
      ? "NavFit's score for the night that ended this morning, from your ring and your Watch. The stages, the clock and the trends below are the same night."
      : "Oura's score for the night that ended this morning. The stages, the clock and the trends below are the same night.")

    if navfit, let parts = row?.nx?.p, !parts.isEmpty {
      SectionTitle(text: "What the score is made of", note: "Each part of last night, 0 to 100").id("navfitParts")
      ScoreParts(parts: parts, colour: Palette.blue)
    }

    // Oura's own sleep score under its own name: one small line, its parts behind a tap.
    if navfit, let oura = row?.sl {
      Button { withAnimation(.snappy) { ouraOpen.toggle() } } label: {
        HStack {
          Glyph(name: "sleep", size: 16, colour: Palette.blue)
          Text("Oura's sleep score: \(Int(oura.rounded()))").font(.subheadline).foregroundStyle(Palette.ink)
          Spacer()
          Image(systemName: ouraOpen ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Palette.quiet)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("sleep.oura")
      .id("oura")
      if ouraOpen {
        CardBox {
          VStack(alignment: .leading, spacing: 14) {
            Text("Oura's own score for the same night, from the ring alone. NavFit's is built from your ring and your Watch together, so the two can differ.")
              .font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            ForEach((answer.parts ?? []).filter { $0.of == "sleep" }) { part in
              NavigationLink(value: HealthRoute.reading("sleep." + part.key, day)) {
                PartBar(title: part.title, value: answer.part(part.key, of: "sleep", on: row), colour: Palette.blue).contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }

    if let night, let shares = night.stageShares {
      Color.clear.frame(height: 0).id("stages")
      CardBox {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Text("Stages").font(.headline).foregroundStyle(Palette.ink)
            Spacer()
            Text(night.source).font(.caption).foregroundStyle(Palette.quiet)
          }
          if let runs = Hypnogram.runs(row?.n?.ph), let start = row?.n?.bs {
            HypnogramView(runs: runs, start: start)
          } else {
            StagesBar(shares: shares).frame(height: 8)
          }
          let names = ["Deep", "REM", night.source == "Oura" ? "Light" : "Core", "Awake"]
          let lengths = [night.deep, night.rem, night.core, night.awake]
          let colours = [Palette.blue, Palette.violet, Palette.blue.opacity(0.45), Palette.ink.opacity(0.35)]
          Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            ForEach(0..<4, id: \.self) { i in
              GridRow {
                RoundedRectangle(cornerRadius: 2).fill(colours[i]).frame(width: 10, height: 10)
                Text(names[i]).font(.subheadline).foregroundStyle(Palette.ink)
                Text(lengths[i].map { Series.hoursAndMinutes($0 / 60) } ?? "–").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
                  .gridColumnAlignment(.trailing)
                Text("\(Int((shares[i] * 100).rounded()))%").font(.footnote.monospacedDigit()).foregroundStyle(Palette.quiet)
                  .gridColumnAlignment(.trailing)
              }
            }
          }
        }
      }
    }

    if let night, let start = night.fellAsleep, let end = night.bedEnd {
      CardBox {
        VStack(spacing: 14) {
          HStack(spacing: 0) {
            clockFigure("Fell asleep", Series.clock(start))
            Divider().frame(height: 44).overlay(Palette.ink.opacity(0.12))
            clockFigure("Woke", Series.clock(end))
          }
          BedtimeClock(start: start, end: end, colour: Palette.blue)
            .frame(maxWidth: 300)
            .id("clock")
          Text("Time in bed \(night.inBed.map { Series.hoursAndMinutes($0 / 60) } ?? "–")" + (night.latency.map { " · \(Series.hoursAndMinutes($0 / 60)) to fall asleep" } ?? "") + " · \(night.source)")
            .font(.footnote).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
      }
    }

    SectionTitle(text: "Trends", note: "The last 30 nights over your usual range").id("trends")
    trendCards(Self.trendKeys, answer: answer)
    let parts = (answer.parts ?? []).filter { $0.of == "sleep" }.map { "sleep." + $0.key }
    // With NavFit's own score, Oura's parts sit behind the tap on Oura's line above.
    if !navfit, !parts.isEmpty {
      SectionTitle(text: "Oura's sleep parts", note: "Each part of Oura's sleep score, 0 to 100").id("parts")
      trendCards(parts, answer: answer)
    }
  }

  private func trendCards(_ keys: [String], answer: HealthDays) -> some View {
    VStack(spacing: 12) {
      ForEach(keys, id: \.self) { key in
        if let series = SeriesBook.series(key, feed: answer, phone: phone), !series.values.isEmpty {
          NavigationLink(value: HealthRoute.reading(key, day)) { TrendCard(series: series, day: day, title: Self.names[key]) }
            .buttonStyle(.plain)
        }
      }
    }
  }

  private func clockFigure(_ name: String, _ time: String) -> some View {
    VStack(spacing: 2) {
      Text(name).font(.subheadline).foregroundStyle(Palette.quiet)
      Text(time).font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink).monospacedDigit()
    }
    .frame(maxWidth: .infinity)
  }
}

// MARK: - Recovery

struct RecoveryPage: View {
  @State var day: String
  @State private var ouraOpen = false
  var feed = HealthFeedModel.shared
  var phone = PhoneModel.shared
  var feel = FeelStore.shared

  var body: some View {
    DetailScroll(title: "Recovery", day: $day, tint: Palette.violet) {
      if let answer = feed.answer { content(answer) }
    }
    .task { await phone.loadNights() }
  }

  @ViewBuilder
  private func content(_ answer: HealthDays) -> some View {
    let today = answer.today ?? day
    let row = answer.days?.first { $0.d == day }
    let score = phone.lastNight(on: day)
    let lead = RecoveryLead.ring(score)

    // One Recovery number, never waiting for a rating, and never Oura's.
    NavigationLink(value: HealthRoute.reading("lastNight", day)) {
      VStack(spacing: 10) {
        RingDisc { ScoreRing(value: lead, colour: Palette.violet, line: 18, numberSize: 52, caption: score?.band ?? "Recovery") }
          .frame(width: 214)
          .padding(.vertical, 8)
        // On a thin night the number is an earlier night's, but the coverage line is last night's own.
        // The "Built from" line for the night: the server's own (lx.cv) whenever it sent one.
        if let coverage = row?.lx?.cv ?? (score?.note == nil ? score?.coverage : "Not enough data from last night") {
          Text(coverage).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.85))
        }
        Text(score.map { "\($0.source) · formula \($0.version)" } ?? "NavFit has no score for this night or the week before.")
          .font(.footnote).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
        if let note = score?.note {
          Text(note).font(.footnote).foregroundStyle(Palette.gold).multilineTextAlignment(.center)
        }
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.plain)

    // The two key tiles: last night's heart rate variability and sleeping heart rate, against the user's usual.
    let hrv = score?.parts.first { $0.title.localizedCaseInsensitiveContains("variability") }
    let heart = score?.parts.first { $0.title.localizedCaseInsensitiveContains("heart rate") && !$0.title.localizedCaseInsensitiveContains("variability") }
    if hrv != nil || heart != nil {
      HStack(spacing: 12) {
        StatTile(glyph: "hrv", title: "HRV", value: hrv.map { MeasureTile.split($0.value, unit: "ms").0 } ?? "–", unit: hrv == nil ? nil : "ms", colour: Palette.violet,
                 line: hrv.map { "Usual \($0.usual)" } ?? "No reading")
        StatTile(glyph: "resting-hr", title: "Sleeping HR", value: heart.map { MeasureTile.split($0.value, unit: "bpm").0 } ?? "–", unit: heart == nil ? nil : "bpm", colour: Palette.violet,
                 line: heart.map { "Usual \($0.usual)" } ?? "No reading")
      }
    }

    PageWords(words: row?.sm, fallback: nil)

    if score?.several == true {
      Label("Several overnight signals are outside your usual range", systemImage: "circle.grid.2x2")
        .font(.subheadline).foregroundStyle(Palette.ink)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.violet.opacity(0.16)))
    }
    if OxygenNote.applies(phone.nights, on: day) {
      Text(OxygenNote.text).font(.footnote).foregroundStyle(Palette.quiet)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.card))
    }

    // The morning rating sits below the score: the same small optional row as on the Health tab.
    FeelCard(today: today, row: row, day: day).id("felt")

    if let score, !score.parts.isEmpty {
      SectionTitle(text: "What the score is made of", note: "Each signal last night against your usual nights").id("lastnight")
      CardBox(padding: 0) {
        VStack(spacing: 0) {
          ForEach(Array(score.parts.enumerated()), id: \.element.id) { index, part in
            if index > 0 { Divider().overlay(Palette.ink.opacity(0.06)) }
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Text(part.title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
                Spacer()
                Text("\(Int((part.share * 100).rounded()))% of the score").font(.caption).foregroundStyle(Palette.quiet)
              }
              Text("\(part.value), usual \(part.usual)").font(.footnote.monospacedDigit()).foregroundStyle(Palette.ink)
              if let bar = part.bar {
                GeometryReader { box in
                  ZStack(alignment: .leading) {
                    Capsule().fill(Palette.well)
                    Capsule().fill(LinearGradient(colors: [Palette.violet.opacity(0.55), Palette.violet], startPoint: .leading, endPoint: .trailing))
                      .frame(width: max(6, box.size.width * bar))
                  }
                }
                .frame(height: 7)
                .accessibilityHidden(true)
              }
              HStack(spacing: 5) {
                Image(systemName: part.moved.hasPrefix("Lifted") ? "arrow.up" : part.moved.hasPrefix("Lowered") ? "arrow.down" : "circle.fill")
                  .font(.system(size: part.moved.hasPrefix("Lifted") || part.moved.hasPrefix("Lowered") ? 10 : 6, weight: .bold)).foregroundStyle(Palette.violet)
                Text(part.moved).font(.caption.weight(.medium)).foregroundStyle(Palette.violet)
              }
              if let rule = part.rule { Text(rule).font(.caption).foregroundStyle(Palette.quiet) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
          }
        }
      }
    }

    if let trend = score?.trend {
      // The week as a count of the nightly Recovery bands, never a single weekly number.
      SectionTitle(text: "This week", note: "The last 7 nights, each by its own Recovery score").id("trend")
      CardBox {
        VStack(alignment: .leading, spacing: 10) {
          Text(trend.week.map { $0.replacingOccurrences(of: "This week: ", with: "") } ?? "No scored nights this week.")
            .font(.headline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
          ForEach(trend.lines, id: \.self) { line in
            Text(line).font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
    }

    // Oura's two-week score: one small line, its parts behind a tap.
    if let oura = row?.re {
      Button { withAnimation(.snappy) { ouraOpen.toggle() } } label: {
        HStack {
          Glyph(name: "recovery", size: 16, colour: Palette.violet)
          Text("Oura's two-week score: \(Int(oura.rounded()))").font(.subheadline).foregroundStyle(Palette.ink)
          Spacer()
          Image(systemName: ouraOpen ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Palette.quiet)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
      }
      .buttonStyle(.plain)
      .id("oura")
      if ouraOpen {
        let parts = (answer.parts ?? []).filter { $0.of == "readiness" }
        CardBox {
          VStack(alignment: .leading, spacing: 14) {
            Text("Oura's score weighs about two weeks of your nights and days. NavFit's looks only at last night against your own usual, so the two can differ.")
              .font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            ForEach(parts) { part in
              NavigationLink(value: HealthRoute.reading("readiness." + part.key, day)) {
                PartBar(title: part.title, value: answer.part(part.key, of: "readiness", on: row), colour: Palette.violet).contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }

    Text("Formula \(score?.version ?? phone.nightScores.version). The weights are NavFit's own. No vendor publishes its formula. Weights: \(score?.weights ?? phone.nightScores.weights). It describes your own range; it is not medical advice.")
      .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
  }
}

// MARK: - Strain

struct StrainPage: View {
  @State var day: String
  @State private var range = 30
  var feed = HealthFeedModel.shared
  var workouts = WorkoutModel.shared

  var body: some View {
    DetailScroll(title: "Strain", day: $day, tint: Palette.green) {
      if let answer = feed.answer { content(answer) }
    }
    .task { if !workouts.loaded { await workouts.load() } }
  }

  @ViewBuilder
  private func content(_ answer: HealthDays) -> some View {
    let row = answer.days?.first { $0.d == day }
    let steps = row?.m["steps"]
    let minutes = row?.m["workoutMinutes"]
    // NavFit's own Strain (t2) from a server that sends it; the older steps-and-minutes figure otherwise.
    let navfit = answer.mode.strain
    VStack(spacing: 10) {
      RingDisc { ScoreRing(value: row?.score("strain", mode: answer.mode), colour: Palette.green, line: 18, numberSize: 52, caption: "Strain") }
        .frame(width: 214)
        .padding(.vertical, 8)
      if navfit, let built = row?.built("strain") {
        Text(built).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.85)).multilineTextAlignment(.center)
          .accessibilityIdentifier("strain.built")
      }
    }
    .frame(maxWidth: .infinity)

    HStack(spacing: 12) {
      NavigationLink(value: HealthRoute.reading("steps", day)) {
        StatTile(glyph: "steps", title: "Steps", value: steps?.t ?? "–", colour: Palette.green,
                 line: navfit ? HealthDraw.standingText(steps?.p) ?? "Steps this day" : "\(Int(StrainParts.steps(steps?.v).rounded())) of 50 points")
      }
      NavigationLink(value: HealthRoute.reading("workoutMinutes", day)) {
        StatTile(glyph: "workout", title: "Workouts", value: minutes.map { String(Int($0.v.rounded())) } ?? "0", unit: "min", colour: Palette.green,
                 line: navfit ? HealthDraw.standingText(minutes?.p) ?? "Workout minutes" : "\(Int(StrainParts.workout(minutes?.v).rounded())) of 50 points")
      }
    }
    .buttonStyle(.plain)

    PageWords(words: row?.sm, fallback: nil)

    if navfit {
      if let parts = row?.tx?.p, !parts.isEmpty {
        SectionTitle(text: "What the score is made of", note: "Each part of the day, 0 to 100").id("navfitParts")
        ScoreParts(parts: parts, colour: Palette.green)
      }
      Text("NavFit's own Strain, formula t2. It is our own figure, not Oura's.")
        .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      CardBox {
        VStack(alignment: .leading, spacing: 12) {
          Text("How Strain is made").font(.headline).foregroundStyle(Palette.ink)
          half("Steps, against 10,000", StrainParts.steps(steps?.v))
          half("Workout minutes, against 60", StrainParts.workout(minutes?.v))
          Text("Half the score comes from steps and half from workout minutes. It is our own figure, not Oura's.")
            .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
        }
      }
    }

    SectionTitle(text: "Workouts this day")
    let todays = workouts.workouts.filter { DailySummary.dayKey($0.start, calendar: .current) == day }.sorted { $0.start < $1.start }
    CardBox(padding: 0) {
      VStack(spacing: 0) {
        if todays.isEmpty {
          Text(!workouts.loaded ? "Reading workouts from Apple Health…"
               : day < HealthDraw.shift(answer.today ?? day, by: -89) ? "This phone reads the workouts of the last 90 days only."
               : "No workouts recorded this day.").font(.subheadline).foregroundStyle(Palette.quiet).padding(16)
        }
        ForEach(Array(todays.enumerated()), id: \.element.id) { index, workout in
          if index > 0 { Divider().overlay(Palette.ink.opacity(0.06)) }
          HStack(spacing: 12) {
            Glyph(name: "workout", size: 18, colour: Palette.green)
              .frame(width: 36, height: 36).background(Circle().fill(Palette.green.opacity(0.16)))
            VStack(alignment: .leading, spacing: 2) {
              Text(workout.kind).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
              Text("\(workout.app) · \(workout.start.formatted(.dateTime.hour().minute().locale(Locale(identifier: "en_GB"))))")
                .font(.caption).foregroundStyle(Palette.quiet)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
              Text("\(Int(workout.minutes.rounded())) min").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
              if let kcal = workout.energyKcal { Text("\(Int(kcal.rounded())) kcal").font(.caption.monospacedDigit()).foregroundStyle(Palette.quiet) }
            }
          }
          .padding(.horizontal, 16).padding(.vertical, 11)
        }
      }
    }

    SectionTitle(text: "Trend")
    if let series = SeriesBook.series("strain", feed: answer, phone: PhoneModel.shared) {
      CardBox { ReadingChart(series: series, day: day, first: answer.days?.first?.d ?? day, range: $range) }
    }
  }

  private func half(_ title: String, _ points: Double) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(title).font(.subheadline).foregroundStyle(Palette.ink)
        Spacer()
        Text("\(Int(points.rounded())) of 50").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
      }
      GeometryReader { box in
        ZStack(alignment: .leading) {
          Capsule().fill(Palette.well)
          Capsule().fill(Palette.green).frame(width: max(6, box.size.width * points / 50)).opacity(points > 0 ? 1 : 0)
        }
      }
      .frame(height: 7)
    }
  }
}

/// The day in words on a detail page, after the two tiles: the server's summary when there is one, else a
/// plain line about what the page shows (or nothing).
struct PageWords: View {
  let words: [DayWords]?
  let fallback: String?

  var body: some View {
    if let words, !words.isEmpty {
      CardBox { DaySummary(versions: words) }
    } else if let fallback {
      Text(fallback).font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// The parts of NavFit's own Sleep or Strain, as the server sent them: each part's title, its share of the
/// score, the reading against the usual or the target, its own score as a bar, and a few plain words.
struct ScoreParts: View {
  let parts: [HealthDays.ScoreDetail.Part]
  let colour: Color

  var body: some View {
    CardBox(padding: 0) {
      VStack(spacing: 0) {
        ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
          if index > 0 { Divider().overlay(Palette.ink.opacity(0.06)) }
          VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
              Text(part.t ?? part.k).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
              Spacer()
              if let w = part.w { Text("\(Int((w * 100).rounded()))% of the score").font(.caption).foregroundStyle(Palette.quiet) }
            }
            HStack(alignment: .firstTextBaseline) {
              Text([part.r, part.u].compactMap { $0 }.joined(separator: " · ")).font(.footnote.monospacedDigit()).foregroundStyle(Palette.ink)
              Spacer()
              if let score = part.s { Text("\(Int(score.rounded()))").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink) }
            }
            if let score = part.s {
              GeometryReader { box in
                ZStack(alignment: .leading) {
                  Capsule().fill(Palette.well)
                  Capsule().fill(LinearGradient(colors: [colour.opacity(0.55), colour], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, box.size.width * min(1, max(0, score / 100))))
                }
              }
              .frame(height: 7)
              .accessibilityHidden(true)
            }
            if let words = part.ph, !words.isEmpty { Text(words).font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true) }
          }
          .padding(.horizontal, 16).padding(.vertical, 12)
          .accessibilityElement(children: .combine)
        }
      }
    }
  }
}
