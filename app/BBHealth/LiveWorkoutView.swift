import SwiftUI

/// NavFit's own colours for the live workout, on top of the house palette.
enum LiveColour {
  /// A set running: a warm amber.
  static let set = Palette.gold
  /// Rest running over: a deep orange-red.
  static let over = Color(red: 0.86, green: 0.33, blue: 0.20)
  static let done = Palette.green
  static let link = Palette.blue
}

/// Screenshots in the simulator: `-NavFitOpen keypad` and the like open one part of a screen.
enum ScreenshotHook {
  static var open: String? {
    #if targetEnvironment(simulator)
    UserDefaults.standard.string(forKey: "NavFitOpen")
    #else
    nil
    #endif
  }
}

/// Which value the keypad is changing.
struct KeypadTarget: Equatable {
  enum Field: Equatable { case kg, reps, seconds }
  var ref: SetRef
  var field: Field
}

/// The workout as it happens: a big clock, one card per exercise with its sets, the rest between
/// sets, and a bar at the bottom for the set or rest under way.
struct LiveWorkoutView: View {
  var model = StrengthModel.shared
  @State private var path: [String] = []
  @State private var keypad: KeypadTarget?
  @State private var typed = ""
  @State private var lastTimeFor: LastTimeTarget?
  @State private var picking = false
  @State private var confirmDiscard = false
  @State private var renaming = false
  @State private var newName = ""

  struct LastTimeTarget: Identifiable { var id: String { exerciseId }; var exerciseId: String; var name: String }

