import Charts
import SwiftUI

// MARK: - Summary

/// A finished workout: records first, then the times and totals, then each exercise's sets.
struct SessionSummaryView: View {
  let sessionId: String
  var justFinished = false
  var model = StrengthModel.shared
  @Environment(\.dismiss) private var dismiss
  @State private var planUpdated = false
  @State private var confirmDelete = false
  @State private var editing = false

  var body: some View {
    NavigationStack {
      ScrollView {
        if let s = model.book.session(sessionId) {
          content(s)
        }
      }
      .background(Palette.page.ignoresSafeArea())
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Glyph(name: "close", size: 16) }.accessibilityLabel("Close").accessibilityIdentifier("summary.close")
        }
        ToolbarItem(placement: .topBarTrailing) {
          if let s = model.book.session(sessionId), s.endedAt != nil, !s.isDeleted {
            Button("Edit") { editing = true }.accessibilityIdentifier("summary.edit")
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            Button("Delete workout", role: .destructive) { confirmDelete = true }
          } label: { Glyph(name: "more", size: 18) }
          .accessibilityLabel("More")
        }
      }
      .sheet(isPresented: $editing) {
        if let s = model.book.session(sessionId) {
          PastEditSheet(session: s) { editing = false }.environment(\.locale, StrengthText.gb)
        }
      }
      .confirmationDialog("Delete this workout?", isPresented: $confirmDelete, titleVisibility: .visible) {
        Button("Delete workout", role: .destructive) { model.deleteSession(sessionId); dismiss() }
      }
    }
    .accessibilityIdentifier("summary.view")
    // Opening a summary pairs a late Watch workout first, then syncs. While the workout is in its
    // grace period without a match, look again every 20 seconds; heart rate and energy fill in.
    .task {
      while !Task.isCancelled {
        await model.refresh()
        guard let s = model.book.session(sessionId), model.book.waitingForWatch(s, now: Date()) else { return }
        try? await Task.sleep(for: .seconds(20))
      }
    }
  }

  private func content(_ s: Session) -> some View {
    let totals = StrengthStats.totals(s)
    let records = StrengthStats.records(s, history: model.book.sessions)
    return VStack(alignment: .leading, spacing: 20) {
      VStack(alignment: .leading, spacing: 6) {
        Glyph(name: "workout", size: 26, colour: Palette.green)
          .frame(width: 54, height: 54).background(Circle().fill(Palette.green.opacity(0.16)))
        Text(kindLine(s)).font(.footnote.weight(.semibold)).foregroundStyle(Palette.green)
        Text(s.name).font(.title.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityIdentifier("summary.name")
        Text(timeLine(s)).font(.subheadline).foregroundStyle(Palette.quiet)
        Text(s.describedFrom != nil || Self.addedAfterwards(s)
             ? (s.healthWorkoutId == nil ? "Added afterwards in NavFit" : "Added afterwards in NavFit, with an Apple Health workout")
             : s.device == "watch" ? (s.healthWorkoutId == nil ? "Recorded with NavFit on your Apple Watch" : "Recorded with NavFit on your Apple Watch, saved to Apple Health")
             : s.healthWorkoutId == nil ? "Recorded in NavFit" : "Recorded in NavFit, with an Apple Health workout")
          .font(.footnote).foregroundStyle(Palette.quiet)
      }
      if !records.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          Text("Personal records").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
              ForEach(records) { recordCard($0) }
            }
            .padding(.vertical, 6).padding(.horizontal, 2)
          }
          .accessibilityIdentifier("summary.records")
        }
      }
      VStack(alignment: .leading, spacing: 10) {
        Text("Workout").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
        CardBox {
          Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 16) {
            if Self.addedAfterwards(s) {
              // Added afterwards: no set was timed, so the sets stand where the active time would.
              GridRow { figure("Sets", "\(totals.doneSets)", nil); figure("Total time", StrengthText.clock(totals.totalSeconds), nil) }
            } else {
              GridRow { figure("Active time", StrengthText.clock(totals.activeSeconds), nil); figure("Total time", StrengthText.clock(totals.totalSeconds), nil) }
            }
            GridRow { figure("Total reps", "\(totals.reps)", nil); figure("Total weight", StrengthText.whole(totals.kg), "kg") }
            if s.avgHeartRate == nil && s.energyKcal == nil && model.book.waitingForWatch(s, now: Date()) {
              GridRow {
                Text(s.device == "watch" ? "Saving to Apple Health. Keep NavFit open on both devices." : "Heart rate arrives when your Watch workout is saved.")
                  .font(.subheadline).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
                  .gridCellColumns(2)
                  .accessibilityIdentifier("summary.waitingForWatch")
              }
            } else if s.avgHeartRate != nil || s.energyKcal != nil {
              GridRow {
                figure("Average heart rate", s.avgHeartRate.map { "\(Int($0))" } ?? "–", "bpm")
                figure("Energy", s.energyKcal.map { "\(Int($0))" } ?? "–", "kcal")
              }
            }
            if let effort = s.effort {
              GridRow { figure("Effort", "\(effort)", StrengthText.effort(effort).word.lowercased()); Color.clear.frame(height: 1) }
            }
          }
        }
        if s.healthWorkoutId == nil && !model.book.waitingForWatch(s, now: Date()) {
          Text("Heart rate and energy appear here when an Apple Health workout (from your Watch) overlaps this one.")
            .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
        }
      }
      VStack(alignment: .leading, spacing: 10) {
        Text("Exercises").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
        ForEach(s.items) { item in exerciseCard(item, afterwards: Self.addedAfterwards(s)) }
      }
      VStack(spacing: 10) {
        Button { dismiss() } label: {
          Text("Done").font(.headline).foregroundStyle(Palette.page).frame(maxWidth: .infinity).frame(height: 52).background(Capsule().fill(Palette.ink))
        }
        .accessibilityIdentifier("summary.done")
        if let planId = s.planId, let plan = model.book.plan(planId), !plan.isDeleted {
          Button { planUpdated = model.updatePlan(from: s.id) } label: {
            Text(planUpdated ? "Plan updated" : "Update the plan with today's numbers")
              .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity).frame(height: 48)
              .background(Capsule().fill(Palette.card)).overlay(Capsule().strokeBorder(Palette.ink.opacity(0.1)))
          }
          .disabled(planUpdated)
          .accessibilityIdentifier("summary.updatePlan")
        }
      }
    }
    .padding(16)
    .frame(maxWidth: 760)
    .frame(maxWidth: .infinity)
  }

  /// The Apple Health workout's kind when the session holds one that is not strength training
  /// ("Cross training"), else "Strength training".
  private func kindLine(_ s: Session) -> String {
    guard let id = s.healthWorkoutId, let w = WorkoutModel.shared.workouts.first(where: { $0.id == id }), ![20, 50].contains(w.activity) else {
      return "Strength training"
    }
    return w.kind
  }

  /// Entered after the workout: no set carries a time.
  static func addedAfterwards(_ s: Session) -> Bool {
    let sets = s.items.flatMap(\.sets)
    return !sets.isEmpty && sets.allSatisfy { $0.startedAt == nil && $0.endedAt == nil }
  }

  private func timeLine(_ s: Session) -> String {
    let gb = StrengthText.gb
    let day = s.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(gb))
    let from = s.startedAt.formatted(.dateTime.hour().minute().locale(gb))
    let to = s.endedAt.map { $0.formatted(.dateTime.hour().minute().locale(gb)) } ?? "now"
    return "\(day) · \(from) to \(to)"
  }

  private func figure(_ label: String, _ value: String, _ unit: String?) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label).font(.footnote).foregroundStyle(Palette.quiet)
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Palette.ink)
        if let unit { Text(unit).font(.footnote.weight(.medium)).foregroundStyle(Palette.quiet) }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func recordCard(_ r: StrengthStats.Record) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Glyph(name: "record", size: 18, colour: Palette.gold).frame(width: 34, height: 34).background(Circle().fill(Palette.gold.opacity(0.16)))
      Text(r.exerciseName).font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1)
      Text(r.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 6) {
        Text(r.valueText).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
        Text(r.gainText).font(.caption.weight(.semibold)).foregroundStyle(Palette.green)
          .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Palette.green.opacity(0.14)))
      }
    }
    .padding(14)
    .frame(width: 190, height: 168, alignment: .topLeading)
    .cardSurface(radius: 18)
    .accessibilityElement(children: .combine)
  }

  private func exerciseCard(_ item: SessionItem, afterwards: Bool = false) -> some View {
    let kind = model.book.kind(of: item)
    return CardBox(padding: 14) {
      VStack(alignment: .leading, spacing: 8) {
        NavigationLink { ExerciseProgressView(exerciseId: item.exerciseId, name: item.exerciseName) } label: {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(item.exerciseName).font(.headline).foregroundStyle(Palette.ink)
              Text("\(Equipment.label(item.equipment)) · \(item.sets.filter(\.done).count) of \(item.sets.count) sets done")
                .font(.footnote).foregroundStyle(Palette.quiet)
            }
            Spacer()
            Glyph(name: "chevron-right", size: 14, colour: Palette.quiet)
          }
        }
        .buttonStyle(.plain)
        HStack {
          Text("SET").frame(width: 34, alignment: .leading)
          if kind == .weightReps { Text("KG").frame(maxWidth: .infinity) }
          Text(kind == .duration ? "TIME" : "REPS").frame(maxWidth: .infinity)
          if !afterwards { Text("REST").frame(maxWidth: .infinity) }
        }
        .font(.caption2.weight(.semibold)).foregroundStyle(Palette.quiet)
        ForEach(Array(item.sets.enumerated()), id: \.element.id) { j, set in
          HStack {
            Text(set.isWarmup ? "W" : "\(item.sets.prefix(j + 1).filter { !$0.isWarmup }.count)")
              .font(.subheadline.weight(.semibold)).foregroundStyle(set.isWarmup ? Palette.gold : Palette.ink).frame(width: 34, alignment: .leading)
            if kind == .weightReps { cell(set.done ? set.kg.map(StrengthText.kg) : nil) }
            cell(set.done ? (kind == .duration ? set.seconds.map(StrengthText.clock) : set.reps.map(String.init)) : nil)
            if !afterwards { cell(set.restTakenSeconds.map(StrengthText.clock)) }
          }
          .opacity(set.done ? 1 : 0.45)
        }
      }
    }
  }

  private func cell(_ text: String?) -> some View {
    Text(text ?? "–").font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Palette.ink)
      .frame(maxWidth: .infinity).frame(height: 32)
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.well))
  }
}

