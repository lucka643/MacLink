import SwiftUI

struct MacNode: View {
  let device: Device
  let tint: Color
  let detail: String
  var large = false
  var body: some View {
    VStack(spacing: large ? 12 : 5) {
      Image(systemName: device.symbol).resizable().scaledToFit()
        .foregroundStyle(tint.gradient).frame(width: large ? 122 : 72, height: large ? 90 : 52)
        .shadow(color: tint.opacity(0.18), radius: 15, y: 6)
      Text(device.name).font(large ? .title2.weight(.semibold) : .headline).lineLimit(1)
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
  var setLive: (Bool) -> Void = { _ in }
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
          Toggle("Live Speed", isOn: Binding(get: { p.live }, set: setLive))
            .toggleStyle(.switch).disabled(!p.online)
            .help("Continuously sends data to this Mac. Uses local network bandwidth while on.")
          LabeledContent(p.route, value: p.displaySpeed).monospacedDigit()
          if p.live {
            Label("Streaming to this Mac", systemImage: "arrow.up.right").font(.caption)
              .foregroundStyle(.secondary)
          }
        }
      }
      Section("Network") {
        Label(device.route, systemImage: device.route == "Wi-Fi" ? "wifi" : "network")
        if let ssid = device.ssid { LabeledContent("Wi-Fi", value: ssid) }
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
      Section("Connections") {
        if device.ports.isEmpty {
          Text(
            peer?.online == false
              ? "Disconnected"
              : peer != nil && !device.portSharing ? "Ports not shared" : "Checking ports…"
          ).foregroundStyle(.secondary)
        }
        ForEach(device.ports.indices, id: \.self) { i in
          Label(
            device.ports[i],
            systemImage: device.ports[i].contains("Thunderbolt") ? "bolt.fill" : "cable.connector")
        }
      }
    }.formStyle(.grouped)
  }
}
