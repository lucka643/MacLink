import AppKit
import Network
import SwiftUI

/// Remember trusted public keys and local preferences. macOS manages permission grants.
struct AccessPreferences {
  static let reviewedKey = "accessReviewed"
  var defaults: UserDefaults = .standard
  var reviewed: Bool {
    get { defaults.bool(forKey: Self.reviewedKey) }
    nonmutating set { defaults.set(newValue, forKey: Self.reviewedKey) }
  }
  var ports: Bool {
    get { defaults.bool(forKey: "shareAccessoryNames") }
    nonmutating set { defaults.set(newValue, forKey: "shareAccessoryNames") }
  }
  var wifi: Bool {
    get { defaults.bool(forKey: "shareWiFiName") }
    nonmutating set { defaults.set(newValue, forKey: "shareWiFiName") }
  }

  var autoConnect: Bool {
    get { defaults.bool(forKey: "autoConnect") }
    nonmutating set { defaults.set(newValue, forKey: "autoConnect") }
  }
  var trusted: Set<String> {
    get { Set(defaults.stringArray(forKey: "trustedMacs") ?? []) }
    nonmutating set { defaults.set(newValue.sorted(), forKey: "trustedMacs") }
  }
}
enum DiscoveryCheck {

  enum State: Equatable {
    case idle, checking, ready, blocked, retry
    static func result(_ state: NWBrowser.State) -> Self {
      switch state {
      case .ready: return .ready
      case .waiting(.dns(-65570)), .failed(.dns(-65570)): return .blocked
      case .waiting, .failed: return .retry
      case .cancelled: return .idle
      default: return .checking
      }
    }
  }

  static func openSettings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
    {
      NSWorkspace.shared.open(url)
    }
  }
}