// MARK: - Progress of one exercise

/// The best set and the volume of each workout with this exercise, over time, with a thumb to run along.
struct ExerciseProgressView: View {
  let exerciseId: String
  let name: String
  var model = StrengthModel.shared
  @State private var selected: String?
  @State private var scrubbing = false
  @State private var showVolume = false

  /// Local calendar days as "yyyy-mm-dd" keys, the form the chart thumb works in.
  private static func key(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }

  var body: some View {
    let points = StrengthStats.progress(exerciseId, sessions: model.book.sessions)
    // One point a day: the best of that day.
    var byDay: [String: StrengthStats.ProgressPoint] = [:]
    for p in points {
      let k = Self.key(p.date)
      if let old = byDay[k] { byDay[k] = showVolume ? (p.volume > old.volume ? p : old) : (p.best > old.best ? p : old) } else { byDay[k] = p }
    }
    let days = byDay.keys.sorted()
    let usesWeight = points.contains { $0.volume > 0 }
    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if days.isEmpty {
          CardBox { Text("No finished workout with \(name) yet. Its best set and volume will show here.").font(.subheadline).foregroundStyle(Palette.quiet) }
        } else {
          if usesWeight {
            Picker("Measure", selection: $showVolume) {
              Text("Best set").tag(false)
              Text("Volume").tag(true)
            }
            .pickerStyle(.segmented)
          }
          let latest = byDay[days.last!]!
          let shownDay = selected ?? days.last!
          let shown = byDay[shownDay]
          VStack(alignment: .leading, spacing: 2) {
            Text(headline(shown)).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Palette.ink)
            Text(shown.map { "\(HealthDraw.dayLabel(shownDay)) · \($0.bestText)" } ?? "\(HealthDraw.dayLabel(shownDay)) · no workout")
              .font(.subheadline).foregroundStyle(Palette.quiet)
          }
          .accessibilityElement(children: .combine)
          chart(byDay: byDay, days: days)
          Text(showVolume
               ? "Volume is weight times reps over the done sets of that workout."
               : (latest.volume > 0 ? "Best set is the estimated one-rep max of the strongest set (sets of 1 to 12 reps)." : "Best set is the most reps, or the longest hold."))
            .font(.caption).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
          VStack(alignment: .leading, spacing: 8) {
            Text("Workouts").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
            ForEach(points.reversed()) { p in
              HStack {
                Text(p.date.formatted(.dateTime.day().month(.abbreviated).year().locale(StrengthText.gb))).foregroundStyle(Palette.quiet)
                Spacer()
                Text(p.bestText).foregroundStyle(Palette.ink)
                if p.volume > 0 { Text("· \(StrengthText.whole(p.volume)) kg").foregroundStyle(Palette.quiet) }
              }
              .font(.subheadline.monospacedDigit())
              .padding(.vertical, 4)
            }
          }
          .padding(16).cardSurface()
        }
      }
      .padding(16)
    }
    .scrollDisabled(scrubbing)
    .environment(\.chartScrubbing, $scrubbing)
    .background(Palette.page.ignoresSafeArea())
    .navigationTitle(name)
    .navigationBarTitleDisplayMode(.inline)
    .accessibilityIdentifier("progress.view")
  }

  private func value(_ p: StrengthStats.ProgressPoint) -> Double { showVolume ? p.volume : p.best }

  private func headline(_ p: StrengthStats.ProgressPoint?) -> String {
    guard let p else { return "–" }
    if showVolume { return StrengthText.whole(p.volume) + " kg" }
    if p.volume > 0 { return StrengthText.kg(p.best) + " kg" }
    return p.bestText
  }

  private func chart(byDay: [String: StrengthStats.ProgressPoint], days: [String]) -> some View {
    let first = days.first!, last = days.last!
    let span = max(1, Int((HealthDraw.date(last)!.timeIntervalSince(HealthDraw.date(first)!) / 86_400).rounded()))
    let lo = days.compactMap { byDay[$0].map(value) }.min() ?? 0
    let hi = days.compactMap { byDay[$0].map(value) }.max() ?? 1
    let pad = max(1, (hi - lo) * 0.2)
    return Chart {
      ForEach(days, id: \.self) { day in
        if let p = byDay[day] {
          LineMark(x: .value("Day", HealthDraw.date(day)!), y: .value("Value", value(p)))
            .foregroundStyle(Palette.green).interpolationMethod(.stepEnd).lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round))
          PointMark(x: .value("Day", HealthDraw.date(day)!), y: .value("Value", value(p))).foregroundStyle(Palette.green).symbolSize(30)
        }
      }
      if let selected, let date = HealthDraw.date(selected) {
        RuleMark(x: .value("Day", date)).foregroundStyle(Palette.ink.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
        if let p = byDay[selected] {
          PointMark(x: .value("Day", date), y: .value("Value", value(p))).foregroundStyle(Palette.ink).symbolSize(110)
        }
      }
    }
    .scrubbable($selected, first: first, last: last)
    .chartYScale(domain: max(0, lo - pad)...(hi + pad))
    .chartXScale(domain: HealthDraw.date(first)!.addingTimeInterval(-86_400 * Double(max(1, span / 20)))...HealthDraw.date(last)!.addingTimeInterval(86_400 * Double(max(1, span / 20))))
    .chartXAxis {
      AxisMarks(values: .automatic(desiredCount: 4)) { _ in
        AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
        AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(StrengthText.gb)).foregroundStyle(Palette.quiet)
      }
    }
    .chartYAxis {
      AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
        AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
        AxisValueLabel().foregroundStyle(Palette.quiet)
      }
    }
    .frame(height: 240)
    .padding(14)
    .cardSurface()
    #if targetEnvironment(simulator)
    .onAppear { if ScreenshotHook.open == "progress-scrub" { selected = days.count > 2 ? days[days.count - 3] : nil } }
    #endif
  }
}