  var body: some View {
    NavigationStack(path: $path) {
      Group {
        if let session = model.running {
          TimelineView(.periodic(from: .now, by: 1)) { context in
            screen(session, now: context.date)
          }
        } else {
          Color.clear.onAppear { model.liveShown = false }
        }
      }
      .navigationDestination(for: String.self) { _ in
        EffortView { effort in model.finish(effort: effort) }
      }
      .toolbar(.hidden, for: .navigationBar)
    }
    .sheet(item: $lastTimeFor) { target in
      LastTimeSheet(exerciseId: target.exerciseId, name: target.name, excluding: model.running?.id)
        .presentationDetents([.medium, .large])
    }
    .sheet(isPresented: $picking) {
      ExercisePicker { id in model.addExercise(id); picking = false }
    }
    .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
      Button("Discard workout", role: .destructive) { model.discard() }
    } message: { Text("The sets you have done in it will not be kept.") }
    .alert("Workout name", isPresented: $renaming) {
      TextField("Name", text: $newName)
      Button("Save") { model.rename(newName) }
      Button("Cancel", role: .cancel) {}
    }
    .task { await screenshotHooks() }
  }

  private func screenshotHooks() async {
    guard let open = ScreenshotHook.open, let s = model.running else { return }
    try? await Task.sleep(for: .milliseconds(600))
    switch open {
    case "keypad": keypad = KeypadTarget(ref: SetRef(item: 0, set: 4), field: .kg); typed = "82.5"
    case "lasttime": lastTimeFor = LastTimeTarget(exerciseId: s.items[0].exerciseId, name: s.items[0].exerciseName)
    case "effort": path = ["effort"]
    default: break
    }
  }

  // MARK: Screen

  private func screen(_ session: Session, now: Date) -> some View {
    let phase = session.phase
    let tint: Color? = switch phase {
    case .set: LiveColour.set.opacity(0.10)
    case .rest(let r, _): r.isOver(now) ? LiveColour.over.opacity(0.08) : LiveColour.link.opacity(0.07)
    default: nil
    }
    return ZStack(alignment: .bottom) {
      Palette.page.ignoresSafeArea()
      if let tint { tint.ignoresSafeArea().allowsHitTesting(false) }
      ScrollViewReader { scroller in
        ScrollView {
          VStack(spacing: 0) {
            header(session, now: now)
            if session.items.isEmpty { emptyCard }
            ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
              card(session, index: index, item: item, now: now).id(item.id)
              if index + 1 < session.items.count { linkButton(session, index: index) }
            }
            addExerciseButton.padding(.top, 18)
            Color.clear.frame(height: keypad == nil ? 120 : 340)
          }
          .padding(.horizontal, 16)
          .frame(maxWidth: 760)
          .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: keypad) { _, target in
          // Keep the row being typed into in view above the keypad.
          if let target, let set = session.set(target.ref) {
            withAnimation { scroller.scrollTo(set.id, anchor: UnitPoint(x: 0.5, y: 0.35)) }
          }
        }
      }
      // The strip behind the status bar, so scrolled cards never run under the clock.
      VStack(spacing: 0) {
        Color.clear.frame(height: 0)
          .background { ZStack { Palette.page; if let tint { tint } }.ignoresSafeArea(edges: .top) }
        Spacer()
      }
      .allowsHitTesting(false)
      if let keypad {
        Keypad(target: keypad, kind: model.book.kind(of: session.items[keypad.ref.item]), typed: $typed,
               onKey: { apply(session, $0) }, onNext: { next(session) }, onClose: { self.keypad = nil })
          .transition(.move(edge: .bottom))
      } else {
        bar(session, phase: phase, now: now).padding(.horizontal, 16).padding(.bottom, 8)
      }
    }
    .animation(.easeOut(duration: 0.25), value: keypad)
  }

  private func header(_ session: Session, now: Date) -> some View {
    HStack(alignment: .top) {
      VStack(alignment: .leading, spacing: 2) {
        Text(StrengthText.clock(session.elapsed(now)))
          .font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Palette.ink)
          .accessibilityIdentifier("live.clock")
        Button { newName = session.name; renaming = true } label: {
          Text(session.name).font(.subheadline.weight(.medium)).foregroundStyle(Palette.quiet)
        }
        .buttonStyle(.plain)
        watchLine(session, now: now).padding(.top, 4)
      }
      Spacer()
      Button { path = ["effort"] } label: {
        Text("Finish").font(.subheadline.weight(.semibold)).foregroundStyle(LiveColour.over)
          .padding(.horizontal, 18).frame(height: 38)
          .background(Capsule().fill(LiveColour.over.opacity(0.14)))
      }
      .accessibilityIdentifier("live.finish")
      Menu {
        Button("Rename") { newName = session.name; renaming = true }
        Button("Hide while it runs") { model.liveShown = false }
        Button("Discard workout", role: .destructive) { confirmDiscard = true }
      } label: {
        Glyph(name: "more", size: 18).frame(width: 38, height: 38).background(Circle().fill(Palette.card))
          .overlay(Circle().strokeBorder(Palette.ink.opacity(0.08)))
      }
      .accessibilityLabel("More")
      .accessibilityIdentifier("live.menu")
    }
    .padding(.top, 12).padding(.bottom, 14)
  }

  /// Live heart rate and energy from the Watch, or one quiet line when none is arriving (only with a
  /// Watch paired: without one the screen is as it was).
  @ViewBuilder
  private func watchLine(_ session: Session, now: Date) -> some View {
    let link = WatchLink.shared
    if let live = link.heartRate(for: session.id, now: now) {
      HStack(spacing: 14) {
        HStack(spacing: 5) {
          Glyph(name: "heart", size: 16, colour: LiveColour.over)
          Text(live.heartRate.map { "\(Int($0.rounded()))" } ?? "–").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
            .contentTransition(.numericText())
          Text("bpm").font(.footnote).foregroundStyle(Palette.quiet)
        }
        HStack(spacing: 5) {
          Glyph(name: "energy", size: 15, colour: Palette.gold)
          Text(live.energyKcal.map { "\(Int($0.rounded()))" } ?? "–").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
          Text("kcal").font(.footnote).foregroundStyle(Palette.quiet)
        }
        if live.paused { Text("Paused").font(.footnote.weight(.semibold)).foregroundStyle(Palette.gold) }
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("live.heart")
    } else if let line = link.hint(for: session.id, now: now) {
      HStack(spacing: 5) {
        Glyph(name: "watch", size: 14, colour: Palette.quiet)
        Text(line).font(.footnote).foregroundStyle(Palette.quiet)
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("live.watchHint")
    }
  }

  private var emptyCard: some View {
    CardBox {
      VStack(alignment: .leading, spacing: 6) {
        Text("An empty workout").font(.headline).foregroundStyle(Palette.ink)
        Text("Add the first exercise and its sets appear here. The clock is already running.")
          .font(.subheadline).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var addExerciseButton: some View {
    Button { picking = true } label: {
      HStack(spacing: 8) {
        Glyph(name: "plus", size: 16)
        Text("Add exercise").font(.headline)
      }
      .foregroundStyle(Palette.ink)
      .frame(maxWidth: .infinity).frame(height: 52)
      .cardSurface(radius: 16)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("live.addExercise")
  }

  // MARK: Exercise card

  private func card(_ session: Session, index: Int, item: SessionItem, now: Date) -> some View {
    let kind = model.book.kind(of: item)
    let linked = session.isLinked(index) || (index > 0 && session.isLinked(index - 1))
    return VStack(spacing: 0) {
      HStack(spacing: 12) {
        Glyph(name: "workout", size: 20, colour: Palette.green)
          .frame(width: 40, height: 40).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.green.opacity(0.14)))
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(item.exerciseName).font(.headline).foregroundStyle(Palette.ink).lineLimit(2)
            if linked { Glyph(name: "link", size: 14, colour: LiveColour.link) }
          }
          Text("\(Equipment.label(item.equipment)) · \(item.sets.count) \(item.sets.count == 1 ? "set" : "sets")\(session.isSkipped(index) ? " · skipped on the Watch" : "")")
            .font(.footnote).foregroundStyle(Palette.quiet)
        }
        Spacer()
        Menu {
          NavigationLink("Progress") { ExerciseProgressView(exerciseId: item.exerciseId, name: item.exerciseName) }
          Button("Remove exercise", role: .destructive) { model.removeItem(index) }
        } label: {
          Glyph(name: "more", size: 16).frame(width: 34, height: 34).background(Circle().fill(Palette.well))
        }
        .accessibilityLabel("Exercise options")
      }
      .padding(.bottom, 12)
      ForEach(Array(item.sets.enumerated()), id: \.element.id) { j, set in
        row(session, ref: SetRef(item: index, set: j), set: set, kind: kind, number: workNumber(item, j)).id(set.id)
        restPill(session, ref: SetRef(item: index, set: j), set: set, now: now)
      }
      HStack {
        Button { lastTimeFor = LastTimeTarget(exerciseId: item.exerciseId, name: item.exerciseName) } label: {
          Label { Text("Last time") } icon: { Glyph(name: "last-time", size: 15) }
            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, minHeight: 40)
        }
        .accessibilityIdentifier("live.lastTime.\(index)")
        Rectangle().fill(Palette.ink.opacity(0.1)).frame(width: 1, height: 20)
        Button { model.addSet(item: index) } label: {
          Label { Text("Add set") } icon: { Glyph(name: "plus", size: 15) }
            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, minHeight: 40)
        }
        .accessibilityIdentifier("live.addSet.\(index)")
      }
      .buttonStyle(.plain)
      .padding(.top, 4)
    }
    .padding(14)
    .cardSurface()
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LiveColour.link.opacity(linked ? 0.75 : 0), lineWidth: 1.5))
  }

  /// Work sets are numbered 1, 2, 3; warm-ups are marked W.
  private func workNumber(_ item: SessionItem, _ j: Int) -> Int {
    item.sets.prefix(j + 1).filter { !$0.isWarmup }.count
  }

  private func row(_ session: Session, ref: SetRef, set: SessionSet, kind: ExerciseKind, number: Int) -> some View {
    let running = set.isRunning
    let fill: Color = set.done ? LiveColour.done.opacity(0.16) : Palette.well
    let ink: Color = set.done ? LiveColour.done : Palette.ink
    let id = "set.\(ref.item).\(ref.set)"
    return HStack(spacing: 8) {
      Menu {
        Button(set.isWarmup ? "Make it a work set" : "Make it a warm-up") { model.toggleWarmup(ref) }
        Button("Delete set", role: .destructive) { model.removeSet(ref) }
      } label: {
        Text(set.isWarmup ? "W" : "\(number)")
          .font(.subheadline.weight(.semibold)).foregroundStyle(set.isWarmup ? Palette.gold : ink)
          .frame(width: 34, height: 34)
          .background(Circle().fill(set.done ? LiveColour.done.opacity(0.16) : set.isWarmup ? Palette.gold.opacity(0.14) : .clear))
          .overlay(Circle().strokeBorder(Palette.ink.opacity(set.done || set.isWarmup ? 0 : 0.25)))
      }
      .accessibilityLabel(set.isWarmup ? "Warm-up set" : "Set \(number)")
      switch kind {
      case .weightReps:
        valueBox(ref, .kg, text: set.shownKg.map(StrengthText.kg), unit: "kg", fill: fill, ink: ink, running: running, id: id + ".kg")
        valueBox(ref, .reps, text: set.shownReps.map(String.init), unit: "reps", fill: fill, ink: ink, running: running, id: id + ".reps")
      case .reps:
        valueBox(ref, .reps, text: set.shownReps.map(String.init), unit: "reps", fill: fill, ink: ink, running: running, id: id + ".reps")
      case .duration:
        valueBox(ref, .seconds, text: set.shownSeconds.map(StrengthText.clock), unit: "", fill: fill, ink: ink, running: running, id: id + ".seconds")
      }
      Button { model.tapSetButton(ref) } label: {
        ZStack {
          if set.done {
            Circle().fill(LiveColour.done)
            Glyph(name: "tick", size: 18, colour: .white)
          } else if running {
            Circle().strokeBorder(LiveColour.set, lineWidth: 2)
            Glyph(name: "tick", size: 18, colour: Palette.ink)
          } else {
            Circle().strokeBorder(Palette.ink.opacity(0.25))
            Glyph(name: "play", size: 15, colour: Palette.ink).offset(x: 1)
          }
        }
        .frame(width: 38, height: 38)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(set.done ? "Done, tap to undo" : running ? "Finish set" : "Start set")
      .accessibilityIdentifier(id + ".button")
      .accessibilityValue(set.done ? "done" : running ? "running" : "ready")
    }
    .padding(4)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LiveColour.set.opacity(running ? 0.9 : 0), lineWidth: 1.5))
  }

  private func valueBox(_ ref: SetRef, _ field: KeypadTarget.Field, text: String?, unit: String, fill: Color, ink: Color, running: Bool, id: String) -> some View {
    let editing = keypad == KeypadTarget(ref: ref, field: field)
    let shown = editing && !typed.isEmpty ? (field == .seconds ? StrengthText.clock(Int(typed) ?? 0) : typed) : text
    return Button {
      typed = ""
      keypad = KeypadTarget(ref: ref, field: field)
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(shown ?? "–").font(.body.weight(.semibold)).monospacedDigit()
        if !unit.isEmpty { Text(unit).font(.footnote).foregroundStyle(editing ? LiveColour.link : ink.opacity(0.6)) }
      }
      .foregroundStyle(editing ? LiveColour.link : ink)
      .frame(maxWidth: .infinity).frame(height: 40)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(editing ? LiveColour.link.opacity(0.12) : fill))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(editing ? LiveColour.link : Palette.ink.opacity(running ? 0.2 : 0.06)))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  /// Under each set: its planned rest, the rest under way (counting down, then up in orange-red once it
  /// runs over), or the rest it took.
  @ViewBuilder
  private func restPill(_ session: Session, ref: SetRef, set: SessionSet, now: Date) -> some View {
    let active = session.rest.flatMap { $0.after == ref ? $0 : nil }
    HStack {
      Rectangle().fill(Palette.ink.opacity(0.07)).frame(height: 1)
      if let active, active.target > 0 {
        let left = active.left(now)
        let over = left <= 0
        HStack(spacing: 5) {
          Glyph(name: "rest", size: 12, colour: over ? .white : Palette.page)
          Text(over ? "+" + StrengthText.clock(-left) : StrengthText.clock(left)).monospacedDigit()
        }
        .font(.caption.weight(.semibold)).foregroundStyle(over ? .white : Palette.page)
        .padding(.horizontal, 10).frame(height: 24)
        .background(Capsule().fill(over ? LiveColour.over : Palette.ink))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("live.rest")
        .accessibilityValue(over ? "over" : "counting down")
      } else if let taken = set.restTakenSeconds {
        Text(StrengthText.clock(taken)).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(LiveColour.done)
          .padding(.horizontal, 9).frame(height: 22)
          .background(Capsule().fill(LiveColour.done.opacity(0.12)))
          .accessibilityLabel("Rest taken \(StrengthText.clock(taken))")
      } else if let planned = set.plannedRestSeconds, planned > 0, !set.done {
        Menu {
          ForEach([30, 60, 90, 120, 150, 180, 240], id: \.self) { s in Button(StrengthText.clock(s)) { model.setRest(ref, s) } }
          Button("No rest") { model.setRest(ref, 0) }
        } label: {
          Text(StrengthText.clock(planned)).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Palette.quiet)
            .padding(.horizontal, 9).frame(height: 22)
            .background(Capsule().strokeBorder(Palette.ink.opacity(0.12)))
        }
        .accessibilityLabel("Rest \(StrengthText.clock(planned)), change")
      } else {
        Color.clear.frame(width: 1, height: 8)
      }
      Rectangle().fill(Palette.ink.opacity(0.07)).frame(height: 1)
    }
    .padding(.vertical, 3)
  }

  private func linkButton(_ session: Session, index: Int) -> some View {
    let linked = session.isLinked(index)
    return ZStack {
      if linked { Rectangle().fill(LiveColour.link.opacity(0.75)).frame(width: 1.5) }
      Button { model.toggleLink(index) } label: {
        Glyph(name: "link", size: 18, colour: linked ? .white : Palette.ink)
          .frame(width: 40, height: 40)
          .background(Circle().fill(linked ? LiveColour.link : Palette.card))
          .overlay(Circle().strokeBorder(Palette.ink.opacity(linked ? 0 : 0.1)))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(linked ? "Unlink superset" : "Link as a superset")
      .accessibilityIdentifier("live.link.\(index)")
    }
    .frame(height: 56)
  }

  // MARK: Bottom bar

  private func bar(_ session: Session, phase: LivePhase, now: Date) -> some View {
    var title = "Workout complete"
    var line = "Every set is done"
    var lineColour = Palette.quiet
    var glyph = "flag"
    var action: () -> Void = { path = ["effort"] }
    switch phase {
    case .set(let ref, let started):
      title = session.items[ref.item].exerciseName
      line = "Set · " + StrengthText.clock(Int(now.timeIntervalSince(started)))
      lineColour = LiveColour.set
      glyph = "tick"
      action = { model.finishSet(ref) }
    case .rest(let rest, let next):
      let left = rest.left(now)
      title = next.map { session.items[$0.item].exerciseName } ?? "Rest"
      line = left > 0 ? "Rest · " + StrengthText.clock(left) : "Rest over · +" + StrengthText.clock(-left)
      lineColour = left > 0 ? LiveColour.link : LiveColour.over
      glyph = next == nil ? "flag" : "play"
      if let next { action = { model.startSet(next) } }
    case .ready(let ref):
      title = session.items[ref.item].exerciseName
      line = "Next set"
      glyph = "play"
      action = { model.startSet(ref) }
    case .complete:
      if session.items.isEmpty { title = "No exercises yet"; line = "Add one to begin"; glyph = "plus"; action = { picking = true } }
    }
    let heart = WatchLink.shared.heartRate(for: session.id, now: now)?.heartRate
    return HStack(spacing: 10) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1)
          Text(line).font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(lineColour)
        }
        Spacer(minLength: 0)
        if let heart {
          HStack(spacing: 3) {
            Glyph(name: "heart", size: 13, colour: LiveColour.over)
            Text("\(Int(heart.rounded()))").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
          }
          .accessibilityLabel("Heart rate \(Int(heart.rounded()))")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 18).frame(height: 58)
      .background(Capsule().fill(.regularMaterial))
      .overlay(Capsule().strokeBorder(Palette.ink.opacity(0.08)))
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("live.bar")
      Button(action: action) {
        Glyph(name: glyph, size: 22, colour: Palette.page).offset(x: glyph == "play" ? 2 : 0)
          .frame(width: 58, height: 58).background(Circle().fill(Palette.ink))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(glyph == "tick" ? "Finish set" : glyph == "play" ? "Start next set" : glyph == "flag" ? "Finish workout" : "Add exercise")
      .accessibilityIdentifier("live.bar.button")
    }
    .shadow(color: Palette.shadow, radius: 12, y: 4)
  }

  // MARK: Keypad

  private func apply(_ session: Session, _ key: Keypad.Key) {
    guard let target = keypad, let set = session.set(target.ref) else { return }
    switch key {
    case .digit(let d):
      if target.field == .kg {
        if d == "." && typed.contains(".") { return }
        if let dot = typed.firstIndex(of: "."), typed[dot...].count > 2 { return }
        if typed.count >= 6 { return }
      } else if d == "." || typed.count >= 4 { return }
      typed += d
    case .delete:
      if !typed.isEmpty { typed.removeLast() }
    case .step(let up):
      let sign = up ? 1.0 : -1.0
      switch target.field {
      case .kg: typed = StrengthText.kg(max(0, (set.shownKg ?? 0) + 2.5 * sign))
      case .reps: typed = String(max(0, (set.shownReps ?? 0) + Int(sign)))
      case .seconds: typed = String(max(0, (set.shownSeconds ?? 0) + 5 * Int(sign)))
      }
    }
    switch target.field {
    case .kg: model.setKg(target.ref, typed.isEmpty ? nil : Double(typed.replacingOccurrences(of: ",", with: ".")))
    case .reps: model.setReps(target.ref, typed.isEmpty ? nil : Int(typed))
    case .seconds: model.setSeconds(target.ref, typed.isEmpty ? nil : Int(typed))
    }
  }

  /// The arrow: weight to reps on the same set, then on to the next set of the exercise, then the next exercise.
  private func next(_ session: Session) {
    guard let target = keypad else { return }
    typed = ""
    let kind = model.book.kind(of: session.items[target.ref.item])
    if target.field == .kg, kind == .weightReps { keypad = KeypadTarget(ref: target.ref, field: .reps); return }
    var ref = target.ref
    if ref.set + 1 < session.items[ref.item].sets.count { ref.set += 1 } else if ref.item + 1 < session.items.count { ref = SetRef(item: ref.item + 1, set: 0) } else { keypad = nil; return }
    guard session.items[ref.item].sets.indices.contains(ref.set) else { keypad = nil; return }
    let nextKind = model.book.kind(of: session.items[ref.item])
    keypad = KeypadTarget(ref: ref, field: nextKind == .weightReps ? .kg : nextKind == .reps ? .reps : .seconds)
  }
}

