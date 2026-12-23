import CoreWLAN
import Foundation
import Network

enum Inventory {
  typealias Row = [String: Any]
  static func ports() -> [String] {
    let usb =
      ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
      ? "SPUSBHostDataType" : "SPUSBDataType"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    p.arguments = ["SPThunderboltDataType", usb, "SPPowerDataType", "-json", "-timeout", "8"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return ["Ports unavailable"] }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: [Row]] else {
      return ["Ports unavailable"]
    }
    return format(obj)
  }
  static func format(_ obj: [String: [Row]]) -> [String] {
    var result = [String]()
    func names(_ item: Row, depth: Int = 0) -> [String] {
      guard depth < 6 else { return [] }
      return (item["_items"] as? [Row] ?? []).prefix(24).flatMap { child -> [String] in
        let n = child["device_name_key"] as? String ?? child["_name"] as? String ?? "Accessory"
        let speed = child["USBDeviceKeyLinkSpeed"] as? String
        let suffix = speed.map { " · " + String($0.prefix(24)) } ?? ""
        return [String(n.prefix(65)) + suffix] + names(child, depth: depth + 1)
      }
    }
    for bus in obj["SPThunderboltDataType"] ?? [] {
      let devices = names(bus)
      for key in bus.keys.sorted() where key.hasPrefix("receptacle_") {
        guard let port = bus[key] as? Row else { continue }
        let number = port["receptacle_id_key"] as? String ?? "?"
        let empty = (port["receptacle_status_key"] as? String)?.contains("no_devices") == true
        let state =
          empty ? "No link" : devices.isEmpty ? "Status unknown" : devices.joined(separator: ", ")
        result.append("Thunderbolt \(number) · \(state)")
      }
      if !bus.keys.contains(where: { $0.hasPrefix("receptacle_") }) {
        result += devices.map { "Thunderbolt · " + $0 }
      }
    }
    result.sort()
    for bus in (obj["SPUSBHostDataType"] ?? obj["SPUSBDataType"] ?? []) {
      result += names(bus).map { "USB · " + $0 }
    }
    for row in obj["SPPowerDataType"] ?? []
    where row["sppower_battery_charger_connected"] as? String == "TRUE" {
      result.append(row["sppower_ac_charger_name"] as? String ?? "Power adapter")
    }
    return result.isEmpty
      ? ["No devices reported"] : Array(result.prefix(64)).map { String($0.prefix(175)) }
  }
  static func route(_ path: NWPath) -> String {
    guard path.status == .satisfied else { return "Offline" }
    if path.usesInterfaceType(.wifi) { return "Wi-Fi" }
    if path.usesInterfaceType(.wiredEthernet) { return "Wired" }
    if path.usesInterfaceType(.cellular) { return "Cellular" }
    return "Network"
  }
  static func wifiConnected() -> Bool? {
    guard let wifi = CWWiFiClient.shared().interface() else { return nil }
    if !wifi.powerOn() { return false }
    return wifi.transmitRate() > 0 || wifi.wlanChannel() != nil
  }
  static func ssid() -> String? {
    CWWiFiClient.shared().interface()?.ssid()
  }
  static func savedNetworks() -> [String] {
    let wifi = CWWiFiClient.shared().interface()
    let profiles = wifi?.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []
    return Array(Set(profiles.compactMap(\.ssid))).filter {
      !$0.isEmpty && $0.utf8.count <= 32 && !$0.hasPrefix("-")
        && !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }.sorted()
  }
  static func switchTo(_ name: String) -> Bool {
    guard let wifi = CWWiFiClient.shared().interface(), let iface = wifi.interfaceName,
      let profiles = wifi.configuration()?.networkProfiles.array as? [CWNetworkProfile],
      profiles.contains(where: { $0.ssid == name }), !name.hasPrefix("-"), name.utf8.count <= 32,
      !name.isEmpty, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return false }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
    p.arguments = ["-setairportnetwork", iface, name]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    for _ in 0..<12 {
      if wifi.ssid() == name { return true }
      Thread.sleep(forTimeInterval: 0.5)
    }
    return false
  }
}
