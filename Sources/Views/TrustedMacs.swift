import SwiftUI

/// The only secondary view within Access. No codes, pairing sheets or background approval.
struct TrustedMacs: View {
  @ObservedObject var mac: LocalMac
  @ObservedObject var mesh: Mesh
  let back: () -> Void
  let finish: () -> Void
  @State private var saved: [String] = []
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button(action: back) { Label("Access", systemImage: "chevron.left") }
          .buttonStyle(.plain).keyboardShortcut(.cancelAction)
        Spacer()
        Text("This Mac").foregroundStyle(.secondary)
        if let name = mesh.identity?.publicName {
          Text(MacIdentity.label(name)).monospaced().bold()
        }
      }.padding(.top, 27)
      Image(systemName: CablePort.macPairSymbol).font(.system(size: 43)).foregroundStyle(
        .blue.gradient
      ).padding(.top, 19)
      Text("Nearby Macs").font(.system(size: 26, weight: .bold)).padding(.top, 8)
      Text("Match the ID on each Mac, then click Trust on both once.")
        .foregroundStyle(.secondary).padding(.top, 6)
      ScrollView {
        LazyVStack(spacing: 8) {
          if mesh.nearby.isEmpty && mesh.trusted.isEmpty {
            Text(
              mesh.network == .ready || mesh.network == .checking
                ? "Open MacLink on the other Mac and turn on Local Network."
                : "Turn on Local Network in Access."
            )
            .foregroundStyle(.secondary).padding(.vertical, 36)
          }
          ForEach(mesh.nearby.union(mesh.trusted).sorted(), id: \.self) { name in
            let trusted = mesh.trusted.contains(name)
            let peer = mesh.peers[MacIdentity.peerID(name)]
            HStack(spacing: 14) {
              Image(systemName: peer?.device.symbol ?? "laptopcomputer").font(.title2)
                .foregroundStyle(.blue)
              VStack(alignment: .leading, spacing: 3) {
                Text(MacIdentity.label(name)).monospaced().fontWeight(.semibold)
                Text(
                  peer?.online == true
                    ? (peer?.device.displayName ?? "Mac") + " · Connected"
                    : !mesh.nearby.contains(name)
                      ? "Offline" : trusted ? "Waiting for the other Mac" : "Nearby"
                )
                .font(.callout).foregroundStyle(.secondary)
              }
              Spacer()
              if trusted {
                Button("Forget") {
                  mac.approve(nil)
                  mesh.forget(name)
                }
              } else {
                Button("Trust") {
                  mac.approve(nil)
                  mesh.trust(name)
                }.buttonStyle(.borderedProminent)
              }
            }.buttonBorderShape(.capsule).padding(.horizontal, 16).frame(height: 62)
              .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 19))
          }
        }
      }.padding(.top, 17)
      if mac.shareWiFi && mac.permitted && !mesh.trusted.isEmpty {
        Picker(
          "Remote Wi-Fi switch this session",
          selection: Binding<String?>(get: { mac.me.target }, set: { mac.approve($0) })
        ) {
          Text("Off").tag(nil as String?)
          ForEach(saved, id: \.self) { Text($0).tag(Optional($0)) }
        }.padding(.top, 10).onAppear { saved = Inventory.savedNetworks() }
      }
      HStack {
        if mesh.network != .idle {
          Button("Disconnect All") {
            mac.approve(nil)
            mesh.setAutoConnect(false)
            back()
          }.buttonStyle(.plain)
        }
        Spacer()
        Button("Done", action: finish).keyboardShortcut(.defaultAction).buttonStyle(
          .borderedProminent)
      }.controlSize(.large).buttonBorderShape(.capsule).padding(.vertical, 20)
    }.frame(width: 500, height: 541).padding(.horizontal, 50)
      .background(Color(white: 0.135).ignoresSafeArea()).environment(\.colorScheme, .dark)
  }
}
