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
        Text(d.name).lineLimit(1)
        if d.id != mac.me.id {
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
        let span = CGFloat(sorted.count) * 66
        let width = max(geo.size.width, sorted.isEmpty ? 0 : max(span, 580))
        let height = max(geo.size.height, sorted.count < 3 ? 0 : max(span, 470))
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
          setLive: { value in if let current { mesh.setLive(current.id, value) } },
          change: { if let current { mesh.request(current.id) } }
        )
        .inspectorColumnWidth(min: 254, ideal: 290, max: 375)
      }
      .toolbar {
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
  func point(_ i: Int, _ w: CGFloat, _ h: CGFloat) -> CGPoint {
    let count = sorted.count
    let a = Double(i) * 2 * .pi / Double(max(1, count)) + (count <= 2 ? 0 : -.pi / 2)
    return CGPoint(x: w / 2 + cos(a) * (w / 2 - 90), y: h / 2 + sin(a) * (h / 2 - 80))
  }
  func diagram(width w: CGFloat, height h: CGFloat) -> some View {
    let center = CGPoint(x: sorted.count == 1 ? w * 0.24 : w / 2, y: h / 2)
    return ZStack {
      GridPaper()
      ForEach(Array(sorted.enumerated()), id: \.element.id) { i, p in
        let end = point(i, w, h)
        LinkLine(
          peer: p, origin: center, end: end,
          different: p.route == "Wi-Fi" && p.device.ssid != nil && mac.me.ssid != nil
            && p.device.ssid != mac.me.ssid
        )
      }
      ForEach(Array(sorted.enumerated()), id: \.element.id) { i, p in
        Button {
          pick(p.id)
        } label: {
          MacNode(
            device: p.device, tint: tint(p.id),
            detail: p.online ? String(p.id.prefix(4)) : "Offline"
          )
          .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
          .overlay(
            RoundedRectangle(cornerRadius: 18).stroke(
              tint(p.id).opacity(selected == p.id ? 0.7 : 0.08)))
        }.buttonStyle(.plain).position(point(i, w, h))
      }
      Button {
        pick(mac.me.id)
      } label: {
        MacNode(
          device: mac.me, tint: .green,
          detail: mesh.network == .idle ? "This Mac" : "This Mac · " + String(mac.me.id.prefix(4)),
          large: sorted.isEmpty
        )
        .padding(6).background(.background, in: RoundedRectangle(cornerRadius: 18))
      }.buttonStyle(.plain).position(center)
    }.animation(.snappy, value: sorted.map(\.id))
  }
}
struct LinkLine: View {
  let peer: Peer
  let origin: CGPoint
  let end: CGPoint
  let different: Bool
  @State private var hovering = false
  var wireless: Bool { peer.route == "Wi-Fi" }
  var tip: String {
    peer.route + " · " + peer.displaySpeed + (different ? " · Different Wi-Fi" : "")
  }
  var body: some View {
    ZStack {
      Path { p in
        p.move(to: origin)
        p.addLine(to: end)
      }
      .stroke(
        peer.tint,
        style: .init(
          lineWidth: hovering ? 4 : 2.5, lineCap: .round,
          dash: wireless || !peer.online ? [5, 7] : [])
      )
      .contentShape(
        Path { p in
          p.move(to: origin)
          p.addLine(to: end)
        }.strokedPath(.init(lineWidth: 18))
      )
      .onHover { hovering = $0 }.help(tip)
      SwiftUI.Group {
        Image(
          systemName: !peer.online
            ? "xmark"
            : different
              ? "exclamationmark.triangle.fill"
              : wireless
                ? "wifi"
                : peer.route == "Wired" || peer.route == "Wired bridge"
                  ? "cable.connector" : "network"
        )
        .foregroundStyle(different ? Color.orange : peer.tint)
        .padding(9).background(.regularMaterial, in: Circle())
      }
      .help(tip).accessibilityLabel(tip)
      .onHover { hovering = $0 }
      .overlay(alignment: .top) {
        if hovering || peer.live || peer.online {
          Text(hovering ? tip : peer.live ? peer.displaySpeed : peer.route).font(.callout)
            .monospacedDigit().fixedSize()
            .padding(8).background(
              .thickMaterial, in: Capsule()
            ).offset(y: -38).allowsHitTesting(false)
        }
      }.position(x: (origin.x + end.x) / 2, y: (origin.y + end.y) / 2)
    }
  }
}
