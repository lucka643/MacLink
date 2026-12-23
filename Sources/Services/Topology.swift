import Foundation
import IOKit

/// Per-launch references allow two neighbours to confirm the third edge
/// without sending their trust lists, permanent device IDs or network names.
struct LinkReport: Codable, Equatable {
  let destination: UUID
  let route: String
  let port: Int?
  var mode: LinkMode?
  var speed: Double?
  var secondPort: Int?
  var secondSpeed: Double?
  var dual: Bool?
  init(destination: UUID, route: String, port: Int?, mode: LinkMode? = nil, speed: Double? = nil) {
    self.mode = mode
    self.speed = speed
    self.destination = destination
    self.route = route
    self.port = port
  }
}

enum LinkMode: String, Codable, CaseIterable {
  case wifi, wired, off, automatic
  func matches(_ route: String) -> Bool {
    switch self {
    case .wifi: return route == "Wi-Fi"
    case .wired: return Channel.wired(route)
    case .off: return false
    case .automatic: return true
    }
  }
}
enum Topology {
  static func measured(_ a: Peer, _ b: Peer) -> Peer? {
    guard let route = between(a, b) else { return nil }
    let owner = a.id > b.id ? a : b
    let other = a.id > b.id ? b : a
    let r = report(owner.device, to: other.device)
    var p = Peer(device: other.device, route: route)
    p.reflect(r)
    return p
  }
  static func report(_ source: Device, to other: Device) -> LinkReport? {
    guard let token = other.mapToken else { return nil }
    return source.links?.first { $0.destination == token }
  }
  static func port(_ device: Device, _ report: LinkReport?) -> Int? {
    guard let report, Channel.wired(report.route), let n = report.port,
      device.cables?.contains(where: { $0.active && $0.id == n }) == true
    else { return nil }
    return n
  }
  static func between(_ left: Peer, _ right: Peer) -> String? {
    guard left.online, right.online, let a = report(left.device, to: right.device),
      let b = report(right.device, to: left.device)
    else { return nil }
    if Channel.wired(a.route) && Channel.wired(b.route) { return "Wired" }
    if a.route == "Wi-Fi" || b.route == "Wi-Fi" { return "Wi-Fi" }
    return "Network"
  }
}

enum PortMapping {
  static func separate(_ a: String?, _ b: String?, mapping: [String: Int]) -> Bool {
    guard let a, let b, a.hasPrefix("en"), b.hasPrefix("en"),
      let first = mapping[a], let second = mapping[b]
    else { return false }
    return first != second
  }
  // Match the network interface to its actual USB controller. Never use
  // the order of en numbers, the order of peers, or the product name.
  static func controllerNumber(_ name: String) -> Int? {
    guard name.hasPrefix("usb-drd"), let index = Int(name.dropFirst(7)), (0...15).contains(index)
    else { return nil }
    return index + 1
  }
  static func interfaces() -> [String: Int] {
    var iterator: io_iterator_t = 0
    guard
      IOServiceGetMatchingServices(
        kIOMainPortDefault, IOServiceMatching("IOEthernetInterface"), &iterator) == KERN_SUCCESS
    else { return [:] }
    defer { IOObjectRelease(iterator) }
    var result: [String: Int] = [:]
    while true {
      var entry = IOIteratorNext(iterator)
      if entry == 0 { break }
      defer { IOObjectRelease(entry) }
      guard
        let name = IORegistryEntryCreateCFProperty(entry, "BSD Name" as CFString, nil, 0)?
          .takeRetainedValue() as? String
      else { continue }
      for _ in 0..<20 {
        var buf = [CChar](repeating: 0, count: 128)
        if IORegistryEntryGetName(entry, &buf) == KERN_SUCCESS,
          let port = controllerNumber(String(cString: buf))
        {
          result[name] = port
          break
        }
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else {
          break
        }
        IOObjectRelease(entry)
        entry = parent
      }
    }
    return result
  }
  static func resolve(_ interfaces: Set<String>, mapping: [String: Int], ports: [CablePort]) -> Int?
  {
    let active = ports.filter {
      $0.active && ["USB 2", "USB 3", "Thunderbolt / USB4"].contains($0.mode)
    }
    let matches = Set(interfaces.compactMap { mapping[$0] }).intersection(active.map(\.id))
    if matches.count == 1 { return matches.first }
    if interfaces.contains(where: { $0.hasPrefix("bridge") }) {
      let tb = active.filter { $0.mode == "Thunderbolt / USB4" }
      if tb.count == 1 { return tb.first?.id }
    }
    return nil
  }
}
