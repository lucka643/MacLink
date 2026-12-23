import Network
import SwiftUI
import XCTest

@testable import MacLink

final class AccessTests: XCTestCase {
  func testFirstOpenAndSharingChoicesSurviveRelaunch() throws {
    let name = "MacLinkTests." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(true, forKey: "setupSeen")
    let first = AccessPreferences(defaults: defaults)
    XCTAssertFalse(first.reviewed)
    XCTAssertFalse(first.ports)
    XCTAssertFalse(first.wifi)
    first.reviewed = true
    first.ports = true
    first.wifi = true
    let next = AccessPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
    XCTAssertTrue(next.reviewed)
    XCTAssertTrue(next.ports)
    XCTAssertTrue(next.wifi)
    next.wifi = false
    next.ports = false
    XCTAssertFalse(first.wifi)
    XCTAssertFalse(first.ports)
    XCTAssertTrue(first.reviewed)
  }
  func testLocalNetworkCheck() {
    typealias State = DiscoveryCheck.State
    XCTAssertEqual(State.result(.waiting(.dns(-65570))), .blocked)
    XCTAssertEqual(State.result(.failed(.dns(-65570))), .blocked)
    XCTAssertEqual(State.result(.waiting(.posix(.ENETDOWN))), .retry)
    XCTAssertEqual(State.result(.ready), .ready)
    XCTAssertEqual(State.result(.cancelled), .idle)
  }
  @MainActor func testAccessLayout() throws {
    let path = ProcessInfo.processInfo.environment["MACLINK_PREVIEW"]
    let icon =
      path.flatMap { NSImage(contentsOfFile: $0 + "/MacLink.iconset/icon_256x256.png") }
      ?? NSImage(size: NSSize(width: 70, height: 70))
    for mode in ["first", "enabled", "denied"] {
      let panel = AccessPanel(
        icon: icon, firstLaunch: mode == "first",
        network: mode == "first" ? .idle : mode == "denied" ? .blocked : .ready,
        ports: mode == "enabled", wifi: mode == "enabled", needsSettings: mode == "denied",
        networkAction: {}, portsAction: {}, wifiAction: {}, finish: { _ in })
      let renderer = ImageRenderer(content: panel)
      renderer.scale = 2
      let image = try XCTUnwrap(renderer.cgImage)
      XCTAssertEqual(image.width, 1200)
      XCTAssertLessThan(image.height, 1150)
      if let path {
        let png = try XCTUnwrap(
          NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path + "/access-" + mode + ".png"))
      }
    }
  }
}
