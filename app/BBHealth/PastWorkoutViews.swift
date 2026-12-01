import SwiftUI

// "Add what you did, afterwards": the page for an Apple Health workout (or a past workout the user
// described), the sheet with the two ways in (tell NavFit, or enter it themselves), the review of
// NavFit's answer, "Log a past workout", and the past-workout editor they share. The editor is the
// app's set editor without timers: no play buttons, no rest, no Watch, and every set counts as done.

/// Times as the past-workout screens show them.
enum PastText {
  /// "Sun 29 Nov · 16:23 to 17:15".
  static func span(_ start: Date, _ end: Date?) -> String {
    let gb = StrengthText.gb
    let day = start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(gb))
    let from = start.formatted(.dateTime.hour().minute().locale(gb))
    guard let end else { return "\(day) · \(from)" }
    return "\(day) · \(from) to \(end.formatted(.dateTime.hour().minute().locale(gb)))"
  }

  static func minutes(_ start: Date, _ end: Date?) -> String {
    guard let end else { return "–" }
    return WorkoutNames.duration(end.timeIntervalSince(start) / 60)
  }
}

// MARK: - The page of one past workout

/// An Apple Health workout with no NavFit session (or a past workout the user described): its time, length,
/// energy, heart rate and source, and one clear action, "Add what you did". While NavFit works out the user's
/// words the page says so; when the answer is ready it leads to the review; a failure gives its reason.
struct PastWorkoutPage: View {
  var healthId: String?
  var descriptionId: String?
  var strength = StrengthModel.shared
  var workouts = WorkoutModel.shared
  @Environment(\.dismiss) private var dismiss
  @State private var describing: DescribeStart?
  @State private var reviewing: ReviewTarget?

  struct DescribeStart: Identifiable { var id = UUID(); var enter: Bool; var text: String; var supersedes: String? }

  private var workout: WorkoutItem? { healthId.flatMap { id in workouts.workouts.first { $0.id == id } } }

  private var described: WorkoutDescription? {
    if let descriptionId, let d = strength.book.description(descriptionId), !d.isDeleted { return d }
    if let healthId { return strength.book.description(forHealth: healthId) }
    return nil
  }

  private var target: PastTarget? {
    if let workout { return .health(workout) }
    guard let d = described else { return nil }
    return PastTarget(startedAt: d.startedAt, endedAt: d.endedAt ?? d.startedAt.addingTimeInterval(3600), name: d.name, activity: d.activity,
                      healthWorkoutId: d.healthWorkoutId)
  }

