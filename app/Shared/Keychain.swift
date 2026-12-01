import Foundation
import Security

/// Keeps the server token and the server address in the Keychain. Readable after the first unlock, so
/// background syncs can use them.
///
/// Both live in a Keychain group the app and its widget share ("TEAMID.<prefix>.navfit.shared", named in
/// each Info.plist as NavFitKeychainGroup and made from Config/Signing.xcconfig). The token itself is never
/// logged or printed.
nonisolated struct SharedKeychain: Sendable {
  private static let service = "navfit"
  let account: String

  /// The shared group, or nil if the build did not fill it in.
  static let sharedGroup: String? = {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "NavFitKeychainGroup") as? String,
          !group.isEmpty, !group.contains("$("), !group.hasPrefix(".") else { return nil }
    return group
  }()

  /// With no group, a search or delete covers every group this app or widget may use.
  private func query(group: String?) -> [String: Any] {
    var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service, kSecAttrAccount as String: account]
    if let group { q[kSecAttrAccessGroup as String] = group }
    return q
  }

  private func add(_ value: String, group: String?) -> OSStatus {
    var q = query(group: group)
    q[kSecValueData as String] = Data(value.utf8)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(q as CFDictionary, nil)
  }

  func read() -> String? {
    var q = query(group: Self.sharedGroup)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
    let value = String(decoding: data, as: UTF8.self)
    return value.isEmpty ? nil : value
  }

  @discardableResult
  func save(_ value: String) -> Bool {
    SecItemDelete(query(group: nil) as CFDictionary) // every copy
    if let group = Self.sharedGroup {
      let status = add(value, group: group)
      if status == errSecSuccess { return true }
      // Only a build without the Keychain group falls through to the app's own group.
      if status != errSecMissingEntitlement { return false }
    }
    return add(value, group: nil) == errSecSuccess
  }

  func remove() { SecItemDelete(query(group: nil) as CFDictionary) }
}

/// The token that opens the server's phone routes (the server's `phone.token`).
nonisolated enum TokenStore {
  private static let item = SharedKeychain(account: "server-token")
  static func read() -> String? { item.read() }
  @discardableResult static func save(_ token: String) -> Bool { item.save(token) }
  static func remove() { item.remove() }
}

/// The server's host name as typed in Settings ("navfit.example.com", or "navfit.example.com:8443").
nonisolated enum ServerAddressStore {
  private static let item = SharedKeychain(account: "server-address")
  static func read() -> String? { item.read() }
  @discardableResult static func save(_ host: String) -> Bool { item.save(host) }
  static func remove() { item.remove() }
}
