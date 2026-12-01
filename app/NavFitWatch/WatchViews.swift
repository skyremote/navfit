import SwiftUI
import WatchKit

// MARK: - Up next

/// The start list: an empty workout, then the user's plans (sent ahead by the iPhone, so it works without it).
struct StartList: View {
  var model = WatchModel.shared

  var body: some View {
    NavigationStack {
      List {
        Section {
          Button { model.startAlone(plan: nil) } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text("Empty workout").font(.headline)
              Text("Add exercises on your iPhone").font(.footnote).foregroundStyle(Tone.quiet)
            }
            .padding(.vertical, 4)
          }
          .accessibilityIdentifier("start.empty")
          ForEach(model.plans, id: \.id) { plan in
            Button { model.startAlone(plan: plan.id) } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text(plan.name).font(.headline).lineLimit(2)
                Text(Self.facts(plan)).font(.footnote).foregroundStyle(Tone.quiet)
              }
              .padding(.vertical, 4)
            }
            .listItemTint(Tone.green.opacity(0.35))
          }
        } header: {
          Text("Up next")
        } footer: {
          if model.plans.isEmpty {
            Text("Your plans arrive from NavFit on your iPhone.")
          }
        }
      }
      .navigationTitle("NavFit")
    }
  }

  static func facts(_ plan: Plan) -> String {
    let sets = plan.items.reduce(0) { $0 + $1.sets.count }
    let ex = plan.items.count
    return "\(ex) \(ex == 1 ? "exercise" : "exercises") · \(sets) \(sets == 1 ? "set" : "sets")"
  }
}

// MARK: - 3, 2, 1

struct CountdownView: View {
  let until: Date

  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.25)) { context in
      let left = max(1, Int(until.timeIntervalSince(context.date).rounded(.up)))
      VStack(spacing: 6) {
        Text("\(min(3, left))")
          .font(.system(size: 88, weight: .bold, design: .rounded)).foregroundStyle(Tone.green)
          .contentTransition(.numericText(countsDown: true))
        Text("Strength workout").font(.footnote).foregroundStyle(Tone.quiet)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}

// MARK: - The workout's three pages

/// Swipe between: left, end, pause and skip; middle, the set loop; right, time, heart rate and energy.
struct WorkoutPages: View {
  /// Screenshots: `-NavFitWatchScreen alwayson` draws the Always On face.
  static var fixtureAlwaysOn: Bool {
    #if targetEnvironment(simulator)
    UserDefaults.standard.string(forKey: "NavFitWatchScreen") == "alwayson"
    #else
    false
    #endif
  }

  var model = WatchModel.shared
  @State private var page = 1
  @Environment(\.isLuminanceReduced) private var dimmed

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      if dimmed || Self.fixtureAlwaysOn {
        AlwaysOnView(now: context.date)
      } else {
        TabView(selection: $page) {
          ControlsPage().tag(0)
          SetLoopPage(now: context.date).tag(1)
          MetricsPage(now: context.date).tag(2)
        }
        .tabViewStyle(.page)
      }
    }
    .onAppear {
      #if targetEnvironment(simulator)
      page = WatchModel.fixturePage
      #endif
    }
  }
}

/// The timer in the top corner for each state: the set's own time, the rest left, or the rest over.
func cornerTimer(_ state: SetLoop.State, session: Session?, now: Date) -> (text: String, colour: Color) {
  switch state {
  case .running(_, let since):
    return (StrengthText.clock(Int(now.timeIntervalSince(since))), Tone.accent(state))
  case .resting(let rest, _), .saving(_, let rest?):
    return (StrengthText.clock(max(0, rest.left(now))), rest.isOver(now) ? Tone.accent(.overrun(rest, next: nil)) : Tone.accent(.resting(rest, next: nil)))
  case .overrun(let rest, _):
    return ("+" + StrengthText.clock(-rest.left(now)), Tone.accent(state))
  default:
    return (StrengthText.clock(session?.elapsed(now) ?? 0), Tone.quiet)
  }
}

// MARK: The set loop

struct SetLoopPage: View {
  var model = WatchModel.shared
  let now: Date

