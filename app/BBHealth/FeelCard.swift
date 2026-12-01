import SwiftUI

/// "How do you feel this morning?" against a usual morning: five steps, tags about the night before
/// (behind a tap when compact), and the drinks for Alcohol. One tap on a step saves. Changing a tag
/// after a rating saves at once. Optional: the scores never wait for it.
struct FeelEditor: View {
  let day: String
  let today: String
  let row: HealthDays.Day?
  /// Smaller steps, and the tags behind a tap.
  var compact = false
  /// Called after a step is tapped.
  var onRated: () -> Void = {}
  var store = FeelStore.shared
  @State private var tags: [String] = []
  @State private var drinks: Int?
  @State private var loadedFor: String?
  @State private var tagsOpen = false

  var body: some View {
    let entry = store.entry(for: day, feed: row)
    VStack(alignment: .leading, spacing: compact ? 10 : 14) {
      HStack(spacing: compact ? 8 : 10) {
        ForEach(Array(Feel.steps), id: \.self) { step in
          let on = entry?.feel == step
          Button {
            store.rate(step, tags: tags, drinks: drinks, for: day, today: today, feed: row)
            onRated()
          } label: {
            VStack(spacing: 6) {
              Text(String(step)).font(.headline.monospacedDigit()).foregroundStyle(on ? Color.white : Palette.ink)
                .frame(maxWidth: .infinity).frame(height: compact ? 36 : 44)
                .background(Circle().fill(on ? Palette.gold : Palette.well))
                .overlay(Circle().strokeBorder(on ? .clear : Palette.ink.opacity(0.12)))
              Text(Feel.label(step) ?? " ").font(.caption2).foregroundStyle(Palette.quiet).lineLimit(1).minimumScaleFactor(0.7)
            }
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(step) of 5\(Feel.label(step).map { ", \($0)" } ?? "")")
          .accessibilityAddTraits(on ? .isSelected : [])
        }
      }
      if compact && !tagsOpen {
        Button { withAnimation(.snappy) { tagsOpen = true } } label: {
          Label(tags.isEmpty ? "Add what happened last night" : "Last night: " + Feel.tags.filter { tags.contains($0.key) }.map(\.word).joined(separator: ", "),
                systemImage: "plus.circle")
            .font(.footnote).foregroundStyle(Palette.quiet)
        }
        .buttonStyle(.plain)
      } else {
      VStack(alignment: .leading, spacing: 8) {
        Text(Feel.tagsHeading).font(.footnote.weight(.medium)).foregroundStyle(Palette.quiet)
        HStack(spacing: 6) {
          ForEach(Feel.tags, id: \.key) { tag in
            let on = tags.contains(tag.key)
            Button { toggle(tag.key, entry: entry) } label: {
              Text(tag.word).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? Color.white : Palette.ink)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(Capsule().fill(on ? Palette.gold : Palette.well))
                .overlay(Capsule().strokeBorder(on ? .clear : Palette.ink.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
          }
        }
        if tags.contains("alcohol") {
          HStack(spacing: 10) {
            Text("Drinks").font(.footnote).foregroundStyle(Palette.quiet)
            Spacer()
            stepButton("minus", label: "One fewer drink", enabled: (drinks ?? 1) > Feel.drinks.lowerBound) {
              drinks = max(Feel.drinks.lowerBound, (drinks ?? 1) - 1)
            }
            Text(drinks.map(String.init) ?? "–").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink).frame(minWidth: 24)
            stepButton("plus", label: "One more drink", enabled: (drinks ?? 0) < Feel.drinks.upperBound) {
              drinks = min(Feel.drinks.upperBound, (drinks ?? 0) + 1)
            }
          }
          .onChange(of: drinks) { _, _ in saveTags(entry: store.entry(for: day, feed: row)) }
        }
      }
      }
    }
    .onAppear { load(entry) }
    .onChange(of: day) { _, _ in load(store.entry(for: day, feed: row)) }
  }

  private func load(_ entry: FeelEntry?) {
    tags = entry?.tags ?? []
    drinks = entry?.drinks
    loadedFor = day
  }

  private func toggle(_ tag: String, entry: FeelEntry?) {
    if let index = tags.firstIndex(of: tag) { tags.remove(at: index) } else { tags.append(tag) }
    saveTags(entry: entry)
  }

  /// With a rating already given, a change to the tags or drinks is saved at once; the rating's time stays.
  private func saveTags(entry: FeelEntry?) {
    guard let entry, let next = Feel.clean(FeelEntry(feel: entry.feel, tags: tags, drinks: drinks)),
          next.tags != entry.tags || next.drinks != entry.drinks else { return }
    store.rate(entry.feel, tags: tags, drinks: drinks, for: day, today: today, feed: row)
  }

  private func stepButton(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.footnote.weight(.bold)).frame(width: 32, height: 32)
        .background(Circle().fill(Palette.well)).foregroundStyle(enabled ? Palette.ink : Palette.quiet.opacity(0.4))
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .accessibilityLabel(label)
  }
}

/// The Health tab's slim optional line for today, under the rings: the question, five numbers and a
/// close button on one line. Once rated it folds to one quiet line; a tap opens the full rating
/// (steps, tags about the night before, drinks) to change it. The scores never wait for it.
struct FeelCard: View {
  let today: String
  let row: HealthDays.Day?
  /// The morning the row is about; today on the Health tab, the page's day on the Recovery page.
  var day: String? = nil
  var store = FeelStore.shared
  @State private var open = false

