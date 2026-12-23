import SwiftUI

struct TrainingButton: View {
  @ObservedObject var mesh: Mesh
  @ObservedObject var run: Training
  var body: some View {
    Button {
      run.show = true
    } label: {
      Label(run.active ? "Training…" : "Benchmark", systemImage: "cpu").labelStyle(.titleAndIcon)
    }.help("Measure training tokens per second")
      .sheet(isPresented: $run.show) {
        TrainingPanel(mesh: mesh, run: run)
          .interactiveDismissDisabled(run.active)
      }
  }
}

struct TrainingPanel: View {
  @ObservedObject var mesh: Mesh
  @ObservedObject var run: Training
  @State private var mode = BenchMode.solo
  @State private var partner: String?
  @State private var batches = 8
  var target: String? {
    partner.flatMap { mesh.peers[$0]?.online == true ? $0 : nil } ?? mesh.online.first?.id
  }
  var labels: [String] {
    if run.active { return run.names }
    return [mesh.mapDevice.displayName]
      + (mode.count == 2
        ? [target.flatMap { mesh.peers[$0]?.device.displayName } ?? "Select a Mac"]
        : mode == .triangle ? mesh.online.map { $0.device.displayName } : [])
  }
  var issue: String? {
    if mode.count == 2 && target == nil { return "Connect a second Mac." }
    if mode == .triangle && mesh.online.count != 2 {
      return "Connect three Macs, with one cable per side."
    }
    let ids =
      mode.count == 2 ? [target].compactMap { $0 } : mode == .triangle ? mesh.online.map(\.id) : []
    return run.problem(mode, [mesh.mapDevice.id] + ids)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack(spacing: 12) {
        Image(systemName: "cpu").font(.system(size: 30)).foregroundStyle(.blue)
        VStack(alignment: .leading, spacing: 3) {
          Text("Training Benchmark").font(.title2.bold())
          Text("234.4M parameters  ·  1,024 context  ·  MLX").foregroundStyle(.secondary)
        }
        Spacer()
        if !run.active { Button("Done") { run.show = false }.keyboardShortcut(.cancelAction) }
      }
      if !run.active {
        HStack {
          Picker("Setup", selection: $mode) {
            ForEach(BenchMode.allCases) { m in Text(m.title).tag(m) }
          }.frame(width: 222)
          Spacer()
          Picker("Tokens", selection: $batches) {
            Text("8,192").tag(8)
            Text("32,768").tag(32)
          }.pickerStyle(.segmented).frame(width: 224)
        }
        if mode.count == 2 && mesh.online.count > 1 {
          Picker("Partner", selection: Binding(get: { target ?? "" }, set: { partner = $0 })) {
            ForEach(mesh.online) { p in
              Text(p.device.displayName + " · " + p.id.prefix(4)).tag(p.id)
            }
          }
        }
      } else {
        HStack {
          Text(run.mode.title).bold()
          Spacer()
          Text("\(run.batches*1024) tokens").foregroundStyle(.secondary)
        }
      }
      let current = run.active ? run.mode : mode
      HStack(spacing: 8) {
        ForEach(Array(current.layers.enumerated()), id: \.offset) { i, n in
          if i > 0 {
            Image(systemName: current == .dual ? "equal" : "arrow.right.arrow.left")
              .foregroundStyle(.secondary)
          }
          VStack(spacing: 6) {
            Image(systemName: "laptopcomputer").font(.title).foregroundStyle(
              run.active && run.rank == i || !run.active && i == 0 ? Color.green : Color.accentColor
            )
            Text(i < labels.count ? labels[i] : "Waiting…").lineLimit(1).font(.headline)
            Text("\(n) layers").foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity).padding(.vertical, 13).background(
            .quaternary, in: RoundedRectangle(cornerRadius: 13))
        }
      }
      if run.active {
        VStack(alignment: .leading, spacing: 9) {
          HStack {
            Text(run.status)
            Spacer()
            Text(String(format: "%.1f s", run.elapsed)).monospacedDigit()
          }
          if run.completed == 0 {
            ProgressView().progressViewStyle(.linear)
          } else {
            ProgressView(value: Double(run.completed), total: Double(run.steps))
          }
        }
      } else if !run.results.isEmpty {
        VStack(spacing: 10) {
          ForEach(Array(run.results.prefix(5).enumerated()), id: \.offset) { i, result in
            if i > 0 { Divider() }
            HStack {
              VStack(alignment: .leading, spacing: 3) {
                Text(result.mode.title).fontWeight(.medium)
                Text(
                  "\(result.tokens) tokens · "
                    + String(format: "%.1f s · loss %.3f", result.seconds, result.loss)
                ).font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              if result.mode != .solo,
                let solo = run.results.first(where: {
                  $0.mode == .solo && $0.tokens == result.tokens
                })
              {
                Text(String(format: "%.2f×", result.rate / solo.rate)).foregroundStyle(.secondary)
              }
              Text(String(format: "%.0f tokens/s", result.rate)).font(.title3.weight(.semibold))
                .monospacedDigit()
            }
          }
        }.padding(14).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
      }
      if !run.active,
        let message = issue ?? (["", "Completed"].contains(run.status) ? nil : run.status)
      {
        Label(message, systemImage: "info.circle").foregroundStyle(.secondary)
      }
      if !run.active {
        Toggle("Join benchmarks from trusted Macs", isOn: $run.joinTrusted)
          .toggleStyle(.switch).controlSize(.small)
          .help(
            "While MacLink is open, a trusted Mac can start one timed synthetic GPU update over a wired connection."
          )
      }
      HStack(spacing: 16) {
        Text(
          run.active
            ? "One shared update. You can stop it on any Mac."
            : "Synthetic tokens only. Timing includes transfers and the optimizer. No model is saved."
        )
        .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
        Spacer()
        if run.active {
          Button("Stop", role: .destructive) { run.stop() }.controlSize(.large)
        } else {
          Button("Run Benchmark") { run.start(mode, partner: target, batches: batches) }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(issue != nil)
        }
      }
    }.padding(24).frame(width: 560).onAppear {
      mode =
        run.active
        ? run.mode : mesh.online.count == 2 ? .triangle : mesh.online.count == 1 ? .dual : .solo
    }
  }
}
