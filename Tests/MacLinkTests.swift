import Network
import XCTest

@testable import MacLink

final class MacLinkTests: XCTestCase {
  func testSharedRollingSpeed() {
    var w = ThroughputWindow()
    XCTAssertEqual(w.record(bytes: 20_000_000, duration: 0.5), 320, accuracy: 0.01)
    XCTAssertEqual(w.record(bytes: 20_000_000, duration: 1), 213.333, accuracy: 0.01)
    XCTAssertEqual(w.record(bytes: 80_000_000, duration: 2), 266.667, accuracy: 0.01)
    XCTAssertEqual(w.record(bytes: 40_000_000, duration: 1), 320, accuracy: 0.01)
    XCTAssertEqual(w.record(bytes: 5_000_000, duration: 4), 10, accuracy: 0.01)
    var p = Peer(device: Device(id: "Test"), route: "Wired", speed: 322.49, live: true)
    XCTAssertEqual(p.displaySpeed, "322 Mbps")
    p.speed = 2.34
    XCTAssertEqual(p.displaySpeed, "2.3 Mbps")
  }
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
  func testPersistentIdentity() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let first = try MacIdentity.load(in: dir)
    let next = try MacIdentity.load(in: dir)
    let other = MacIdentity()
    XCTAssertEqual(first.publicName, next.publicName)
    XCTAssertNotNil(first.sharedKey(for: other.publicName))
    XCTAssertEqual(first.sharedKey(for: other.publicName), other.sharedKey(for: first.publicName))
    XCTAssertNil(first.sharedKey(for: first.publicName))
    XCTAssertNil(first.sharedKey(for: ""))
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
    let key = UUID().uuidString
    let listener = try NWListener(using: Group.parameters(key))
    let local = Device(id: "B")
    let remote = Device(id: "A")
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
        let p = Group.parameters(matching ? key : UUID().uuidString)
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
      left.choose(.automatic)
      wait(for: [samples], timeout: 4)
      XCTAssertEqual(channel?.peer, local.id)
      left.choose(.off)
      XCTAssertNil(left.peers[remote.id]?.speed)
      XCTAssertEqual(left.peers[remote.id]?.live, false)
      XCTAssertTrue(right.sendingTo.isEmpty)
      feed.cancel()
    }
    sub.cancel()
    listener.cancel()
    left.stop()
    right.stop()
  }
}

