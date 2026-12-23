import SwiftUI

struct MacNode: View {
  let device: Device
  let tint: Color
  let detail: String
  var large = false
  var body: some View {
    VStack(spacing: large ? 12 : 5) {
      Image(systemName: device.symbol).resizable().scaledToFit()
        .foregroundStyle(tint.gradient).frame(width: large ? 122 : 62, height: large ? 90 : 42)
        .shadow(color: tint.opacity(0.18), radius: 15, y: 6)
      Text(device.displayName).font(large ? .title2.weight(.semibold) : .headline).lineLimit(1)
      Text(detail).font(.callout).foregroundStyle(.secondary)
    }.frame(width: large ? 190 : 146)
  }
}
struct GridPaper: View {
  var body: some View {
    Canvas { ctx, size in
      var p = Path()
      for x in stride(from: 0, to: size.width, by: 24) {
        for y in stride(from: 0, to: size.height, by: 24) {
          p.addEllipse(in: CGRect(x: x, y: y, width: 1.7, height: 1.7))
        }
      }
      ctx.fill(p, with: .color(.secondary.opacity(0.19)))
    }.mask(
      RadialGradient(
        colors: [.white, .white.opacity(0.15)], center: .center, startRadius: 80, endRadius: 640))
  }
}
struct Detail: View {
  var device: Device
  var tint: Color
  var peer: Peer? = nil
  var portNames: [Int: String] = [:]
  var useBoth: (Bool) -> Void = { _ in }
  var change: () -> Void = {}
  @State private var confirm = false
  var body: some View {
    Form {
      Section {
        HStack(spacing: 12) {
          Image(systemName: device.symbol).font(.title).foregroundStyle(tint)
          Text(device.model).font(.headline).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 5)
        LabeledContent("Chip", value: device.chip)
        LabeledContent("Memory", value: device.ram)
        LabeledContent("Storage", value: device.storage)
        LabeledContent("System", value: device.os)
      } header: {
        Text("About")
      }
      if let p = peer {
        Section("Link to this Mac") {
          LabeledContent(
            p.secondSpeed == nil ? p.route : "Combined", value: p.reading ?? p.displaySpeed
          ).monospacedDigit()
          Toggle("Use Both Cables", isOn: Binding(get: { p.dual }, set: useBoth)).toggleStyle(
            .switch
          ).disabled(!p.online)
            .help("Measure two separate USB network paths to this Mac at once.")
          if p.dual {
            if let second = p.secondSpeed {
              LabeledContent("Cable 1", value: Peer.rate(p.speed)).monospacedDigit()
              LabeledContent("Cable 2", value: Peer.rate(second)).monospacedDigit()
            } else {
              Text(
                p.live
                  ? "One link active. Waiting for a second USB data link."
                  : "Waiting for a wired data link."
              ).foregroundStyle(.secondary).font(.callout)
            }
          }
        }
      }
      if peer?.online != false, let ports = device.cables, !ports.isEmpty {
        ForEach(ports) { port in
          Section {
            ConnectionBox(
              title: "Port \(port.id)",
              symbol: portNames[port.id] == nil ? port.symbol : CablePort.macPairSymbol,
              value: portNames[port.id] ?? port.summary,
              detail: portNames[port.id] == nil
                ? port.detail
                : [port.mode, port.linkRate].compactMap { $0 }.joined(separator: " · "),
              active: port.active)
          } header: {
            if port.id == ports.first?.id { Text("Connections") }
          }
        }
      } else {
        Section("Connections") {
          if peer?.online == false {
            Text("Disconnected").foregroundStyle(.secondary)
          } else if peer != nil && !device.portSharing {
            Text("Ports not shared").foregroundStyle(.secondary)
          } else {
            ForEach(device.ports.indices, id: \.self) { i in
              let line = device.ports[i]
              let parts = line.components(separatedBy: " · ")
              if parts.first?.hasPrefix("Thunderbolt ") == true {
                let n = parts[0].replacingOccurrences(of: "Thunderbolt ", with: "")
                ConnectionBox(
                  title: "Port " + n, symbol: "cable.connector",
                  value: parts.last == "No link" ? "No Thunderbolt link" : parts.last ?? "Unknown",
                  active: parts.last != "No link")
              }
            }
            if !device.ports.contains(where: { $0.hasPrefix("Thunderbolt ") }) {
              Text(device.ports.isEmpty ? "Checking ports…" : "Port details unavailable")
                .foregroundStyle(.secondary)
            }
          }
        }
      }
      Section {
        ConnectionBox(
          title: "Wi-Fi", symbol: device.wifiSummary == "None" ? "wifi.slash" : "wifi",
          value: peer?.online == false ? "Unknown" : device.wifiSummary,
          active: peer?.online != false
            && (device.ssid != nil || device.wifiConnected == true || device.route == "Wi-Fi"))
        if peer != nil, let target = device.target {
          Button("Switch to “\(target)”") { confirm = true }.disabled(device.ssid == target)
            .confirmationDialog(
              "Switch this Mac to “\(target)”? It may disconnect.", isPresented: $confirm,
              titleVisibility: .visible
            ) {
              Button("Switch Network", action: change)
            }
        }
      }
    }.formStyle(.grouped)
  }
}

struct ConnectionBox: View {
  let title: String
  let symbol: String
  let value: String
  var detail: String? = nil
  let active: Bool
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(
        active ? Color.accentColor : Color.secondary
      )
      .frame(width: 29, height: 29).background(
        (active ? Color.accentColor : .secondary).opacity(0.1),
        in: RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.caption).foregroundStyle(.secondary)
        Text(value).font(.body.weight(.medium)).foregroundStyle(active ? .primary : .secondary)
          .fixedSize(horizontal: false, vertical: true)
        if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
      }
      Spacer(minLength: 0)
      Circle().fill(active ? Color.green : .secondary.opacity(0.3)).frame(width: 7, height: 7)
    }.padding(.vertical, 5).accessibilityElement(children: .combine)
  }
}

struct RoutePicker: View {
  let name: String
  let selection: LinkMode?
  let action: (LinkMode) -> Void
  var body: some View {
    HStack(spacing: 0) {
      segment(.wifi, "wifi", "Wi-Fi")
      segment(.wired, "cable.connector", "Wired")
      segment(.off, "xmark", "Off")
    }.padding(2).background(.quaternary, in: Capsule())
      .animation(.snappy(duration: 0.18), value: selection)
  }
  func segment(_ mode: LinkMode, _ icon: String, _ title: String) -> some View {
    Button {
      action(mode)
    } label: {
      Image(systemName: icon).font(.system(size: 13, weight: .medium))
        .foregroundStyle(selection == mode ? Color.white : Color.secondary)
        .frame(width: 44, height: 24)
        .background(selection == mode ? Color.accentColor : .clear, in: Capsule())
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(name + ", " + title)
      .accessibilityAddTraits(selection == mode ? .isSelected : [])
      .help(
        mode == .off
          ? "Stop speed tests for " + name : "Use " + title + " for every link to " + name)
  }
}
