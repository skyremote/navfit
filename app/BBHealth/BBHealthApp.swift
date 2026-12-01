import BackgroundTasks
import HealthKit
import SwiftUI
import UIKit
import WidgetKit

final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    // Both must be set up before launch ends, or a background wake-up finds nothing listening.
    BGTaskScheduler.shared.register(forTaskWithIdentifier: SyncEngine.refreshTaskID, using: .main) { task in
      MainActor.assumeIsolated {
        guard let refresh = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
        SyncEngine.shared.handleRefresh(refresh)
      }
    }
    // The Watch link listens from the start, so a Watch workout that wakes the app finds it.
    WatchLink.shared.setUp()
    // Screenshots in the simulator use made-up data and leave Apple Health alone.
    if SampleMode.on { return true }
    SyncEngine.shared.startObservers()
    SyncEngine.shared.scheduleRefresh()
    return true
  }

  /// The Watch app asked for Apple Health access: the request is shown here on the phone.
  func applicationShouldRequestHealthAuthorization(_ application: UIApplication) {
    HKHealthStore().handleAuthorizationForExtension { _, _ in }
  }
}

@main
struct BBHealthApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      RootView(engine: SyncEngine.shared)
        .task { await SimulatorHooks.autoStart() }
    }
    .onChange(of: phase) { _, now in
      if now == .background {
        SyncEngine.shared.scheduleRefresh()
        StrengthModel.shared.stopPolling()
      }
      // A description still being worked out is looked for every few seconds while the app is open.
      if now == .active { StrengthModel.shared.pollDescriptions() }
      if now == .active, !SampleMode.on {
        Task { await SyncEngine.shared.sync(automatic: true) }
        // Opening the app also redraws the widget.
        WidgetCenter.shared.reloadAllTimelines()
        // Late Watch workouts are paired with finished sessions, then workouts sync with the server.
        Task { await StrengthModel.shared.refresh() }
      }
    }
  }
}

/// Simulator only: `-NavFitAutoStart YES` presses Start workout four seconds after launch, on a small
/// plan ("Watch check"), so a whole workout can be run across a paired iPhone and Watch simulator.
enum SimulatorHooks {
  static func autoStart() async {
    #if targetEnvironment(simulator)
    guard UserDefaults.standard.bool(forKey: "NavFitAutoStart") else { return }
    try? await Task.sleep(for: .seconds(4))
    let model = StrengthModel.shared
    guard model.running == nil else { return }
    let plan = model.book.livePlans.first { $0.name == "Watch check" } ?? {
      let p = Plan(PlanCore(id: StrengthBook.newId(), name: "Watch check", note: nil, by: "user", updatedAt: Date(), deleted: nil, items: [
        PlanItem(PlanItemCore(id: StrengthBook.newId(), exerciseId: "ex.bench-press-barbell", exerciseName: "Bench Press", supersetGroup: nil, note: nil, sets: [
          PlanSet(PlanSetCore(kind: "work", kg: 60, reps: 8, seconds: nil, restSeconds: 15)),
          PlanSet(PlanSetCore(kind: "work", kg: 60, reps: 8, seconds: nil, restSeconds: 15)),
        ])),
        PlanItem(PlanItemCore(id: StrengthBook.newId(), exerciseId: "ex.plank", exerciseName: "Plank", supersetGroup: nil, note: nil, sets: [
          PlanSet(PlanSetCore(kind: "work", kg: nil, reps: nil, seconds: 30, restSeconds: 15)),
        ])),
      ]))
      model.savePlan(p)
      return p
    }()
    model.start(plan: plan.id)
    #endif
  }
}