  private var title: String { workout?.kind ?? described?.name ?? "Past workout" }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        if let target {
          header(target)
          facts(target)
          if let saved = healthId.flatMap({ strength.book.session(forHealth: $0) }) {
            savedCard(saved)
          } else {
            action(target)
          }
        } else {
          CardBox { Text("This workout is no longer on this phone.").font(.subheadline).foregroundStyle(Palette.quiet) }
        }
      }
      .padding(16)
      .frame(maxWidth: 760)
      .frame(maxWidth: .infinity)
    }
    .background(Palette.page.ignoresSafeArea())
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackground(Palette.page, for: .navigationBar)
    .accessibilityIdentifier("past.page")
    .sheet(item: $describing) { start in
      if let target {
        DescribeSheet(target: target, heading: title, line: sourceLine(target), startWithEditor: start.enter, startText: start.text,
                      supersedes: start.supersedes) { _ in
          describing = nil
          dismiss()
        }
        .environment(\.locale, StrengthText.gb)
      }
    }
    .sheet(item: $reviewing) { r in
      DescribeReview(descriptionId: r.id) { saved in
        reviewing = nil
        if saved { dismiss() }
      }
      .environment(\.locale, StrengthText.gb)
    }
    #if targetEnvironment(simulator)
    .task {
      guard let open = ScreenshotHook.open else { return }
      try? await Task.sleep(for: .milliseconds(500))
      if open == "describe" { describing = DescribeStart(enter: false, text: "", supersedes: nil) }
      if open == "describe-enter" { describing = DescribeStart(enter: true, text: "", supersedes: nil) }
    }
    #endif
  }

  private func sourceLine(_ t: PastTarget) -> String {
    PastText.span(t.startedAt, t.endedAt) + (workout.map { " · " + $0.app } ?? "")
  }

  private func header(_ t: PastTarget) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Glyph(name: "workout", size: 26, colour: Palette.quiet)
        .frame(width: 54, height: 54).background(Circle().fill(Palette.ink.opacity(0.07)))
      Text(workout == nil ? "Added afterwards" : "From Apple Health").font(.footnote.weight(.semibold)).foregroundStyle(Palette.quiet)
      Text(title).font(.title.weight(.semibold)).foregroundStyle(Palette.ink).accessibilityIdentifier("past.title")
      Text(PastText.span(t.startedAt, t.endedAt)).font(.subheadline).foregroundStyle(Palette.quiet)
    }
  }

  private func facts(_ t: PastTarget) -> some View {
    CardBox {
      Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 16) {
        GridRow {
          figure("Length", PastText.minutes(t.startedAt, t.endedAt), nil)
          figure("Energy", workout?.energyKcal.map { "\(Int($0.rounded()))" } ?? "–", "kcal")
        }
        GridRow {
          figure("Average heart rate", workout?.averageHeartRate.map { "\(Int($0.rounded()))" } ?? "–", "bpm")
          VStack(alignment: .leading, spacing: 2) {
            Text("Source").font(.footnote).foregroundStyle(Palette.quiet)
            Text(workout?.app ?? "Your words").font(.headline).foregroundStyle(Palette.ink).lineLimit(2).minimumScaleFactor(0.8)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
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

  @ViewBuilder
  private func action(_ t: PastTarget) -> some View {
    if let d = described {
      switch d.phase {
      case .working:
        CardBox {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
              ProgressView()
              Text(strength.book.pending.pictures.contains(d.id) ? "Sending pictures..." : "Working it out...").font(.headline).foregroundStyle(Palette.ink)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("past.working")
            Text("NavFit is turning your words into exercises and sets. You can leave this page; History shows when it is ready.")
              .font(.subheadline).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            words(d.text)
          }
        }
      case .ready:
        primary("Check what NavFit made", id: "past.review") { reviewing = ReviewTarget(id: d.id) }
        CardBox { words(d.text) }
      case .failed(let reason):
        CardBox {
          VStack(alignment: .leading, spacing: 12) {
            Text(reason).font(.headline).foregroundStyle(LiveColour.over).fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("past.failed")
            words(d.text)
            HStack(spacing: 10) {
              secondary("Try again", id: "past.retry") { strength.retryDescription(d.id) }
              secondary("Enter it myself", id: "past.enter") { describing = DescribeStart(enter: true, text: d.text, supersedes: d.id) }
            }
          }
        }
      }
    } else {
      VStack(alignment: .leading, spacing: 8) {
        primary("Add what you did", id: "past.add") { describing = DescribeStart(enter: false, text: "", supersedes: nil) }
        Text("Say or type what you did and NavFit works out the exercises and sets, or enter them yourself. They are kept with this workout.")
          .font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private func savedCard(_ s: Session) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Saved as a NavFit workout: \(s.name).").font(.subheadline).foregroundStyle(Palette.ink)
      secondary("Open it", id: "past.openSaved") { strength.summaryFor = .init(id: s.id, justFinished: false) }
    }
  }

  private func words(_ text: String) -> some View {
    let held = described.map { strength.pictures.count($0.id) } ?? 0
    let strip = DescribePictures.strip(local: held, pictureCount: described?.pictureCount)
    return VStack(alignment: .leading, spacing: 4) {
      Text("Your words").font(.footnote.weight(.semibold)).foregroundStyle(Palette.quiet)
      Text(text == DescribePictures.noWords ? "None: the pictures only." : text).font(.subheadline).foregroundStyle(Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
      if let line = strip.line {
        Label { Text(line) } icon: { Image(systemName: "photo.on.rectangle") }
          .font(.footnote).foregroundStyle(Palette.quiet).padding(.top, 2)
      }
    }
  }

  private func primary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.headline).foregroundStyle(Palette.page).frame(maxWidth: .infinity).frame(height: 54)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.ink))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  private func secondary(_ title: String, id: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity).frame(height: 46)
        .background(Capsule().fill(Palette.well)).overlay(Capsule().strokeBorder(Palette.ink.opacity(0.1)))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }
}

struct ReviewTarget: Identifiable, Hashable { var id: String }

// MARK: - The two ways in

/// One sheet, two ways: "Tell NavFit" (the user's words, typed or dictated with the keyboard's microphone)
/// or "Enter it myself" (the past-workout editor).
struct DescribeSheet: View {
  let target: PastTarget
  let heading: String
  let line: String
  var startWithEditor = false
  var startText = ""
  var supersedes: String?
  /// Called once the user has sent the user's words or saved the workout (true when saved).
  let close: (Bool) -> Void

  var body: some View {
    NavigationStack {
      DescribeWays(target: target, heading: heading, line: line, startWithEditor: startWithEditor, startText: startText,
                   supersedes: supersedes, close: close)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close(false) }.accessibilityIdentifier("describe.cancel") }
        }
    }
  }
}

struct DescribeWays: View {
  let target: PastTarget
  let heading: String
  let line: String
  var startWithEditor = false
  var startText = ""
  var supersedes: String?
  /// Files opened in NavFit from another app, attached at once.
  var shared: [Data] = []
  let close: (Bool) -> Void
  var model = StrengthModel.shared

