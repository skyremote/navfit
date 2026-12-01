import Charts
import PhotosUI
import SwiftUI
import UIKit
import WidgetKit

/// The Food tab: the day's ring (kcal eaten against the user's own kcal goal), eaten, goal and left, three macro
/// bars against their goals, the day's meals, a 14-day chart against the goal line, and a bar to add a
/// meal in words or as a photo. Burned is one quiet line of information. Figures only, no advice.
struct FoodTab: View {
  var food = FoodModel.shared
  @State private var chosen: String?
  @State private var text = ""
  @State private var photo: Data?
  @State private var picked: PhotosPickerItem?
  @State private var showLibrary = false
  @State private var showCamera = false
  @State private var open: FoodEntry?
  /// The day under the thumb on the 14-day chart.
  @State private var scrubDay: String?
  @State private var foodScrubbing = false
  @State private var showGoals = false
  @State private var metric = FoodMetric.kcal
  @FocusState private var typing: Bool

  private var dayKey: String? { chosen ?? food.today }

  var body: some View {
    NavigationStack {
      ScrollViewReader { scroller in
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let problem = food.problem {
            Label(problem, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(Palette.gold)
              .padding(12).frame(maxWidth: .infinity, alignment: .leading)
              .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.gold.opacity(0.12)))
          }
          dayPicker
          if let day = food.day(dayKey) {
            summary(day)
            meals(day)
            chart(day).id("food-chart")
          } else {
            CardBox {
              Text(food.isLoading ? "Asking the server for the food log…" : "No food log on this phone yet. Pull down to fetch it.")
                .font(.subheadline).foregroundStyle(Palette.quiet)
            }
          }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 24)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) { HeaderArt(colour: Palette.gold).frame(height: 440).padding(.top, -160).allowsHitTesting(false) }
      }
      #if targetEnvironment(simulator)
      // Screenshots: `-NavFitScroll food-chart` opens the page scrolled to the chart.
      .task {
        guard SampleMode.on, UserDefaults.standard.string(forKey: "NavFitScroll") == "food-chart" else { return }
        try? await Task.sleep(for: .milliseconds(900))
        scroller.scrollTo("food-chart", anchor: .bottom)
      }
      #endif
      }
      .scrollDismissesKeyboard(.interactively)
      .refreshable {
        // Send fresh Apple Health readings first, so the burned energy is new too, then read the day.
        if !SampleMode.on, TokenStore.read() != nil { await SyncEngine.shared.sync() }
        await food.load(chosen)
        WidgetCenter.shared.reloadAllTimelines()
      }
      .background(Palette.page.ignoresSafeArea())
      .navigationTitle("Food")
      .navigationBarTitleDisplayMode(.inline)
      .toolbarBackground(.hidden, for: .navigationBar)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Goals") { showGoals = true }.accessibilityIdentifier("food.goals")
        }
      }
      .safeAreaInset(edge: .bottom) { inputBar }
    }
    .sheet(isPresented: $showGoals) {
      NavigationStack { FoodGoalsView(inSheet: true) }.environment(\.locale, Locale(identifier: "en_GB"))
    }
    .scrollDisabled(foodScrubbing)
    .environment(\.chartScrubbing, $foodScrubbing)
    .task {
      await food.load(chosen)
      #if targetEnvironment(simulator)
      // Screenshots: `-NavFitOpen <entry id>` opens that meal.
      if SampleMode.on, let id = UserDefaults.standard.string(forKey: "NavFitOpen") {
        open = food.day(nil)?.entries?.first { $0.id == id }
      }
      // Screenshots: `-NavFitGoals YES` opens the goals screen; `-NavFitMetric protein` picks the chart.
      if SampleMode.on, UserDefaults.standard.bool(forKey: "NavFitGoals") { showGoals = true }
      if SampleMode.on, let picked = UserDefaults.standard.string(forKey: "NavFitMetric").flatMap(FoodMetric.init(rawValue:)) { metric = picked }
      #endif
    }
    .sheet(item: $open) { entry in FoodEntrySheet(entry: entry) }
    .photosPicker(isPresented: $showLibrary, selection: $picked, matching: .images)
    .onChange(of: picked) { _, item in
      guard let item else { return }
      Task {
        if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { photo = FoodPhoto.jpeg(image) }
        picked = nil
      }
    }
    .fullScreenCover(isPresented: $showCamera) {
      CameraPicker { image in photo = image.flatMap { FoodPhoto.jpeg($0) } }.ignoresSafeArea()
    }
  }

  // MARK: Day

  private var dayPicker: some View {
    let today = food.today ?? DailySummary.dayKey(Date(), calendar: .current)
    let day = dayKey ?? today
    return HStack {
      Button { move(day, by: -1, today: today) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36) }
        .accessibilityLabel("Previous day")
      VStack(spacing: 1) {
        Text(day == today ? "Today" : HealthDraw.weekday(day)).font(.footnote).foregroundStyle(Palette.quiet)
        Text(HealthDraw.longLabel(day)).font(.headline).foregroundStyle(Palette.ink)
      }
      .frame(maxWidth: .infinity)
      Button { move(day, by: 1, today: today) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36) }
        .disabled(day >= today).accessibilityLabel("Next day")
    }
    .buttonStyle(.plain)
    .foregroundStyle(Palette.ink)
    .padding(6)
    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.well))
  }

  private func move(_ day: String, by count: Int, today: String) {
    let next = min(HealthDraw.shift(day, by: count), today)
    chosen = next == today ? nil : next
    Task { await food.load(chosen) }
  }

  // MARK: Ring and lines

  private func summary(_ day: FoodDay) -> some View {
    let entries = day.entries ?? []
    let eaten = FoodRules.eaten(entries)
    let ring = day.ring
    let isToday = day.day == nil || day.day == day.today
    let goals = day.goals ?? .none
    let totals = eaten == nil ? FoodTotals.zero : (day.totals ?? .zero)
    return VStack(spacing: 16) {
      RingDisc { FoodRingFace(ring: ring, eaten: eaten, line: 18, numberSize: 52) }
        .frame(width: 214)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FoodRingFace.words(ring))
        .accessibilityIdentifier("food.ring")
      if ring.state == .none {
        CardBox {
          VStack(alignment: .leading, spacing: 8) {
            Text("Set a goal").font(.headline).foregroundStyle(Palette.ink)
            Text("Set a daily kcal goal, or protein, carbs and fat, and the ring fills as you eat. \(FoodRules.whole(eaten ?? 0)) kcal eaten so far.")
              .font(.subheadline).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
            Button("Set a goal") { showGoals = true }
              .font(.subheadline.weight(.semibold)).buttonStyle(.borderedProminent).tint(Palette.gold)
              .accessibilityIdentifier("food.setGoal")
          }
        }
      } else {
        kcalLine(eaten: eaten, goal: day.kcalGoal)
      }
      VStack(spacing: 12) {
        MacroBar(metric: .protein, eaten: totals.protein, goal: goals.protein)
        MacroBar(metric: .carbs, eaten: totals.carbs, goal: goals.carbs)
        MacroBar(metric: .fat, eaten: totals.fat, goal: goals.fat)
      }
      .padding(16)
      .frame(maxWidth: .infinity)
      .cardSurface()
      if let burned = FoodRules.burnedLine(day.burned, partial: day.burnedPartial ?? false, today: isToday) {
        Text(burned).font(.footnote).foregroundStyle(Palette.quiet).frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("food.burned")
      }
    }
  }

  /// "1,840 of 2,450 kcal, 760 left", with the part over the goal in the second tone.
  private func kcalLine(eaten: Double?, goal: Double?) -> some View {
    let left = FoodGoalRules.left(eaten: eaten, goal: goal) ?? 0
    let head = Text("\(FoodRules.whole(eaten ?? 0))").font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
      + Text(" of \(FoodRules.whole(goal ?? 0)) kcal").font(.title3.monospacedDigit()).foregroundStyle(Palette.quiet)
    let rest = left >= 0
      ? Text("\(FoodRules.whole(left)) kcal left").foregroundStyle(Palette.ink)
      : Text("Over by \(FoodRules.whole(-left)) kcal").foregroundStyle(Palette.over)
    return VStack(spacing: 4) {
      head
      rest.font(.headline.monospacedDigit())
    }
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("food.kcalLine")
  }

  private func line(_ glyph: String, _ text: String) -> some View {
    HStack(spacing: 8) {
      Glyph(name: glyph, size: 18, colour: Palette.gold)
      Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
    }
  }

  // MARK: Meals

  @ViewBuilder
  private func meals(_ day: FoodDay) -> some View {
    let groups = FoodRules.grouped(day.entries ?? [])
    if groups.isEmpty {
      CardBox {
        VStack(alignment: .leading, spacing: 6) {
          Text("Nothing logged \(dayKey == nil || dayKey == food.today ? "today" : "this day")").font(.headline).foregroundStyle(Palette.ink)
          Text("Type what you ate below, or take a photo. The server works out each item in about a minute.")
            .font(.subheadline).foregroundStyle(Palette.quiet)
        }
      }
    }
    ForEach(groups, id: \.meal) { group in
      HStack(spacing: 8) {
        Glyph(name: group.meal, size: 18, colour: Palette.gold)
        Text(FoodRules.mealTitle(group.meal)).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
        Spacer()
        let ready = group.entries.filter(\.ready)
        let kcal = ready.reduce(0) { $0 + $1.totals.kcal }
        if kcal > 0 {
          VStack(alignment: .trailing, spacing: 1) {
            Text("\(FoodRules.whole(kcal)) kcal").font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(Palette.ink)
            Text(FoodRules.macros(protein: ready.reduce(0) { $0 + $1.totals.protein }, carbs: ready.reduce(0) { $0 + $1.totals.carbs },
                                  fat: ready.reduce(0) { $0 + $1.totals.fat }))
              .font(.caption.monospacedDigit()).foregroundStyle(Palette.quiet)
          }
        }
      }
      .padding(.top, 6)
      ForEach(group.entries) { entry in
        Button { open = entry } label: { entryCard(entry) }.buttonStyle(.plain)
      }
    }
  }

  private func entryCard(_ entry: FoodEntry) -> some View {
    CardBox(padding: 14) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline) {
          Text(entry.text.isEmpty ? "Photo" : entry.text).font(.subheadline.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(2)
          Spacer(minLength: 8)
          Text(Self.clock(entry.time)).font(.caption.monospacedDigit()).foregroundStyle(Palette.quiet)
        }
        switch entry.state {
        case "working":
          HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(Palette.gold)
            Text("Working it out on the server…").font(.footnote).foregroundStyle(Palette.quiet)
          }
        case "failed":
          Text(entry.reason ?? "This meal could not be worked out.").font(.footnote).foregroundStyle(Palette.gold)
        default:
          ForEach(entry.items) { item in
            HStack {
              Text(item.name).font(.footnote).foregroundStyle(Palette.ink.opacity(0.9)).lineLimit(1)
              Text("\(FoodRules.whole(item.grams)) g").font(.caption.monospacedDigit()).foregroundStyle(Palette.quiet)
              Spacer(minLength: 6)
              Text("\(FoodRules.whole(item.kcal)) kcal · \(FoodRules.macros(protein: item.protein, carbs: item.carbs, fat: item.fat))").font(.caption.monospacedDigit()).foregroundStyle(Palette.quiet)
            }
          }
          Divider().overlay(Palette.ink.opacity(0.08))
          HStack {
            Text("\(FoodRules.whole(entry.totals.kcal)) kcal").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
            MacroDots(protein: entry.totals.protein, carbs: entry.totals.carbs, fat: entry.totals.fat)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.quiet)
          }
        }
      }
    }
  }

  static func clock(_ iso: String) -> String {
    guard let date = FoodRules.parseTime(iso) else { return "" }
    return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "en_GB")))
  }

  // MARK: Chart

  @ViewBuilder
  private func chart(_ day: FoodDay) -> some View {
    let rows = day.history ?? []
    if rows.contains(where: { $0.eaten != nil || $0.goal != nil }) {
      let tone = Palette.macro(metric)
      let goals = rows.filter { $0.goal(metric) != nil }
      CardBox {
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text("14 days").font(.headline).foregroundStyle(Palette.ink)
            Spacer()
          }
          Picker("Show", selection: $metric) {
            ForEach(FoodMetric.allCases) { Text($0.title).tag($0) }
          }
          .pickerStyle(.segmented)
          .accessibilityIdentifier("food.chartMetric")
          // While a thumb is on the chart, the day under it replaces the key, above the plot.
          if let scrubDay {
            let hit = rows.first { $0.d == scrubDay }
            ScrubReadout(text: ChartScrub.readout(scrubDay, Self.readout(hit, metric: metric)), colour: tone)
          } else {
            HStack(spacing: 14) {
              key(tone, metric == .kcal ? "Eaten" : metric.title)
              if !goals.isEmpty { goalKey }
            }
          }
          Chart {
            ForEach(rows) { row in
              if let value = row.value(metric) {
                BarMark(x: .value("Day", HealthDraw.date(row.d)!, unit: .day), y: .value(metric.title, value))
                  .foregroundStyle(row.goal(metric).map { value > $0 * FoodGoalRules.atHigh } == true && metric == .kcal ? Palette.over.opacity(0.85) : tone.opacity(0.85))
                  .cornerRadius(4)
              }
            }
            ForEach(goals) { row in
              LineMark(x: .value("Day", HealthDraw.date(row.d)!, unit: .day), y: .value("Goal", row.goal(metric)!), series: .value("Line", "goal"))
                .foregroundStyle(Palette.ink.opacity(0.75)).interpolationMethod(.stepCenter)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            if let scrubDay, let date = HealthDraw.date(scrubDay) {
              RuleMark(x: .value("Day", date, unit: .day)).foregroundStyle(Palette.ink.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1))
            }
          }
          .scrubbable($scrubDay, first: rows.first?.d ?? "", last: rows.last?.d ?? "", spans: true)
          .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 4)) { _ in
              AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Palette.quiet)
            }
          }
          .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
              AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
              AxisValueLabel().foregroundStyle(Palette.quiet)
            }
          }
          .frame(height: 160)
          .accessibilityIdentifier("food.chart")
        }
      }
    }
  }

  /// The scrub readout for one day: "1,840 kcal of a 2,450 goal" or "80 g protein of a 160 g goal".
  static func readout(_ row: FoodDay.History?, metric: FoodMetric) -> String? {
    guard let row else { return nil }
    let unit = metric == .kcal ? " kcal" : " g"
    let name = metric == .kcal ? "" : " " + metric.title.lowercased()
    let value = row.value(metric).map { "\(FoodRules.whole($0))\(unit)\(name)" }
    let goal = row.goal(metric).map { "goal \(FoodRules.whole($0))\(unit)" }
    let parts = [value ?? "Nothing logged", goal].compactMap { $0 }
    return parts.joined(separator: ", ")
  }

  private var goalKey: some View {
    HStack(spacing: 5) {
      Rectangle().fill(Palette.ink.opacity(0.75)).frame(width: 12, height: 1.5)
      Text("Goal").font(.caption).foregroundStyle(Palette.quiet)
    }
  }

  private func key(_ colour: Color, _ name: String) -> some View {
    HStack(spacing: 5) {
      RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 10, height: 10)
      Text(name).font(.caption).foregroundStyle(Palette.quiet)
    }
  }

  // MARK: Input

  private var inputBar: some View {
    VStack(spacing: 8) {
      if let photo, let image = UIImage(data: photo) {
        HStack(spacing: 10) {
          Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
          Text("Photo ready to send").font(.footnote).foregroundStyle(Palette.quiet)
          Spacer()
          Button("Remove") { self.photo = nil }.font(.footnote)
        }
      }
      HStack(spacing: 10) {
        Menu {
          Button { showCamera = true } label: { Label("Take Photo", systemImage: "camera") }
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
          Button { showLibrary = true } label: { Label("Choose Photo", systemImage: "photo.on.rectangle") }
        } label: {
          Image(systemName: "camera").font(.system(size: 17, weight: .medium)).foregroundStyle(Palette.ink)
            .frame(width: 42, height: 42).background(Circle().fill(Palette.card))
        }
        .accessibilityLabel("Add a photo")
        TextField("What did you eat?", text: $text, axis: .vertical)
          .lineLimit(1...4)
          .focused($typing)
          .padding(.horizontal, 14).padding(.vertical, 11)
          .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(Palette.card))
          .submitLabel(.send)
          .onSubmit(send)
        Button(action: send) {
          Group {
            if food.isSending { ProgressView().tint(.black) } else { Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)) }
          }
          .foregroundStyle(.black).frame(width: 42, height: 42).background(Circle().fill(canSend ? Palette.gold : Palette.gold.opacity(0.35)))
        }
        .disabled(!canSend)
        .accessibilityLabel("Log this meal")
      }
    }
    .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
    .background(Palette.page.opacity(0.96))
  }

  private var canSend: Bool { !food.isSending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || photo != nil) }

  private func send() {
    guard canSend else { return }
    let words = text
    let image = photo
    Task {
      if await food.add(text: words, photo: image) {
        text = ""
        photo = nil
        typing = false
        chosen = nil
      }
    }
  }
}

