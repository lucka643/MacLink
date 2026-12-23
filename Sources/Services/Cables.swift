import Foundation
import IOKit
import SystemConfiguration

struct CablePort: Codable, Identifiable, Equatable {
  let id: Int
  let active: Bool
  let mode: String
  var product: String?
  var linkRate: String?
  static var macPairSymbol: String {
    if #available(macOS 26, *) { return "macbook.sizes" }
    return "macbook"
  }
  var symbol: String {
    if !active { return "cable.connector.slash" }
    if product?.contains("MacBook") == true { return Self.macPairSymbol }
    if #available(macOS 15.1, *), mode == "DisplayPort" { return "cable.connector.video" }
    return "cable.connector"
  }
  var summary: String { product ?? mode }
  var detail: String? {
    guard active else { return nil }
    let fields = [product == nil ? nil : mode, linkRate].compactMap { $0 }
    return fields.isEmpty ? nil : fields.joined(separator: " · ")
  }
  mutating func identify(_ transport: [String: Any]) {
    guard active, mode != "Check accessory access",
      let parent = (transport["ParentBuiltInPortNumber"] ?? transport["ParentPortNumber"]) as? Int,
      parent == id, transport["ParentPortTypeDescription"] as? String == "USB-C",
      let type = transport["TransportTypeDescription"] as? String,
      ["USB2", "USB3", "CIO", "DisplayPort"].contains(type)
    else { return }
    // A hub may advertise slower transports alongside the active connection.
    if mode == "USB 3" && type != "USB3" { return }
    if mode == "USB 2" && type != "USB2" { return }
    if mode == "Thunderbolt / USB4" && type != "CIO" { return }
    if mode == "DisplayPort" && type != "DisplayPort" { return }
    if let name = transport["Product"] as? String, !name.isEmpty {
      product = String(name.prefix(80))
    }
    if let rate = transport["DataRateDescription"] as? String,
      let value = rate.split(separator: "(").first, value.first?.isNumber == true
    {
      linkRate = String(value.prefix(25)).trimmingCharacters(in: .whitespaces)
    }
  }

  init?(properties p: [String: Any]) {
    guard let label = p["PortDescription"] as? String, label.hasPrefix("Port-USB-C"),
      let number = p["PortNumber"] as? Int, let connected = p["ConnectionActive"] as? Bool
    else { return nil }
    id = number
    active = connected
    let links = Set(p["TransportsActive"] as? [String] ?? [])
    if !connected {
      mode = "Empty"
    } else if !(p["TransportsUnauthorized"] as? [String] ?? []).isEmpty {
      mode = "Check accessory access"
    } else if links.contains("CIO") {
      mode = "Thunderbolt / USB4"
    } else if links.contains("DisplayPort") {
      mode = "DisplayPort"
    } else if links.contains("USB3") {
      mode = "USB 3"
    } else if links.contains("USB2") {
      mode = "USB 2"
    } else {
      mode = "Cable detected"
    }
  }
}

enum CableReader {
  private static func rows(_ kind: String, _ keys: [String]) -> [[String: Any]] {
    var list: io_iterator_t = 0
    guard
      IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kind), &list)
        == KERN_SUCCESS
    else { return [] }
    defer { IOObjectRelease(list) }
    var result = [[String: Any]]()
    while true {
      let entry = IOIteratorNext(list)
      if entry == 0 { break }
      defer { IOObjectRelease(entry) }
      var data = [String: Any]()
      for key in keys {
        data[key] = IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?
          .takeRetainedValue()
      }
      result.append(data)
    }
    return result
  }
  static func read() -> [CablePort] {
    let ports = rows(
      "IOPort",
      [
        "PortDescription", "PortNumber", "ConnectionActive", "TransportsActive",
        "TransportsUnauthorized",
      ])
    let links = rows(
      "IOPortTransportState",
      [
        "ParentPortTypeDescription", "ParentBuiltInPortNumber", "ParentPortNumber",
        "TransportTypeDescription", "Product", "DataRateDescription",
      ])
    var result = [Int: CablePort]()
    for p in ports {
      guard var port = CablePort(properties: p) else { continue }
      for link in links { port.identify(link) }
      result[port.id] = port
    }
    return result.values.sorted { $0.id < $1.id }
  }
}

/// Hardware notifications cover USB attach/detach even if the default network never changes.
/// Coalesce the many interface/child events for a single plug. No user configuration changes.
final class CableMonitor {
  private var port: IONotificationPortRef?
  private var observers: [io_iterator_t] = []
  private var store: SCDynamicStore?
  private var settle: DispatchWorkItem?
  private var immediate: DispatchWorkItem?
  private let change: () -> Void
  init(change: @escaping () -> Void) {
    self.change = change
    let context = Unmanaged.passUnretained(self).toOpaque()
    if let port = IONotificationPortCreate(kIOMainPortDefault) {
      self.port = port
      IONotificationPortSetDispatchQueue(port, .main)
      for name in [
        "IOUSBHostDevice", "IOThunderboltSwitch", "IOThunderboltLocalNode", "IOEthernetInterface",
        "IOPortTransportComponentCCUSBPDSOP", "IOPortTransportState",
      ] {
        for action in [kIOFirstMatchNotification, kIOTerminatedNotification] {
          var iter: io_iterator_t = 0
          let result = IOServiceAddMatchingNotification(
            port, action, IOServiceMatching(name),
            { context, iterator in
              CableMonitor.drain(iterator)
              if let context {
                Unmanaged<CableMonitor>.fromOpaque(context).takeUnretainedValue().event()
              }
            }, context, &iter)
          if result == KERN_SUCCESS {
            observers.append(iter)
            Self.drain(iter)
          }
        }
      }
    }
    var info = SCDynamicStoreContext(
      version: 0, info: context, retain: nil, release: nil, copyDescription: nil)
    store = SCDynamicStoreCreate(
      nil, "MacLink.Cables" as CFString,
      { _, _, context in
        if let context { Unmanaged<CableMonitor>.fromOpaque(context).takeUnretainedValue().event() }
      }, &info)
    if let store {
      SCDynamicStoreSetNotificationKeys(
        store, nil, ["State:/Network/Interface/[^/]+/(Link|IPv4|IPv6)$"] as CFArray)
      SCDynamicStoreSetDispatchQueue(store, .main)
    }
  }
  static func drain(_ iterator: io_iterator_t) {
    while true {
      let item = IOIteratorNext(iterator)
      if item == 0 { return }
      IOObjectRelease(item)
    }
  }
  private func event() {
    if immediate == nil {
      let update = DispatchWorkItem { [weak self] in
        self?.immediate = nil
        self?.change()
      }
      immediate = update
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: update)
    }
    settle?.cancel()
    let update = DispatchWorkItem { [weak self] in self?.change() }
    settle = update
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: update)
  }
  deinit {
    settle?.cancel()
    immediate?.cancel()
    if let store { SCDynamicStoreSetDispatchQueue(store, nil) }
    for iterator in observers { IOObjectRelease(iterator) }
    if let port { IONotificationPortDestroy(port) }
  }
}
