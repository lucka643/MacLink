import SwiftUI

struct ContentView: View {
  @Binding var accessPresented: Bool
  @StateObject private var mac = LocalMac()
  var body: some View { WorkspaceView(mac: mac, mesh: mac.mesh, accessPresented: $accessPresented) }
}
struct WorkspaceView: View {
  @ObservedObject var mac: LocalMac
  @ObservedObject var mesh: Mesh
  @Binding var accessPresented: Bool
  @State private var firstLaunch = false
  @State private var info = true
  @State private var selected: String?
  var current: Peer? { selected.flatMap { mesh.peers[$0] } }
  var sorted: [Peer] { mesh.peers.values.sorted { $0.id < $1.id } }
  func tint(_ id: String) -> Color {
    if id == mac.me.id { return .green }
    let colors: [Color] = [
      .blue, .orange, .purple, .cyan, .pink, .indigo, .teal, .yellow, .brown, .mint,
    ]
    return colors[(sorted.firstIndex(where: { $0.id == id }) ?? 0) % colors.count]
  }
  func pick(_ id: String) {
    withAnimation(.snappy) {
      selected = id
      info = true
    }
  }
  func row(_ d: Device, _ online: Bool) -> some View {
    Label {
      HStack {
        Text(d.displayName).lineLimit(1).help(d.displayName)
        if d.id != mac.me.id
          && (sorted.map { $0.device.displayName } + [mac.me.displayName]).filter({
            $0 == d.displayName
          }).count > 1
        {
          Text(String(d.id.prefix(4))).font(.caption.monospaced()).foregroundStyle(.secondary)
        }
        Spacer()
        if !online { Image(systemName: "wifi.slash").foregroundStyle(.secondary) }
        if mesh.peers[d.id]?.live == true { Image(systemName: "waveform").foregroundStyle(.green) }
      }
    } icon: {
      Image(systemName: d.symbol).foregroundStyle(tint(d.id)).fontWeight(.medium)
    }
    .opacity(online ? 1 : 0.6).tag(d.id)
  }
  var body: some View {
    NavigationSplitView {
      List(selection: $selected) {
        Section("Devices") {
          row(mac.me, true)
          ForEach(sorted) { p in row(p.device, p.online) }
        }
      }.listStyle(.sidebar).navigationSplitViewColumnWidth(min: 185, ideal: 210, max: 300)
        .safeAreaInset(edge: .bottom) {
          VStack(alignment: .leading, spacing: 14) {
            Button {
              accessPresented = true
            } label: {
              Label(
                mesh.nearby.subtracting(mesh.trusted).isEmpty ? "Access…" : "New Macs nearby…",
                systemImage: "macbook"
              ).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain)
            Label(
              mesh.online.isEmpty ? mesh.status : "\(mesh.online.count + 1) Macs connected",
              systemImage: mesh.network == .idle ? "lock" : "network"
            )
            .font(.callout).foregroundStyle(.secondary)
          }.padding(18)
        }
    } detail: {
      GeometryReader { geo in
        let span = CGFloat(mesh.online.count) * 66
        let width = max(geo.size.width, mesh.online.isEmpty ? 0 : max(span, 620))
        let height = max(geo.size.height, mesh.online.count < 2 ? 0 : max(span, 550))
        ScrollView([.horizontal, .vertical]) {
          diagram(width: width, height: height)
            .frame(width: width, height: height)
        }.defaultScrollAnchor(.center)
      }
      .overlay(alignment: .bottom) {
        if !info && !mac.me.attachedCables.isEmpty {
          HStack(spacing: 14) {
            ForEach(mac.me.attachedCables) { port in
              Label("Port \(port.id) · \(port.summary)", systemImage: port.symbol)
                .font(.callout.weight(.medium))
            }
          }.padding(.horizontal, 16).padding(.vertical, 9).background(
            .regularMaterial, in: Capsule()
          )
          .help("Physical cables on this Mac. Map lines show the actual network route.").padding(
            .bottom, 14
          )
          .transition(.move(edge: .bottom).combined(with: .opacity))
        }
      }
      .animation(.snappy, value: mac.me.cables)
      .navigationTitle("Connections")
      .inspector(isPresented: $info) {
        Detail(
          device: current?.device ?? mac.me, tint: tint(current?.id ?? mac.me.id), peer: current,
          portNames: mesh.portNames(for: current?.device ?? mac.me),
          useBoth: { enabled in if let current { mesh.useBoth(current.id, enabled: enabled) } },
          change: { if let current { mesh.request(current.id) } }
        )
        .inspectorColumnWidth(min: 254, ideal: 290, max: 375)
      }
      .toolbar {
        TrainingButton(mesh: mesh, run: mesh.training)
        Toggle(isOn: Binding(get: { mesh.running }, set: { mesh.choose($0 ? .automatic : .off) })) {
          Label("Live Speed", systemImage: "waveform")
        }.toggleStyle(.switch).disabled(mesh.online.isEmpty)
          .help("Start or stop live speed tests across all connected Macs. Uses local bandwidth.")
        Button {
          mac.refresh()
          mesh.reconnect()
        } label: {
          Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(mac.scanning).help("Refresh connections").keyboardShortcut("r")
        Button {
          accessPresented = true
        } label: {
          Label("Access", systemImage: "slider.horizontal.3")
        }.help("MacLink access")
        Button {
          withAnimation { info.toggle() }
        } label: {
          Label("Device Info", systemImage: "sidebar.right")
        }.help("Device Info")
      }
    }
    .sheet(isPresented: $accessPresented, onDismiss: { firstLaunch = false }) {
      AccessSetup(mac: mac, mesh: mesh, firstLaunch: firstLaunch) {
        accessPresented = false
      }.onAppear { AccessPreferences().reviewed = true }
    }
    .onAppear {
      selected = mac.me.id
      NearbyUpdates.current = mesh.nearbyUpdates
      if !AccessPreferences().reviewed && !CommandLine.arguments.contains("--map") {
        firstLaunch = true
        accessPresented = true
      }
    }
    .onChange(of: selected) { _, _ in info = true }
    .onChange(of: mesh.network) { _, state in
      if state == .idle {
        mac.approve(nil)
        selected = mac.me.id
      }
    }
    .alert(
      "MacLink",
      isPresented: Binding(get: { mesh.notice != nil }, set: { if !$0 { mesh.notice = nil } })
    ) {
      Button("OK") { mesh.notice = nil }
    } message: {
      Text(mesh.notice ?? "")
    }
  }
  func diagram(width w: CGFloat, height h: CGFloat) -> some View {
    let active = sorted.filter(\.online)
    let layout = MapLayout(count: active.count + 1, w: w, h: h)
    return ZStack {
      GridPaper()
      ForEach(Array(active.enumerated()), id: \.element.id) { i, peer in
        let localPort = mesh.portByPeer[peer.id]
        let remote = Topology.port(peer.device, Topology.report(peer.device, to: mesh.mapDevice))
        let parallel = peer.secondSpeed != nil && active.count == 1
        let extraLocal = mesh.secondPort(peer.id)
        let extraRemote = Topology.report(peer.device, to: mesh.mapDevice)?.secondPort
        if parallel {
          LinkLine(
            route: "Wired", origin: layout.parallel(0, second: true),
            end: layout.parallel(1, second: true), left: extraLocal, right: extraRemote,
            speed: Peer.rate(peer.secondSpeed), tint: peer.tint)
          Text(peer.displaySpeed + " combined").font(.callout.weight(.semibold)).monospacedDigit()
            .position(x: w / 2, y: h / 2)
        }
        LinkLine(
          route: peer.route,
          origin: parallel
            ? layout.parallel(0, second: false) : layout.anchor(0, to: i + 1, port: localPort),
          end: parallel
            ? layout.parallel(1, second: false) : layout.anchor(i + 1, to: 0, port: remote),
          left: localPort, right: remote,
          speed: parallel ? Peer.rate(peer.speed) : peer.reading, tint: peer.tint,
          different: peer.route == "Wi-Fi" && peer.device.ssid != nil && mac.me.ssid != nil
            && peer.device.ssid != mac.me.ssid)
      }
      if active.count == 2 {
        let a = active[0]
        let b = active[1]
        let ap = Topology.port(a.device, Topology.report(a.device, to: b.device))
        let bp = Topology.port(b.device, Topology.report(b.device, to: a.device))
        let measured = Topology.measured(a, b)
        let route = measured?.route
        LinkLine(
          route: route, origin: layout.anchor(1, to: 2, port: ap),
          end: layout.anchor(2, to: 1, port: bp),
          left: ap, right: bp, speed: measured?.reading, tint: measured?.tint ?? .secondary,
          different: route == "Wi-Fi" && a.device.ssid != nil && b.device.ssid != nil
            && a.device.ssid != b.device.ssid)
      }
      ForEach(Array(active.enumerated()), id: \.element.id) { i, p in
        node(p.device, detail: String(p.id.prefix(4)), large: false).position(layout.point(i + 1))
      }
      node(
        mac.me,
        detail: mesh.network == .idle ? "This Mac" : "This Mac · " + String(mac.me.id.prefix(4)),
        large: active.isEmpty
      ).position(layout.point(0))
    }.animation(.snappy, value: active.map(\.id))
  }
  func node(_ device: Device, detail: String, large: Bool) -> some View {
    VStack(spacing: 8) {
      Button {
        pick(device.id)
      } label: {
        MacNode(device: device, tint: tint(device.id), detail: detail, large: large).contentShape(
          Rectangle())
      }.buttonStyle(.plain).help(device.displayName)
      if !large {
        RoutePicker(name: device.displayName, selection: mesh.selection(device.id)) {
          mesh.choose($0, for: device.id)
        }
      }
    }.frame(width: large ? 210 : 164, height: large ? 174 : 148)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
      .overlay(
        RoundedRectangle(cornerRadius: 18).stroke(
          tint(device.id).opacity(selected == device.id ? 0.7 : 0.16)
        ).allowsHitTesting(false))
  }
}

struct MapLayout {
  let count: Int
  let w: CGFloat
  let h: CGFloat
  func point(_ index: Int) -> CGPoint {
    let x = w / 2
    let y = h / 2
    if count == 2 {
      return CGPoint(x: index == 0 ? x - min(260, x - 100) : x + min(260, x - 100), y: y)
    }
    if count == 3 {
      let dx = min(285, x - 102)
      let dy = min(215, y - 121)
      return CGPoint(
        x: index == 0 ? x : index == 1 ? x - dx : x + dx, y: index == 0 ? y - dy : y + dy)
    }
    if index == 0 { return CGPoint(x: x, y: y) }
    let a = Double(index - 1) * 2 * .pi / Double(count - 1) - .pi / 2
    return CGPoint(x: x + cos(a) * (x - 96), y: y + sin(a) * (y - 84))
  }
  func parallel(_ index: Int, second: Bool) -> CGPoint {
    let p = point(index)
    return CGPoint(x: p.x + (index == 0 ? 83 : -83), y: p.y + (second ? 40 : -40))
  }
  func anchor(_ index: Int, to other: Int, port: Int?) -> CGPoint {
    let p = point(index)
    let offset: CGFloat = port == 1 ? -23 : port == 2 ? 23 : 0
    if count == 2 || (count == 3 && index != 0 && other != 0) {
      return CGPoint(x: p.x + (index < other ? 83 : -83), y: p.y + offset)
    }
    if count == 3 {
      let side: CGFloat = (index == 0 ? other : index) == 1 ? -1 : 1
      return CGPoint(x: p.x + side * 43 + offset * 0.55, y: p.y + (index == 0 ? 75 : -75))
    }
    let q = point(other)
    let dx = q.x - p.x
    let dy = q.y - p.y
    let factor = max(abs(dx) / 83, abs(dy) / 75, 1)
    return CGPoint(x: p.x + dx / factor, y: p.y + dy / factor)
  }
}

struct LinkLine: View {
  let route: String?
  let origin: CGPoint
  let end: CGPoint
  let left: Int?
  let right: Int?
  var speed: String? = nil
  var tint: Color = .secondary
  var different: Bool = false
  @State private var hovering = false
  private var wired: Bool { Channel.wired(route ?? "") }
  private var label: String { route ?? "Unconfirmed" }
  private var tip: String {
    if route == nil { return "Waiting for both Macs to report their connection." }
    let detail =
      wired
      ? " · Port \(left.map(String.init) ?? "?") to Port \(right.map(String.init) ?? "?")" : ""
    return label + detail + (different ? " · Different Wi-Fi" : "")
      + (speed.map { " · " + $0 } ?? "")
  }
  private func badge(_ port: Int?, at point: CGPoint, toward target: CGPoint) -> some View {
    let dx = target.x - point.x
    let dy = target.y - point.y
    let length = max(hypot(dx, dy), 1)
    return Text(port.map { "P\($0)" } ?? "?").font(.caption.weight(.semibold)).monospacedDigit()
      .frame(width: 30, height: 20).background(.thickMaterial, in: Capsule())
      .overlay(Capsule().stroke(Color.secondary.opacity(0.25)))
      .position(x: point.x + dx * 24 / length, y: point.y + dy * 24 / length)
      .help(port.map { "Port \($0)" } ?? "Port not identified")
  }
  var body: some View {
    let color: Color =
      different
      ? .orange
      : route == nil ? .secondary.opacity(0.5) : speed != nil ? tint : wired ? .teal : .secondary
    let path = Path { p in
      p.move(to: origin)
      p.addLine(to: end)
    }
    ZStack {
      path.stroke(
        color,
        style: StrokeStyle(
          lineWidth: hovering ? 4 : 2.5, lineCap: .round,
          dash: wired ? [] : route == nil ? [1, 8] : [5, 7])
      )
      .contentShape(path.strokedPath(.init(lineWidth: 16))).onHover { hovering = $0 }.help(tip)
      if wired {
        badge(left, at: origin, toward: end)
        badge(right, at: end, toward: origin)
      }
      HStack(spacing: 5) {
        Image(
          systemName: route == nil
            ? "questionmark.circle"
            : different
              ? "exclamationmark.triangle.fill"
              : wired ? "cable.connector" : route == "Wi-Fi" ? "wifi" : "network"
        ).foregroundStyle(color)
        Text(speed ?? label).monospacedDigit()
      }.font(.callout.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 7)
        .background(.thickMaterial, in: Capsule()).fixedSize().help(tip).accessibilityLabel(tip)
        .onHover { hovering = $0 }.position(x: (origin.x + end.x) / 2, y: (origin.y + end.y) / 2)
    }
  }
}
