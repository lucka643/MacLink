import Foundation
import Network
import SwiftUI

struct Message: Codable {
  enum Kind: String, Codable {
    case info, received, change, status, select, second, benchmark, localUpdate
  }
  var kind: Kind
  var device: Device?
  var value: String?
  var mode: LinkMode?
  var destination: UUID?
  var dual: Bool?
  var benchmark: BenchSignal?
  var updateNote: UpdateNote?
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
  var dual = false
  var secondSpeed: Double?
  var combined: Double? { speed.map { $0 + (secondSpeed ?? 0) } }
  var live = false
  var online = true
  var mode: LinkMode = .off
  mutating func reflect(_ report: LinkReport?) {
    mode = report?.mode ?? .off
    live = mode.matches(route)
    speed = live ? report?.speed : nil
    dual = report?.dual == true
    secondSpeed = live && dual ? report?.secondSpeed : nil
  }
  var reading: String? {
    if live { return displaySpeed }
    if mode == .wifi { return "No Wi-Fi" }
    if mode == .wired { return "No wire" }
    return nil
  }
  var displaySpeed: String {
    if !online { return "Disconnected" }
    guard live else { return "Off" }
    return Self.rate(combined)
  }
  static func rate(_ speed: Double?) -> String {
    guard let speed else { return "Measuring…" }
    return speed >= 1000
      ? String(format: "%.2f Gbps", speed / 1000)
      : String(format: speed >= 10 ? "%.0f Mbps" : "%.1f Mbps", speed)
  }
  var tint: Color {
    guard online, let speed = combined else { return .secondary }
    return speed >= 500 ? .green : speed >= 80 ? .yellow : .red
  }
}
final class Mesh: ObservableObject {
  @Published var peers: [String: Peer] = [:]
  @Published var status = "This Mac only"
  @Published var notice: String?
  @Published private(set) var network: DiscoveryCheck.State = .idle
  @Published private(set) var nearby = Set<String>()
  @Published private(set) var trusted: Set<String>
  let identity: MacIdentity?
  let preferences: AccessPreferences?
  private var pairListeners = [String: NWListener]()
  private var keys = [String: String]()
  private var nextDiscoveryAttempt: Date?
  private var results = Set<NWBrowser.Result>()
  static let service = "_maclink-v2._tcp"
  private var browser: NWBrowser?
  private var listener: NWListener?
  private var sockets: [Channel] = []
  private var endpoints = [String: [NWEndpoint]]()
  private var retryAfter = [NWEndpoint: Date]()
  private var socketsByID = [String: Channel]()
  private var local: Device
  var mapDevice: Device { local }
  private let sessionToken = UUID()
  private var portMap = PortMapping.interfaces()
  private var scopes = [String: Set<String>]()
  @Published private(set) var portByPeer = [String: Int]()
  lazy var nearbyUpdates = NearbyUpdates(self)
  func postUpdate(_ note: UpdateNote, to id: String) {
    guard let s = socketsByID[id], s.peer == id, s.expected == id,
      peers[id]?.device.localUpdateBuild != nil
    else { return }
    s.post(Message(kind: .localUpdate, updateNote: note))
  }
  func postUpdateBlock(_ data: Data, to id: String) {
    guard let s = socketsByID[id], s.peer == id, s.expected == id else { return }
    s.send(data)
  }
  lazy var training = Training(self)
  private var probesPaused = false
  func signal(_ m: BenchSignal, _ id: String) {
    guard peers[id]?.device.benchmark == 1 else { return }
    socketsByID[id]?.post(Message(kind: .benchmark, benchmark: m))
  }
  func trainingPath(_ id: String, dual: Bool) -> Bool {
    guard let s = socketsByID[id], s.peer == id, Channel.wired(s.pathName) else { return false }
    if !dual { return true }
    guard let other = secondary[id], other.peer == id else { return false }
    return PortMapping.separate(wiredInterface(s), wiredInterface(other), mapping: portMap)
  }
  func sendTensor(_ bytes: Data, to id: String, extra: Bool) -> Bool {
    guard let s = extra ? secondary[id] : socketsByID[id], s.peer == id, !s.closed,
      Channel.wired(s.pathName)
    else { return false }
    s.send(bytes)
    return true
  }
  func pauseProbes() {
    probesPaused = true
    for (id, s) in socketsByID {
      s.stream.end()
      secondary[id]?.stream.end()
      if local.id > id {
        peers[id]?.mode = .off
        peers[id]?.live = false
        peers[id]?.speed = nil
        peers[id]?.secondSpeed = nil
      }
    }
    linksChanged()
  }
  func endTraining(_ ids: [String]) {
    probesPaused = false
    for id in ids {
      secondary[id]?.stop()
      if local.id > id {
        apply(.off, to: id, by: local.id)
      } else if peers[id]?.device.benchmark == 1 {
        socketsByID[id]?.post(Message(kind: .select, mode: .off, destination: sessionToken))
      }
    }
    linksChanged()
  }
  private var changing = false
  private var lastChange = Date.distantPast
  init(_ local: Device, identity: MacIdentity? = nil, preferences: AccessPreferences? = nil) {
    self.local = local
    self.local.mapToken = sessionToken
    self.local.supportsModes = true
    self.local.supportsDual = true
    self.local.benchmark = LocalWorker.supported ? 1 : nil
    self.local.localUpdateBuild = NearbyUpdates.build
    self.identity = identity
    self.preferences = preferences
    trusted = preferences?.trusted ?? []
  }
  var online: [Peer] { peers.values.filter(\.online).sorted { $0.id < $1.id } }
  func update(_ device: Device) {
    local = device
    local.mapToken = sessionToken
    self.local.supportsModes = true
    self.local.supportsDual = true
    self.local.benchmark = LocalWorker.supported ? 1 : nil
    self.local.localUpdateBuild = NearbyUpdates.build
    broadcast()
  }
  func refreshPorts() {
    portMap = PortMapping.interfaces()
    updatePorts()
  }
  private func updatePorts() {
    var resolved = [String: Int]()
    for (id, s) in socketsByID where s.connectedByWire {
      let interfaces: Set<String>
      if let name = wiredInterface(s) {
        interfaces = [name]
      } else if let path = s.socket.currentPath, path.availableInterfaces.count == 1,
        let name = path.availableInterfaces.first?.name
      {
        interfaces = [name]
      } else {
        interfaces = scopes[id] ?? []
      }
      resolved[id] = PortMapping.resolve(interfaces, mapping: portMap, ports: physicalPorts)
    }
    // One physical connector cannot identify two distinct direct cables.
    let unique = resolved.filter { _, port in resolved.values.filter { $0 == port }.count == 1 }
    if portByPeer != unique { portByPeer = unique }
  }
  var physicalPorts: [CablePort] = []
  private func broadcast() {
    updatePorts()
    let reports = online.compactMap { peer -> LinkReport? in
      guard let token = peer.device.mapToken else { return nil }
      var report = LinkReport(
        destination: token, route: peer.route, port: local.portSharing ? portByPeer[peer.id] : nil,
        mode: local.id > peer.id ? peer.mode : nil, speed: local.id > peer.id ? peer.speed : nil)
      report.secondPort = local.portSharing ? secondPort(peer.id) : nil
      if local.id > peer.id {
        report.dual = peer.dual
        report.secondSpeed = peer.secondSpeed
      }
      return report
    }
    for (id, s) in socketsByID {
      var snapshot = local
      if peers[id]?.device.mapToken != nil { snapshot.links = reports }
      s.post(Message(kind: .info, device: snapshot))
    }
  }
  private func linksChanged() {
    DispatchQueue.main.async { [weak self] in self?.broadcast() }
  }
  func trust(_ name: String) {
    guard nearby.contains(name), identity?.sharedKey(for: name) != nil else { return }
    trusted.insert(name)
    preferences?.trusted = trusted
    reconcile()
  }
  func forget(_ name: String) {
    trusted.remove(name)
    preferences?.trusted = trusted
    let id = MacIdentity.peerID(name)
    pairListeners.removeValue(forKey: id)?.cancel()
    keys[id] = nil
    endpoints[id] = nil
    for channel in sockets where channel.expected == id { channel.stop() }
    peers[id] = nil
    reconcile()
  }
  func setAutoConnect(_ enabled: Bool) {
    preferences?.autoConnect = enabled
    if enabled { start() } else { stop() }
  }
  func start() {
    stop()
    guard let identity, local.id == MacIdentity.peerID(identity.publicName) else {
      network = .retry
      status = "Local identity unavailable"
      return
    }
    network = .checking
    status = "Starting…"
    do {
      // Publish only a public key. Never exchange data on this listener.
      let l = try NWListener(using: .tcp)
      listener = l
      l.service = .init(name: "M-" + identity.publicName, type: Self.service)
      l.newConnectionHandler = { $0.cancel() }
      l.stateUpdateHandler = { [weak self, weak l] state in
        guard let self, let l, self.listener === l else { return }
        if case .failed(let error) = state {
          self.stop()
          self.network = DiscoveryCheck.State.result(.failed(error))
          self.status = "Check Local Network"
          if self.network == .retry { self.nextDiscoveryAttempt = Date().addingTimeInterval(12) }
        }
      }
      l.start(queue: .main)
      let b = NWBrowser(for: .bonjour(type: Self.service, domain: "local."), using: .tcp)
      browser = b
      b.stateUpdateHandler = { [weak self, weak b] state in
        guard let self, let b, self.browser === b else { return }
        self.network = DiscoveryCheck.State.result(state)
        switch state {
        case .ready: self.status = "Looking for Macs"
        case .waiting, .failed:
          self.status = "Check Local Network"
          if case .failed = state, self.network == .retry {
            self.nextDiscoveryAttempt = Date().addingTimeInterval(12)
          }
        default: break
        }
      }
      b.browseResultsChangedHandler = { [weak self, weak b] results, _ in
        guard let self, let b, self.browser === b else { return }
        self.results = results
        self.reconcile()
      }
      b.start(queue: .main)
    } catch {
      stop()
      network = .retry
      status = "Discovery unavailable"
      nextDiscoveryAttempt = Date().addingTimeInterval(12)
    }
  }

