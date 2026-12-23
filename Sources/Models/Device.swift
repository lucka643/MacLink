import IOKit
import Network
import SwiftUI

struct Device: Codable, Identifiable {
  var id: String
  var name = "Mac"
  var model = "Mac"
  var chip = "—"
  var ram = "—"
  var storage = "—"
  var os = "—"
  var ports: [String] = []
  var route = "Checking…"
  var ssid: String?
  var target: String?
  var portSharing = false
  var symbol: String {
    if name.contains("Book") { return "laptopcomputer" }
    if name.contains("mini") { return "macmini" }
    if name.contains("Studio") { return "macstudio" }
    if name == "Mac Pro" { return "macpro.gen3" }
    return "desktopcomputer"
  }
  static func read(_ id: String) -> Device {
    var d = Device(id: id)
    let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
    if product != 0 {
      defer { IOObjectRelease(product) }
      if let data = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, nil, 0)?
        .takeRetainedValue() as? Data
      {
        d.model = String(decoding: data.prefix(while: { $0 != 0 }), as: UTF8.self)
        d.name = d.model.components(separatedBy: " (").first ?? "Mac"
      }
    }
    var buf = [CChar](repeating: 0, count: 256)
    var size = buf.count
    if sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 {
      d.chip = String(cString: buf)
    }
    d.ram = "\(ProcessInfo.processInfo.physicalMemory >> 30) GB"
    let v = ProcessInfo.processInfo.operatingSystemVersion
    d.os =
      "macOS \(v.majorVersion).\(v.minorVersion)"
      + (v.patchVersion == 0 ? "" : ".\(v.patchVersion)")
    if let n = (try? FileManager.default.attributesOfFileSystem(forPath: "/")[.systemSize])
      as? NSNumber
    {
      d.storage = String(format: "%.2f GB", n.doubleValue / 1e9)
    }
    return d
  }
}