/// The number keypad that slides up from the bottom: digits, a point for weights, minus and plus steps,
/// and an arrow to the next field so a whole exercise can be walked through.
struct Keypad: View {
  enum Key { case digit(String), delete, step(Bool) }
  let target: KeypadTarget
  let kind: ExerciseKind
  @Binding var typed: String
  let onKey: (Key) -> Void
  let onNext: () -> Void
  let onClose: () -> Void

  private var title: String {
    switch target.field {
    case .kg: "Weight in kg · steps of 2.5"
    case .reps: "Reps"
    case .seconds: "Seconds"
    }
  }

  var body: some View {
    VStack(spacing: 8) {
      HStack {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
        Spacer()
        Button(action: onClose) { Glyph(name: "chevron-down", size: 18).frame(width: 40, height: 32) }
          .accessibilityLabel("Close keypad").accessibilityIdentifier("keypad.close")
      }
      .padding(.horizontal, 8)
      HStack(spacing: 8) {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
          GridRow { key("1"); key("2"); key("3") }
          GridRow { key("4"); key("5"); key("6") }
          GridRow { key("7"); key("8"); key("9") }
          GridRow {
            if target.field == .kg { key(".") } else { Color.clear.frame(height: 50) }
            key("0")
            button(glyph: "backspace", label: "Delete", id: "keypad.delete") { onKey(.delete) }
          }
        }
        VStack(spacing: 8) {
          button(glyph: "minus", label: "Less", id: "keypad.minus") { onKey(.step(false)) }
          button(glyph: "plus", label: "More", id: "keypad.plus") { onKey(.step(true)) }
          Button(action: onNext) {
            Glyph(name: "next", size: 22, colour: Palette.page).frame(maxWidth: .infinity).frame(height: 108)
              .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.ink))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Next field").accessibilityIdentifier("keypad.next")
        }
        .frame(width: 84)
      }
    }
    .padding(12)
    .padding(.bottom, 4)
    .background(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous).fill(Palette.card).ignoresSafeArea())
    .shadow(color: .black.opacity(0.12), radius: 16, y: -4)
  }

  private func key(_ d: String) -> some View {
    Button { onKey(.digit(d)) } label: {
      Text(d).font(.title2.weight(.medium)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity).frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.well))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("keypad.\(d)")
  }

  private func button(glyph: String, label: String, id: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Glyph(name: glyph, size: 20).frame(maxWidth: .infinity).frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.well))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label).accessibilityIdentifier(id)
  }
}

