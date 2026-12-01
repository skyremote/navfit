import SwiftUI
import WidgetKit

/// The Food ring's face: eaten against the kcal goal as a share, full within 5 per cent of the goal, and
/// over the goal still full with the part above it drawn again in the second tone and said in words.
/// No goal: an empty ring with a dash.
struct FoodRingFace: View {
  let ring: FoodRing
  let eaten: Double?
  var line: CGFloat = 13
  var numberSize: CGFloat = 30
  var placeholder = false
  /// The word inside the ring under the number; the large ring says how far over there.
  var captioned = true

  var body: some View {
    ScoreRing(value: ring.state == .none ? nil : ring.percent, colour: Palette.gold, line: line, numberSize: numberSize,
              caption: captioned ? caption : nil, placeholder: placeholder, fill: ring.share,
              overArc: ring.state == .over ? overShare : nil)
  }

  private var caption: String {
    switch ring.state {
    case .none: "No goal"
    case .over: "Over by \(FoodRules.whole(ring.over ?? 0))"
    case .at: "At goal"
    case .under: "Food"
    }
  }

  /// How far round the second tone goes: the kcal over as a share of the goal (at least a visible tick).
  private var overShare: Double {
    guard let percent = ring.percent else { return 0 }
    return max(0.04, (percent - 100) / 100)
  }

  /// The ring in words for VoiceOver and the UI test.
  static func words(_ ring: FoodRing) -> String {
    switch ring.state {
    case .none: "Food: no goal set"
    case .under: "Food: \(Int(ring.percent ?? 0)) per cent of goal"
    case .at: "Food: at goal"
    case .over: "Food: over goal by \(FoodRules.whole(ring.over ?? 0)) kcal"
    }
  }
}

/// One macro against its goal: the name in its own tone, "80 of 200 g", a bar, and what is left. Over the
/// goal the bar is full and the part over is drawn in the second tone. No goal: the grams alone.
struct MacroBar: View {
  let metric: FoodMetric
  let eaten: Double
  let goal: Double?

  var body: some View {
    let tone = Palette.macro(metric)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Circle().fill(tone).frame(width: 8, height: 8)
        Text(metric.title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
        Spacer()
        Text(goal.map { "\(FoodRules.whole(eaten)) of \(FoodRules.whole($0)) g" } ?? "\(FoodRules.whole(eaten)) g")
          .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.ink)
      }
      if let goal, goal > 0 {
        // Over the goal the bar is full, and the part over takes the end of it in the second tone.
        GeometryReader { box in
          let width = box.size.width
          let share = min(1, eaten / goal)
          let over = eaten > goal ? min(0.5, (eaten - goal) / eaten) : 0
          ZStack(alignment: .leading) {
            Capsule().fill(tone.opacity(0.16))
            Capsule().fill(tone).frame(width: max(share > 0 ? 6 : 0, width * share))
            if over > 0 {
              Capsule().fill(Palette.over).frame(width: max(6, width * over)).frame(maxWidth: .infinity, alignment: .trailing)
            }
          }
        }
        .frame(height: 8)
      }
      Text(FoodGoalRules.leftWords(eaten: eaten, goal: goal, unit: " g").map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "No goal")
        .font(.caption.monospacedDigit())
        .foregroundStyle((FoodGoalRules.left(eaten: eaten, goal: goal) ?? 0) < 0 ? Palette.over : Palette.quiet)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("food.macro.\(metric.rawValue)")
  }
}

/// A meal's macros in their tones: "P 30  C 80  F 20 g".
struct MacroDots: View {
  let protein: Double
  let carbs: Double
  let fat: Double

  var body: some View {
    HStack(spacing: 8) {
      part("P", protein, Palette.protein)
      part("C", carbs, Palette.carbs)
      part("F", fat, Palette.fat)
    }
    .font(.caption.monospacedDigit())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Protein \(FoodRules.whole(protein)) grams, carbs \(FoodRules.whole(carbs)) grams, fat \(FoodRules.whole(fat)) grams")
  }

