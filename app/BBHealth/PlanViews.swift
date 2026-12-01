import SwiftUI

/// A plan as a sheet: a table per exercise (set, kg, reps or time, rest) and a Start button.
struct PlanSheet: View {
  let planId: String
  var model = StrengthModel.shared
  @Environment(\.dismiss) private var dismiss
  @State private var editing = false
  @State private var confirmDelete = false

  var body: some View {
    NavigationStack {
      Group {
        if let plan = model.book.plan(planId) {
          content(plan)
        } else {
          Text("This plan is gone.").foregroundStyle(Palette.quiet)
        }
      }
      .background(Palette.page.ignoresSafeArea())
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { dismiss() } label: { Glyph(name: "close", size: 16) }.accessibilityLabel("Close")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            Button("Edit") { editing = true }
            Button("Make a copy") { if model.copyPlan(planId) != nil { dismiss() } }
            Button("Delete plan", role: .destructive) { confirmDelete = true }
          } label: { Glyph(name: "more", size: 18) }
          .accessibilityLabel("Plan options")
          .accessibilityIdentifier("plan.menu")
        }
      }
      .confirmationDialog("Delete this plan?", isPresented: $confirmDelete, titleVisibility: .visible) {
        Button("Delete plan", role: .destructive) { model.deletePlan(planId); dismiss() }
      } message: { Text("Workouts already done from it stay in History.") }
      .sheet(isPresented: $editing) {
        if let plan = model.book.plan(planId) { PlanEditor(plan: plan) }
      }
    }
  }

  private func content(_ plan: Plan) -> some View {
    let sets = plan.items.reduce(0) { $0 + $1.sets.count }
    return VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          VStack(alignment: .leading, spacing: 4) {
            Text(plan.name).font(.title2.weight(.semibold)).foregroundStyle(Palette.ink)
            Text("\(plan.items.count) \(plan.items.count == 1 ? "exercise" : "exercises"), \(sets) sets").font(.subheadline).foregroundStyle(Palette.quiet)
            if let note = plan.note, !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.8)).padding(.top, 4) }
          }
          ForEach(Array(plan.items.enumerated()), id: \.element.id) { i, item in
            itemTable(item, linkedAbove: i > 0 && item.supersetGroup != nil && plan.items[i - 1].supersetGroup == item.supersetGroup)
          }
        }
        .padding(16)
      }
      VStack(spacing: 8) {
        HStack(spacing: 10) {
          Button { editing = true } label: {
            Text("Edit").font(.headline).foregroundStyle(Palette.ink).frame(maxWidth: .infinity).frame(height: 52)
              .background(Capsule().fill(Palette.card)).overlay(Capsule().strokeBorder(Palette.ink.opacity(0.1)))
          }
          .accessibilityIdentifier("plan.edit")
          Button {
            dismiss()
            model.start(plan: planId)
          } label: {
            HStack(spacing: 8) { Glyph(name: "play", size: 16, colour: Palette.page); Text("Start") }
              .font(.headline).foregroundStyle(Palette.page).frame(maxWidth: .infinity).frame(height: 52)
              .background(Capsule().fill(Palette.ink))
          }
          .disabled(model.running != nil)
          .accessibilityIdentifier("plan.start")
        }
        if model.running != nil {
          Text("Finish the workout under way before starting another.").font(.caption).foregroundStyle(Palette.quiet)
        }
      }
      .padding(16)
      .background(Palette.page)
    }
  }

  private func itemTable(_ item: PlanItem, linkedAbove: Bool) -> some View {
    let ex = model.exercise(item.exerciseId)
    let timed = item.sets.contains { $0.seconds != nil } || ex?.exerciseKind == .duration
    let repsOnly = !timed && (ex?.exerciseKind == .reps || item.sets.allSatisfy { $0.kg == nil })
    return VStack(alignment: .leading, spacing: 8) {
      if linkedAbove {
        Label { Text("Superset with the exercise above") } icon: { Glyph(name: "link", size: 13, colour: LiveColour.link) }
          .font(.caption.weight(.medium)).foregroundStyle(LiveColour.link)
      }
      HStack(spacing: 10) {
        Glyph(name: "workout", size: 18, colour: Palette.green)
          .frame(width: 36, height: 36).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.green.opacity(0.14)))
        VStack(alignment: .leading, spacing: 1) {
          Text(item.exerciseName).font(.headline).foregroundStyle(Palette.ink)
          Text("\(ex.map { Equipment.label($0.equipment) } ?? "Exercise") · \(item.sets.count) sets").font(.footnote).foregroundStyle(Palette.quiet)
        }
      }
      HStack {
        Text("SET").frame(width: 34, alignment: .leading)
        if !timed && !repsOnly { Text("KG").frame(maxWidth: .infinity) }
        Text(timed ? "TIME" : "REPS").frame(maxWidth: .infinity)
        Text("REST").frame(maxWidth: .infinity)
      }
      .font(.caption2.weight(.semibold)).foregroundStyle(Palette.quiet)
      ForEach(Array(item.sets.enumerated()), id: \.offset) { j, set in
        HStack {
          Text(set.kind == "warmup" ? "W" : "\(item.sets.prefix(j + 1).filter { $0.kind != "warmup" }.count)")
            .font(.subheadline.weight(.semibold)).foregroundStyle(set.kind == "warmup" ? Palette.gold : Palette.ink).frame(width: 34, alignment: .leading)
          if !timed && !repsOnly { cell(set.kg.map(StrengthText.kg)) }
          cell(timed ? set.seconds.map(StrengthText.clock) : set.reps.map { "\($0)" })
          cell(StrengthText.clock(set.restSeconds))
        }
      }
    }
    .padding(14)
    .cardSurface()
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LiveColour.link.opacity(item.supersetGroup == nil ? 0 : 0.6), lineWidth: 1.2))
  }

  private func cell(_ text: String?) -> some View {
    Text(text ?? "–").font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Palette.ink)
      .frame(maxWidth: .infinity).frame(height: 34)
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.well))
  }
}