final class DiscoveryTests: XCTestCase {
  #if DEBUG
    func testTwoIndependentStreams() throws {
      let key = UUID().uuidString
      let l = try NWListener(using: Group.parameters(key))
      let a = Mesh(Device(id: "A"))
      let b = Mesh(Device(id: "B"))
      defer {
        l.cancel()
        a.stop()
        b.stop()
      }
      var n = 0
      l.newConnectionHandler = { socket in
        n += 1
        a.attachSimulatedUSB(Channel(socket, expected: "B"), port: n)
      }
      var listening = false
      l.stateUpdateHandler = { if case .ready = $0 { listening = true } }
      l.start(queue: .main)
      guard spin(3, { listening && l.port != nil }) else { return XCTFail("No listener") }
      func connect(_ port: Int) -> Channel {
        let s = Channel(
          NWConnection(host: "127.0.0.1", port: l.port!, using: Group.parameters(key)),
          expected: "A")
        b.attachSimulatedUSB(s, port: port, extra: port == 2)
        return s
      }
      let main = connect(1)
      guard spin(3, { a.online.count == 1 && b.online.count == 1 }) else {
        return XCTFail("Missing primary \(n) \(main.closed) \(a.peers.count) \(b.peers.count)")
      }
      a.useBoth("B", enabled: true)
      guard spin(3, { b.peers["A"]?.dual == true && b.peers["A"]?.live == true }) else {
        return XCTFail("Dual request not received")
      }
      let extra = connect(2)
      XCTAssertTrue(
        spin(4) { (a.peers["B"]?.secondSpeed ?? 0) > 0 && (b.peers["A"]?.secondSpeed ?? 0) > 0 })
      XCTAssertTrue(a.sendingTo.isEmpty)
      XCTAssertEqual(b.secondPort("A"), 2)
      extra.stop()
      XCTAssertTrue(
        spin(3) { a.peers["B"]?.secondSpeed == nil && b.peers["A"]?.secondSpeed == nil })
      XCTAssertEqual(b.sendingTo, ["A"])
      a.choose(.off)
      XCTAssertTrue(spin(3) { !a.running && !b.running })
    }
  #endif
  func testThreeMacs() throws { try runMesh(count: 3) }
  func testTenMacs() throws { try runMesh(count: 10) }
  private func spin(_ timeout: TimeInterval = 12, _ done: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !done(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    return done()
  }
  private func runMesh(count: Int) throws {
    guard ProcessInfo.processInfo.environment["MACLINK_BONJOUR_TEST"] == "1" else {
      throw XCTSkip("Opt-in local network test")
    }
    let keys = (0..<count).map { _ in MacIdentity() }
    let names = Set(keys.map(\.publicName))
    let suites = keys.map { _ in "tests.MacLink." + UUID().uuidString }
    defer { for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) } }
    func create(_ index: Int) -> Mesh {
      let key = keys[index]
      let prefs = AccessPreferences(defaults: UserDefaults(suiteName: suites[index])!)
      return Mesh(Device(id: MacIdentity.peerID(key.publicName)), identity: key, preferences: prefs)
    }
    var group = keys.indices.map(create)
    defer { for m in group { m.stop() } }
    group.forEach { $0.setAutoConnect(true) }
    guard spin(8, { group.allSatisfy { $0.nearby.intersection(names).count == count - 1 } }) else {
      XCTFail(
        "Discovery counts: " + String(describing: group.map { $0.nearby.intersection(names).count })
      )
      return
    }
    XCTAssertTrue(group.allSatisfy { $0.peers.isEmpty })
    group[0].trust(keys[1].publicName)
    XCTAssertFalse(spin(0.4) { group.contains { !$0.peers.isEmpty } })
    for m in group { for name in names where name != m.identity?.publicName { m.trust(name) } }
    guard spin(18, { group.allSatisfy { $0.online.count == count - 1 } }) else {
      XCTFail("Pair counts: " + String(describing: group.map { $0.online.count }))
      return
    }
    XCTAssertTrue(group.allSatisfy { $0.online.allSatisfy { !$0.live && $0.speed == nil } })
    if count == 3 {
      XCTAssertTrue(
        spin(3) {
          group.allSatisfy { m in
            let peers = m.online
            return peers.count == 2 && Topology.between(peers[0], peers[1]) != nil
          }
        })
      group[0].choose(.automatic)
      XCTAssertTrue(
        spin(5) {
          group.allSatisfy { m in m.edges.count == 3 && m.edges.allSatisfy { ($0.speed ?? 0) > 0 } }
        })
      // All three users start the same tests from both ends.
      for m in group { m.choose(.automatic) }
      _ = spin(0.55) { false }
      for a in group {
        for b in group where a.mapDevice.id < b.mapDevice.id {
          let senders = [
            a.sendingTo.contains(b.mapDevice.id), b.sendingTo.contains(a.mapDevice.id),
          ]
          XCTAssertEqual(senders.filter { $0 }.count, 1)
          XCTAssertGreaterThan(a.peers[b.mapDevice.id]?.speed ?? 0, 0)
          XCTAssertGreaterThan(b.peers[a.mapDevice.id]?.speed ?? 0, 0)
        }
      }
      group[1].choose(.off, for: group[2].mapDevice.id)
      XCTAssertTrue(spin(3) { group.allSatisfy { $0.edges.filter(\.live).count == 1 } })
      XCTAssertEqual(group.map { $0.sendingTo.count }.reduce(0, +), 1)
      group[2].choose(.wired)
      XCTAssertTrue(
        spin(3) {
          group.allSatisfy {
            $0.edges.allSatisfy { $0.mode == .wired && !$0.live && $0.speed == nil }
          }
        })
      group[1].choose(.wifi)
      XCTAssertTrue(
        spin(3) { group.allSatisfy { $0.edges.allSatisfy { $0.mode == .wifi && !$0.live } } })
      group[0].choose(.automatic)
      XCTAssertTrue(spin(3) { group.allSatisfy { $0.edges.filter(\.live).count == 3 } })
      group[0].stop()
      XCTAssertTrue(spin(4) { group[1].online.count == 1 })
      XCTAssertTrue(spin(3) { !group[1].running && !group[2].running })
      group[0] = create(0)
      XCTAssertTrue(group[0].preferences?.autoConnect == true)
      group[0].start()
      XCTAssertTrue(spin { group.allSatisfy { $0.online.count == 2 } })
      group[0].forget(keys[1].publicName)
      XCTAssertTrue(spin(4) { group[0].online.count == 1 && group[1].online.count == 1 })
      XCTAssertFalse(create(0).trusted.contains(keys[1].publicName))
      XCTAssertFalse(spin(0.5) { group[0].online.count > 1 })
      group[0].setAutoConnect(false)
      XCTAssertFalse(create(0).preferences!.autoConnect)
    }
  }
}
extension MacLinkTests {
  func testPlugUnplugAndPortIdentity() throws {
    var properties: [String: Any] = [
      "PortDescription": "Port-USB-C@1", "PortNumber": 1, "ConnectionActive": true,
      "TransportsActive": ["CC", "USB2"],
    ]
    var transport: [String: Any] = [
      "ParentBuiltInPortNumber": 2, "ParentPortTypeDescription": "USB-C", "Product": "MacBook Pro",
      "DataRateDescription": "480 Mbps (High Speed)", "TransportTypeDescription": "USB2",
      "SerialNumber": "never-export",
    ]
    var port = try XCTUnwrap(CablePort(properties: properties))
    port.identify(transport)
    XCTAssertEqual(port.summary, "USB 2")
    transport["ParentBuiltInPortNumber"] = 1
    port.identify(transport)
    XCTAssertEqual(port.summary, "MacBook Pro")
    if #available(macOS 26, *) {
      XCTAssertEqual(port.symbol, "macbook.sizes")
    } else {
      XCTAssertEqual(port.symbol, "macbook")
    }
    XCTAssertEqual(port.detail, "USB 2 · 480 Mbps")
    let encoded = try JSONEncoder().encode(port)
    XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("never-export"))
    XCTAssertEqual(try JSONDecoder().decode(CablePort.self, from: encoded), port)
    properties["ConnectionActive"] = false
    var unplugged = try XCTUnwrap(CablePort(properties: properties))
    unplugged.identify(transport)
    XCTAssertEqual(unplugged.summary, "Empty")
    XCTAssertEqual(unplugged.symbol, "cable.connector.slash")
    XCTAssertNil(unplugged.detail)
  }
  func testCableOnlyAndBlocked() throws {
    var p: [String: Any] = [
      "PortDescription": "Port-USB-C@2", "PortNumber": 2, "ConnectionActive": true,
      "TransportsActive": ["CC"],
    ]
    XCTAssertEqual(CablePort(properties: p)?.summary, "Cable detected")
    p["TransportsActive"] = ["CIO", "USB2"]
    XCTAssertEqual(CablePort(properties: p)?.summary, "Thunderbolt / USB4")
    p["TransportsUnauthorized"] = ["CIO"]
    XCTAssertEqual(CablePort(properties: p)?.summary, "Check accessory access")
    p["PortDescription"] = "Port-HDMI@2"
    XCTAssertNil(CablePort(properties: p))
  }
  func testWirelessStatusIndependentOfRoute() {
    var d = Device(id: "test")
    d.route = "Wired"
    d.wifiConnected = false
    XCTAssertEqual(d.wifiSummary, "None")
    d.wifiConnected = true
    XCTAssertEqual(d.wifiSummary, "Connected")
    d.ssid = "Example"
    XCTAssertEqual(d.wifiSummary, "Example")
  }
  func testWirePreference() {
    XCTAssertTrue(Channel.canPromote(from: "Wi-Fi", to: "Wired"))
    XCTAssertTrue(Channel.canPromote(from: "Network", to: "Wired bridge"))
    XCTAssertFalse(Channel.canPromote(from: "Wi-Fi", to: "Network"))
    XCTAssertFalse(Channel.canPromote(from: "Local", to: "Wired"))
    XCTAssertFalse(Channel.canPromote(from: "Wired", to: "Wi-Fi"))
    XCTAssertFalse(Channel.canPromote(from: "Wired bridge", to: "Wired"))
  }
}