  var body: some View {
    let state = model.state(now)
    let timer = cornerTimer(state, session: model.session, now: now)
    NavigationStack {
      ZStack {
        Tone.background(state).ignoresSafeArea()
        if case .saving(let ref, _) = state, let s = model.session {
          SaveSetView(ref: ref, session: s)
        } else {
          loopBody(state)
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          HStack(spacing: 3) {
            if case .resting = state { Glyph(name: "rest", size: 11, colour: timer.colour) }
            if case .overrun = state { Glyph(name: "rest", size: 11, colour: timer.colour) }
            Text(timer.text).font(.system(.footnote, design: .rounded).weight(.semibold)).monospacedDigit().foregroundStyle(timer.colour)
          }
          .accessibilityIdentifier("loop.timer")
        }
      }
    }
    .animation(.easeOut(duration: 0.25), value: state.name)
    .accessibilityIdentifier("loop.\(state.name)")
  }

  @ViewBuilder
  private func loopBody(_ state: SetLoop.State) -> some View {
    switch state {
    case .ready(let ref), .running(let ref, _):
      setCard(ref: ref, caption: nil, state: state)
    case .resting(_, let next?), .overrun(_, let next?):
      setCard(ref: next, caption: "Up next", state: state)
    case .resting(_, nil), .overrun(_, nil), .complete:
      message(title: "Every set is done", line: "Swipe right and hold to end.", state: state)
    case .empty:
      message(title: "An empty workout", line: "Add exercises on your iPhone. Time and heart rate are recording.", state: state)
    case .ended:
      message(title: "Workout ended", line: "", state: state)
    case .saving:
      EmptyView()
    }
  }

  private func setCard(ref: SetRef, caption: String?, state: SetLoop.State) -> some View {
    let s = model.session!
    let set = s.set(ref)
    let running: Bool = if case .running = state { true } else { false }
    return VStack(alignment: .leading, spacing: 1) {
      if let caption {
        Text(caption.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(Tone.quiet)
      }
      Text(s.items[ref.item].exerciseName).font(.system(size: 17, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
      HStack(spacing: 4) {
        if set?.isWarmup == true {
          Text("W").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
            .frame(width: 16, height: 16).background(Circle().fill(Tone.gold))
        }
        Text(s.setLabel(ref)).font(.system(size: 13, weight: .medium)).foregroundStyle(Tone.quiet)
      }
      Spacer(minLength: 2)
      HeartLine(bpm: model.heartRate, size: 16)
      HStack(alignment: .bottom) {
        Text(s.targetText(ref)).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
          .lineLimit(1).minimumScaleFactor(0.6)
          .accessibilityIdentifier("loop.target")
        Spacer(minLength: 4)
        Button { model.perform(running ? .tick : .play) } label: {
          ZStack {
            Circle().fill(running ? Color.white : Tone.green)
            Glyph(name: running ? "tick" : "play", size: 24, colour: running ? .black : .white).offset(x: running ? 0 : 2)
          }
          .frame(width: 54, height: 54)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(running ? "Finish set" : "Start set")
        .accessibilityIdentifier("loop.button")
      }
    }
    .padding(.horizontal, 4)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private func message(title: String, line: String, state: SetLoop.State) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.headline)
      if !line.isEmpty { Text(line).font(.footnote).foregroundStyle(Tone.quiet).fixedSize(horizontal: false, vertical: true) }
      Spacer(minLength: 2)
      HeartLine(bpm: model.heartRate, size: 16)
    }
    .padding(.horizontal, 4)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

/// "Save set": reps and weight (or seconds), each with minus and plus and the Digital Crown, then Save.
/// The rest behind it is already counting in the corner.
struct SaveSetView: View {
  var model = WatchModel.shared
  let ref: SetRef
  let session: Session
  @State private var crown = 0.0
  @State private var lastCrown = 0.0

  var body: some View {
    let draft = model.loop.draft
    let timed = draft?.seconds != nil && draft?.reps == nil
    VStack(spacing: 5) {
      Text("Save set").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tone.quiet)
        .frame(maxWidth: .infinity, alignment: .leading)
      if timed {
        row(.seconds, text: StrengthText.clock(draft?.seconds ?? 0), unit: "")
      } else {
        row(.reps, text: draft?.reps.map(String.init) ?? "–", unit: "reps")
        row(.kg, text: draft?.kg.map(StrengthText.kg) ?? "–", unit: "kg")
      }
      Button { model.perform(.save) } label: {
        Text("Save").font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 34)
      }
      .buttonStyle(.borderedProminent)
      .tint(Tone.green)
      .accessibilityIdentifier("save.save")
    }
    .padding(.horizontal, 2)
    .focusable()
    .digitalCrownRotation($crown, from: -10_000, through: 10_000, by: 1, sensitivity: .low, isContinuous: true, isHapticFeedbackEnabled: true)
    .onChange(of: crown) { _, value in
      let steps = Int((value - lastCrown).rounded())
      guard steps != 0 else { return }
      lastCrown += Double(steps)
      model.perform(.crown(steps))
    }
  }

  private func row(_ field: SetLoop.Field, text: String, unit: String) -> some View {
    let focused = model.loop.draft?.focus == field
    return HStack(spacing: 5) {
      stepButton("minus", field: field, up: false)
      Button { model.perform(.focus(field)) } label: {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
          Text(text).font(.system(size: 19, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
          if !unit.isEmpty { Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.quiet) }
        }
        .frame(maxWidth: .infinity).frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Tone.well))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(focused ? Tone.green : .clear, lineWidth: 2))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("save.\(field)")
      stepButton("plus", field: field, up: true)
    }
  }

