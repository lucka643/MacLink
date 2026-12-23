import XCTest

@testable import MacLink

final class TopologyTests: XCTestCase {
  func testTwoCablesRequireDistinctControllers() {
    let ports = ["en3": 1, "en4": 2, "en5": 1, "anpi0": 1]
    XCTAssertTrue(PortMapping.separate("en3", "en4", mapping: ports))
    for name in ["en3", "en5", "anpi0", "en0"] {
      XCTAssertFalse(PortMapping.separate("en3", name, mapping: ports))
    }
    var peer = Peer(device: Device(id: "A"), route: "Wired")
    var report = LinkReport(destination: UUID(), route: "Wired", port: 2, mode: .wired, speed: 316)
    report.dual = true
    peer.reflect(report)
    XCTAssertEqual(peer.displaySpeed, "316 Mbps")
    report.secondSpeed = 288
    peer.reflect(report)
    XCTAssertEqual(peer.displaySpeed, "604 Mbps")
    report.mode = .off
    peer.reflect(report)
    XCTAssertNil(peer.combined)
  }
  func testTriangleAndPair() {
    let pair = MapLayout(count: 2, w: 580, h: 500)
    XCTAssertEqual(pair.point(0).y, pair.point(1).y)
    XCTAssertNotEqual(pair.anchor(0, to: 1, port: 1), pair.anchor(0, to: 1, port: 2))
    let map = MapLayout(count: 3, w: 580, h: 500)
    XCTAssertLessThan(map.point(0).y, map.point(1).y)
    XCTAssertEqual(map.point(1).y, map.point(2).y)
    XCTAssertLessThan(map.point(1).x, map.point(0).x)
    XCTAssertGreaterThan(map.point(2).x, map.point(0).x)
    for index in 0...2 {
      XCTAssertNotEqual(
        map.anchor(index, to: (index + 1) % 3, port: 1),
        map.anchor(index, to: (index + 2) % 3, port: 2))
    }
  }
  func testBothPeersRequired() {
    let a = UUID()
    let b = UUID()
    var left = Peer(device: Device(id: "A", mapToken: a), route: "Wi-Fi")
    var right = Peer(device: Device(id: "B", mapToken: b), route: "Wi-Fi")
    left.device.links = [LinkReport(destination: b, route: "Wired", port: 1)]
    XCTAssertNil(Topology.between(left, right))
    right.device.links = [LinkReport(destination: a, route: "Wired", port: 2)]
    XCTAssertEqual(Topology.between(left, right), "Wired")
    right.online = false
    XCTAssertNil(Topology.between(left, right))
  }
  func testPorts() throws {
    let ports = try [1, 2].map { n in
      try XCTUnwrap(
        CablePort(properties: [
          "PortDescription": "Port-USB-C@\(n)", "PortNumber": n, "ConnectionActive": true,
          "TransportsActive": ["USB2"],
        ]))
    }
    XCTAssertEqual(PortMapping.controllerNumber("usb-drd1"), 2)
    let names = ["en4": 2, "en9": 1]
    XCTAssertEqual(PortMapping.resolve(["en4"], mapping: names, ports: ports), 2)
    XCTAssertNil(PortMapping.resolve(["en0"], mapping: names, ports: ports))
    XCTAssertNil(PortMapping.resolve(["en4", "en9"], mapping: names, ports: ports))
  }
}