  private func reconcile() {
    guard browser != nil, let identity else { return }
    var links = [String: [NWBrowser.Result]]()
    var found = Set<String>()
    scopes.removeAll()
    for r in results {
      guard case .service(let name, _, _, _) = r.endpoint else { continue }
      if name.hasPrefix("M-") {
        let other = String(name.dropFirst(2))
        if other != identity.publicName, MacIdentity.peerKey(other) != nil {
          found.insert(other)
          if trusted.contains(other) {
            scopes[MacIdentity.peerID(other), default: []].formUnion(r.interfaces.map(\.name))
          }
        }
      } else if name.hasPrefix("L-") {
        links[name, default: []].append(r)
      }
    }
    updatePorts()
    if nearby != found { nearby = found }
    endpoints.removeAll()
    for name in trusted.intersection(found) {
      let id = MacIdentity.peerID(name)
      guard let key = keys[id] ?? identity.sharedKey(for: name) else { continue }
      keys[id] = key
      let tag = "L-" + Group.tag(key)
      if local.id < id {
        if pairListeners[id] == nil { listen(id, key, tag) }
        continue
      }
      for r in links[tag] ?? [] {
        guard case .service(let name, let type, let domain, _) = r.endpoint else { continue }
        let loop = r.interfaces.first { $0.type == .loopback }
        let candidates = loop.map { [$0] } ?? Array(r.interfaces)
        for interface in candidates {
          let ep = NWEndpoint.service(name: name, type: type, domain: domain, interface: interface)
          if endpoints[id]?.contains(ep) != true { endpoints[id, default: []].append(ep) }
        }
        if candidates.isEmpty { endpoints[id, default: []].append(r.endpoint) }
      }
    }
    retryAfter = retryAfter.filter { e in endpoints.values.contains { $0.contains(e.key) } }
    reconnect()
  }