  enum Way: Hashable { case tell, enter }
  @State private var way = Way.tell
  @State private var text = ""
  @State private var draft = PastDraft.empty(PastTarget(startedAt: Date(), endedAt: Date()), now: Date())
  @State private var problem: String?
  @State private var ready = false
  /// The user's pictures, already shrunk to JPEG, in order, and the pickers.
  @State private var pictures = PictureAttachState()
  private var attached: [AttachedPicture] { pictures.attached }
  @FocusState private var typing: Bool

  static let hint = "For example: 5 rounds of 10 swings at 24 kilos, 10 burpees and a 200 metre row, then 3 sets of 8 pull-ups."

  var body: some View {
    Group {
      if way == .tell {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            top
            tell
          }
          .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
      } else {
        PastWorkoutEditor(draft: $draft) {
          top.padding(.top, 16).padding(.bottom, 14)
        } footer: {
          VStack(spacing: 10) {
            if let problem { Text(problem).font(.subheadline).foregroundStyle(LiveColour.over).fixedSize(horizontal: false, vertical: true) }
            Button(action: save) {
              Text("Save workout").font(.headline).foregroundStyle(draft.session.items.isEmpty ? Palette.quiet : Palette.page)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(Capsule().fill(draft.session.items.isEmpty ? Palette.well : Palette.ink))
            }
            .buttonStyle(.plain)
            .disabled(draft.session.items.isEmpty)
            .accessibilityIdentifier("enter.save")
          }
          .padding(.top, 18)
        }
      }
    }
    .background(Palette.page.ignoresSafeArea())
    .pictureSources(pictures)
    .navigationTitle("Add what you did")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      guard !ready else { return }
      ready = true
      draft = PastDraft.empty(target, now: Date())
      text = startText
      way = startWithEditor ? .enter : .tell
      // The keyboard waits for a tap, so the picture row stays in view.
      if !shared.isEmpty { let files = shared; Task { await pictures.add(files.map { ($0, "shared") }) } }
    }
  }

  private var top: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        // In "Enter it myself" the editor's own title field names the workout.
        if way == .tell { Text(heading).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink) }
        Text(line).font(.footnote).foregroundStyle(Palette.quiet)
      }
      Picker("How", selection: $way) {
        Text("Tell NavFit").tag(Way.tell)
        Text("Enter it myself").tag(Way.enter)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("describe.way")
    }
  }

  /// Words, or a picture, or both.
  private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attached.isEmpty }

  private var tell: some View {
    VStack(alignment: .leading, spacing: 10) {
      TextField(attached.isEmpty ? "What did you do? Say it or type it." : "Anything to add? Words are optional with a picture.", text: $text, axis: .vertical)
        .lineLimit(attached.isEmpty ? 6...12 : 3...12)
        .font(.body)
        .focused($typing)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.ink.opacity(typing ? 0.25 : 0.08)))
        .accessibilityIdentifier("describe.text")
      Text(Self.hint).font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
      Text("Tap the microphone on the keyboard to say it. NavFit turns your words into exercises and sets for you to check.")
        .font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
      PictureAttach(state: pictures).padding(.top, 4)
      Button(action: send) {
        HStack(spacing: 8) {
          Text("Send").font(.headline)
          Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold))
        }
        .foregroundStyle(canSend ? Palette.page : Palette.quiet).frame(maxWidth: .infinity).frame(height: 54)
        .background(Capsule().fill(canSend ? Palette.ink : Palette.well))
      }
      .buttonStyle(.plain)
      .disabled(!canSend)
      .padding(.top, 6)
      .accessibilityIdentifier("describe.send")
    }
  }

  private func send() {
    guard canSend else { return }
    typing = false
    let shots = attached.map(\.jpeg)
    if model.describe(text, target: target, pictures: shots, pictureFrom: attached.first?.from) != nil { close(false) }
  }

  private func save() {
    switch model.savePast(draft, target: target, describedFrom: nil) {
    case .success:
      if let supersedes { model.withdrawDescription(supersedes) }
      close(true)
    case .failure(.alreadySaved):
      problem = "This workout already has a NavFit workout, saved on your other phone perhaps."
    case .failure(.empty):
      problem = "Add at least one exercise first."
    }
  }
}

// MARK: - Checking NavFit's answer

/// NavFit's answer, to check: the title, what it guessed and how sure it is, each exercise with its
/// sets (fully editable), the exercises it could not match marked "New exercise", and the user's own words at
/// the bottom to compare. Save makes a normal session; Discard withdraws the description.
struct DescribeReview: View {
  let descriptionId: String
  /// Called when the review closes (true when saved).
  let onDone: (Bool) -> Void
  var strength = StrengthModel.shared
  var workouts = WorkoutModel.shared
  @State private var draft: PastDraft?
  @State private var confirmDiscard = false
  @State private var problem: String?
  /// The user's own copy of the pictures, when this phone has it.
  @State private var shots: [Data] = []
  @State private var viewing: Int?