/// Make or change a plan: name, note, exercises in order with their sets, superset links.
struct PlanEditor: View {
  @State var plan: Plan
  var model = StrengthModel.shared
  @Environment(\.dismiss) private var dismiss
  @State private var picking = false

  init(plan: Plan) { _plan = State(initialValue: plan) }

  /// A new, empty plan.
  static func blank() -> Plan {
    Plan(PlanCore(id: StrengthBook.newId(), name: "", note: nil, by: "user", updatedAt: Date(), deleted: nil, items: []))
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          VStack(spacing: 0) {
            TextField("Plan name", text: $plan.core.name).font(.title3.weight(.semibold)).padding(14)
              .accessibilityIdentifier("planEditor.name")
            Divider()
            TextField("Note (optional)", text: Binding(get: { plan.note ?? "" }, set: { plan.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
              .font(.subheadline).padding(14)
          }
          .cardSurface()
          ForEach(Array(plan.items.enumerated()), id: \.element.id) { i, _ in
            itemEditor(i)
            if i + 1 < plan.items.count { link(i) }
          }
          Button { picking = true } label: {
            HStack(spacing: 8) { Glyph(name: "plus", size: 16); Text("Add exercise").font(.headline) }
              .foregroundStyle(Palette.ink).frame(maxWidth: .infinity).frame(height: 52).cardSurface(radius: 16)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("planEditor.addExercise")
        }
        .padding(16)
      }
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle(model.book.plan(plan.id) == nil ? "New plan" : "Edit plan")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            plan.name = plan.name.trimmingCharacters(in: .whitespacesAndNewlines)
            model.savePlan(plan)
            dismiss()
          }
          .disabled(plan.name.trimmingCharacters(in: .whitespaces).isEmpty)
          .accessibilityIdentifier("planEditor.save")
        }
      }
      .sheet(isPresented: $picking) {
        ExercisePicker { id in
          if let ex = model.exercise(id) {
            let timed = ex.exerciseKind == .duration
            let one = PlanSet(PlanSetCore(kind: "work", kg: nil, reps: timed ? nil : 10, seconds: timed ? 30 : nil, restSeconds: 90))
            plan.items.append(PlanItem(PlanItemCore(id: StrengthBook.newId(), exerciseId: ex.id, exerciseName: ex.name, sets: [one, one, one])))
          }
          picking = false
        }
      }
    }
  }

  private func itemEditor(_ i: Int) -> some View {
    let item = plan.items[i]
    let ex = model.exercise(item.exerciseId)
    let timed = item.sets.contains { $0.seconds != nil } || ex?.exerciseKind == .duration
    let repsOnly = ex?.exerciseKind == .reps
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(item.exerciseName).font(.headline).foregroundStyle(Palette.ink)
        Spacer()
        Menu {
          if i > 0 { Button("Move up") { move(i, by: -1) } }
          if i + 1 < plan.items.count { Button("Move down") { move(i, by: 1) } }
          Button("Remove exercise", role: .destructive) { plan.items.remove(at: i); plan.items.tidySupersets() }
        } label: { Glyph(name: "more", size: 16).frame(width: 32, height: 32).background(Circle().fill(Palette.well)) }
      }
      HStack {
        Text("SET").frame(width: 34, alignment: .leading)
        if !timed && !repsOnly { Text("KG").frame(maxWidth: .infinity) }
        Text(timed ? "SECONDS" : "REPS").frame(maxWidth: .infinity)
        Text("REST S").frame(maxWidth: .infinity)
        Color.clear.frame(width: 24)
      }
      .font(.caption2.weight(.semibold)).foregroundStyle(Palette.quiet)
      ForEach(Array(item.sets.enumerated()), id: \.offset) { j, set in
        HStack {
          Button {
            plan.items[i].sets[j].kind = set.kind == "warmup" ? "work" : "warmup"
          } label: {
            Text(set.kind == "warmup" ? "W" : "\(item.sets.prefix(j + 1).filter { $0.kind != "warmup" }.count)")
              .font(.subheadline.weight(.semibold)).foregroundStyle(set.kind == "warmup" ? Palette.gold : Palette.ink)
              .frame(width: 34, height: 34, alignment: .leading)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(set.kind == "warmup" ? "Warm-up, make it a work set" : "Work set, make it a warm-up")
          if !timed && !repsOnly {
            field(Binding(get: { plan.items[i].sets[j].kg.map(StrengthText.kg) ?? "" },
                          set: { plan.items[i].sets[j].kg = Wire.kg(Double($0.replacingOccurrences(of: ",", with: "."))) }), decimal: true)
          }
          if timed {
            field(Binding(get: { plan.items[i].sets[j].seconds.map(String.init) ?? "" }, set: { plan.items[i].sets[j].seconds = Int($0) }))
          } else {
            field(Binding(get: { plan.items[i].sets[j].reps.map(String.init) ?? "" }, set: { plan.items[i].sets[j].reps = Int($0) }))
          }
          field(Binding(get: { String(plan.items[i].sets[j].restSeconds) }, set: { plan.items[i].sets[j].restSeconds = Int($0) ?? 0 }))
          Button { plan.items[i].sets.remove(at: j) } label: { Glyph(name: "minus", size: 14, colour: Palette.quiet).frame(width: 24, height: 34) }
            .buttonStyle(.plain).accessibilityLabel("Remove set")
        }
      }
      Button {
        let last = plan.items[i].sets.last ?? PlanSet(PlanSetCore(kind: "work", kg: nil, reps: 10, seconds: nil, restSeconds: 90))
        var copy = last
        copy.kind = "work"
        plan.items[i].sets.append(copy)
      } label: {
        Label { Text("Add set") } icon: { Glyph(name: "plus", size: 14) }.font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink)
      }
      .buttonStyle(.plain)
      .padding(.top, 2)
    }
    .padding(14)
    .cardSurface()
    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LiveColour.link.opacity(item.supersetGroup == nil ? 0 : 0.6), lineWidth: 1.2))
  }

  private func field(_ text: Binding<String>, decimal: Bool = false) -> some View {
    TextField("–", text: text)
      .keyboardType(decimal ? .decimalPad : .numberPad)
      .multilineTextAlignment(.center)
      .font(.subheadline.weight(.medium)).monospacedDigit()
      .frame(maxWidth: .infinity).frame(height: 34)
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.well))
  }

  private func link(_ i: Int) -> some View {
    let linked = plan.items[i].supersetGroup != nil && plan.items[i].supersetGroup == plan.items[i + 1].supersetGroup
    return HStack {
      Spacer()
      Button { plan.items.toggleSupersetLink(i) } label: {
        Glyph(name: "link", size: 16, colour: linked ? .white : Palette.ink)
          .frame(width: 36, height: 36).background(Circle().fill(linked ? LiveColour.link : Palette.card))
          .overlay(Circle().strokeBorder(Palette.ink.opacity(linked ? 0 : 0.1)))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(linked ? "Unlink superset" : "Link as a superset")
      Spacer()
    }
  }

  private func move(_ i: Int, by d: Int) {
    let j = i + d
    guard plan.items.indices.contains(j) else { return }
    plan.items.swapAt(i, j)
    plan.items.tidySupersets()
  }
}
