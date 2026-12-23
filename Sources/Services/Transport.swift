import CryptoKit
import Foundation
import Network
import Security

enum Group {
  static func create() -> String {
    SymmetricKey(size: .bits128).withUnsafeBytes {
      Data($0).base64EncodedString().dropLast(2).replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "+", with: "-")
    }
  }
  static func valid(_ code: String) -> Bool {
    code.utf8.count == 22
      && code.utf8.allSatisfy {
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
          || $0 == 95
      }
  }
  static func tag(_ code: String) -> String {
    SHA256.hash(data: Data(code.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
  }
  static func parameters(_ code: String) -> NWParameters {
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 10
    tcp.keepaliveInterval = 4
    tcp.keepaliveCount = 3
    let tls = NWProtocolTLS.Options()
    let options = tls.securityProtocolOptions
    let key = Data(code.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    let identity = Data("MacLink1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
    sec_protocol_options_add_pre_shared_key(
      options, key as __DispatchData, identity as __DispatchData)
    sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
    sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: 0x00A8)!)
    return NWParameters(tls: tls, tcp: tcp)
  }
}

// One length-delimited stream per pair. All callbacks run on the main queue.
final class Channel {
  let socket: NWConnection
  let expected: String?
  let scope: NWInterface?
  var onRoute: () -> Void = {}
  private var wasWired = false
  var connectedByWire: Bool { wasWired || Self.wired(pathName) }
  static func wired(_ route: String) -> Bool { route == "Wired" || route == "Wired bridge" }
  static func canPromote(from: String, to: String) -> Bool {
    !wired(from) && from != "Local" && wired(to)
  }
  var peer: String?
  let stream = LiveSpeed()
  private static let speedPacket = Data([0, 16, 0, 0]) + Data(repeating: 0, count: probeSize)
  func sendBlock() {
    guard !closed else { return }
    transmit(Self.speedPacket)
  }
  var onReady: () -> Void = {}
  var onPacket: (Data) -> Void = { _ in }
  var onClose: () -> Void = {}
  private(set) var closed = false
  var pathName: String {
    guard let p = socket.currentPath else { return "Network" }
    if p.usesInterfaceType(.wifi) { return "Wi-Fi" }
    if p.usesInterfaceType(.wiredEthernet) {
      if scope?.name.hasPrefix("bridge") == true
        || (p.availableInterfaces.count == 1
          && p.availableInterfaces.first?.name.hasPrefix("bridge") == true)
      {
        return "Wired bridge"
      }
      return "Wired"
    }
    if p.usesInterfaceType(.loopback) { return "Local" }
    if let scope, scope.name.hasPrefix("bridge") { return "Wired bridge" }
    return "Network"
  }
  init(_ socket: NWConnection, expected: String? = nil, scope: NWInterface? = nil) {
    self.scope = scope
    self.socket = socket
    self.expected = expected
  }
  func start() {
    socket.stateUpdateHandler = { [weak self] state in
      guard let self, !closed else { return }
      switch state {
      case .ready:
        wasWired = Self.wired(pathName)
        onReady()
        receive(4, header: true)
      case .failed, .cancelled: stop()
      default: break
      }
    }
    socket.pathUpdateHandler = { [weak self] path in
      guard let self, !closed else { return }
      if path.status == .satisfied && pathName != "Network" {
        wasWired = Self.wired(pathName)
        onRoute()
      } else if wasWired && path.status == .unsatisfied {
        stop()
      }
    }
    socket.viabilityUpdateHandler = { [weak self] viable in
      guard let self, peer != nil, !closed else { return }
      if !viable && connectedByWire { stop() } else { onRoute() }
    }
    socket.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
      if self?.peer == nil { self?.stop() }
    }
  }
  func stop() {
    guard !closed else { return }
    stream.end()
    closed = true
    socket.cancel()
    onClose()
  }
  static let probeSize = 1_048_576
  func send(_ payload: Data) {
    guard !closed, !payload.isEmpty, payload.count <= Self.probeSize else { return }
    var count = UInt32(payload.count).bigEndian
    var packet = withUnsafeBytes(of: &count) { Data($0) }
    packet.append(payload)
    transmit(packet)
  }
  private func transmit(_ packet: Data) {
    socket.send(
      content: packet,
      completion: .contentProcessed { [weak self] err in
        if err != nil { self?.stop() }
      })
  }
  private func receive(_ n: Int, header: Bool) {
    socket.receive(minimumIncompleteLength: n, maximumLength: n) {
      [weak self] bytes, _, ended, error in
      guard let self, !closed else { return }
      guard let bytes, bytes.count == n, error == nil else {
        stop()
        return
      }
      if header {
        let count = bytes.reduce(0) { ($0 << 8) | Int($1) }
        guard count > 0, count <= 65536 || (count == Self.probeSize && peer != nil) else {
          stop()
          return
        }
        receive(count, header: false)
      } else {
        onPacket(bytes)
        if ended { stop() } else if !closed { receive(4, header: true) }
      }
    }
  }
}
