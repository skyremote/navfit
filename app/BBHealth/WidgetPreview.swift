import SwiftUI
import WidgetKit

#if targetEnvironment(simulator)
/// Simulator only, for screenshots: the NavFit widget drawn in the app at its medium and small sizes
/// from a saved health/now answer (`-NavFitWidgetFile <path>`), since the simulator cannot be made to
/// place a widget on the home screen. It never exists in a build for a phone.
struct WidgetPreview: View {
  static var wanted: Bool { UserDefaults.standard.string(forKey: "NavFitWidgetFile") != nil }

  private var now: HealthNow? {
    guard let path = UserDefaults.standard.string(forKey: "NavFitWidgetFile"), let data = FileManager.default.contents(atPath: path) else { return nil }
    return try? JSONDecoder().decode(HealthNow.self, from: data)
  }

  var body: some View {
    let entry = HealthEntry(date: Date(), now: now, problem: now == nil ? "No saved answer" : nil)
    VStack(spacing: 28) {
      Text("NavFit widget, medium").font(.caption).foregroundStyle(.white.opacity(0.7))
      HealthWidgetView(entry: entry, fixedFamily: .systemMedium)
        .padding(16)
        .frame(width: 364, height: 170)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.11, green: 0.13, blue: 0.19)], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
      Text("Small").font(.caption).foregroundStyle(.white.opacity(0.7))
      HealthWidgetView(entry: entry, fixedFamily: .systemSmall)
        .padding(14)
        .frame(width: 170, height: 170)
        .background(LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.11, green: 0.13, blue: 0.19)], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(LinearGradient(colors: [Color(red: 0.16, green: 0.2, blue: 0.32), Color(red: 0.05, green: 0.06, blue: 0.1)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
  }
}
#endif
