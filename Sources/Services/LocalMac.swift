import CoreLocation
import Network
import SwiftUI

final class LocalMac: NSObject, ObservableObject, CLLocationManagerDelegate {
  @Published var me: Device
  @Published var sharePorts = false { didSet { publish() } }
  @Published var shareWiFi = false {
    didSet {
      if !shareWiFi { me.target = nil }
      refreshNetwork()
    }
  }
  @Published var scanning = false
  @Published var access = CLAuthorizationStatus.notDetermined
  let mesh: Mesh
  private let path = NWPathMonitor()
  private let location = CLLocationManager()
  private var timer: Timer?
  private var ticks = 0
  override init() {
    let local = Device.read(UUID().uuidString)
    me = local
    mesh = Mesh(local)
    super.init()
    location.delegate = self
    access = location.authorizationStatus
    path.pathUpdateHandler = { [weak self] path in
      self?.me.route = Inventory.route(path)
      self?.refreshNetwork()
    }
    path.start(queue: .main)
    refresh()
    timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
      guard let self else { return }
      self.ticks += 1
      self.mesh.reconnect()
      if self.ticks % 3 == 0 { self.refresh() } else { self.refreshNetwork() }
    }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    access = manager.authorizationStatus
    refreshNetwork()
  }
  var permitted: Bool { access == .authorizedAlways }
  func allowNetworkName() {
    if access == .notDetermined {
      location.requestWhenInUseAuthorization()
    } else if !permitted,
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
    {
      NSWorkspace.shared.open(url)
    }
  }
  func refreshNetwork() {
    let ssid = shareWiFi && permitted ? Inventory.ssid() : nil
    if me.ssid != ssid { me.ssid = ssid }
    if !permitted { me.target = nil }
    publish()
  }
  func approve(_ name: String?) {
    me.target = shareWiFi && permitted ? name : nil
    publish()
  }
  func publish() {
    var d = me
    d.portSharing = sharePorts
    if !sharePorts { d.ports = [] }
    if !shareWiFi {
      d.ssid = nil
      d.target = nil
    }
    mesh.update(d)
  }
  func refresh() {
    refreshNetwork()
    guard !scanning else { return }
    scanning = true
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let ports = Inventory.ports()
      DispatchQueue.main.async {
        self?.me.ports = ports
        self?.scanning = false
        self?.publish()
      }
    }
  }
}
