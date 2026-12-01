import HealthKit
import SwiftUI
import WatchKit

/// Called by the system when the iPhone starts a workout (`startWatchApp(toHandle:)`) and when the app
/// is relaunched in the middle of one.
final class WatchDelegate: NSObject, WKApplicationDelegate {
  func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
    WatchModel.shared.startedFromPhone()
  }

  func handleActiveWorkoutRecovery() {
    Task { await WorkoutRunner.shared.recover() }
  }
}

@main
struct NavFitWatchApp: App {
  @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate

  var body: some Scene {
    WindowGroup {
      WatchRoot()
        .onAppear { WatchModel.shared.launch() }
    }
  }
}

struct WatchRoot: View {
  var model = WatchModel.shared

  var body: some View {
    switch model.screen {
    case .start:
      StartList()
    case .countdown(let until):
      CountdownView(until: until)
    case .workout:
      WorkoutPages()
    case .effort:
      NavigationStack {
        EffortDial { model.finish(effort: $0) } onBack: { model.screen = .workout }
      }
    case .saving:
      SavingView()
    case .summary(let summary):
      SummaryView(summary: summary) { model.closeSummary() }
    }
  }
}