  private func listen(_ id: String, _ key: String, _ tag: String) {
    do {
      let l = try NWListener(using: Group.parameters(key))
      pairListeners[id] = l
      l.service = .init(name: tag, type: Self.service)
      l.newConnectionHandler = { [weak self, weak l] socket in
        guard let self, let l, self.pairListeners[id] === l else {
          socket.cancel()
          return
        }
        self.attach(Channel(socket, expected: id))
      }
      l.stateUpdateHandler = { [weak self, weak l] state in
        guard let self, let l, self.pairListeners[id] === l else { return }
        if case .failed = state {
          self.pairListeners[id] = nil
          DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.reconcile() }
        }
      }
      l.start(queue: .main)
    } catch { status = "Couldn’t connect to a trusted Mac" }
  }
  static func rank(_ interface: NWInterface) -> Int {
    if interface.type == .loopback { return 0 }
    if interface.name.hasPrefix("bridge") { return 1 }
    if interface.type == .wiredEthernet { return interface.name.hasPrefix("anpi") ? 3 : 2 }
    return interface.type == .wifi ? 4 : 5
  }

  private var secondary = [String: Channel]()
  #if DEBUG
    func attachSimulatedUSB(_ s: Channel, port: Int, extra: Bool = false) {
      let name = "enTest" + String(port)
      portMap[name] = port
      s.simulatedUSB = name
      if extra, let id = s.expected { secondary[id] = s }
      attach(s)
    }
  #endif
  private func wiredInterface(_ s: Channel?) -> String? {
    #if DEBUG
      if let name = s?.simulatedUSB { return name }
    #endif
    guard let s, Channel.wired(s.pathName) else { return nil }
    if let scope = s.scope { return scope.name }
    if case .hostPort(.ipv6(let address), _) = s.socket.currentPath?.localEndpoint,
      let name = address.interface?.name
    {
      return name
    }
    let wired = s.socket.currentPath?.availableInterfaces.filter { portMap[$0.name] != nil } ?? []
    return wired.count == 1 ? wired.first?.name : nil
  }
  func secondPort(_ id: String) -> Int? {
    guard let s = secondary[id], s.peer != nil, let name = wiredInterface(s) else { return nil }
    return portMap[name]
  }
  func portNames(for device: Device) -> [Int: String] {
    var names = [Int: String]()
    if device.id == local.id {
      for p in online {
        for n in [portByPeer[p.id], secondPort(p.id)].compactMap({ $0 }) {
          names[n] = p.device.displayName
        }
      }
    } else {
      for d in [local] + online.map(\.device) where d.id != device.id {
        guard let report = Topology.report(device, to: d), Channel.wired(report.route) else {
          continue
        }
        for n in [report.port, report.secondPort].compactMap({ $0 }) { names[n] = d.displayName }
      }
    }
    return names
  }
  func useBoth(_ id: String, enabled: Bool) {
    guard let peer = peers[id], peer.online, peer.device.supportsDual == true,
      peer.device.mapToken != nil
    else {
      notice = "Update both Macs to 0.6 or later for two cables."
      return
    }
    if local.id > id {
      apply(.wired, to: id, by: local.id, dual: enabled)
    } else {
      socketsByID[id]?.post(
        Message(kind: .select, mode: .wired, destination: sessionToken, dual: enabled))
    }
  }
  private func trySecond(_ id: String, options: [NWEndpoint], key: String) {
    guard let p = peers[id], p.dual, p.live, p.device.supportsDual == true, secondary[id] == nil,
      let first = wiredInterface(socketsByID[id])
    else { return }
    for ep in options {
      guard case .service(_, _, _, let interface) = ep, let interface,
        PortMapping.separate(first, interface.name, mapping: portMap),
        (retryAfter[ep] ?? .distantPast) < Date()
      else { continue }
      let params = Group.parameters(key)
      params.requiredInterface = interface
      let channel = Channel(NWConnection(to: ep, using: params), expected: id, scope: interface)
      secondary[id] = channel
      attach(channel)
      return
    }
  }
  private func acceptSecond(_ s: Channel, id: String, remote: Device) {
    let sender = local.id > id
    guard s.peer == nil, remote.id == id, remote.mapToken == peers[id]?.device.mapToken,
      remote.supportsDual == true,
      PortMapping.separate(wiredInterface(socketsByID[id]), wiredInterface(s), mapping: portMap),
      sender
        ? (secondary[id] === s && peers[id]?.dual == true && peers[id]?.live == true)
        : secondary[id] == nil
    else {
      s.stop()
      return
    }
    secondary[id] = s
    s.peer = id
    s.stream.onStall = { [weak s] in s?.stop() }
    if sender {
      guard !probesPaused else {
        s.stop()
        return
      }
      s.stream.begin(send: s.sendBlock)
    } else {
      s.post(Message(kind: .second, device: local))
    }
    linksChanged()
  }
  private func routeChanged(_ s: Channel) {
    if let id = s.peer, secondary[id] === s {
      if !Channel.wired(s.pathName) { s.stop() }
      return
    }
    guard let id = s.peer, socketsByID[id] === s, peers[id]?.route != s.pathName else { return }
    setLive(id, false)
    peers[id]?.route = s.pathName
    if local.id > id { resume(id) }
    linksChanged()
  }

  func reconnect() {
    if let nextDiscoveryAttempt, Date() >= nextDiscoveryAttempt, network == .retry,
      preferences?.autoConnect == true
    {
      start()
      return
    }
    guard browser != nil else { return }
    for (id, options) in endpoints {
      guard let code = keys[id] else { continue }
      let current = socketsByID[id]
      if current != nil { trySecond(id, options: options, key: code) }
      let wifi = peers[id]?.mode == .wifi
      if let current,
        (wifi ? current.pathName == "Wi-Fi" : current.connectedByWire)
          || current.pathName == "Local"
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
        let wired = interface.map { (1...3).contains(Self.rank($0)) } ?? false
        if current != nil && (wifi ? interface?.type != .wifi : !wired) { continue }
        if let retry = retryAfter[endpoint], retry > Date() { continue }
        let params = Group.parameters(code)
        if let interface { params.requiredInterface = interface }
        let channel = Channel(
          NWConnection(to: endpoint, using: params), expected: id, scope: interface)
        attach(channel)
        if wired || current != nil {
          // A dead scoped route must not strand an otherwise reachable peer.
          DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak channel] in
            if channel?.peer == nil { channel?.stop() }
          }
        }
        break
      }
    }
  }
  var sendingTo: Set<String> {
    Set(socketsByID.compactMap { $0.value.stream.active ? $0.key : nil })
  }
  private var owners = [String: String]()
  private var pendingSample = false
  private func shareSample() {
    guard !pendingSample else { return }
    pendingSample = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
      self?.pendingSample = false
      self?.broadcast()
    }
  }
  private func resume(_ id: String) {
    guard let peer = peers[id], peer.online else { return }
    setLive(id, peer.mode.matches(peer.route))
  }
  private func apply(_ mode: LinkMode, to id: String, by source: String, dual: Bool = false) {
    guard !probesPaused, local.id > id, peers[id]?.online == true,
      peers[id]?.device.supportsModes == true
    else {
      return
    }
    owners[id] = mode == .off ? nil : source
    let capable = peers[id]?.device.supportsDual == true
    peers[id]?.dual = dual && mode == .wired && capable
    if peers[id]?.dual != true { secondary[id]?.stop() }
    peers[id]?.mode = mode
    resume(id)
    linksChanged()
    reconnect()
  }
  // Only the dialing end starts a stream. A third Mac can control a pair
  // only when all three have authenticated one another.
  func choose(_ mode: LinkMode, for node: String? = nil) {
    let devices = [local] + online.map(\.device)
    for (i, a) in devices.enumerated() {
      for b in devices.dropFirst(i + 1) where node == nil || node == a.id || node == b.id {
        let (sender, receiver) = a.id > b.id ? (a, b) : (b, a)
        guard sender.supportsModes == true, receiver.supportsModes == true,
          let dest = receiver.mapToken
        else {
          notice = "Update all Macs to MacLink 0.5 or later to control every link."
          continue
        }
        if sender.id == local.id {
          apply(mode, to: receiver.id, by: local.id)
        } else {
          if receiver.id != local.id
            && (Topology.report(sender, to: receiver) == nil
              || Topology.report(receiver, to: sender) == nil)
          {
            continue
          }
          socketsByID[sender.id]?.post(Message(kind: .select, mode: mode, destination: dest))
        }
      }
    }
  }
  var edges: [Peer] {
    let active = online
    return active.count == 2
      ? active + [Topology.measured(active[0], active[1])].compactMap { $0 } : active
  }
  var running: Bool { edges.contains { $0.mode != .off } }
  func selection(_ id: String) -> LinkMode? {
    var links = online.filter { local.id == id || $0.id == id }
    if local.id != id, let a = peers[id] {
      links += online.filter { $0.id != id }.compactMap { Topology.measured(a, $0) }
    }
    let modes = Set(
      links.map { p -> LinkMode in
        if p.mode != .automatic { return p.mode }
        return Channel.wired(p.route) ? .wired : p.route == "Wi-Fi" ? .wifi : .automatic
      })
    return modes.count == 1 ? modes.first : nil
  }
  func stop() {
    training.stop("Disconnected")
    owners.removeAll()
    nextDiscoveryAttempt = nil
    network = .idle
    results.removeAll()
    nearby.removeAll()
    scopes.removeAll()
    portByPeer.removeAll()
    for l in pairListeners.values { l.cancel() }
    pairListeners.removeAll()
    keys.removeAll()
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
      if let id = s.expected, self.secondary[id] === s {
        s.post(Message(kind: .second, device: self.local))
        return
      }
      s.post(
        Message(kind: .info, device: self.local, mode: s.expected.flatMap { self.peers[$0]?.mode }))
    }
    s.onClose = { [weak self, weak s] in
      guard let self, let s else { return }
      self.sockets.removeAll { $0 === s }
      if let id = s.expected, self.secondary[id] === s {
        self.secondary[id] = nil
        self.peers[id]?.secondSpeed = nil
        if s.peer == nil { self.retryAfter[s.socket.endpoint] = Date().addingTimeInterval(8) }
        self.linksChanged()
        return
      }
      if let id = s.expected, self.endpoints[id] != nil {
        if s.peer == nil || (self.socketsByID[id] === s && s.connectedByWire) {
          self.retryAfter[s.socket.endpoint] = Date().addingTimeInterval(8)
        }
        DispatchQueue.main.async { [weak self] in self?.reconnect() }
      }
      if let id = s.peer, self.socketsByID[id] === s {
        self.secondary[id]?.stop()
        self.peers[id]?.dual = false
        self.socketsByID[id] = nil
        self.nearbyUpdates.closed(id)
        self.peers[id]?.online = false
        self.peers[id]?.mode = .off
        self.owners[id] = nil
        for dest in self.owners.filter({ $0.value == id }).keys {
          self.apply(.off, to: dest, by: id)
        }
        self.peers[id]?.live = false
        self.peers[id]?.speed = nil
        self.peers[id]?.device.ssid = nil
        self.peers[id]?.device.target = nil
        self.peers[id]?.device.ports = []
        self.peers[id]?.device.cables = nil
        self.peers[id]?.device.wifiConnected = nil
        self.peers[id]?.device.links = nil
        self.linksChanged()
      }
    }
    s.onPacket = { [weak self, weak s] data in
      guard let self, let s else { return }
      self.handle(data, from: s)
    }
    s.start()
  }
  private func handle(_ data: Data, from s: Channel) {
    if data.first == UpdateWire.marker, data.count <= 65536 {
      guard let id = s.peer, s.expected == id, socketsByID[id] === s else { return }
      nearbyUpdates.receive(Data(data), from: id)
      return
    }
    if data.count == TensorInbox.size {
      guard let id = s.peer, Channel.wired(s.pathName), socketsByID[id] === s || secondary[id] === s
      else { return }
      training.packet(Data(data), from: id, extra: secondary[id] === s)
      return
    }
    if data.count == Channel.probeSize, s.peer != nil {
      s.post(Message(kind: .received))
      return
    }
    guard let m = try? JSONDecoder().decode(Message.self, from: data) else {
      s.stop()
      return
    }
    if m.kind == .second, let id = s.expected, let d = m.device {
      acceptSecond(s, id: id, remote: d)
      return
    }
    if let id = s.expected, secondary[id] === s {
      // The listener always sends its normal greeting before learning the lane type.
      if m.kind == .info && s.peer == nil && m.device?.id == id { return }
      guard m.kind == .received, s.peer == id else {
        s.stop()
        return
      }
      if let rate = s.stream.acknowledge(send: s.sendBlock) {
        peers[id]?.secondSpeed = rate
        shareSample()
      }
      return
    }
    if m.kind == .info {
      guard let d = m.device, d.id != local.id, d.id.utf8.count <= 36,
        d.id == (s.expected ?? d.id), d.id == (s.peer ?? d.id),
        d.ports.count <= 64, d.name.count <= 80, (d.target?.utf8.count ?? 0) <= 32,
        (d.cables?.count ?? 0) <= 32
      else {
        s.stop()
        return
      }
      if let old = socketsByID[d.id], old !== s {
        guard s.peer == nil, d.canHandoff == true,
          (self.local.id > d.id ? peers[d.id]?.mode : m.mode) == .wifi
            ? (s.pathName == "Wi-Fi" && old.pathName != "Wi-Fi")
            : Channel.canPromote(from: old.pathName, to: s.pathName)
        else {
          s.stop()
          return
        }
        // The replacement channel has authenticated and supplied the expected identity.
        // Stop the old stream before swapping. Never silently run a speed test on Wi-Fi.
        socketsByID[d.id] = s
        old.stream.end()
        if local.id > d.id {
          old.stop()
        } else {
          // Let the dialer receive our new handshake before closing the old route.
          old.onPacket = { _ in }
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak old] in old?.stop() }
        }
      }
      if s.peer == nil {
        s.peer = d.id
        retryAfter[s.socket.endpoint] = nil
        socketsByID[d.id] = s
        let saved = peers[d.id]?.mode ?? .off
        let dual = peers[d.id]?.dual == true
        peers[d.id] = Peer(device: d, route: s.pathName)
        if let build = d.localUpdateBuild, s.expected == d.id {
          nearbyUpdates.connected(d.id, build: build)
        }
        if local.id > d.id {
          peers[d.id]?.mode = saved
          peers[d.id]?.dual = dual
          resume(d.id)
        }
        linksChanged()
        s.stream.onStall = { [weak self, weak s] in
          guard let self, let s, self.socketsByID[d.id] === s else { return }
          self.setLive(d.id, false)
          self.notice = "Speed stream stalled. Reconnecting…"
          s.stop()
        }
      } else {
        peers[d.id]?.device = d
        if local.id < d.id, d.supportsModes == true, !s.stream.active {
          peers[d.id]?.reflect(Topology.report(d, to: local))
        }
      }
      return
    }
    guard let id = s.peer, socketsByID[id] === s else {
      s.stop()
      return
    }
    switch m.kind {
    case .localUpdate:
      if let note = m.updateNote, s.expected == id { nearbyUpdates.note(note, from: id) }
    case .benchmark:
      if let cmd = m.benchmark, peers[id]?.device.benchmark == 1, Channel.wired(s.pathName) {
        training.receive(cmd, from: id)
      }
    case .received:
      if let rate = s.stream.acknowledge(send: s.sendBlock) {
        peers[id]?.speed = rate
        shareSample()
      }
    case .select:
      guard let mode = m.mode, let token = m.destination,
        let target = online.first(where: { $0.device.mapToken == token }),
        let source = peers[id], source.device.supportsModes == true,
        target.id == id
          || (Topology.report(source.device, to: target.device) != nil
            && Topology.report(target.device, to: source.device) != nil)
      else { return }
      apply(mode, to: target.id, by: id, dual: m.dual == true && target.id == id)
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
    case .info, .second: break
    }
  }
  func request(_ id: String) {
    guard let name = peers[id]?.device.target else { return }
    socketsByID[id]?.post(Message(kind: .change, value: name))
  }
  private func setLive(_ id: String, _ enabled: Bool) {
    guard !enabled || local.id > id else { return }
    guard let s = socketsByID[id], peers[id]?.live != enabled else { return }
    peers[id]?.speed = nil
    peers[id]?.live = enabled
    if !enabled { secondary[id]?.stop() }
    if enabled { s.stream.begin(send: s.sendBlock) } else { s.stream.end() }
  }
}
