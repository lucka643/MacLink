import SwiftUI

struct AccessSetup: View {
  @ObservedObject var mac: LocalMac
  @ObservedObject var mesh: Mesh
  let firstLaunch: Bool
  let finish: () -> Void
  @State private var showMacs = false
  @State private var requestingWiFi = false
  @Environment(\.scenePhase) private var phase

  var body: some View {
    if showMacs {
      TrustedMacs(mac: mac, mesh: mesh, back: { showMacs = false }, finish: finish)
    } else {
      AccessPanel(
        icon: NSApplication.shared.applicationIconImage, firstLaunch: firstLaunch,
        network: mesh.network, ports: mac.sharePorts,
        wifi: mac.shareWiFi && mac.permitted,
        needsSettings: !mac.permitted && mac.access != .notDetermined,
        networkAction: {
          switch mesh.network {
          case .blocked: DiscoveryCheck.openSettings()
          case .ready, .checking: mesh.setAutoConnect(false)
          default: mesh.setAutoConnect(true)
          }
        },
        portsAction: { mac.sharePorts.toggle() },
        wifiAction: {
          if mac.permitted {
            mac.shareWiFi.toggle()
          } else {
            requestingWiFi = true
            mac.allowNetworkName()
          }
        },
        finish: { next in
          if next && firstLaunch && (mesh.network == .ready || mesh.network == .checking) {
            showMacs = true
          } else {
            finish()
          }
        }, macsAction: { showMacs = true }, nearbyCount: mesh.nearby.subtracting(mesh.trusted).count
      )
      .onChange(of: mac.permitted) { _, allowed in
        if allowed && requestingWiFi {
          mac.shareWiFi = true
          requestingWiFi = false
        }
      }
      .onChange(of: phase) { _, state in
        guard state == .active else { return }
        mac.refreshAccess()
        if mesh.network == .blocked || mesh.network == .retry { mesh.start() }
      }
    }
  }
}

struct AccessPanel: View {
  let icon: NSImage
  let firstLaunch: Bool
  let network: DiscoveryCheck.State
  let ports: Bool
  let wifi: Bool
  let needsSettings: Bool
  let networkAction: () -> Void
  let portsAction: () -> Void
  let wifiAction: () -> Void
  let finish: (Bool) -> Void
  var macsAction: () -> Void = {}
  var nearbyCount = 0
  @State private var overClose = false

  private var networkButton: String {
    switch network {
    case .idle: return "Allow"
    case .checking: return "Checking…"
    case .ready: return "On"
    case .blocked: return "Settings…"
    case .retry: return "Retry"
    }
  }
  private var networkExplanation: String {
    switch network {
    case .blocked: return "Enable MacLink in Local Network settings."
    case .ready: return "Reconnect to trusted Macs automatically."
    case .retry: return "Check your connection and try again."
    default: return "Find and auto-connect to trusted Macs."
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      Image(nsImage: icon).resizable().interpolation(.high).frame(width: 70, height: 70)
        .accessibilityHidden(true).padding(.top, 39)
      Text("MacLink works with macOS").font(.system(size: 26, weight: .bold))
        .tracking(-0.45).padding(.top, 7).accessibilityAddTraits(.isHeader)
      Text("Choose what to share with trusted Macs.")
        .font(.system(size: 13.5, weight: .regular)).padding(.top, 7)
      VStack(spacing: 14) {
        accessRow(
          "Local Network", networkExplanation, "network", .blue,
          networkButton, primary: network == .idle || network == .blocked || network == .retry,
          active: network == .ready, action: networkAction
        )

        accessRow(
          "Ports & Accessories", "Share port status and device names.", "cable.connector", .indigo,
          ports ? "On" : "Allow", active: ports, action: portsAction)
        accessRow(
          "Wi-Fi Name", "Share via Location Services.", "wifi", .blue,
          wifi ? "On" : needsSettings ? "Settings…" : "Allow", active: wifi, action: wifiAction)
      }.padding(.top, 33)
      HStack {
        if network == .ready || network == .blocked || network == .retry {
          Button(action: macsAction) {
            Label(
              nearbyCount > 0 ? "Nearby Macs (\(nearbyCount))" : "Manage Macs…",
              systemImage: CablePort.macPairSymbol)
          }.buttonStyle(.bordered).buttonBorderShape(.capsule)
        } else {
          Text("Port and Wi-Fi sharing are optional.").font(.system(size: 12)).foregroundStyle(
            .secondary)
        }
        Spacer()
        Button(firstLaunch ? "Continue" : "Done") { finish(true) }
          .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
          .keyboardShortcut(.defaultAction).controlSize(.large)
      }.padding(.top, 21)
    }
    .frame(width: 500).padding(.horizontal, 50).padding(.bottom, 22)
    .foregroundStyle(.white)
    .background(Color(white: 0.135).ignoresSafeArea())
    .overlay(alignment: .topLeading) {
      Button {
        finish(false)
      } label: {
        ZStack {
          Circle().fill(Color(red: 1, green: 0.32, blue: 0.34)).frame(width: 14, height: 14)
          if overClose {
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(
              .black.opacity(0.72))
          }
        }.frame(width: 32, height: 32).contentShape(Rectangle())
      }.buttonStyle(.plain).keyboardShortcut(.cancelAction).onHover { overClose = $0 }
        .accessibilityLabel("Close").help("Close")
    }
    .environment(\.colorScheme, .dark)
  }

  private func accessRow(
    _ name: String, _ detail: String, _ symbol: String, _ color: Color,
    _ title: String, primary: Bool = false, active: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 16) {
      Image(systemName: symbol).font(.system(size: 29, weight: .semibold))
        .foregroundStyle(.white).frame(width: 56, height: 56)
        .background(
          LinearGradient(
            colors: [color == .indigo ? .purple : .cyan, color], startPoint: .top, endPoint: .bottom
          ), in: Circle()
        )
        .overlay(Circle().strokeBorder(.white.opacity(0.34), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 3, y: 2).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(name).font(.system(size: 16.5, weight: .semibold)).tracking(-0.25)
        Text(detail).font(.system(size: 13.5, weight: .regular)).foregroundStyle(
          .white.opacity(0.60)
        )
        .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      Button(action: action) {
        HStack(spacing: 4) {
          if active { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
          Text(title).font(.system(size: 13.5, weight: .regular))
        }.padding(.horizontal, 12).frame(minWidth: 57, minHeight: 24)
          .background(
            active
              ? Color.green.opacity(0.26)
              : primary ? Color(red: 0, green: 0.44, blue: 1) : .white.opacity(0.18), in: Capsule()
          )
          .contentShape(Capsule())
      }.buttonStyle(.plain)
        .accessibilityLabel(name + ", " + (active && title == "On" ? "Turn off" : title))
        .help(active && title == "On" ? "Turn off" : title)
    }.padding(.leading, 12).padding(.trailing, 18).frame(width: 500, height: 80)
      .background(
        Color(red: 0.143, green: 0.151, blue: 0.156),
        in: RoundedRectangle(cornerRadius: 27, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 27, style: .continuous).strokeBorder(.white.opacity(0.055))
      )
      .shadow(color: .black.opacity(0.08), radius: 7, y: 2)
  }
}
