import SwiftUI

/// One reading's own page, for any reading: the chosen day's value, its standing and source, the low,
/// median and high of the range, the full chart, and the last 14 readings.
struct ReadingPage: View {
  let key: String
  @State var day: String
  @State private var range = 30
  var feed = HealthFeedModel.shared
  var phone = PhoneModel.shared

  var body: some View {
    let series = feed.answer.flatMap { SeriesBook.series(key, feed: $0, phone: phone) }
    DetailScroll(title: series?.title ?? "Reading", day: $day) {
      if let series {
        content(series)
      } else {
        CardBox { Text("This reading is not in the data on this phone yet.").font(.subheadline).foregroundStyle(Palette.quiet) }
      }
    }
    .task { await phone.loadDaily() }
    .task(id: range) {
      // The phone keeps about 100 nights at hand; a longer range reads the whole year once.
      if range > 90 || HealthDraw.shift(day, by: 1 - range) < (phone.nights.first?.day ?? ""), SeriesBook.isPhoneNight(key) { await phone.loadYear() }
    }
  }

  @ViewBuilder
  private func content(_ series: Series) -> some View {
    let colour = Palette.family(series.colour)
    let value = series.values[day]
    let (figure, unit) = value.map { series.parts($0) } ?? ("–", nil)
    CardBox {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 8) {
          Glyph(name: series.glyph, size: 20, colour: colour)
            .frame(width: 36, height: 36).background(Circle().fill(colour.opacity(0.16)))
          Text(series.title).font(.headline).foregroundStyle(Palette.ink)
        }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text(figure).font(.system(size: 46, weight: .semibold, design: .rounded)).foregroundStyle(Palette.ink).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
          if let unit { Text(unit).font(.title3.weight(.medium)).foregroundStyle(Palette.quiet) }
        }
        if value == nil {
          Text("No reading on this day").font(.subheadline).foregroundStyle(Palette.quiet)
        } else {
          StandingLabel(standing: series.standing(on: day), colour: colour)
        }
        Text("From \(series.source)").font(.footnote).foregroundStyle(Palette.quiet)
        if let about = series.about {
          Text(about).font(.footnote).foregroundStyle(Palette.quiet).fixedSize(horizontal: false, vertical: true)
        }
      }
    }
    CardBox {
      ReadingChart(series: series, day: day, first: feed.answer?.days?.first?.d ?? day, range: $range)
    }
    SectionTitle(text: "Last 14 readings")
    CardBox(padding: 0) {
      let recent = series.values.filter { $0.key <= day }.sorted { $0.key > $1.key }.prefix(14)
      VStack(spacing: 0) {
        if recent.isEmpty {
          Text("No readings up to this day.").font(.subheadline).foregroundStyle(Palette.quiet).padding(16)
        }
        ForEach(Array(recent.enumerated()), id: \.element.key) { index, entry in
          if index > 0 { Divider().overlay(Palette.ink.opacity(0.06)) }
          Button { withAnimation(.snappy) { day = entry.key } } label: {
            HStack {
              VStack(alignment: .leading, spacing: 1) {
                Text(HealthDraw.weekday(entry.key) + " " + HealthDraw.dayLabel(entry.key)).font(.subheadline).foregroundStyle(Palette.ink)
                if let text = HealthDraw.standingText(series.standing(on: entry.key)) {
                  Text(text).font(.caption).foregroundStyle(Palette.quiet)
                }
              }
              Spacer()
              Text(series.write(entry.value)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(entry.key == day ? Palette.ink.opacity(0.04) : .clear)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
    }
  }
}
