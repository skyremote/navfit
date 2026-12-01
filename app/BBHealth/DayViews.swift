import SwiftUI

/// The day in words under the rings: a short bold title and a few lines from the server's summary worker,
/// cut to four lines. A tap opens the whole text, when it was written, and the day's earlier versions.
struct DaySummary: View {
  let versions: [DayWords]
  @State private var open = false

  var body: some View {
    if let latest = versions.last {
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(latest.h).font(.subheadline.weight(.bold)).foregroundStyle(Palette.ink)
          Spacer(minLength: 4)
          Image(systemName: open ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            .font(.caption.weight(.semibold)).foregroundStyle(Palette.quiet)
            .accessibilityHidden(true)
        }
        Text(latest.x).font(.subheadline).foregroundStyle(Palette.ink.opacity(0.86))
          .lineLimit(open ? nil : 4).fixedSize(horizontal: false, vertical: true)
          .lineSpacing(2)
        if open {
          Text(latest.writtenLine).font(.caption).foregroundStyle(Palette.quiet)
          ForEach(versions.dropLast().reversed()) { earlier in
            Divider().overlay(Palette.ink.opacity(0.08)).padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 3) {
              Text(earlier.h).font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
              Text(earlier.x).font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
              Text(earlier.writtenLine).font(.caption2).foregroundStyle(Palette.quiet)
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .onTapGesture { withAnimation(.snappy) { open.toggle() } }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isButton)
      .accessibilityHint(open ? "Shows less" : "Shows the whole summary")
    }
  }
}

/// The month calendar from the date title: tabs for each ring, a month grid with a small ring per day
/// in that ring's colour, Today, and stepping between months. Picking a day moves the Health tab there.
struct MonthCalendar: View {
  let answer: HealthDays
  let today: String
  let chosen: String
  /// NavFit's Recovery by day (never Oura's).
  let recovery: [String: Int]
  let pick: (String) -> Void
  @State private var tab = "recovery"
  @State private var month = ""
  var food = FoodModel.shared

  var body: some View {
    let first = answer.days?.first?.d ?? today
    let mode = answer.mode
    let shown = month.isEmpty ? MonthGrid.month(of: chosen) : month
    let rows = Dictionary((answer.days ?? []).map { ($0.d, $0) }, uniquingKeysWith: { a, _ in a })
    let foodDays = Dictionary(food.days.values.flatMap { $0.history ?? [] }.map { ($0.d, $0) }, uniquingKeysWith: { a, _ in a })
    let colour = Palette.family(colourName(tab))
    VStack(spacing: 0) {
      Picker("Ring", selection: $tab) {
        ForEach(MonthGrid.tabs, id: \.key) { Text($0.title).tag($0.key) }
      }
      .pickerStyle(.segmented)
      .padding(.horizontal, 16).padding(.top, 20)

      HStack {
        Button { month = MonthGrid.shift(month: shown, by: -1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36) }
          .disabled(!MonthGrid.canStep(shown, by: -1, first: first, today: today))
          .accessibilityLabel("Previous month")
        Spacer()
        Text(MonthGrid.monthTitle(shown)).font(.title3.weight(.semibold)).foregroundStyle(Palette.ink)
        Spacer()
        Button { month = MonthGrid.shift(month: shown, by: 1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36) }
          .disabled(!MonthGrid.canStep(shown, by: 1, first: first, today: today))
          .accessibilityLabel("Next month")
      }
      .font(.body.weight(.semibold)).tint(Palette.ink)
      .padding(.horizontal, 12).padding(.top, 14)

      HStack(spacing: 6) {
        ForEach(MonthGrid.weekdays, id: \.self) { Text($0).font(.caption).foregroundStyle(Palette.quiet).frame(maxWidth: .infinity) }
      }
      .padding(.horizontal, 12).padding(.top, 10)

      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 8) {
          ForEach(Array(MonthGrid.cells(shown).enumerated()), id: \.offset) { _, cell in
            if let day = cell {
              let open = MonthGrid.canPick(day, first: first, today: today)
              let value = open ? MonthGrid.value(tab, day: day, row: rows[day], recovery: recovery, food: foodDays, mode: mode) : nil
              let over = open && tab == "food" && MonthGrid.foodOver(day: day, food: foodDays)
              Button { pick(day) } label: {
                VStack(spacing: 6) {
                  MiniRing(value: value, colour: over ? Palette.over : open ? colour : Palette.quiet.opacity(0.5), size: 24, line: 4)
                    .frame(width: 26, height: 26)
                  Text(String(Int(day.suffix(2)) ?? 0)).font(.footnote.weight(day == chosen ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(day == today ? Palette.blue : open ? Palette.ink : Palette.quiet.opacity(0.6))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 9)
                .background(Capsule().fill(day == chosen ? Palette.card : Color.clear).shadow(color: day == chosen ? Palette.shadow : .clear, radius: 6, y: 2))
                .overlay(Capsule().strokeBorder(Palette.ink.opacity(day == chosen ? 0 : 0.08)))
              }
              .buttonStyle(.plain)
              .disabled(!open)
              .accessibilityLabel("\(HealthDraw.longLabel(day))\(value.map { ", \(tabTitle(tab)) \(Int($0.rounded()))" } ?? "")\(over ? ", over goal" : "")")
            } else {
              Color.clear.frame(height: 1)
            }
          }
        }
        .padding(.horizontal, 12).padding(.top, 8)
      }

      Divider().overlay(Palette.ink.opacity(0.08))
      HStack {
        Button("Today") { pick(today) }.font(.body.weight(.semibold)).tint(Palette.blue)
        Spacer()
        if chosen != today { Text("Showing \(HealthDraw.dayLabel(chosen))").font(.footnote).foregroundStyle(Palette.quiet) }
      }
      .padding(.horizontal, 20).padding(.vertical, 14)
    }
    .background(Palette.page.ignoresSafeArea())
    .task(id: shown) { await loadFood(shown) }
  }

  private func colourName(_ tab: String) -> String {
    switch tab {
    case "strain": "green"
    case "sleep": "blue"
    case "food": "gold"
    default: "violet"
    }
  }

  private func tabTitle(_ key: String) -> String { MonthGrid.tabs.first { $0.key == key }?.title ?? key }

  /// The server sends 14 days of food per request, so three requests cover a month.
  private func loadFood(_ month: String) async {
    let last = min(month + String(format: "-%02d", MonthGrid.daysIn(month)), today)
    for back in [0, 14, 28] {
      let day = HealthDraw.shift(last, by: -back)
      guard day.hasPrefix(month) || back == 0, food.days[day] == nil else { continue }
      await food.load(day == today ? nil : day)
    }
  }
}