  var body: some View {
    let on = day ?? today
    let entry = store.entry(for: on, feed: row)
    if open, entry != nil {
      CardBox(padding: 12) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 8) {
            Glyph(name: "feel", size: 16, colour: Palette.gold)
            Text(on == today ? Feel.question : "How did you feel that morning?").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            Button("Done") { withAnimation(.snappy) { open = false } }.font(.subheadline.weight(.medium)).tint(Palette.gold)
          }
          FeelEditor(day: on, today: today, row: row, compact: true) { withAnimation(.snappy) { open = false } }
        }
      }
    } else if let entry {
      Button { withAnimation(.snappy) { open = true } } label: {
        HStack(spacing: 8) {
          Glyph(name: "feel", size: 15, colour: Palette.gold)
          Text("\(on == today ? "This morning" : "That morning"): \(Feel.line(entry))").font(.footnote.weight(.medium)).foregroundStyle(Palette.ink).lineLimit(1)
          Spacer(minLength: 4)
          Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Palette.quiet)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Capsule().fill(Palette.card))
        .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityHint("Opens the rating to change it")
    } else if store.asks(on, feed: row) {
      FeelLine(day: on, today: today, row: row, store: store)
    }
  }
}

/// The question as one slim line: "How do you feel?", the five numbers and a close button.
struct FeelLine: View {
  let day: String
  let today: String
  let row: HealthDays.Day?
  var store = FeelStore.shared

  var body: some View {
    HStack(spacing: 6) {
      Glyph(name: "feel", size: 15, colour: Palette.gold)
      Text(day == today ? Feel.shortQuestion : "That morning?").font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
        .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
      Spacer(minLength: 2)
      ForEach(Array(Feel.steps), id: \.self) { step in
        Button {
          withAnimation(.snappy) { store.rate(step, tags: [], drinks: nil, for: day, today: today, feed: row) }
        } label: {
          Text(String(step)).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
            .frame(width: 30, height: 30)
            .background(Circle().fill(Palette.well))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(step) of 5\(Feel.label(step).map { ", \($0)" } ?? "")")
      }
      Button { withAnimation(.snappy) { store.skip(day) } } label: {
        Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Palette.quiet).frame(width: 26, height: 30)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Not today")
    }
    .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 5)
    .background(Capsule().fill(Palette.card))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(Feel.question) 1 is much worse than a usual morning, 5 much better.")
  }
}