  private var described: WorkoutDescription? { strength.book.description(descriptionId) }

  private var target: PastTarget? {
    guard let d = described else { return nil }
    if let id = d.healthWorkoutId, let w = workouts.workouts.first(where: { $0.id == id }) {
      var t = PastTarget.health(w)
      t.name = d.name ?? t.name
      return t
    }
    return PastTarget(startedAt: d.startedAt, endedAt: d.endedAt ?? d.startedAt.addingTimeInterval(3600), name: d.name, activity: d.activity,
                      healthWorkoutId: d.healthWorkoutId)
  }

  var body: some View {
    NavigationStack {
      Group {
        if let d = described, !d.isDeleted, case .ready(let result) = d.phase, let target, draft != nil {
          PastWorkoutEditor(draft: Binding(get: { draft! }, set: { draft = $0 })) {
            guessed(result, d: d, target: target).padding(.top, 12).padding(.bottom, 14)
          } footer: {
            footer(d, target: target)
          }
        } else if draft == nil, let d = described, !d.isDeleted, case .ready = d.phase {
          Color.clear
        } else {
          ScrollView {
            CardBox { Text("This description is no longer open.").font(.subheadline).foregroundStyle(Palette.quiet) }.padding(16)
          }
        }
      }
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle("Check what NavFit made")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Later") { onDone(false) }.accessibilityIdentifier("review.later") }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }.fontWeight(.semibold).disabled(draft?.session.items.isEmpty ?? true).accessibilityIdentifier("review.saveTop")
        }
      }
      .confirmationDialog("Discard what NavFit made?", isPresented: $confirmDiscard, titleVisibility: .visible) {
        Button("Discard", role: .destructive) {
          strength.withdrawDescription(descriptionId)
          onDone(false)
        }
      } message: { Text("Nothing is saved, and NavFit forgets your words.") }
    }
    .accessibilityIdentifier("review.view")
    .fullScreenCover(item: Binding(get: { viewing.map { ViewerTarget(index: $0) } }, set: { viewing = $0?.index })) { target in
      PictureViewer(pictures: shots, start: target.index)
    }
    .onAppear {
      if shots.isEmpty { shots = strength.pictures.load(descriptionId) }
      guard draft == nil, let d = described, case .ready(let result) = d.phase, let target else { return }
      draft = PastDraft.from(d, result: result, target: target, custom: strength.book.customExercises, now: Date())
    }
  }

  private func guessed(_ result: DescribeResult, d: WorkoutDescription, target: PastTarget) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      // With pictures the server's weight check is off: the user's eyes are the check, so they come first.
      PictureStrip(strip: DescribePictures.strip(local: shots.count, pictureCount: d.pictureCount), pictures: shots) { viewing = $0 }
      Text(PastText.span(target.startedAt, target.endedAt) + (d.activity.flatMap { $0.lowercased() == (d.name ?? "").lowercased() ? nil : " · " + $0 } ?? ""))
        .font(.subheadline).foregroundStyle(Palette.quiet)
      CardBox(padding: 14) {
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            Glyph(name: "edit", size: 15, colour: Palette.gold)
            Text(result.confidenceWords).font(.footnote.weight(.semibold)).foregroundStyle(Palette.gold)
              .accessibilityIdentifier("review.confidence")
          }
          if let guess = result.assumptions?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            Text("NavFit guessed: " + guess).font(.subheadline).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("review.guessed")
          }
          if let note = result.note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            Text(note).font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
    }
  }

  private func footer(_ d: WorkoutDescription, target: PastTarget) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      CardBox(padding: 14) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Your words").font(.footnote.weight(.semibold)).foregroundStyle(Palette.quiet)
          Text(d.text == DescribePictures.noWords ? "None: the pictures only." : d.text).font(.subheadline).foregroundStyle(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("review.words")
        }
      }
      if let problem { Text(problem).font(.subheadline).foregroundStyle(LiveColour.over).fixedSize(horizontal: false, vertical: true) }
      Button(action: save) {
        Text("Save workout").font(.headline).foregroundStyle(Palette.page).frame(maxWidth: .infinity).frame(height: 54)
          .background(Capsule().fill(Palette.ink))
      }
      .buttonStyle(.plain)
      .disabled(draft?.session.items.isEmpty ?? true)
      .accessibilityIdentifier("review.save")
      Button { confirmDiscard = true } label: {
        Text("Discard").font(.subheadline.weight(.semibold)).foregroundStyle(LiveColour.over).frame(maxWidth: .infinity).frame(height: 46)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("review.discard")
    }
    .padding(.top, 18)
  }

  private func save() {
    guard let draft, let target else { return }
    switch strength.savePast(draft, target: target, describedFrom: descriptionId) {
    case .success: onDone(true)
    case .failure(.alreadySaved):
      problem = "This workout already has a NavFit workout, saved on your other phone perhaps. Discard this one."
    case .failure(.empty): problem = "Add at least one exercise first."
    }
  }
}

