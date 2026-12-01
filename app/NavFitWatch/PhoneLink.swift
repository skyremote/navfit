import Foundation
import os
import WatchConnectivity

/// The Watch's line to the iPhone through WatchConnectivity, used beside the mirrored workout session:
/// a message when the phone is in reach, a queued transfer when it is not (delivered in order when the
/// link returns), and the application context for the plans and the phone's latest copy of the workout.
@MainActor
final class PhoneLink: NSObject {
  static let shared = PhoneLink()

  var onMessage: ((LinkMessage) -> Void)?
  var onReachable: ((Bool) -> Void)?

  private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }

  var reachable: Bool { session?.activationState == .activated && session?.isReachable == true }

  func activate() {
    guard let session else { return }
    session.delegate = self
    session.activate()
  }

  /// Sends now when the iPhone is in reach. With `queue`, a message that cannot go now waits in the
  /// system's queue instead; only the newest queued one is kept (each carries every unconfirmed event).
  func send(_ message: LinkMessage, queue: Bool) {
    guard let session, session.activationState == .activated, let data = try? message.encoded() else { return }
    if session.isReachable {
      session.sendMessage([LinkMessage.key: data], replyHandler: nil) { [weak self] error in
        Logger(subsystem: "navfit.watch", category: "link").notice("message not sent, \(queue ? "queued" : "dropped", privacy: .public): \(error.localizedDescription, privacy: .public)")
        guard queue else { return }
        Task { @MainActor in self?.enqueue(data) }
      }
    } else if queue {
      Logger(subsystem: "navfit.watch", category: "link").notice("phone not in reach: queued")
      enqueue(data)
    }
  }

  private func enqueue(_ data: Data) {
    guard let session else { return }
    for t in session.outstandingUserInfoTransfers { t.cancel() }
    session.transferUserInfo([LinkMessage.key: data])
  }

  /// What the phone last put in the application context (the pack and its copy of the workout).
  func latestContext() -> [LinkMessage] {
    guard let session else { return [] }
    return Self.messages(in: session.receivedApplicationContext)
  }

  nonisolated static func messages(in dictionary: [String: Any]) -> [LinkMessage] {
    var out: [LinkMessage] = []
    for key in [LinkMessage.key, "pack", "snapshot"] {
      if let data = dictionary[key] as? Data, let m = LinkMessage.decode(data) { out.append(m) }
    }
    return out
  }
}

extension PhoneLink: WCSessionDelegate {
  nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
    Logger(subsystem: "navfit.watch", category: "link").notice("activated \(activationState.rawValue, privacy: .public), phone in reach \(session.isReachable, privacy: .public), context keys \(session.receivedApplicationContext.count, privacy: .public)")
    let context = Self.messages(in: session.receivedApplicationContext)
    let reachable = session.isReachable
    Task { @MainActor in
      for m in context { self.onMessage?(m) }
      self.onReachable?(reachable)
    }
  }

  nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
    Logger(subsystem: "navfit.watch", category: "link").notice("phone in reach \(session.isReachable, privacy: .public)")
    let reachable = session.isReachable
    Task { @MainActor in self.onReachable?(reachable) }
  }

  nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
    Logger(subsystem: "navfit.watch", category: "link").notice("message from the phone")
    let ms = Self.messages(in: message)
    Task { @MainActor in for m in ms { self.onMessage?(m) } }
  }

  nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    Logger(subsystem: "navfit.watch", category: "link").notice("context from the phone")
    let ms = Self.messages(in: applicationContext)
    Task { @MainActor in for m in ms { self.onMessage?(m) } }
  }

  nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    let ms = Self.messages(in: userInfo)
    Task { @MainActor in for m in ms { self.onMessage?(m) } }
  }
}