  private func stepButton(_ glyph: String, field: SetLoop.Field, up: Bool) -> some View {
    Button { model.perform(.step(field, up: up)) } label: {
      Glyph(name: glyph, size: 14).frame(width: 30, height: 38)
        .background(Circle().fill(Tone.well))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(up ? "More" : "Less")
  }
}

// MARK: Time, heart rate and energy

struct MetricsPage: View {
  var model = WatchModel.shared
  let now: Date

  var body: some View {
    let zone = HeartZone.zone(model.heartRate)
    VStack(alignment: .leading, spacing: 6) {
      Text(StrengthText.clock(model.session?.elapsed(now) ?? 0))
        .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Tone.green)
        .accessibilityIdentifier("metrics.elapsed")
      HeartLine(bpm: model.heartRate, size: 22)
      HStack(spacing: 3) {
        ForEach(1...5, id: \.self) { z in
          Capsule().fill(Tone.zone(z).opacity(zone == z ? 1 : 0.28)).frame(height: zone == z ? 9 : 6)
        }
      }
      .frame(height: 9)
      Text(zone.map { "Zone \($0) · \(HeartZone.name($0))" } ?? "Zone shows with the first reading")
        .font(.system(size: 12, weight: .medium)).foregroundStyle(zone.map(Tone.zone) ?? Tone.quiet)
      HStack(spacing: 4) {
        Glyph(name: "energy", size: 14, colour: Tone.gold)
        Text(model.energy.map { "\(Int($0.rounded()))" } ?? "–").font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
        Text("kcal active").font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.quiet)
      }
      if model.paused {
        Text("Paused").font(.footnote.weight(.semibold)).foregroundStyle(Tone.gold)
      }
    }
    .padding(.horizontal, 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }
}

// MARK: End, pause, skip

struct ControlsPage: View {
  var model = WatchModel.shared
  @State private var holding = false

  var body: some View {
    VStack(spacing: 8) {
      HoldToEnd { model.screen = .effort }
      HStack(spacing: 8) {
        Button { model.togglePause() } label: {
          VStack(spacing: 3) {
            Glyph(name: model.paused ? "play" : "pause", size: 18)
            Text(model.paused ? "Resume" : "Pause").font(.system(size: 12, weight: .medium))
          }
          .frame(maxWidth: .infinity).frame(height: 56)
          .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tone.well))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("controls.pause")
        Button { model.perform(.skipExercise) } label: {
          VStack(spacing: 3) {
            Glyph(name: "skip", size: 18)
            Text("Skip exercise").font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
          }
          .frame(maxWidth: .infinity).frame(height: 56)
          .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tone.well))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("controls.skip")
      }
    }
    .padding(.horizontal, 4)
  }
}

/// A press of about two seconds ends the workout; the ring fills while the finger stays down.
struct HoldToEnd: View {
  let onEnd: () -> Void
  @State private var pressing = false

  var body: some View {
    HStack(spacing: 8) {
      ZStack {
        Circle().stroke(Tone.over.opacity(0.3), lineWidth: 4)
        Circle().trim(from: 0, to: pressing ? 1 : 0).stroke(Tone.over, style: StrokeStyle(lineWidth: 4, lineCap: .round))
          .rotationEffect(.degrees(-90))
          .animation(pressing ? .linear(duration: 2) : .easeOut(duration: 0.2), value: pressing)
        Glyph(name: "stop", size: 14, colour: Tone.over)
      }
      .frame(width: 34, height: 34)
      Text("Hold to end").font(.system(size: 16, weight: .semibold)).foregroundStyle(Tone.over)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10)
    .frame(maxWidth: .infinity).frame(height: 58)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tone.over.opacity(0.16)))
    .contentShape(Rectangle())
    .onLongPressGesture(minimumDuration: 2, maximumDistance: 30) {
      WKInterfaceDevice.current().play(.stop)
      onEnd()
    } onPressingChanged: { pressing = $0 }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Hold to end the workout")
    .accessibilityIdentifier("controls.end")
    .accessibilityAction { onEnd() }
  }
}