/// The sets from the last workout that had this exercise.
struct LastTimeSheet: View {
  let exerciseId: String
  let name: String
  let excluding: String?
  var model = StrengthModel.shared
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 14) {
        if let last = model.book.lastTime(exerciseId, excluding: excluding) {
          Text("Last time on \(last.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(StrengthText.gb)))")
            .font(.headline).foregroundStyle(Palette.ink)
          let kind = model.book.kind(of: SessionItem(SessionItemCore(id: "", exerciseId: exerciseId, exerciseName: name, equipment: "", sets: last.sets)))
          VStack(spacing: 8) {
            ForEach(Array(last.sets.enumerated()), id: \.offset) { i, set in
              HStack(spacing: 8) {
                Text(set.isWarmup ? "W" : "\(last.sets.prefix(i + 1).filter { !$0.isWarmup }.count)")
                  .font(.subheadline.weight(.semibold)).foregroundStyle(set.isWarmup ? Palette.gold : Palette.ink).frame(width: 30)
                switch kind {
                case .weightReps:
                  cell(set.kg.map { StrengthText.kg($0) + " kg" } ?? "–")
                  cell(set.reps.map { "\($0) reps" } ?? "–")
                case .reps: cell(set.reps.map { "\($0) reps" } ?? "–")
                case .duration: cell(set.seconds.map(StrengthText.clock) ?? "–")
                }
              }
            }
          }
          .accessibilityIdentifier("lastTime.sets")
        } else {
          Text("No earlier workout with \(name) yet.").font(.subheadline).foregroundStyle(Palette.quiet)
        }
        NavigationLink { ExerciseProgressView(exerciseId: exerciseId, name: name) } label: {
          Label { Text("Progress over time") } icon: { Glyph(name: "progress", size: 16) }
            .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
        }
        Spacer(minLength: 0)
        Button { dismiss() } label: {
          Text("Done").font(.headline).foregroundStyle(Palette.page).frame(maxWidth: .infinity).frame(height: 50)
            .background(Capsule().fill(Palette.ink))
        }
        .accessibilityIdentifier("lastTime.done")
      }
      .padding(20)
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle(name)
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  private func cell(_ text: String) -> some View {
    Text(text).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Palette.ink)
      .frame(maxWidth: .infinity).frame(height: 40)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.well))
  }
}

