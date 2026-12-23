import Foundation
import Network
import SwiftUI

struct Message: Codable {
  enum Kind: String, Codable { case info, received, change, status }
  var kind: Kind
  var device: Device?
  var value: String?
}
extension Channel {
  func post(_ m: Message) {
    if let data = try? JSONEncoder().encode(m) { send(data) }
  }
}
struct Peer: Identifiable {
  var device: Device
  var id: String { device.id }
  var route: String
  var speed: Double?
  var testing: Double?
  var checked: Date?
  var online = true
  var displaySpeed: String {
    if !online { return "Disconnected" }
    if testing != nil { return "Testing…" }
    guard let speed else { return "Test speed" }
    return speed >= 1000
      ? String(format: "%.2f Gbps", speed / 1000) : String(format: "%.1f Mbps", speed)
  }
  var tint: Color {
    guard online, let speed else { return .secondary }
    return speed >= 500 ? .green : speed >= 80 ? .yellow : .red
  }
}
final class Mesh: ObservableObject {
  @Published var peers: [String: Peer] = [:]
  @Published var status = "This Mac only"
  @Published var notice: String?
  @Published private(set) var code: String?
  private let service = "_maclink-v1._tcp"
  private var browser: NWBrowser?
  private var listener: NWListener?
  private var sockets: [Channel] = []
  private var endpoints = [String: NWEndpoint]()
  private var socketsByID = [String: Channel]()
  private var local: Device
  private var changing = false
  private var lastChange = Date.distantPast
  init(_ local: Device) { self.local = local }
  var online: [Peer] { peers.values.filter(\.online).sorted { $0.id < $1.id } }
  func update(_ device: Device) {
    local = device
    for s in socketsByID.values { s.post(Message(kind: .info, device: device)) }
  }
  func start(_ key: String) {
    guard Group.valid(key) else {
      notice = "Check the 22-character group code."
      return
    }
    stop()
    let tag = Group.tag(key)
    do {
      let l = try NWListener(using: Group.parameters(key))
      listener = l
      code = key
      status = "Starting…"
      l.service = .init(name: tag + "-" + local.id, type: service)
      l.stateUpdateHandler = { [weak self, weak l] state in
        guard let self, let l, self.listener === l else { return }
        switch state {
        case .failed:
          self.stop()
          self.notice = "Couldn’t start sharing. Check Local Network access."
        case .waiting: self.status = "Waiting for network"
        default: break
        }
      }
      l.newConnectionHandler = { [weak self, weak l] socket in
        guard let self, let l, self.listener === l else {
          socket.cancel()
          return
        }
        self.attach(Channel(socket))
      }
      l.start(queue: .main)
      let b = NWBrowser(for: .bonjour(type: service, domain: "local."), using: .tcp)
      browser = b
      b.stateUpdateHandler = { [weak self, weak b] state in
        guard let self, let b, self.browser === b else { return }
        switch state {
        case .ready: self.status = "Discovering Macs"
        case .waiting: self.status = "Check Local Network access"
        case .failed:
          self.stop()
          self.notice = "Allow Local Network in System Settings, then try again."
        default: break
        }
      }
      b.browseResultsChangedHandler = { [weak self, weak b] results, _ in
        guard let self, let b, self.browser === b else { return }
        self.endpoints.removeAll()
        for r in results {
          guard case .service(let name, let type, let domain, _) = r.endpoint,
            name.hasPrefix(tag + "-")
          else { continue }
          let id = String(name.dropFirst(tag.count + 1))
          guard UUID(uuidString: id) != nil, id < self.local.id else { continue }
          let preferred =
            r.interfaces.first { $0.type == .loopback }
            ?? r.interfaces.first { $0.type == .wiredEthernet }
          self.endpoints[id] = .service(
            name: name, type: type, domain: domain, interface: preferred)
        }
        self.reconnect()
      }
      b.start(queue: .main)
    } catch {
      stop()
      notice = "Couldn’t open the local connection."
    }
  }
  func reconnect() {
    guard let code else { return }
    for (id, endpoint) in endpoints
    where !sockets.contains(where: { $0.expected == id || $0.peer == id }) {
      let c = NWConnection(to: endpoint, using: Group.parameters(code))
      attach(Channel(c, expected: id))
    }
    for (id, c) in socketsByID where peers[id]?.route != c.pathName {
      peers[id]?.route = c.pathName
      peers[id]?.speed = nil
      peers[id]?.checked = nil
    }
  }
  func stop() {
    code = nil
    browser?.cancel()
    browser = nil
    listener?.cancel()
    listener = nil
    endpoints.removeAll()
    for s in sockets { s.stop() }
    peers.removeAll()
    status = "This Mac only"
  }
  func attach(_ s: Channel) {
    sockets.append(s)
    s.onReady = { [weak self, weak s] in
      guard let self, let s else { return }
      s.post(Message(kind: .info, device: self.local))
    }
    s.onClose = { [weak self, weak s] in
      guard let self, let s else { return }
      self.sockets.removeAll { $0 === s }
      if let id = s.peer, self.socketsByID[id] === s {
        self.socketsByID[id] = nil
        self.peers[id]?.online = false
        self.peers[id]?.testing = nil
        self.peers[id]?.device.ssid = nil
        self.peers[id]?.device.target = nil
        self.peers[id]?.device.ports = []
      }
    }
    s.onPacket = { [weak self, weak s] data in
      guard let self, let s else { return }
      self.handle(data, from: s)
    }
    s.start()
  }
  private func handle(_ data: Data, from s: Channel) {
    if data.count == Channel.probeSize, s.peer != nil {
      s.post(Message(kind: .received))
      return
    }
    guard let m = try? JSONDecoder().decode(Message.self, from: data) else {
      s.stop()
      return
    }
    if m.kind == .info {
      guard let d = m.device, UUID(uuidString: d.id) != nil, d.id != local.id,
        d.id == (s.expected ?? d.id), d.id == (s.peer ?? d.id),
        d.ports.count <= 64, d.name.count <= 80, (d.target?.utf8.count ?? 0) <= 32,
        socketsByID[d.id] == nil || socketsByID[d.id] === s
      else {
        s.stop()
        return
      }
      if s.peer == nil {
        s.peer = d.id
        socketsByID[d.id] = s
        peers[d.id] = Peer(device: d, route: s.pathName)
        measure(d.id)
      } else {
        peers[d.id]?.device = d
      }
      return
    }
    guard let id = s.peer, socketsByID[id] === s else {
      s.stop()
      return
    }
    switch m.kind {
    case .received:
      guard let start = peers[id]?.testing else { return }
      let elapsed = ProcessInfo.processInfo.systemUptime - start
      peers[id]?.speed = Double(Channel.probeSize * 8) / max(elapsed, 0.000001) / 1e6
      peers[id]?.testing = nil
      peers[id]?.checked = Date()
    case .change:
      guard let requested = m.value, requested == local.target, !changing,
        Date().timeIntervalSince(lastChange) > 30
      else {
        s.post(Message(kind: .status, value: "declined"))
        return
      }
      changing = true
      lastChange = Date()
      s.post(Message(kind: .status, value: "joining"))
      DispatchQueue.global(qos: .utility).async {
        let ok = Inventory.switchTo(requested)
        DispatchQueue.main.async { [self, s] in
          self.changing = false
          s.post(Message(kind: .status, value: ok ? "joined" : "failed"))
          self.notice =
            ok ? "Joined \(requested)." : "Couldn’t join \(requested). Check Wi-Fi settings."
        }
      }
    case .status:
      switch m.value {
      case "joining": notice = "Switch requested. This Mac may disconnect."
      case "joined": notice = "The other Mac joined the network."
      default: notice = "Couldn’t switch Wi-Fi. Check the saved network and sharing permissions."
      }
    case .info: break
    }
  }
  func request(_ id: String) {
    guard let name = peers[id]?.device.target else { return }
    socketsByID[id]?.post(Message(kind: .change, value: name))
  }
  func measure(_ id: String) {
    guard let s = socketsByID[id], peers[id]?.testing == nil else { return }
    let bytes = Data(repeating: 0, count: Channel.probeSize)
    let start = ProcessInfo.processInfo.systemUptime
    peers[id]?.testing = start
    s.send(bytes)
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak s] in
      if self?.peers[id]?.testing == start { s?.stop() }
    }
  }
}