// MARK: Always On

/// With the wrist down: the timer and the heart rate, large and dim.
struct AlwaysOnView: View {
  var model = WatchModel.shared
  let now: Date

  var body: some View {
    let state = model.state(now)
    let timer = cornerTimer(state, session: model.session, now: now)
    VStack(alignment: .leading, spacing: 6) {
      Text(label(state)).font(.system(size: 13, weight: .medium)).foregroundStyle(Tone.quiet)
      Text(timer.text).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(timer.colour.opacity(0.85))
      HeartLine(bpm: model.heartRate, size: 22).opacity(0.85)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .padding(.horizontal, 6)
  }

  private func label(_ state: SetLoop.State) -> String {
    switch state {
    case .running: "Set"
    case .resting, .saving: "Rest"
    case .overrun: "Rest over"
    default: "Workout"
    }
  }
}

// MARK: - Finishing

/// "How was it?": 1 to 10 on the Digital Crown, with a word for each step, then save.
struct EffortDial: View {
  let onSave: (Int) -> Void
  let onBack: () -> Void
  @State private var value = 5.0

  var body: some View {
    let v = Int(value.rounded())
    let words = StrengthText.effort(v)
    VStack(spacing: 3) {
      ZStack {
        Circle().trim(from: 0.125, to: 0.875).stroke(Tone.well, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(90))
        Circle().trim(from: 0.125, to: 0.125 + 0.75 * Double(v - 1) / 9)
          .stroke(colour(v), style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(90))
        Text("\(v)").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(colour(v))
          .contentTransition(.numericText())
          .accessibilityIdentifier("effort.value")
      }
      .frame(width: 84, height: 84)
      Text(words.word).font(.system(size: 15, weight: .semibold))
      HStack(spacing: 6) {
        Button(action: onBack) { Glyph(name: "close", size: 14).frame(width: 40, height: 34) }
          .buttonStyle(.bordered)
          .accessibilityLabel("Back to the workout")
        Button { onSave(v) } label: {
          Text("Save").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 34)
        }
        .buttonStyle(.borderedProminent).tint(Tone.green)
        .accessibilityIdentifier("effort.save")
      }
    }
    .focusable()
    .digitalCrownRotation($value, from: 1, through: 10, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
    .toolbar {
      ToolbarItem(placement: .topBarLeading) {
        Text("How was it?").font(.system(.footnote).weight(.semibold)).foregroundStyle(Tone.quiet)
      }
    }
  }

  private func colour(_ v: Int) -> Color { v <= 3 ? Tone.blue : v <= 6 ? Tone.gold : Tone.over }
}

struct SavingView: View {
  var body: some View {
    VStack(spacing: 10) {
      ProgressView().tint(Tone.green)
      Text("Saving the workout").font(.headline)
      Text("Keep NavFit open on both devices.").font(.footnote).foregroundStyle(Tone.quiet).multilineTextAlignment(.center)
    }
    .padding(.horizontal, 6)
  }
}

struct SummaryView: View {
  let summary: WatchModel.WatchSummary
  let onDone: () -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        Text(summary.saved ? "Saved to Apple Health" : "Workout ended").font(.system(size: 13, weight: .semibold)).foregroundStyle(Tone.green)
        fact("Time", StrengthText.clock(summary.seconds), glyph: "exercise", colour: Tone.green)
        fact("Sets", "\(summary.sets)", glyph: "workout", colour: Tone.green)
        fact("Average heart rate", summary.heartRate.map { "\(Int($0.rounded())) bpm" } ?? "–", glyph: "heart", colour: Tone.over)
        fact("Active energy", summary.energy.map { "\(Int($0.rounded())) kcal" } ?? "–", glyph: "energy", colour: Tone.gold)
        Text("The full summary is on your iPhone.").font(.footnote).foregroundStyle(Tone.quiet)
        Button("Done", action: onDone).buttonStyle(.borderedProminent).tint(Tone.green)
          .accessibilityIdentifier("summary.done")
      }
      .padding(.horizontal, 4)
    }
  }

  private func fact(_ label: String, _ value: String, glyph: String, colour: Color) -> some View {
    HStack(spacing: 8) {
      Glyph(name: glyph, size: 16, colour: colour)
      VStack(alignment: .leading, spacing: 0) {
        Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(Tone.quiet)
        Text(value).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
      }
    }
    .accessibilityElement(children: .combine)
  }
}