// MARK: - Log a past workout

/// A workout the user never recorded: the day and start, the length and a title, then the same two ways.
/// When an Apple Health workout overlaps the time, it offers to attach to it.
struct LogPastSheet: View {
  let close: (Bool) -> Void
  var strength = StrengthModel.shared
  var workouts = WorkoutModel.shared
  @State private var start: Date
  @State private var minutes = 60

  /// Files opened in NavFit from another app, attached when the user goes on.
  var shared: [Data] = []

  init(start: Date? = nil, shared: [Data] = [], close: @escaping (Bool) -> Void) {
    self.close = close
    self.shared = shared
    _start = State(initialValue: start ?? LogPastSheet.defaultStart())
  }

  /// Today's and yesterday's Apple Health workouts with no NavFit session, offered for a shared file.
  private var recent: [WorkoutItem] {
    shared.isEmpty ? [] : PastTarget.recentForSharing(workouts.workouts, sessions: strength.book.sessions, now: Date())
  }
  @State private var title = ""
  @State private var attach = true

  /// Today, one hour ago, on the minute.
  static func defaultStart(now: Date = Date()) -> Date {
    let hourAgo = now.addingTimeInterval(-3600)
    return Calendar.current.date(bySetting: .second, value: 0, of: hourAgo).map { $0 > hourAgo ? $0.addingTimeInterval(-60) : $0 } ?? hourAgo
  }

  private var end: Date { start.addingTimeInterval(TimeInterval(minutes * 60)) }

  private var overlap: WorkoutItem? {
    PastTarget.overlapping(start: start, end: end, among: workouts.workouts, sessions: strength.book.sessions)
  }

  private var target: PastTarget {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    if let w = overlap, attach {
      var t = PastTarget.health(w)
      t.name = name ?? t.name
      return t
    }
    var t = PastTarget.picked(start: start, minutes: minutes, name: name ?? StrengthBook.defaultName(start))
    t.keepApart = overlap != nil
    return t
  }

  private var endsLater: Bool { end > Date().addingTimeInterval(60) }

  var body: some View {
    NavigationStack {
      Form {
        if !shared.isEmpty {
          Section {
            Label { Text(shared.count == 1 ? "1 file from another app, attached when you go on." : "\(shared.count) files from another app, attached when you go on.") }
              icon: { Image(systemName: "paperclip") }
              .accessibilityIdentifier("log.shared")
            ForEach(recent.prefix(4)) { w in
              Button {
                start = w.start
                minutes = max(5, Int(w.minutes.rounded()))
                attach = true
              } label: {
                HStack {
                  VStack(alignment: .leading, spacing: 2) {
                    Text(w.kind).foregroundStyle(Palette.ink)
                    Text("\(w.app) · \(PastText.span(w.start, w.end))").font(.footnote).foregroundStyle(Palette.quiet)
                  }
                  Spacer()
                  if overlap?.id == w.id { Image(systemName: "checkmark").foregroundStyle(Palette.green) }
                }
              }
              .accessibilityIdentifier("log.recent")
            }
          } header: { Text("From another app") } footer: {
            if !recent.isEmpty { Text("Tap an Apple Health workout of today or yesterday to add it there, or pick the time below.") }
          }
        }
        Section {
          DatePicker("Day", selection: $start, in: ...Date(), displayedComponents: .date).accessibilityIdentifier("log.day")
          DatePicker("Start", selection: $start, displayedComponents: .hourAndMinute).accessibilityIdentifier("log.start")
          Stepper(value: $minutes, in: 5...300, step: 5) {
            HStack {
              Text("Length")
              Spacer()
              Text(WorkoutNames.duration(Double(minutes))).monospacedDigit().foregroundStyle(Palette.quiet)
            }
          }
          .accessibilityIdentifier("log.length")
        } header: { Text("When") } footer: {
          if endsLater { Text("It ends after now. Pick an earlier start or a shorter length.").foregroundStyle(LiveColour.over) }
        }
        Section("Title") {
          TextField(StrengthBook.defaultName(start), text: $title).accessibilityIdentifier("log.title")
        }
        if let w = overlap {
          Section {
            Text("At this time Apple Health has a \(w.kind.lowercased()) from \(w.app), \(w.start.formatted(.dateTime.hour().minute().locale(StrengthText.gb))) to \(w.end.formatted(.dateTime.hour().minute().locale(StrengthText.gb))).")
              .fixedSize(horizontal: false, vertical: true)
            Picker("Attach", selection: $attach) {
              Text("Attach to it").tag(true)
              Text("Keep it apart").tag(false)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("log.attach")
          } header: { Text("Apple Health") } footer: {
            Text(attach ? "It takes that workout's times, heart rate and energy." : "Kept as a workout of its own.")
          }
        }
        Section {
          Text(target.strainMinutes == 0 ? "Apple Health already counts this workout, so Strain does not change."
               : "This adds \(target.strainMinutes) minutes to that day's Strain.")
            .font(.footnote).foregroundStyle(Palette.quiet)
            .accessibilityIdentifier("log.strain")
          NavigationLink {
            DescribeWays(target: target, heading: target.name ?? "Past workout", line: PastText.span(target.startedAt, target.endedAt),
                         shared: shared, close: close)
          } label: {
            Text("Next").font(.headline)
          }
          .disabled(endsLater)
          .accessibilityIdentifier("log.next")
        }
      }
      .scrollContentBackground(.hidden)
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle("Log a past workout")
      .navigationBarTitleDisplayMode(.inline)
      #if targetEnvironment(simulator)
      // Screenshots: "logpast-overlap" starts at the newest Health workout, so the offer to attach shows.
      .task {
        try? await Task.sleep(for: .milliseconds(300))
        if ScreenshotHook.open == "logpast-overlap", let w = workouts.workouts.first { start = w.start.addingTimeInterval(300) }
      }
      #endif
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close(false) } }
      }
    }
  }
}

