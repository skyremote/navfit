import Charts
import SwiftUI

/// Set by a page's scroll view so a chart can hold the page still while a thumb runs along it.
private struct ScrubbingKey: EnvironmentKey { static let defaultValue: Binding<Bool>? = nil }
extension EnvironmentValues {
  var chartScrubbing: Binding<Bool>? {
    get { self[ScrubbingKey.self] }
    set { self[ScrubbingKey.self] = newValue }
  }
}

/// Run a thumb along a chart, as in Apple Health: a sideways drag picks the day under the thumb (a
/// light tick at each new day), a vertical drag still scrolls the page, and lifting the thumb lets
/// go. The chart draws the line and the larger point itself from `selected`.
struct ChartScrubber: ViewModifier {
  @Binding var selected: String?
  let first: String
  let last: String
  /// Bars fill their whole day; points sit at its start.
  var spans = false
  @Environment(\.chartScrubbing) private var scrubbing
  @State private var sideways: Bool?

  func body(content: Content) -> some View {
    content
      .chartOverlay { proxy in
        GeometryReader { box in
          Rectangle().fill(.clear).contentShape(Rectangle())
            .simultaneousGesture(
              DragGesture(minimumDistance: 8)
                .onChanged { drag in
                  // Decide once per touch: mostly sideways scrubs, mostly up or down leaves the page to scroll.
                  if sideways == nil {
                    sideways = abs(drag.translation.width) > abs(drag.translation.height)
                    if sideways == true { scrubbing?.wrappedValue = true }
                  }
                  guard sideways == true, let plot = proxy.plotFrame else { return }
                  let x = drag.location.x - box[plot].origin.x
                  guard let date: Date = proxy.value(atX: x), let day = ChartScrub.snap(date, first: first, last: last, spans: spans) else { return }
                  if day != selected { selected = day }
                }
                .onEnded { _ in
                  sideways = nil
                  scrubbing?.wrappedValue = false
                  withAnimation(.easeOut(duration: 0.3)) { selected = nil }
                })
        }
      }
      .sensoryFeedback(.selection, trigger: selected) { old, new in new != nil && old != new }
  }
}

extension View {
  func scrubbable(_ selected: Binding<String?>, first: String, last: String, spans: Bool = false) -> some View {
    modifier(ChartScrubber(selected: selected, first: first, last: last, spans: spans))
  }
}

/// The readout above a chart while a thumb is on it: the date and value, and the usual band small.
struct ScrubReadout: View {
  let text: String
  var band: String? = nil
  let colour: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(text).font(.headline.monospacedDigit()).foregroundStyle(Palette.ink).lineLimit(1).minimumScaleFactor(0.8)
      Text(band ?? " ").font(.caption).foregroundStyle(Palette.quiet)
    }
    .padding(.horizontal, 12).padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(colour.opacity(0.16)))
    .accessibilityElement(children: .combine)
  }
}