/// One meal opened: its items with grams to correct, the note on what was assumed, the confidence, and delete.
struct FoodEntrySheet: View {
  let entry: FoodEntry
  var food = FoodModel.shared
  @Environment(\.dismiss) private var dismiss
  @State private var grams: [String: String] = [:]
  @State private var removed: Set<String> = []
  @State private var confirmDelete = false

  private var edited: [FoodItem] {
    let numbers = grams.compactMapValues { Double($0.replacingOccurrences(of: ",", with: ".")) }
    return FoodRules.corrected(entry.items.filter { !removed.contains($0.id) }, grams: numbers)
  }
  private var changed: Bool { edited != entry.items }

  var body: some View {
    NavigationStack {
      List {
        Section {
          Text(entry.text.isEmpty ? "Photo" : entry.text)
          LabeledContent("Meal", value: FoodRules.mealTitle(entry.meal))
          LabeledContent("Time", value: FoodTab.clock(entry.time))
        }
        if entry.ready || !entry.items.isEmpty {
          Section {
            ForEach(entry.items.filter { !removed.contains($0.id) }) { item in
              VStack(alignment: .leading, spacing: 6) {
                Text(item.name).font(.subheadline.weight(.medium))
                HStack {
                  TextField("Grams", text: Binding(get: { grams[item.id] ?? FoodRules.whole(item.grams) }, set: { grams[item.id] = $0 }))
                    .keyboardType(.decimalPad).frame(width: 70).textFieldStyle(.roundedBorder)
                  Text("g").foregroundStyle(.secondary)
                  Spacer()
                  let now = edited.first { $0.name == item.name } ?? item
                  Text("\(FoodRules.whole(now.kcal)) kcal · \(FoodRules.macros(protein: now.protein, carbs: now.carbs, fat: now.fat))").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
              }
              .swipeActions { Button("Remove", role: .destructive) { removed.insert(item.id) } }
            }
          } header: {
            Text("Items")
          } footer: {
            Text("Change the grams and the figures follow. Swipe an item to remove it.")
          }
          Section("What was assumed") {
            Text(entry.note ?? "Nothing noted.").font(.footnote)
            if let confidence = entry.confidence { LabeledContent("Confidence", value: confidence.capitalized) }
          }
        } else if entry.working {
          Section { Label("Working it out on the server…", systemImage: "hourglass") }
        } else {
          Section { Text(entry.reason ?? "This meal could not be worked out.") }
        }
        Section {
          Button("Delete meal", role: .destructive) { confirmDelete = true }
        }
      }
      .navigationTitle(FoodRules.mealTitle(entry.meal))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { Task { if await food.save(entry, items: edited) { dismiss() } } }
            .disabled(!changed || edited.isEmpty || food.isSending)
        }
      }
      .confirmationDialog("Delete this meal?", isPresented: $confirmDelete, titleVisibility: .visible) {
        Button("Delete meal", role: .destructive) { Task { if await food.delete(entry) { dismiss() } } }
      }
    }
  }
}

/// The camera, for a photo of a meal.
struct CameraPicker: UIViewControllerRepresentable {
  let done: (UIImage?) -> Void
  @Environment(\.dismiss) private var dismiss

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let parent: CameraPicker
    init(_ parent: CameraPicker) { self.parent = parent }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
      parent.done(info[.originalImage] as? UIImage)
      parent.dismiss()
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
      parent.done(nil)
      parent.dismiss()
    }
  }
}