  private func part(_ letter: String, _ grams: Double, _ tone: Color) -> some View {
    HStack(spacing: 3) {
      Circle().fill(tone).frame(width: 6, height: 6)
      Text("\(letter) \(FoodRules.whole(grams)) g").foregroundStyle(Palette.quiet)
    }
  }
}

/// The user's daily food goals: kcal, protein, carbs and fat, each optional. Nothing is saved until Save.
/// Reached from the Food tab (as a sheet) and from Settings (pushed).
struct FoodGoalsView: View {
  var inSheet = false
  var food = FoodModel.shared
  @Environment(\.dismiss) private var dismiss
  @State private var draft = GoalDraft()
  @State private var loaded = false
  @State private var message: String?

  private var changed: Bool { draft.goals != food.goals }

  var body: some View {
    Form {
      Section {
        field("Energy", text: $draft.kcal, unit: "kcal", step: 50, id: "goals.kcal", tone: Palette.gold)
        field("Protein", text: $draft.protein, unit: "g", step: 5, id: "goals.protein", tone: Palette.protein)
        field("Carbs", text: $draft.carbs, unit: "g", step: 5, id: "goals.carbs", tone: Palette.carbs)
        field("Fat", text: $draft.fat, unit: "g", step: 5, id: "goals.fat", tone: Palette.fat)
      } header: {
        Text("Each day")
      } footer: {
        VStack(alignment: .leading, spacing: 4) {
          if let note = draft.note { Text(note).accessibilityIdentifier("goals.note") }
          if draft.hasMistake { Text("Type whole numbers above 0, or leave a goal empty.").foregroundStyle(Palette.over) }
        }
      }

      Section {
        Button("Use these as a start") {
          draft = GoalDraft(kcal: draft.kcal, protein: "160", carbs: "260", fat: FoodGoalRules.whole(GoalDraft.startFat))
          message = nil
        }
        .accessibilityIdentifier("goals.start")
      } footer: {
        Text("160 g protein, 260 g carbs and 70 g fat, about 2,310 kcal. Change any figure before you save.")
      }

      Section {
        Button {
          Task { await save() }
        } label: {
          if food.isSending { ProgressView() } else { Text("Save goals").bold() }
        }
        .disabled(!changed || draft.hasMistake || food.isSending)
        .accessibilityIdentifier("goals.save")
        if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
      } footer: {
        Text("New goals count from today. Past days keep the goals they had. Both phones see them after their next refresh.")
      }

      if !draft.goals.isEmpty {
        Section {
          Button("Clear all goals", role: .destructive) { draft = GoalDraft(); message = nil }
        }
      }
    }
    .navigationTitle("Food goals")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if inSheet {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
    }
    .task {
      guard !loaded else { return }
      draft = GoalDraft(food.goals)
      loaded = true
      let before = draft
      await food.load()
      // Only fill in the server's goals if nothing was typed while it answered.
      if draft == before { draft = GoalDraft(food.goals) }
    }
  }

  private func field(_ title: String, text: Binding<String>, unit: String, step: Double, id: String, tone: Color? = nil) -> some View {
    HStack(spacing: 10) {
      if let tone { Circle().fill(tone).frame(width: 8, height: 8) }
      Text(title)
      Spacer(minLength: 8)
      TextField("None", text: text)
        .keyboardType(.numberPad)
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: 80)
        .accessibilityIdentifier(id)
      Text(unit).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
      Stepper(title, onIncrement: { nudge(text, by: step) }, onDecrement: { nudge(text, by: -step) })
        .labelsHidden()
        .accessibilityIdentifier(id + ".step")
    }
  }

  /// A step up or down to the next round figure; stepping below the first step empties the goal.
  private func nudge(_ text: Binding<String>, by step: Double) {
    let now = GoalDraft.number(text.wrappedValue) ?? 0
    let next = step > 0 ? (now / step).rounded(.down) * step + step : (now / -step).rounded(.up) * -step + step
    text.wrappedValue = next <= 0 ? "" : String(Int(next))
  }

  private func save() async {
    if await food.saveGoals(draft.goals) {
      message = "Saved."
      WidgetCenter.shared.reloadAllTimelines()
      if inSheet { dismiss() }
    } else {
      message = food.problem ?? "Not saved."
    }
  }
}
