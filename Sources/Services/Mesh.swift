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
  var live = false
  var online = true
  var displaySpeed: String {
    if !online { return "Disconnected" }
    guard live else { return "Off" }
    guard let speed else { return "Measuring…" }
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
  private var endpoints = [String: [NWEndpoint]]()
  private var retryAfter = [NWEndpoint: Date]()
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
          // A Bonjour service can be advertised on both Wi-Fi and USB Ethernet.
          // Keep every usable path, including a fallback if the cable fails.
          let loop = r.interfaces.first { $0.type == .loopback }
          let candidates =
            loop.map { [$0] }
            ?? r.interfaces.sorted { a, b in
              Self.rank(a) < Self.rank(b)
            }
          for interface in candidates {
            let ep = NWEndpoint.service(
              name: name, type: type, domain: domain, interface: interface)
            if self.endpoints[id]?.contains(ep) != true {
              self.endpoints[id, default: []].append(ep)
            }
          }
          if candidates.isEmpty { self.endpoints[id, default: []].append(r.endpoint) }
        }
        self.retryAfter = self.retryAfter.filter { e in
          self.endpoints.values.contains { $0.contains(e.key) }
        }
        self.reconnect()
      }
      b.start(queue: .main)
    } catch {
      stop()
      notice = "Couldn’t open the local connection."
    }
  }
  static func rank(_ interface: NWInterface) -> Int {
    if interface.type == .loopback { return 0 }
    if interface.name.hasPrefix("bridge") { return 1 }
    if interface.type == .wiredEthernet { return 2 }
    return interface.type == .wifi ? 3 : 4
  }

  private func routeChanged(_ s: Channel) {
    guard let id = s.peer, socketsByID[id] === s, peers[id]?.route != s.pathName else { return }
    setLive(id, false)
    peers[id]?.route = s.pathName
  }

  func reconnect() {
    guard let code else { return }
    for (id, options) in endpoints {
      let current = socketsByID[id]
      if let current,
        current.connectedByWire || current.pathName == "Local"
          || peers[id]?.device.canHandoff != true
      {
        continue
      }
      guard !sockets.contains(where: { $0.expected == id && $0.peer == nil }) else { continue }
      let sorted = options.sorted { a, b in
        guard case .service(_, _, _, let x) = a, case .service(_, _, _, let y) = b else {
          return false
        }
        return (x.map(Self.rank) ?? 5) < (y.map(Self.rank) ?? 5)
      }
      for endpoint in sorted {
        guard case .service(_, _, _, let interface) = endpoint else { continue }
        let wired = interface.map { Self.rank($0) == 1 || Self.rank($0) == 2 } ?? false
        if current != nil && !wired { continue }
        if let retry = retryAfter[endpoint], retry > Date() { continue }
        let params = Group.parameters(code)
        if let interface { params.requiredInterface = interface }
        let channel = Channel(
          NWConnection(to: endpoint, using: params), expected: id, scope: interface)
        attach(channel)
        if wired {
          // A dead scoped route must not strand an otherwise reachable peer.
          DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak channel] in
            if channel?.peer == nil { channel?.stop() }
          }
        }
        break
      }
    }
  }
  func stop() {
    code = nil
    browser?.cancel()
    browser = nil
    listener?.cancel()
    listener = nil
    endpoints.removeAll()
    retryAfter.removeAll()
    for s in sockets { s.stop() }
    peers.removeAll()
    status = "This Mac only"
  }
  func attach(_ s: Channel) {
    sockets.append(s)
    s.onRoute = { [weak self, weak s] in
      if let s { self?.routeChanged(s) }
    }
    s.onReady = { [weak self, weak s] in
      guard let self, let s else { return }
      s.post(Message(kind: .info, device: self.local))
    }
    s.onClose = { [weak self, weak s] in
      guard let self, let s else { return }
      self.sockets.removeAll { $0 === s }
      if s.expected != nil, self.code != nil {
        if s.peer == nil || s.connectedByWire {
          self.retryAfter[s.socket.endpoint] = Date().addingTimeInterval(8)
        }
        DispatchQueue.main.async { [weak self] in self?.reconnect() }
      }
      if let id = s.peer, self.socketsByID[id] === s {
        self.socketsByID[id] = nil
        self.peers[id]?.online = false
        self.peers[id]?.live = false
        self.peers[id]?.speed = nil
        self.peers[id]?.device.ssid = nil
        self.peers[id]?.device.target = nil
        self.peers[id]?.device.ports = []
        self.peers[id]?.device.cables = nil
        self.peers[id]?.device.wifiConnected = nil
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
        (d.cables?.count ?? 0) <= 32
      else {
        s.stop()
        return
      }
      if let old = socketsByID[d.id], old !== s {
        guard s.peer == nil, d.canHandoff == true,
          Channel.canPromote(from: old.pathName, to: s.pathName)
        else {
          s.stop()
          return
        }
        // The replacement channel has authenticated and supplied the expected identity.
        // Stop the old stream before swapping. Never silently run a speed test on Wi-Fi.
        socketsByID[d.id] = s
        old.stop()
      }
      if s.peer == nil {
        s.peer = d.id
        retryAfter[s.socket.endpoint] = nil
        socketsByID[d.id] = s
        peers[d.id] = Peer(device: d, route: s.pathName)
        s.stream.onStall = { [weak self, weak s] in
          guard let self, let s, self.socketsByID[d.id] === s else { return }
          self.setLive(d.id, false)
          self.notice = "Speed stream stalled. Reconnecting…"
          s.stop()
        }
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
      if let rate = s.stream.acknowledge(send: s.sendBlock) {
        peers[id]?.speed = rate
      }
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
  func setLive(_ id: String, _ enabled: Bool) {
    guard let s = socketsByID[id], peers[id]?.live != enabled else { return }
    peers[id]?.speed = nil
    peers[id]?.live = enabled
    if enabled { s.stream.begin(send: s.sendBlock) } else { s.stream.end() }
  }
}
