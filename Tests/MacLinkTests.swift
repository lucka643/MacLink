import Network
import XCTest

@testable import MacLink

final class MacLinkTests: XCTestCase {
  func testInventory() {
    let data: [String: [Inventory.Row]] = [
      "SPThunderboltDataType": [
        [
          "receptacle_1_tag": [
            "receptacle_id_key": "2", "receptacle_status_key": "receptacle_no_devices_connected",
          ]
        ]
      ],
      "SPUSBHostDataType": [
        [
          "_items": [
            ["_name": "Hub", "_items": [["_name": "Keyboard", "serial_number": "hidden"]]]
          ]
        ]
      ],
      "SPPowerDataType": [
        ["sppower_battery_charger_connected": "TRUE", "sppower_ac_charger_name": "Adapter"]
      ],
    ]
    XCTAssertEqual(
      Inventory.format(data), ["Thunderbolt 2 · No link", "USB · Hub", "USB · Keyboard", "Adapter"])
  }
  func testCodes() {
    let key = Group.create()
    XCTAssertTrue(Group.valid(key))
    XCTAssertFalse(Group.valid(key + "+"))
    XCTAssertFalse(Group.valid(""))
    XCTAssertNotEqual(Group.tag(key), Group.tag(Group.create()))
    XCTAssertFalse(key.contains(Group.tag(key)))
  }
  func testPeers() {
    let me = Device(id: UUID().uuidString)
    let mesh = Mesh(me)
    for _ in 0..<12 {
      let peer = Device(id: UUID().uuidString)
      mesh.peers[peer.id] = Peer(device: peer, route: "Wi-Fi")
    }
    XCTAssertEqual(mesh.online.count, 12)
    mesh.stop()
    XCTAssertTrue(mesh.peers.isEmpty)
  }
  func testStreamBackpressure() {
    let stream = LiveSpeed()
    var sent = 0
    let send = { sent += 1 }
    stream.begin(send: send)
    XCTAssertEqual(sent, 2)
    for _ in 0..<10 { _ = stream.acknowledge(send: send) }
    XCTAssertEqual(sent, 12)
    stream.end()
    _ = stream.acknowledge(send: send)
    stream.begin(send: send)
    XCTAssertEqual(stream.pending, 2)
    XCTAssertEqual(sent, 13)
    stream.end()
    for _ in 0..<3 { _ = stream.acknowledge(send: send) }
    XCTAssertEqual(sent, 13)
    XCTAssertEqual(stream.pending, 0)
  }
  func testLoopback() throws { try loopback(matching: true) }
  func testUnpaired() throws { try loopback(matching: false) }
  private func loopback(matching: Bool) throws {
    let key = Group.create()
    let listener = try NWListener(using: Group.parameters(key))
    let local = Device(id: UUID().uuidString)
    let remote = Device(id: UUID().uuidString)
    let left = Mesh(local)
    let right = Mesh(remote)
    let connected = expectation(description: "TLS and speed test")
    connected.isInverted = !matching
    let ready = expectation(description: "listener accepted")
    var channel: Channel?
    listener.newConnectionHandler = { socket in
      let c = Channel(socket)
      channel = c
      right.attach(c)
      ready.fulfill()
    }
    listener.stateUpdateHandler = { state in
      if case .ready = state {
        let p = Group.parameters(matching ? key : Group.create())
        let c = Channel(
          NWConnection(host: "127.0.0.1", port: listener.port!, using: p), expected: remote.id)
        left.attach(c)
      }
    }
    listener.start(queue: .main)
    let sub = left.$peers.filter { $0[remote.id]?.online == true }.prefix(1).sink { _ in
      connected.fulfill()
    }
    wait(for: [ready, connected], timeout: matching ? 6 : 2)
    if !matching {
      XCTAssertTrue(left.peers.isEmpty && right.peers.isEmpty)
    } else {
      XCTAssertEqual(left.peers[remote.id]?.live, false)
      XCTAssertNil(left.peers[remote.id]?.speed)
      let samples = expectation(description: "Two streaming samples")
      samples.expectedFulfillmentCount = 2
      let feed = left.$peers.compactMap { $0[remote.id]?.speed }.prefix(2).sink {
        XCTAssertGreaterThan($0, 0)
        samples.fulfill()
      }
      left.setLive(remote.id, true)
      wait(for: [samples], timeout: 4)
      XCTAssertEqual(channel?.peer, local.id)
      left.setLive(remote.id, false)
      XCTAssertNil(left.peers[remote.id]?.speed)
      XCTAssertEqual(left.peers[remote.id]?.live, false)
      XCTAssertEqual(right.peers[local.id]?.live, false)
      feed.cancel()
    }
    sub.cancel()
    listener.cancel()
    left.stop()
    right.stop()
  }
}

final class DiscoveryTests: XCTestCase {
  func testThreeMacs() throws { try runMesh(count: 3) }
  func testTenMacs() throws { try runMesh(count: 10) }
  private func runMesh(count: Int) throws {
    guard ProcessInfo.processInfo.environment["MACLINK_BONJOUR_TEST"] == "1" else {
      throw XCTSkip("Opt-in local network test")
    }
    let key = Group.create()
    let group = (1...count).map { _ in Mesh(Device(id: UUID().uuidString)) }
    let ready = expectation(description: "All links connected and idle")
    let subscriptions = group.map { m in
      m.$peers.filter {
        $0.values.filter { $0.online && !$0.live && $0.speed == nil }.count == count - 1
      }.prefix(1).sink { _ in
        ready.fulfill()
      }
    }
    ready.expectedFulfillmentCount = count
    group.forEach { $0.start(key) }
    let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
      group.forEach { $0.reconnect() }
    }
    wait(for: [ready], timeout: 14)
    timer.invalidate()
    for m in group {
      print(m.status, m.peers.count)
      m.stop()
    }
    subscriptions.forEach { $0.cancel() }
  }
}
