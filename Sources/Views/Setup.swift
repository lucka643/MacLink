import SwiftUI

struct Setup: View {
  @ObservedObject var mac: LocalMac
  @ObservedObject var mesh: Mesh
  @Environment(\.dismiss) var dismiss
  @AppStorage("setupSeen") private var seen = false
  @State private var joining = false
  @State private var code = ""
  @State private var copied = false
  @State private var saved = [String]()
  var body: some View {
    VStack(spacing: 0) {
      Image(systemName: "network").font(.system(size: 44)).foregroundStyle(
        Color.accentColor.gradient
      )
      .padding(.top, 24).padding(.bottom, 10)
      Text("Connect your Macs").font(.title.weight(.semibold))
      Form {
        Section {
          Label("Model, chip, memory, storage and macOS", systemImage: "info.circle")
          Label("Connection type and transfer speed", systemImage: "speedometer")
        } header: {
          Text("Shared with your group")
        }
        Section("Optional access") {
          Toggle(isOn: $mac.sharePorts) {
            Label("Ports and accessory names", systemImage: "cable.connector")
          }
          Toggle(isOn: $mac.shareWiFi) { Label("Wi-Fi name", systemImage: "wifi") }
          if mac.shareWiFi {
            if !mac.permitted {
              HStack {
                Text("macOS requires Location Services for Wi-Fi names.").font(.callout)
                  .foregroundStyle(.secondary)
                Spacer()
                Button(mac.access == .notDetermined ? "Allow…" : "Settings…") {
                  mac.allowNetworkName()
                }
              }
            } else {
              if let name = mac.me.ssid { LabeledContent("Connected to", value: name) }
              Picker(
                "Allow remote switch to",
                selection: Binding<String?>(
                  get: { mac.me.target }, set: { mac.approve($0) }
                )
              ) {
                Text("Off").tag(nil as String?)
                ForEach(saved, id: \.self) { name in Text(name).tag(Optional(name)) }
              }.onAppear { saved = Inventory.savedNetworks() }
              if saved.isEmpty { Text("No saved networks available").foregroundStyle(.secondary) }
            }
          }
        }.toggleStyle(.switch)
        Section {
          if let key = mesh.code {
            HStack {
              Text(key).font(.system(.body, design: .monospaced)).textSelection(.enabled)
              Spacer()
              Button(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(key, forType: .string)
                copied = true
              }
            }
            HStack {
              Text(mesh.status).foregroundStyle(.secondary)
              Spacer()
              Button("Leave Group", role: .destructive) {
                mesh.stop()
                mac.approve(nil)
                copied = false
                code = ""
              }
            }
          } else {
            Picker("Group", selection: $joining) {
              Text("Create Group").tag(false)
              Text("Join Group").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if joining {
              TextField("Paste the code from another Mac", text: $code).textFieldStyle(
                .roundedBorder)
            }
          }
        } header: {
          Text(mesh.code == nil ? "Local network" : "Group code")
        } footer: {
          Text(
            mesh.code == nil
              ? "Use the same code on each Mac. Sharing ends when you quit."
              : "Anyone with this code on your network can join. Share it only with trusted Macs.")
        }
      }.formStyle(.grouped).scrollContentBackground(.hidden)
      Divider()
      HStack {
        if mesh.code == nil {
          Button("This Mac Only") { finish() }.keyboardShortcut(.cancelAction)
        }
        Spacer()
        Button(mesh.code != nil ? "Done" : joining ? "Join Group" : "Create Group") {
          if mesh.code == nil {
            mesh.start(joining ? trimmed : Group.create())
            if joining && mesh.code != nil { finish() }
          } else {
            finish()
          }
        }.keyboardShortcut(.defaultAction).disabled(
          mesh.code == nil && joining && !Group.valid(trimmed))
      }.padding(18)
    }.frame(width: 475, height: 580)
  }
  var trimmed: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }
  func finish() {
    seen = true
    dismiss()
  }
}