// MARK: - Picking an exercise

/// The library: search by name, filter by muscle and equipment, or add a custom exercise.
struct ExercisePicker: View {
  /// Nil: the library to browse (a tap opens the exercise's progress).
  var onPick: ((String) -> Void)?
  var model = StrengthModel.shared
  @State private var text = ""
  @State private var muscle: Muscle?
  @State private var equipment: Equipment?
  @State private var addingCustom = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          filters
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        Section {
          Button { addingCustom = true } label: {
            Label { Text("New exercise") } icon: { Glyph(name: "plus", size: 16) }.foregroundStyle(Palette.ink)
          }
          .accessibilityIdentifier("picker.new")
          ForEach(ExerciseLibrary.search(text, muscle: muscle, equipment: equipment, custom: model.book.customExercises), id: \.id) { ex in
            row(ex)
          }
        }
        .listRowBackground(Palette.card)
      }
      .scrollContentBackground(.hidden)
      .background(Palette.page.ignoresSafeArea())
      .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
      .navigationTitle(onPick == nil ? "Exercises" : "Add exercise")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if onPick != nil {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        }
      }
      .sheet(isPresented: $addingCustom) {
        CustomExerciseForm(start: text) { id in
          addingCustom = false
          onPick?(id)
        }
      }
    }
  }

  private var filters: some View {
    VStack(alignment: .leading, spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          chip("All muscles", muscle == nil) { muscle = nil }
          ForEach(Muscle.allCases, id: \.self) { m in chip(m.label, muscle == m) { muscle = muscle == m ? nil : m } }
        }
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          chip("All equipment", equipment == nil) { equipment = nil }
          ForEach(Equipment.allCases, id: \.self) { e in chip(e.label, equipment == e) { equipment = equipment == e ? nil : e } }
        }
      }
    }
    .padding(.vertical, 6)
  }

  private func chip(_ label: String, _ on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(label).font(.footnote.weight(.medium)).foregroundStyle(on ? Palette.page : Palette.ink)
        .padding(.horizontal, 12).frame(height: 32)
        .background(Capsule().fill(on ? Palette.ink : Palette.card))
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder
  private func row(_ ex: Exercise) -> some View {
    let label = HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(ex.name).font(.body).foregroundStyle(Palette.ink)
        Text(([Equipment.label(ex.equipment)] + ex.primary.compactMap { Muscle(rawValue: $0)?.label }).joined(separator: " · ")
             + (ex.custom == true ? " · your own" : ""))
          .font(.footnote).foregroundStyle(Palette.quiet)
      }
      Spacer()
    }
    .contentShape(Rectangle())
    if let onPick {
      Button { onPick(ex.id) } label: { label }
        .buttonStyle(.plain)
        .accessibilityIdentifier("exercise.\(ex.id)")
    } else {
      NavigationLink { ExerciseProgressView(exerciseId: ex.id, name: ex.name) } label: { label }
        .swipeActions {
          if ex.custom == true { Button("Delete", role: .destructive) { model.deleteCustom(ex.id) } }
        }
    }
  }
}

