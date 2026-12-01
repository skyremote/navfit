import SwiftUI

/// The three tabs. The app always opens on Health; a tap on a widget can lead elsewhere (see `AppRoute`).
struct RootView: View {
  let engine: SyncEngine
  @State private var tab = RootView.startTab
  @Bindable private var strength = StrengthModel.shared
  @Environment(\.openURL) private var openURL

  var body: some View {
    #if targetEnvironment(simulator)
    if WidgetPreview.wanted { WidgetPreview().preferredColorScheme(.dark) } else { tabs }
    #else
    tabs
    #endif
  }

  private var tabs: some View {
    TabView(selection: $tab) {
      HealthTab()
        .tabItem { Label { Text("Health") } icon: { Image("glyph-tab-health").renderingMode(.template) } }
        .tag("health")
      WorkoutsTab()
        .tabItem { Label { Text("Workouts") } icon: { Image("glyph-tab-workouts").renderingMode(.template) } }
        .tag("workouts")
      FoodTab()
        .tabItem { Label { Text("Food") } icon: { Image("glyph-tab-food").renderingMode(.template) } }
        .tag("food")
      ContentView(engine: engine)
        .tabItem { Label { Text("Settings") } icon: { Image("glyph-tab-settings").renderingMode(.template) } }
        .tag("settings")
    }
    .tint(Palette.ink)
    // A running workout covers everything until it is finished or hidden; it comes back after a relaunch.
    .fullScreenCover(isPresented: $strength.liveShown) {
      LiveWorkoutView().environment(\.locale, Locale(identifier: "en_GB"))
    }
    .sheet(item: $strength.summaryFor) { target in
      SessionSummaryView(sessionId: target.id, justFinished: target.justFinished).environment(\.locale, Locale(identifier: "en_GB"))
    }
    // One number and date style everywhere: British English, whatever the phone's region.
    .environment(\.locale, Locale(identifier: "en_GB"))
    .onOpenURL { url in
      switch AppRoute.from(url) {
      case .health: tab = "health"
      case .workouts: tab = "workouts"
      case .settings: tab = "settings"
      case .food: tab = "food"
      case .outside(let address):
        tab = "health"
        openURL(address)
      case .file(let file):
        // A picture or PDF from another app: Workouts, then "Log a past workout" with it attached.
        tab = "workouts"
        strength.receiveShared(file)
      }
    }
  }

  /// Health at every launch. Screenshots in the simulator may start elsewhere with `-NavFitTab`.
  private static var startTab: String {
    #if targetEnvironment(simulator)
    UserDefaults.standard.string(forKey: "NavFitTab") ?? "health"
    #else
    "health"
    #endif
  }
}
