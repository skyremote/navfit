import Foundation

// Plain Swift: the one local notification that says rest is over, worked out from the stored rest
// (when the set ended plus its planned rest). It is set when rest starts and taken away when the next
// set starts, the set is undone or the workout ends. With the app in front, the haptic does the job.

nonisolated protocol RestNotifier: AnyObject {
  func schedule(id: String, at: Date, title: String, body: String)
  func cancel(id: String)
}

nonisolated enum RestAlarm {
  static let id = "navfit.rest"

  /// The moment and words of the rest alarm the session needs now, or nil for none.
  static func wanted(_ session: Session, now: Date) -> (at: Date, title: String, body: String)? {
    guard case .rest(let rest, let next) = session.phase, !rest.isOver(now) else { return nil }
    let name = next.map { session.items[$0.item].exerciseName }
    return (rest.endsAt, "Rest is over", name.map { "Next: \($0)." } ?? "Time for the next set.")
  }

  /// Brings the scheduled alarm in line with the session: one alarm at most, at the stored end of rest.
  static func update(_ session: Session?, now: Date, notifier: RestNotifier) {
    notifier.cancel(id: id)
    guard let session, let alarm = wanted(session, now: now) else { return }
    notifier.schedule(id: id, at: alarm.at, title: alarm.title, body: alarm.body)
  }
}
