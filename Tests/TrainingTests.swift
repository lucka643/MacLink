import Network
import XCTest

@testable import MacLink

final class TrainingTests: XCTestCase {
  func testStripeOrderAndValidation() throws {
    let session = UUID()
    let data = Data(repeating: 78, count: 2_097_152)
    var input = TensorInbox()
    func feed(_ index: Int, _ part: Int, _ extra: Bool) throws -> [Data] {
      let d = TensorInbox.encode(data, run: session, index: index, part: part, kind: 70)
      return try input.accept(d, run: session, extra: extra, dual: true, count: 2)
    }
    XCTAssertThrowsError(try feed(0, 1, false))
    XCTAssertThrowsError(try feed(2, 0, false))
    for p in 0..<4 { XCTAssertTrue(try feed(1, p, p % 2 == 1).isEmpty) }
    for p in [1, 3, 2] { XCTAssertTrue(try feed(0, p, p % 2 == 1).isEmpty) }
    XCTAssertThrowsError(try feed(0, 1, true))
    XCTAssertEqual(try feed(0, 0, false), [Data([70]) + data, Data([70]) + data])
    XCTAssertThrowsError(try feed(0, 0, false))
  }
  #if DEBUG
    func testMetalPipeline() throws {
      guard ProcessInfo.processInfo.environment["MACLINK_BENCH_TEST"] != nil else {
        throw XCTSkip("Opt-in GPU test")
      }
      let nodes = ["A", "B", "C"].map { Mesh(Device(id: $0)) }
      var listeners = [NWListener]()
      defer {
        for m in nodes { m.stop() }
        for l in listeners { l.cancel() }
      }
      func waitFor(_ duration: Double, _ finished: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(duration)
        while !finished() && Date() < end {
          RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        return finished()
      }
      func connect(_ left: Int, _ right: Int, _ p1: Int, _ p2: Int, _ extra: Bool = false) throws {
        let key = UUID().uuidString
        let a = nodes[left]
        let b = nodes[right]
        let listener = try NWListener(using: Group.parameters(key))
        listeners.append(listener)
        var ready = false
        listener.stateUpdateHandler = { if case .ready = $0 { ready = true } }
        listener.newConnectionHandler = { socket in
          a.attachSimulatedUSB(Channel(socket, expected: b.mapDevice.id), port: p1)
        }
        listener.start(queue: .main)
        guard waitFor(4, { ready }), let port = listener.port else { throw BenchError.invalid }
        b.attachSimulatedUSB(
          Channel(
            NWConnection(host: "127.0.0.1", port: port, using: Group.parameters(key)),
            expected: a.mapDevice.id), port: p2, extra: extra)
        if !extra {
          XCTAssertTrue(
            waitFor(4) {
              a.peers[b.mapDevice.id]?.online == true && b.peers[a.mapDevice.id]?.online == true
            })
        }
      }
      let test = nodes[0].training
      func finish(_ mode: BenchMode) throws -> Float {
        guard waitFor(130, { !test.active }), let result = test.results.first, result.mode == mode
        else {
          print(nodes.map { $0.training.status })
          throw BenchError.invalid
        }
        print("result:", mode, result.rate, result.loss)
        XCTAssertEqual(result.tokens, 8192)
        XCTAssertTrue(
          waitFor(3) {
            nodes.prefix(mode.count).allSatisfy { $0.training.results.first?.rate == result.rate }
          })
        XCTAssertTrue(nodes.allSatisfy { $0.sendingTo.isEmpty })
        return result.loss
      }
      test.start(.solo, partner: nil, batches: 8)
      let loss = try finish(.solo)
      try connect(0, 1, 1, 2)
      test.start(.dual, partner: "B", batches: 8)
      guard waitFor(4, { nodes[1].peers["A"]?.dual == true }) else { throw BenchError.invalid }
      try connect(0, 1, 2, 1, true)
      XCTAssertEqual(try finish(.dual), loss, accuracy: 0.0001)
      test.start(.pair, partner: "B", batches: 8)
      XCTAssertEqual(try finish(.pair), loss, accuracy: 0.0001)
      try connect(0, 2, 2, 1)
      try connect(1, 2, 1, 2)
      XCTAssertTrue(waitFor(4) { nodes.allSatisfy { $0.edges.count == 3 } })
      test.start(.triangle, partner: nil, batches: 8)
      XCTAssertEqual(try finish(.triangle), loss, accuracy: 0.0001)
    }
  #endif
}
