import Combine
import Foundation
import IOKit.ps

private func batteryLow() -> Bool {
  guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
    let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
  else { return false }
  for item in list {
    guard
      let row = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
      row[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
      row[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
      let value = row[kIOPSCurrentCapacityKey] as? Int, let max = row[kIOPSMaxCapacityKey] as? Int,
      max > 0
    else { continue }
    if value * 100 <= max * 10 { return true }
  }
  return false
}

enum BenchMode: String, Codable, CaseIterable, Identifiable {
  case solo, pair, dual, triangle
  var id: String { rawValue }
  var title: String {
    switch self {
    case .solo: return "This Mac"
    case .pair: return "2 Macs · 1 cable"
    case .dual: return "2 Macs · 2 cables"
    case .triangle: return "3 Macs · Triangle"
    }
  }
  var count: Int { self == .solo ? 1 : self == .triangle ? 3 : 2 }
  var layers: [Int] { count == 1 ? [20] : count == 2 ? [9, 11] : [6, 7, 7] }
}

struct BenchSignal: Codable {
  enum Kind: String, Codable { case offer, ready, go, norm, update, done, result, stop }
  let kind: Kind
  let run: UUID
  var mode: BenchMode?
  var order: [UUID]?
  var batches: Int?
  var value: Float?
  var elapsed: Double?
}

// A tensor is exactly four chunks. On a pair with two USB paths, alternate
// chunks on different authenticated sockets and restore order before use.
struct TensorInbox {
  static let chunk = 524288
  static let size = chunk + 20
  static let marker: UInt8 = 0xBA
  var pending = [Int: [Int: Data]]()
  var next = 0
  static func encode(_ bytes: Data, run: UUID, index: Int, part: Int, kind: UInt8) -> Data {
    var d = Data([marker, kind, UInt8(index), UInt8(part)])
    withUnsafeBytes(of: run.uuid) { d.append(contentsOf: $0) }
    d.append(bytes[(part * chunk)..<((part + 1) * chunk)])
    return d
  }
  mutating func accept(_ bytes: Data, run: UUID, extra: Bool, dual: Bool, count: Int) throws
    -> [Data]
  {
    guard bytes.count == Self.size, bytes[0] == Self.marker,
      bytes[4..<20].elementsEqual(withUnsafeBytes(of: run.uuid) { Data($0) })
    else { throw BenchError.invalid }
    let index = Int(bytes[2])
    let part = Int(bytes[3])
    guard index >= next, index < count, part < 4, extra == (dual && part % 2 == 1),
      pending[index]?[part] == nil
    else { throw BenchError.invalid }
    pending[index, default: [:]][part] = bytes.dropFirst(20)
    var complete = [Data]()
    while let parts = pending[next], parts.count == 4 {
      var frame = Data([bytes[1]])
      for i in 0..<4 { frame.append(parts[i]!) }
      complete.append(frame)
      pending[next] = nil
      next += 1
    }
    return complete
  }
}

enum BenchError: Error { case invalid }
struct BenchResult {
  let mode: BenchMode
  let tokens: Int
  let seconds: Double
  let loss: Float
  var rate: Double { Double(tokens) / seconds }
}

final class LocalWorker {
  private let task = Process()
  private let input = Pipe(), output = Pipe()
  private let writer = DispatchQueue(label: "MacLink.worker.input")
  static var executable: URL {
    #if DEBUG
      if let test = ProcessInfo.processInfo.environment["MACLINK_BENCH_TEST"] {
        return URL(fileURLWithPath: test)
      }
    #endif
    return Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/LinkBench")
  }
  static var supported: Bool {
    ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
      && FileManager.default.isExecutableFile(atPath: executable.path)
  }
  func start(size: Int, rank: Int, batches: Int, callback: @escaping (UInt8, Data) -> Void) throws {
    task.executableURL = Self.executable
    task.arguments = [String(size), String(rank), String(batches)]
    task.standardInput = input
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    task.qualityOfService = .userInitiated
    try task.run()
    let handle = output.fileHandleForReading
    DispatchQueue.global(qos: .userInitiated).async {
      while true {
        let op = handle.readData(ofLength: 1).first ?? 0
        let n = (op == 70 || op == 66) ? 2_097_152 : (op == 78 || op == 68) ? 4 : 0
        var bytes = Data()
        while bytes.count < n {
          let part = handle.readData(ofLength: n - bytes.count)
          if part.isEmpty { break }
          bytes.append(part)
        }
        let payload = bytes
        DispatchQueue.main.async { callback(payload.count == n ? op : 0, payload) }
        if op == 0 || op == 68 || bytes.count != n { break }
      }
    }
  }
  func send(_ bytes: Data) {
    writer.async { [input] in try? input.fileHandleForWriting.write(contentsOf: bytes) }
  }
  func close() {
    if task.isRunning { task.terminate() }
    writer.async { [input] in try? input.fileHandleForWriting.close() }
  }
  deinit { close() }
}

final class Training: ObservableObject {
  unowned let mesh: Mesh
  init(_ mesh: Mesh) { self.mesh = mesh }
  @Published var show = false
  @Published var joinTrusted = !UserDefaults.standard.bool(forKey: "blockTrainingInvites") {
    didSet { UserDefaults.standard.set(!joinTrusted, forKey: "blockTrainingInvites") }
  }
  private var batteryCheck = 0.0
  @Published private(set) var active = false
  @Published private(set) var status = ""
  @Published private(set) var completed = 0
  @Published private(set) var elapsed = 0.0
  @Published private(set) var results = [BenchResult]()
  @Published private(set) var mode = BenchMode.solo
  @Published private(set) var members = [String]()
  @Published private(set) var batches = 8
  var rank: Int { members.firstIndex(of: mesh.mapDevice.id) ?? 0 }
  var steps: Int { batches * (mode == .solo ? 1 : 2) }
  var names: [String] {
    members.map { mesh.peers[$0]?.device.displayName ?? mesh.mapDevice.displayName }
  }
  private var session = UUID()
  private var worker: LocalWorker?
  private var ready = Set<String>(), norms = [String: Float](), final = [String: Float]()
  private var inbox = [UInt8: TensorInbox](), sent = [UInt8: Int]()
  private var started: TimeInterval?
  private var timer: Timer?
  private var stageAt = 0.0
  private var offered = false
  private var locked = false
  private var didUpdate = false
  private var lastInvite = Date.distantPast
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  private var remote: [String] { members.filter { $0 != mesh.mapDevice.id } }
  private func shifted(_ offset: Int) -> String {
    members[(rank + offset + members.count) % members.count]
  }
  func issue(
    _ kind: BenchSignal.Kind, value: Float? = nil, seconds: Double? = nil,
    to targets: [String]? = nil
  ) {
    var command = BenchSignal(kind: kind, run: session, value: value, elapsed: seconds)
    if kind == .offer {
      command.mode = mode
      command.order = members.compactMap {
        $0 == mesh.mapDevice.id ? mesh.mapDevice.mapToken : mesh.peers[$0]?.device.mapToken
      }
      command.batches = batches
    }
    for id in targets ?? remote { mesh.signal(command, id) }
  }
  func start(_ selection: BenchMode, partner: String?, batches: Int) {
    guard [8, 32].contains(batches) else { return }
    guard !active else { return }
    let ids =
      selection == .solo
      ? [] : selection == .triangle ? mesh.online.map(\.id) : [partner].compactMap { $0 }
    guard ids.count == selection.count - 1 else {
      status = "Select the Macs for this test."
      return
    }
    let all = [mesh.mapDevice.id] + ids
    if let problem = problem(selection, all) {
      status = problem
      return
    }
    configure(selection, all, batches, UUID())
    if selection.count == 2 {
      mesh.useBoth(ids[0], enabled: selection == .dual)
    } else if selection != .solo {
      mesh.choose(.wired)
    }
    tick()
  }
  func problem(_ selection: BenchMode, _ all: [String]) -> String? {
    guard LocalWorker.supported else {
      return "Training requires macOS 27 and the bundled MLX worker."
    }
    guard all.count == selection.count, Set(all).count == all.count, all.contains(mesh.mapDevice.id)
    else { return "Check the connected Macs." }
    for id in all where id != mesh.mapDevice.id {
      guard let p = mesh.peers[id], p.online, p.device.benchmark == 1 else {
        return "Update each participating Mac to MacLink 0.7 or later."
      }
    }
    return nil
  }
  private func configure(_ choice: BenchMode, _ ids: [String], _ n: Int, _ run: UUID) {
    mode = choice
    members = ids
    session = run
    batches = n
    active = true
    show = true
    stageAt = now
    started = nil
    offered = false
    locked = false
    didUpdate = false
    elapsed = 0
    completed = 0
    ready = []
    norms = [:]
    final = [:]
    inbox = [:]
    sent = [:]
    status = choice == .solo ? "Preparing this Mac…" : "Checking wired paths…"
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      self?.tick()
    }
  }
  private func connected() -> Bool {
    guard remote.allSatisfy({ mesh.trainingPath($0, dual: mode == .dual) }) else { return false }
    if mode == .triangle {
      guard let a = mesh.peers[remote[0]], let b = mesh.peers[remote[1]],
        Topology.between(a, b) == "Wired"
      else { return false }
    }
    return true
  }
  private func tick() {
    guard active else { return }
    if now - batteryCheck > 3 {
      batteryCheck = now
      if batteryLow() {
        stop("Stopped at 10% battery. Connect power to run again.")
        return
      }
    }
    if ProcessInfo.processInfo.thermalState == .critical {
      stop("Stopped for temperature.")
      return
    }
    if let t = started { elapsed = now - t }
    if now - stageAt > 300 {
      stop("Benchmark timed out.")
      return
    }
    if !connected() {
      if locked || now - stageAt > 16 {
        stop(
          mode == .dual
            ? "Two separate USB paths are required. Check both cables."
            : "A wired link is missing. Check the map and retry.")
      }
      return
    }
    if !offered {
      offered = true
      if rank == 0 { issue(.offer) }
    }
    guard !locked else { return }
    locked = true
    mesh.pauseProbes()
    status =
      rank == 0 ? "Preparing GPU…" : names[0] + " requested a benchmark. Starting in 5 seconds…"
    let run = session
    DispatchQueue.main.asyncAfter(deadline: .now() + (members.count == 1 ? 0.1 : 5)) {
      [weak self] in
      guard let self, self.active, self.session == run else { return }
      self.launch()
    }
  }
  private func launch() {
    let local = LocalWorker()
    worker = local
    status = "Warming up · " + String(mode.layers[rank]) + " layers"
    do {
      try local.start(size: members.count, rank: rank, batches: batches) {
        [weak self, weak local] op, data in
        guard let self, let local, self.active, self.worker === local else { return }
        self.event(op, data)
      }
    } catch { stop("Couldn’t launch the MLX worker.") }
  }
  private func lead(_ kind: BenchSignal.Kind, _ value: Float? = nil) {
    if rank == 0 {
      receive(BenchSignal(kind: kind, run: session, value: value), from: members[0])
    } else {
      issue(kind, value: value, to: [members[0]])
    }
  }
  private func event(_ op: UInt8, _ bytes: Data) {
    switch op {
    case 82:
      status = "Waiting for all GPUs…"
      lead(.ready)
    case 80: completed += 1
    case 78, 68:
      let value = bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
      if op == 78 {
        status = "Synchronising gradients…"
        lead(.norm, value)
      } else {
        lead(.done, value)
      }
    case 70, 66:
      let index = sent[op, default: 0]
      guard members.count > 1, index < batches else {
        stop()
        return
      }
      let id = shifted(op == 70 ? 1 : -1)
      for part in 0..<4 {
        let d = TensorInbox.encode(bytes, run: session, index: index, part: part, kind: op)
        if !mesh.sendTensor(d, to: id, extra: mode == .dual && part % 2 == 1) {
          stop("Cable disconnected.")
          return
        }
      }
      sent[op] = index + 1
    default: stop("GPU worker stopped. Check available memory and retry.")
    }
  }
  func packet(_ bytes: Data, from id: String, extra: Bool) {
    guard active, started != nil, members.count > 1, bytes.count == TensorInbox.size else { return }
    let kind = bytes[1]
    guard kind == 70 || kind == 66, shifted(kind == 70 ? -1 : 1) == id else { return }
    do {
      for frame in try inbox[kind, default: TensorInbox()].accept(
        bytes, run: session, extra: extra, dual: mode == .dual, count: batches)
      {
        worker?.send(frame)
      }
    } catch { stop("Unexpected training packet. Run again.") }
  }
  func receive(_ m: BenchSignal, from id: String) {
    if m.kind == .offer {
      guard joinTrusted, !active, let mode = m.mode, mode != .solo, let tokens = m.order,
        tokens.count == mode.count,
        let n = m.batches, [8, 32].contains(n), Date().timeIntervalSince(lastInvite) > 10
      else {
        mesh.signal(BenchSignal(kind: .stop, run: m.run), id)
        return
      }
      let all = [mesh.mapDevice] + mesh.online.map(\.device)
      let ids = tokens.compactMap { token in all.first(where: { $0.mapToken == token })?.id }
      guard ids.first == id, problem(mode, ids) == nil else {
        mesh.signal(BenchSignal(kind: .stop, run: m.run), id)
        return
      }
      lastInvite = Date()
      configure(mode, ids, n, m.run)
      offered = true
      tick()
      return
    }
    guard active, m.run == session, members.contains(id) else { return }
    switch m.kind {
    case .stop: stop("A participating Mac stopped or couldn’t join.", notify: rank == 0)
    case .ready:
      guard rank == 0, started == nil else { return }
      ready.insert(id)
      if ready.count == members.count {
        issue(.go)
        go()
      }
    case .go:
      guard id == members[0], rank != 0, started == nil, worker != nil else { return }
      go()
    case .norm:
      guard rank == 0, started != nil, !didUpdate, let x = m.value, x.isFinite, x > 0 else {
        return
      }
      norms[id] = x
      if norms.count == members.count {
        let norm = members.reduce(Float(0)) { $0 + norms[$1]! }
        issue(.update, value: norm)
        update(norm)
      }
    case .update:
      guard id == members[0], rank != 0, started != nil, !didUpdate, let x = m.value, x.isFinite,
        x > 0
      else { return }
      update(x)
    case .done:
      guard rank == 0, didUpdate, let x = m.value, x.isFinite, let started else { return }
      final[id] = x
      if final.count == members.count, let loss = final[members[0]] {
        let duration = now - started
        issue(.result, value: loss, seconds: duration)
        finish(loss, duration)
      }
    case .result:
      guard id == members[0], rank != 0, didUpdate, let loss = m.value, let t = m.elapsed, t > 0,
        t.isFinite
      else { return }
      finish(loss, t)
    case .offer: break
    }
  }
  private func go() {
    started = now
    status = "Training · synthetic tokens"
    worker?.send(Data([71]))
  }
  private func update(_ norm: Float) {
    didUpdate = true
    status = "Applying AdamW…"
    var d = Data([85])
    withUnsafeBytes(of: norm) { d.append(contentsOf: $0) }
    worker?.send(d)
  }
  private func finish(_ loss: Float, _ t: Double) {
    results.removeAll { $0.mode == mode && $0.tokens == batches * 1024 }
    results.insert(BenchResult(mode: mode, tokens: batches * 1024, seconds: t, loss: loss), at: 0)
    elapsed = t
    stop("Completed", notify: false)
  }
  func stop(_ text: String = "Stopped", notify: Bool = true) {
    guard active else { return }
    if notify && offered { issue(.stop) }
    active = false
    timer?.invalidate()
    timer = nil
    worker?.close()
    worker = nil
    inbox = [:]
    status = text
    mesh.endTraining(remote)
  }
}