// MARK: - Editing a saved workout

/// "Edit" on a saved workout: its exercises and sets in the past-workout editor; saving sends it again.
struct PastEditSheet: View {
  let close: () -> Void
  var model = StrengthModel.shared
  @State private var draft: PastDraft

  init(session: Session, close: @escaping () -> Void) {
    self.close = close
    _draft = State(initialValue: PastDraft(session: session))
  }

  var body: some View {
    NavigationStack {
      PastWorkoutEditor(draft: $draft) {
        Text(PastText.span(draft.session.startedAt, draft.session.endedAt)).font(.subheadline).foregroundStyle(Palette.quiet)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12).padding(.bottom, 10)
      } footer: {
        EmptyView()
      }
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle("Edit workout")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { model.saveEdit(draft); close() }.fontWeight(.semibold).accessibilityIdentifier("edit.save")
        }
      }
    }
  }
}

// MARK: - The past-workout editor

/// The set editor for a workout that already happened: exercises from the library, sets with kg, reps
/// or seconds, supersets, and the same keypad. No timers, no play buttons, no rest, no Watch: every
/// set counts as done. It changes only the draft it is given; nothing is saved until its owner saves.
struct PastWorkoutEditor<Header: View, Footer: View>: View {
  @Binding var draft: PastDraft
  let header: Header
  let footer: Footer
  var model = StrengthModel.shared
  @State private var keypad: KeypadTarget?
  @State private var typed = ""
  @State private var picking: Pick?

  struct Pick: Identifiable { var id = UUID(); var replacing: String? }

  init(draft: Binding<PastDraft>, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
    _draft = draft
    self.header = header()
    self.footer = footer()
  }

  private var session: Session { draft.session }