/// "How was the workout?": a dial of ten steps with a word and a one-line meaning, then save.
struct EffortView: View {
  let onSave: (Int) -> Void
  @State private var value = 5
  @Environment(\.dismiss) private var dismiss

  private static let start = 135.0
  private static let sweep = 270.0

  private func angle(_ v: Int) -> Double { Self.start + Double(v - 1) / 9 * Self.sweep }

  private func colour(_ v: Int) -> Color {
    v <= 3 ? Palette.blue : v <= 6 ? Palette.gold : LiveColour.over
  }

  var body: some View {
    VStack(spacing: 18) {
      HStack {
        Button { dismiss() } label: { Glyph(name: "close", size: 18).frame(width: 40, height: 40).background(Circle().fill(Palette.card)) }
          .accessibilityLabel("Back to the workout")
        Spacer()
      }
      Text("How was the workout?").font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
      GeometryReader { box in
        let size = min(box.size.width, box.size.height)
        let r = size / 2 - 22
        let centre = CGPoint(x: box.size.width / 2, y: box.size.height / 2)
        ZStack {
          ArcShape(from: Self.start, to: Self.start + Self.sweep, radius: r).stroke(Palette.well, style: StrokeStyle(lineWidth: 16, lineCap: .round))
          ArcShape(from: Self.start, to: angle(value), radius: r)
            .stroke(AngularGradient(colors: [Palette.blue, Palette.gold, LiveColour.over], center: .center,
                                    startAngle: .degrees(Self.start), endAngle: .degrees(Self.start + Self.sweep)),
                    style: StrokeStyle(lineWidth: 16, lineCap: .round))
          ForEach(1...10, id: \.self) { v in
            let a = angle(v) * .pi / 180
            Button { value = v } label: {
              Circle().fill(v == value ? Palette.card : (v < value ? Color.white.opacity(0.85) : Palette.quiet.opacity(0.5)))
                .frame(width: v == value ? 26 : 7, height: v == value ? 26 : 7)
                .overlay(Circle().strokeBorder(v == value ? colour(v) : .clear, lineWidth: 5))
                .frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .position(x: centre.x + r * cos(a), y: centre.y + r * sin(a))
            .accessibilityLabel("\(v), \(StrengthText.effort(v).word)")
            .accessibilityIdentifier("effort.\(v)")
          }
          Text("\(value)").font(.system(size: 76, weight: .semibold, design: .rounded)).foregroundStyle(colour(value))
            .contentTransition(.numericText()).position(centre)
          HStack {
            Text("1"); Spacer(); Text("10")
          }
          .font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
          .frame(width: r * 1.2).position(x: centre.x, y: centre.y + r * 0.92)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4).onChanged { drag in
          var deg = atan2(drag.location.y - centre.y, drag.location.x - centre.x) * 180 / .pi
          if deg < 0 { deg += 360 }
          if deg < 90 { deg += 360 }
          let share = (deg - Self.start) / Self.sweep
          let v = min(10, max(1, Int((share * 9).rounded()) + 1))
          if v != value { value = v }
        })
      }
      .frame(height: 320)
      .sensoryFeedback(.selection, trigger: value)
      VStack(spacing: 6) {
        Text(StrengthText.effort(value).word).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
          .accessibilityIdentifier("effort.word")
        Text(StrengthText.effort(value).meaning).font(.subheadline).foregroundStyle(Palette.quiet).multilineTextAlignment(.center)
      }
      .padding(.horizontal, 24)
      Spacer()
      Button { onSave(value) } label: {
        Text("Save and end workout").font(.headline).foregroundStyle(Palette.page).frame(maxWidth: .infinity).frame(height: 54)
          .background(Capsule().fill(Palette.ink))
      }
      .accessibilityIdentifier("effort.save")
    }
    .padding(20)
    .background(Palette.page.ignoresSafeArea())
    .toolbar(.hidden, for: .navigationBar)
  }
}

nonisolated struct ArcShape: Shape {
  var from: Double
  var to: Double
  var radius: CGFloat

  func path(in rect: CGRect) -> Path {
    var p = Path()
    p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: radius, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
    return p
  }
}
