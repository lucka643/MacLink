import CoreLocation
import Network
import SwiftUI

final class LocalMac: NSObject, ObservableObject, CLLocationManagerDelegate {
  @Published var me: Device
  private let preferences = AccessPreferences()
  @Published var sharePorts: Bool {
    didSet {
      preferences.ports = sharePorts
      publish()
    }
  }
  @Published var shareWiFi: Bool {
    didSet {
      preferences.wifi = shareWiFi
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
  private var cables: CableMonitor?
  private var rescan = false
  override init() {
    let identity = try? MacIdentity.load()
    let local = Device.read(identity.map { MacIdentity.peerID($0.publicName) } ?? UUID().uuidString)
    sharePorts = preferences.ports
    shareWiFi = preferences.wifi
    me = local
    mesh = Mesh(local, identity: identity, preferences: preferences)
    super.init()
    location.delegate = self
    access = location.authorizationStatus
    path.pathUpdateHandler = { [weak self] path in
      self?.me.route = Inventory.route(path)
      self?.refreshNetwork()
    }
    path.start(queue: .main)
    cables = CableMonitor { [weak self] in
      self?.refresh()
      self?.mesh.reconnect()
    }
    refresh()
    if preferences.autoConnect { mesh.start() }
    timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
      guard let self else { return }
      self.ticks += 1
      self.mesh.reconnect()
      if self.ticks % 15 == 0 { self.refresh() } else { self.refreshNetwork() }
    }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    refreshAccess()
  }
  func refreshAccess() {
    access = location.authorizationStatus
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
    let name = Device.systemName
    if me.computerName != name { me.computerName = name }
    let connected = Inventory.wifiConnected()
    if me.wifiConnected != connected { me.wifiConnected = connected }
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
    if !sharePorts {
      d.ports = []
      d.cables = nil
    }
    if !shareWiFi {
      d.ssid = nil
      d.target = nil
    }
    mesh.physicalPorts = me.cables ?? []
    mesh.update(d)
  }
  func refresh() {
    let ports = CableReader.read()
    if ports != me.cables { me.cables = ports }
    mesh.refreshPorts()
    refreshNetwork()
    guard !scanning else {
      rescan = true
      return
    }
    scanning = true
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let ports = Inventory.ports()
      DispatchQueue.main.async {
        guard let self else { return }
        self.scanning = false
        if self.rescan {
          self.rescan = false
          self.refresh()
          return
        }
        self.me.ports = ports
        self.publish()
      }
    }
  }
}