  var body: some View {
    ZStack(alignment: .bottom) {
      ScrollViewReader { scroller in
        ScrollView {
          VStack(spacing: 0) {
            header.frame(maxWidth: .infinity, alignment: .leading)
            nameField
            if session.items.isEmpty { emptyCard }
            ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
              card(index: index, item: item).id(item.id)
              if index + 1 < session.items.count { linkButton(index) }
            }
            addExerciseButton.padding(.top, 18)
            footer
            Color.clear.frame(height: keypad == nil ? 32 : 340)
          }
          .padding(.horizontal, 16)
          .frame(maxWidth: 760)
          .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: keypad) { _, target in
          if let target, let set = session.set(target.ref) {
            withAnimation { scroller.scrollTo(set.id, anchor: UnitPoint(x: 0.5, y: 0.35)) }
          }
        }
      }
      if let keypad, session.items.indices.contains(keypad.ref.item) {
        Keypad(target: keypad, kind: model.book.kind(of: session.items[keypad.ref.item]), typed: $typed,
               onKey: { apply($0) }, onNext: next, onClose: { self.keypad = nil })
          .transition(.move(edge: .bottom))
      }
    }
    .animation(.easeOut(duration: 0.25), value: keypad)
    .sheet(item: $picking) { pick in
      ExercisePicker { id in
        if let replacing = pick.replacing, let ex = model.book.exercise(id) {
          draft.pick(ex, forItem: replacing)
        } else if let item = model.book.newItem(for: id, in: nil) {
          draft.add(item)
        }
        picking = nil
      }
    }
  }

  private var nameField: some View {
    HStack(spacing: 8) {
      TextField("Title", text: $draft.session.name)
        .font(.title2.weight(.semibold))
        .foregroundStyle(Palette.ink)
        .accessibilityIdentifier("past.name")
      Glyph(name: "edit", size: 16, colour: Palette.quiet).accessibilityHidden(true)
    }
    .padding(.vertical, 6)
    .padding(.bottom, 10)
  }

  private var emptyCard: some View {
    CardBox {
      VStack(alignment: .leading, spacing: 6) {
        Text("No exercises yet").font(.headline).foregroundStyle(Palette.ink)
        Text("Add each exercise you did and type its sets. Nothing runs: no clock, no rest, every set counts as done.")
          .font(.subheadline).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  private var addExerciseButton: some View {
    Button { picking = Pick(replacing: nil) } label: {
      HStack(spacing: 8) {
        Glyph(name: "plus", size: 16)
        Text("Add exercise").font(.headline)
      }
      .foregroundStyle(Palette.ink)
      .frame(maxWidth: .infinity).frame(height: 52)
      .cardSurface(radius: 16)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("past.addExercise")
  }

  private func card(index: Int, item: SessionItem) -> some View {
    let kind = model.book.kind(of: item)
    let linked = session.isLinked(index) || (index > 0 && session.isLinked(index - 1))
    let new = draft.newExercises[item.id]
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Glyph(name: "workout", size: 20, colour: new == nil ? Palette.green : Palette.gold)
          .frame(width: 40, height: 40)
          .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill((new == nil ? Palette.green : Palette.gold).opacity(0.14)))
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 6) {
            Text(item.exerciseName).font(.headline).foregroundStyle(Palette.ink).lineLimit(2)
            if linked { Glyph(name: "link", size: 14, colour: LiveColour.link) }
          }
          Text("\(Equipment.label(item.equipment)) · \(item.sets.count) \(item.sets.count == 1 ? "set" : "sets")")
            .font(.footnote).foregroundStyle(Palette.quiet)
        }
        Spacer()
        Menu {
          Button("Swap for another exercise") { picking = Pick(replacing: item.id) }
          Button("Remove exercise", role: .destructive) { draft.removeItem(index) }
        } label: {
          Glyph(name: "more", size: 16).frame(width: 34, height: 34).background(Circle().fill(Palette.well))
        }
        .accessibilityLabel("Exercise options")
        .accessibilityIdentifier("past.options.\(index)")
      }
      .padding(.bottom, 10)
      if let new { newBadge(new, item: item, index: index) }
      if let note = item.note?.nilIfEmpty {
        Text(note).font(.footnote).foregroundStyle(Palette.quiet).padding(.bottom, 8)
      }
      VStack(spacing: 6) {
        ForEach(Array(item.sets.enumerated()), id: \.element.id) { j, set in
          row(ref: SetRef(item: index, set: j), set: set, kind: kind, number: item.sets.prefix(j + 1).filter { !$0.isWarmup }.count).id(set.id)
        }
      }
      Button { draft.session.addPastSet(item: index) } label: {
        Label { Text("Add set") } icon: { Glyph(name: "plus", size: 15) }
          .font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).frame(maxWidth: .infinity, minHeight: 40)
      }
      .buttonStyle(.plain)
      .padding(.top, 4)
      .accessibilityIdentifier("past.addSet.\(index)")
    }
    .padding(14)
    .cardSurface()
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LiveColour.link.opacity(linked ? 0.75 : 0), lineWidth: 1.5))
  }

  private func newBadge(_ new: NewExercise, item: SessionItem, index: Int) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text("New exercise").font(.caption.weight(.bold)).foregroundStyle(Palette.page)
          .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Palette.gold))
          .accessibilityIdentifier("past.new.\(index)")
        Text(new.kept ? "Kept as your own (\(new.equipment.label))" : "Not in your library")
          .font(.footnote).foregroundStyle(Palette.quiet)
      }
      HStack(spacing: 8) {
        Button { picking = Pick(replacing: item.id) } label: {
          Text("Pick from the library").font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity).frame(height: 36).background(Capsule().fill(Palette.well))
        }
        .accessibilityIdentifier("past.pick.\(index)")
        Button { draft.newExercises[item.id]?.kept = true } label: {
          Text(new.kept ? "Kept as my own" : "Keep as my own").font(.footnote.weight(.semibold))
            .foregroundStyle(new.kept ? Palette.green : Palette.ink)
            .frame(maxWidth: .infinity).frame(height: 36).background(Capsule().fill(new.kept ? Palette.green.opacity(0.14) : Palette.well))
        }
        .disabled(new.kept)
        .accessibilityIdentifier("past.keep.\(index)")
      }
      .buttonStyle(.plain)
    }
    .padding(.bottom, 12)
  }

  private func row(ref: SetRef, set: SessionSet, kind: ExerciseKind, number: Int) -> some View {
    let fill: Color = set.done ? LiveColour.done.opacity(0.12) : Palette.well
    let ink: Color = Palette.ink
    let id = "past.set.\(ref.item).\(ref.set)"
    return HStack(spacing: 8) {
      Menu {
        Button(set.isWarmup ? "Make it a work set" : "Make it a warm-up") { draft.session.toggleWarmup(ref) }
        if !set.done { Button("Count it as done") { draft.session.countDone(ref) } }
        Button("Delete set", role: .destructive) { draft.session.removeSet(ref) }
      } label: {
        Text(set.isWarmup ? "W" : "\(number)")
          .font(.subheadline.weight(.semibold)).foregroundStyle(set.isWarmup ? Palette.gold : ink)
          .frame(width: 34, height: 34)
          .background(Circle().fill(set.isWarmup ? Palette.gold.opacity(0.14) : Palette.well))
      }
      .accessibilityLabel(set.isWarmup ? "Warm-up set" : "Set \(number)")
      switch kind {
      case .weightReps:
        valueBox(ref, .kg, text: set.shownKg.map(StrengthText.kg), unit: "kg", fill: fill, id: id + ".kg")
        valueBox(ref, .reps, text: set.shownReps.map(String.init), unit: "reps", fill: fill, id: id + ".reps")
      case .reps:
        valueBox(ref, .reps, text: set.shownReps.map(String.init), unit: "reps", fill: fill, id: id + ".reps")
      case .duration:
        valueBox(ref, .seconds, text: set.shownSeconds.map(StrengthText.clock), unit: "", fill: fill, id: id + ".seconds")
      }
      if !set.done {
        Text("not done").font(.caption).foregroundStyle(Palette.quiet).frame(width: 58)
      }
    }
    .opacity(set.done ? 1 : 0.6)
  }

  private func valueBox(_ ref: SetRef, _ field: KeypadTarget.Field, text: String?, unit: String, fill: Color, id: String) -> some View {
    let editing = keypad == KeypadTarget(ref: ref, field: field)
    let shown = editing && !typed.isEmpty ? (field == .seconds ? StrengthText.clock(Int(typed) ?? 0) : typed) : text
    return Button {
      typed = ""
      keypad = KeypadTarget(ref: ref, field: field)
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(shown ?? "–").font(.body.weight(.semibold)).monospacedDigit()
        if !unit.isEmpty { Text(unit).font(.footnote).foregroundStyle(editing ? LiveColour.link : Palette.ink.opacity(0.6)) }
      }
      .foregroundStyle(editing ? LiveColour.link : Palette.ink)
      .frame(maxWidth: .infinity).frame(height: 40)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(editing ? LiveColour.link.opacity(0.12) : fill))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(editing ? LiveColour.link : Palette.ink.opacity(0.06)))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  private func linkButton(_ index: Int) -> some View {
    let linked = session.isLinked(index)
    return ZStack {
      if linked { Rectangle().fill(LiveColour.link.opacity(0.75)).frame(width: 1.5) }
      Button { draft.session.toggleLink(index) } label: {
        Glyph(name: "link", size: 18, colour: linked ? .white : Palette.ink)
          .frame(width: 40, height: 40)
          .background(Circle().fill(linked ? LiveColour.link : Palette.card))
          .overlay(Circle().strokeBorder(Palette.ink.opacity(linked ? 0 : 0.1)))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(linked ? "Unlink superset" : "Link as a superset")
      .accessibilityIdentifier("past.link.\(index)")
    }
    .frame(height: 48)
  }

  // MARK: Keypad

  private func apply(_ key: Keypad.Key) {
    guard let target = keypad, let set = session.set(target.ref) else { return }
    switch key {
    case .digit(let d):
      if target.field == .kg {
        if d == "." && typed.contains(".") { return }
        if let dot = typed.firstIndex(of: "."), typed[dot...].count > 2 { return }
        if typed.count >= 6 { return }
      } else if d == "." || typed.count >= 5 { return }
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
    case .kg: draft.session.setKg(target.ref, typed.isEmpty ? nil : Double(typed.replacingOccurrences(of: ",", with: ".")))
    case .reps: draft.session.setReps(target.ref, typed.isEmpty ? nil : Int(typed))
    case .seconds: draft.session.setSeconds(target.ref, typed.isEmpty ? nil : Int(typed))
    }
  }

  /// The arrow: weight to reps on the same set, then on to the next set, then the next exercise.
  private func next() {
    guard let target = keypad, session.items.indices.contains(target.ref.item) else { return }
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
