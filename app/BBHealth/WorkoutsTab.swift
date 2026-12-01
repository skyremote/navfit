import SwiftUI

/// Strength workouts and Apple Health workouts: start a workout, the plans, the exercise library, and
/// one History list holding NavFit sessions and Health workouts together by date.
struct WorkoutsTab: View {
  var model = WorkoutModel.shared
  @Bindable var strength = StrengthModel.shared
  @State private var planShown: PlanTarget?
  @State private var newPlan: Plan?
  /// Screenshots only: opens the bench press's progress page.
  @State private var progressShown = false
  /// A past workout's page: an Apple Health workout, or a description without one.
  @State private var pastShown: PastPage?
  @State private var reviewing: ReviewTarget?
  @State private var loggingPast = false

  struct PlanTarget: Identifiable { var id: String }
  struct PastPage: Hashable { var healthId: String?; var descriptionId: String? }

  var body: some View {
    let history = StrengthStats.history(sessions: strength.book.sessions, workouts: model.workouts, descriptions: strength.book.descriptions)
    return NavigationStack {
      ScrollViewReader { scroller in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 12) {
            header(history)
            startCard
            heading("Plans") {
              Button { newPlan = PlanEditor.blank() } label: {
                HStack(spacing: 4) { Glyph(name: "plus", size: 14); Text("New plan") }.font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
              }
              .accessibilityIdentifier("plans.new")
            }
            if strength.book.livePlans.isEmpty {
              CardBox {
                Text("No plans yet. A plan is a list of exercises and sets to follow; start one and its numbers are filled in for you.")
                  .font(.subheadline).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
              }
            }
            ForEach(strength.book.livePlans, id: \.id) { planRow($0) }
            NavigationLink { ExercisePicker(onPick: nil) } label: {
              CardBox(padding: 14) {
                HStack(spacing: 12) {
                  Glyph(name: "progress", size: 20, colour: Palette.green)
                    .frame(width: 40, height: 40).background(Circle().fill(Palette.green.opacity(0.16)))
                  VStack(alignment: .leading, spacing: 2) {
                    Text("Exercises and progress").font(.headline).foregroundStyle(Palette.ink)
                    Text("\(ExerciseLibrary.all.count + strength.book.customExercises.count) exercises, your best sets over time").font(.footnote).foregroundStyle(Palette.quiet)
                  }
                  Spacer()
                  Glyph(name: "chevron-right", size: 14, colour: Palette.quiet)
                }
              }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("workouts.library")
            heading("History") { EmptyView() }.id("history")
            if model.loaded && history.isEmpty { emptyCard }
            ForEach(history) { row in
              switch row {
              case .session(let s, let health): sessionRow(s, health: health)
              case .health(let w, let described): healthRow(w, described: described)
              case .described(let d): describedRow(d)
              }
            }
          }
          .padding(.horizontal, 16)
          .padding(.bottom, 32)
          .frame(maxWidth: 760)
          .frame(maxWidth: .infinity)
        }
        #if targetEnvironment(simulator)
        .task {
          guard let open = ScreenshotHook.open, ["history", "describe-working", "describe-history"].contains(open) else { return }
          try? await Task.sleep(for: .milliseconds(open == "describe-history" ? 7000 : 1500))
          scroller.scrollTo("history", anchor: .top)
        }
        #endif
      }
      .refreshable {
        await model.load()
        await strength.refresh()
      }
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle("Workouts")
      .toolbarBackground(Palette.page, for: .navigationBar)
      .navigationDestination(isPresented: $progressShown) { ExerciseProgressView(exerciseId: "ex.bench-press-barbell", name: "Bench Press") }
      .navigationDestination(item: $pastShown) { PastWorkoutPage(healthId: $0.healthId, descriptionId: $0.descriptionId) }
    }
    .sheet(item: $reviewing) { r in
      DescribeReview(descriptionId: r.id) { _ in reviewing = nil }.environment(\.locale, StrengthText.gb)
    }
    .sheet(isPresented: $loggingPast) {
      LogPastSheet { _ in loggingPast = false }.environment(\.locale, StrengthText.gb)
    }
    // A picture or PDF opened in NavFit from another app.
    .sheet(item: $strength.shared) { file in
      LogPastSheet(shared: [file.data]) { _ in strength.shared = nil }.environment(\.locale, StrengthText.gb)
    }
    .sheet(item: $planShown) { PlanSheet(planId: $0.id).presentationDetents([.large]) }
    .sheet(item: Binding(get: { newPlan.map { PlanTarget(id: $0.id) } }, set: { if $0 == nil { newPlan = nil } })) { _ in
      if let newPlan { PlanEditor(plan: newPlan) }
    }
    .task {
      await model.load()
      // Opening Workouts (and History with it) pairs late Watch workouts first, then syncs.
      Task { await strength.refresh() }
      #if targetEnvironment(simulator)
      if ScreenshotHook.open == "plan", let first = strength.book.livePlans.first(where: { $0.name == "Push day" }) {
        try? await Task.sleep(for: .milliseconds(500))
        planShown = PlanTarget(id: first.id)
      }
      if ScreenshotHook.open?.hasPrefix("progress") == true { progressShown = true }
      if ScreenshotHook.open == "summary", let s = strength.book.finished.first {
        try? await Task.sleep(for: .milliseconds(500))
        strength.summaryFor = .init(id: s.id, justFinished: true)
      }
      if let open = ScreenshotHook.open, open.hasPrefix("describe"), let w = model.workouts.first {
        switch open {
        case "describe-working": strength.describe(DescribeCanned.sampleWords, target: .health(w))
        case "describe-review": if let id = await DescribeCanned.seed(w) { reviewing = ReviewTarget(id: id) }
        case "describe-saved": if let sid = await DescribeCanned.seedSaved(w) { strength.summaryFor = .init(id: sid, justFinished: false) }
        case "describe-history": _ = await DescribeCanned.seedSaved(w)
        default:
          try? await Task.sleep(for: .milliseconds(500))
          pastShown = PastPage(healthId: w.id)
        }
      }
      // "shared": as if Files had opened the fixture picture in NavFit.
      if ScreenshotHook.open == "shared", let path = UserDefaults.standard.string(forKey: "NavFitInjectShared") {
        try? await Task.sleep(for: .milliseconds(500))
        strength.receiveShared(URL(fileURLWithPath: path))
      }
      if ScreenshotHook.open?.hasPrefix("logpast") == true {
        try? await Task.sleep(for: .milliseconds(500))
        loggingPast = true
      }
      #endif
      // A description still being worked out is looked for every few seconds while the app is open.
      strength.pollDescriptions()
    }
  }

  private func heading<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Palette.ink)
      Spacer()
      trailing()
    }
    .padding(.top, 10)
  }

  private func header(_ history: [StrengthStats.HistoryRow]) -> some View {
    var monday = Calendar.current
    monday.firstWeekday = 2
    let week = monday.dateInterval(of: .weekOfYear, for: Date())
    var count = 0
    var minutes = 0.0
    for row in history where week?.contains(row.date) == true {
      count += 1
      switch row {
      case .session(let s, _): minutes += Double(StrengthStats.totals(s).totalSeconds) / 60
      case .health(let w, _): minutes += w.minutes
      // Not saved yet: it counts for nothing.
      case .described: count -= 1
      }
    }
    return CardBox {
      HStack(spacing: 14) {
        Glyph(name: "tab-workouts", size: 24, colour: Palette.green)
          .frame(width: 48, height: 48).background(Circle().fill(Palette.green.opacity(0.16)))
        VStack(alignment: .leading, spacing: 2) {
          Text("This week").font(.footnote).foregroundStyle(Palette.quiet)
          HStack(alignment: .firstTextBaseline, spacing: 14) {
            figure(String(count), count == 1 ? "workout" : "workouts")
            figure(String(Int(minutes.rounded())), "min")
          }
        }
        Spacer()
      }
    }
  }

  @ViewBuilder
  private var startCard: some View {
    if let running = strength.running {
      Button { strength.liveShown = true } label: {
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Workout under way").font(.footnote.weight(.semibold)).foregroundStyle(LiveColour.set)
            Text(running.name).font(.headline).foregroundStyle(Palette.ink)
          }
          Spacer()
          TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(StrengthText.clock(running.elapsed(ctx.date))).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
          }
          Glyph(name: "chevron-right", size: 14, colour: Palette.quiet)
        }
        .padding(16).cardSurface()
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LiveColour.set.opacity(0.7), lineWidth: 1.5))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("workouts.resume")
    } else {
      HStack(spacing: 10) {
        Button { strength.start(plan: nil) } label: {
          HStack(spacing: 10) {
            Glyph(name: "play", size: 18, colour: Palette.page)
            Text("Start workout").font(.headline)
          }
          .foregroundStyle(Palette.page).frame(maxWidth: .infinity).frame(height: 56)
          .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.ink))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workouts.start")
        Button { loggingPast = true } label: {
          HStack(spacing: 8) {
            Glyph(name: "last-time", size: 17, colour: Palette.ink)
            Text("Log a past workout").font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading).lineLimit(2)
          }
          .foregroundStyle(Palette.ink).padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 56)
          .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
          .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.ink.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("workouts.logPast")
      }
      Text("Start an empty workout and add exercises as you go, or log one you did without NavFit. Or open a plan below.")
        .font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
    }
  }

  private func planRow(_ plan: Plan) -> some View {
    let sets = plan.items.reduce(0) { $0 + $1.sets.count }
    return Button { planShown = PlanTarget(id: plan.id) } label: {
      CardBox(padding: 14) {
        HStack(spacing: 12) {
          Glyph(name: "plan", size: 20, colour: Palette.green)
            .frame(width: 40, height: 40).background(Circle().fill(Palette.green.opacity(0.16)))
          VStack(alignment: .leading, spacing: 2) {
            Text(plan.name).font(.headline).foregroundStyle(Palette.ink)
            Text("\(plan.items.count) \(plan.items.count == 1 ? "exercise" : "exercises") · \(sets) sets").font(.footnote).foregroundStyle(Palette.quiet)
            Text(plan.items.prefix(3).map(\.exerciseName).joined(separator: ", ") + (plan.items.count > 3 ? "…" : ""))
              .font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1)
          }
          Spacer()
          Glyph(name: "chevron-right", size: 14, colour: Palette.quiet)
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("plan.row")
  }

  private func figure(_ value: String, _ unit: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      Text(value).font(.system(size: 28, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink).monospacedDigit()
      Text(unit).font(.footnote.weight(.medium)).foregroundStyle(Palette.quiet)
    }
  }

  private var emptyCard: some View {
    CardBox {
      VStack(alignment: .leading, spacing: 10) {
        Text(model.problem ?? "No workouts in the last 90 days.").font(.subheadline).foregroundStyle(Palette.ink)
        Text("If you have workouts in Apple Health, NavFit may not have access to them yet.").font(.footnote).foregroundStyle(Palette.quiet)
        Button("Allow access") { Task { await model.allowAccess() } }.buttonStyle(.borderedProminent).tint(Palette.green)
      }
    }
  }

  private static func when(_ date: Date) -> String {
    date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(StrengthText.gb))
  }

  private func sessionRow(_ s: Session, health: WorkoutItem?) -> some View {
    let totals = StrengthStats.totals(s)
    var list: [(String, String)] = [("workout", "\(totals.doneSets) sets")]
    if totals.kg > 0 { list.append(("weight", StrengthText.whole(totals.kg) + " kg")) }
    if let hr = s.avgHeartRate { list.append(("resting-hr", "\(Int(hr)) bpm")) }
    if let kcal = s.energyKcal, list.count < 3 { list.append(("energy", "\(Int(kcal)) kcal")) }
    return Button { strength.summaryFor = .init(id: s.id, justFinished: false) } label: {
      CardBox(padding: 14) {
        HStack(alignment: .top, spacing: 12) {
          Glyph(name: "workout", size: 20, colour: Palette.green)
            .frame(width: 40, height: 40).background(Circle().fill(Palette.green.opacity(0.16)))
          VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
              Text(s.name).font(.headline).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
              Spacer(minLength: 6)
              Text(WorkoutNames.duration(Double(totals.totalSeconds) / 60)).font(.headline.monospacedDigit()).foregroundStyle(Palette.ink)
            }
            Text((health == nil ? "NavFit" : "NavFit with \(health!.app)") + " · " + Self.when(s.startedAt))
              .font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1).minimumScaleFactor(0.85)
            facts(list)
          }
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("history.session")
  }

  /// An Apple Health workout with no NavFit session: a tap opens its page ("Add what you did"), or the
  /// review when NavFit's answer is ready. While the user has described it, a line says how that is going.
  private func healthRow(_ workout: WorkoutItem, described: WorkoutDescription?) -> some View {
    Button {
      if let d = described, case .ready = d.phase { reviewing = ReviewTarget(id: d.id) } else { pastShown = PastPage(healthId: workout.id) }
    } label: {
      CardBox(padding: 14) {
        HStack(alignment: .top, spacing: 12) {
          Glyph(name: "workout", size: 20, colour: Palette.quiet)
            .frame(width: 40, height: 40).background(Circle().fill(Palette.ink.opacity(0.07)))
          VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
              Text(workout.kind).font(.headline).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
              Spacer(minLength: 6)
              Text(WorkoutNames.duration(workout.minutes)).font(.headline.monospacedDigit()).foregroundStyle(Palette.ink)
            }
            Text("\(workout.app) · \(Self.when(workout.start))")
              .font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1).minimumScaleFactor(0.85)
            facts(Self.facts(workout))
            if let described { status(described) }
          }
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("history.health")
  }

  /// A past workout the user described without an Apple Health workout, not saved yet.
  private func describedRow(_ d: WorkoutDescription) -> some View {
    Button {
      if case .ready = d.phase { reviewing = ReviewTarget(id: d.id) } else { pastShown = PastPage(descriptionId: d.id) }
    } label: {
      CardBox(padding: 14) {
        HStack(alignment: .top, spacing: 12) {
          Glyph(name: "workout", size: 20, colour: Palette.quiet)
            .frame(width: 40, height: 40).background(Circle().fill(Palette.ink.opacity(0.07)))
          VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
              Text(d.name ?? "Past workout").font(.headline).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
              Spacer(minLength: 6)
              Text(PastText.minutes(d.startedAt, d.endedAt)).font(.headline.monospacedDigit()).foregroundStyle(Palette.ink)
            }
            Text("Added afterwards · \(Self.when(d.startedAt))")
              .font(.footnote).foregroundStyle(Palette.quiet).lineLimit(1).minimumScaleFactor(0.85)
            status(d)
          }
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("history.described")
  }

  /// "Working it out...", "Ready to check", or the plain reason it failed.
  @ViewBuilder
  private func status(_ d: WorkoutDescription) -> some View {
    let waiting = strength.book.pending.describe.contains(d.id) && !strength.lastSyncWorked
    let sending = strength.book.pending.pictures.contains(d.id)
    HStack(spacing: 6) {
      switch d.phase {
      case .working:
        ProgressView().controlSize(.mini)
        Text(sending ? "Sending pictures..." : d.rowLine).foregroundStyle(Palette.ink.opacity(0.85))
      case .ready:
        Glyph(name: "tick", size: 13, colour: Palette.green)
        Text(d.rowLine).foregroundStyle(Palette.green)
      case .failed:
        Text(d.rowLine).foregroundStyle(LiveColour.over).lineLimit(2)
      }
    }
    .font(.footnote.weight(.semibold))
    .padding(.top, 2)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("history.describeStatus")
    if sending, strength.pictureProblem != nil {
      Text("Could not send the pictures yet. NavFit keeps them and tries again.").font(.caption).foregroundStyle(Palette.quiet)
    } else if waiting {
      Text("Not sent yet. It goes when the server answers.").font(.caption).foregroundStyle(Palette.quiet)
    }
  }

  @ViewBuilder
  private func facts(_ facts: [(String, String)]) -> some View {
    if !facts.isEmpty {
      HStack(spacing: 14) {
        ForEach(facts, id: \.1) { fact in
          HStack(spacing: 4) {
            Glyph(name: fact.0, size: 13, colour: Palette.quiet)
            Text(fact.1).font(.footnote.monospacedDigit()).foregroundStyle(Palette.ink.opacity(0.85)).lineLimit(1).fixedSize()
          }
        }
      }
      .padding(.top, 2)
    }
  }

  /// Active energy, distance and average heart rate, when Health has them.
  static func facts(_ workout: WorkoutItem) -> [(String, String)] {
    var out: [(String, String)] = []
    if let kcal = workout.energyKcal, kcal > 0 { out.append(("energy", "\(Int(kcal.rounded())) kcal")) }
    if let metres = workout.distanceMetres, metres > 0 {
      out.append(("distance", (metres / 1000).formatted(.number.precision(.fractionLength(metres < 10_000 ? 2 : 1)).locale(Locale(identifier: "en_GB"))) + " km"))
    }
    if let heart = workout.averageHeartRate { out.append(("resting-hr", "\(Int(heart.rounded())) bpm")) }
    return out
  }
}