/// A custom exercise: name, equipment, main muscles and what it records.
struct CustomExerciseForm: View {
  var start = ""
  let onSave: (String) -> Void
  var model = StrengthModel.shared
  @State private var name = ""
  @State private var equipment = Equipment.barbell
  @State private var primary: Set<Muscle> = []
  @State private var kind = ExerciseKind.weightReps
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        TextField("Name", text: $name).accessibilityIdentifier("custom.name")
        Picker("Equipment", selection: $equipment) { ForEach(Equipment.allCases, id: \.self) { Text($0.label).tag($0) } }
        Picker("Records", selection: $kind) {
          Text("Weight and reps").tag(ExerciseKind.weightReps)
          Text("Reps only").tag(ExerciseKind.reps)
          Text("Time").tag(ExerciseKind.duration)
        }
        Section("Main muscles") {
          ForEach(Muscle.allCases, id: \.self) { m in
            Button { if primary.contains(m) { primary.remove(m) } else { primary.insert(m) } } label: {
              HStack { Text(m.label).foregroundStyle(Palette.ink); Spacer(); if primary.contains(m) { Glyph(name: "tick", size: 16, colour: Palette.green) } }
            }
          }
        }
      }
      .navigationTitle("New exercise")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            let id = model.saveCustom(name: name, equipment: equipment, primary: Muscle.allCases.filter(primary.contains), secondary: [], kind: kind)
            onSave(id)
            dismiss()
          }
          .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || primary.isEmpty)
        }
      }
      .onAppear { if name.isEmpty { name = start } }
    }
  }
}
