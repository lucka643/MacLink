import AppKit
import Foundation

final class NearbyUpdates {
  static weak var current: NearbyUpdates?
  static var build: Int? {
    #if DEBUG
      if Bundle.main.bundleIdentifier != "io.github.lucka643.MacLink" { return 12 }
    #endif
    return (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(
      Int.init)
  }
  static var publisher: Data? {
    (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String).flatMap {
      Data(base64Encoded: $0)
    }
  }
  unowned let mesh: Mesh
  private var offers = [String: (UUID, LocalRelease)]()
  private var prompted = Set<Int>()
  private var receiving: LocalDownload?
  private var source: String?
  private var window: NSAlert?
  private var watchdog: Timer?
  private var lastPacket = Date()
  private(set) var installing = false
  var busy: () -> Bool = { false }
  // Private distributors can supply a local, explicitly scoped provider.
  var onConnect: ((String, Int) -> Void)?
  var onRequest: ((String, UpdateNote) -> Void)?
  var onClose: ((String) -> Void)?
  #if DEBUG
    var hasOffer: Bool { !offers.isEmpty }
    var testKey: Data?
    var testBase: URL?
    var onVerified: ((LocalDownload) -> Void)?
  #endif
  init(_ mesh: Mesh) { self.mesh = mesh }
  var key: Data? {
    #if DEBUG
      if let testKey { return testKey }
    #endif
    return Self.publisher
  }
  var base: URL {
    #if DEBUG
      if let testBase { return testBase }
    #endif
    return LocalInstaller.base
  }
  func connected(_ peer: String, build: Int) {
    if source == peer && !installing { stop("The network changed. Check for updates again.") }
    onConnect?(peer, build)
  }
  func closed(_ peer: String) {
    onClose?(peer)
    offers[peer] = nil
    if peer == source && !installing { stop("The Mac disconnected. Reconnect and check again.") }
  }
  func note(_ m: UpdateNote, from id: String) {
    switch m.kind {
    case .request, .cancel: onRequest?(id, m)
    case .offer:
      guard let key, let data = m.manifest, let sig = m.signature,
        let release = try? LocalRelease.verify(
          data, sig, key: key, bundle: "io.github.lucka643.MacLink", current: Self.build ?? 0)
      else { return }
      offers[id] = (m.transfer, release)
      #if DEBUG
        if onVerified != nil {
          begin(id, m.transfer, release)
          return
        }
      #endif
      if !prompted.contains(release.build) { prompt(attempts: 30) }
    }
  }
  private func prompt(attempts: Int) {
    guard let best = bestOffer, !prompted.contains(best.1.build), window == nil, !installing else {
      return
    }
    guard !busy(), !mesh.training.active,
      let w = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }),
      w.attachedSheet == nil
    else {
      if attempts > 0 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
          self?.prompt(attempts: attempts - 1)
        }
      }
      return
    }
    _ = check()
  }
  private var bestOffer: (String, LocalRelease)? {
    offers.compactMap { id, item in mesh.peers[id]?.online == true ? (id, item.1) : nil }.max {
      $0.1.build < $1.1.build
    }
  }
  @discardableResult func check() -> Bool {
    guard window == nil, !installing, receiving == nil else {
      window?.window.makeKeyAndOrderFront(nil)
      return true
    }
    if busy() || mesh.training.active {
      inform("Finish the active run before updating.")
      return true
    }
    guard let (id, release) = bestOffer, let (token, _) = offers[id],
      let name = mesh.peers[id]?.device.displayName
    else { return false }
    prompted.insert(release.build)
    let a = NSAlert()
    a.messageText = "MacLink \(release.version) is available"
    let size = ByteCountFormatter.string(fromByteCount: Int64(release.size), countStyle: .file)
    a.informativeText =
      "Install the private update from \(name) over your trusted connection? MacLink will verify the publisher’s signature and restart.\n\n\(size)"
    a.addButton(withTitle: "Install and Relaunch")
    a.addButton(withTitle: "Later")
    window = a
    present(a) { [weak self] reply in
      guard let self else { return }
      self.window = nil
      if reply == .alertFirstButtonReturn {
        guard self.offers[id]?.0 == token, !self.busy(), !self.mesh.training.active else {
          self.inform("Check your connection and try again when idle.")
          return
        }
        self.begin(id, token, release)
      }
    }
    return true
  }
  private func present(_ a: NSAlert, _ done: @escaping (NSApplication.ModalResponse) -> Void) {
    if let w = NSApp.windows.first(where: {
      $0.canBecomeMain && $0.isVisible && $0.attachedSheet == nil
    }) {
      a.beginSheetModal(for: w) { reply in
        // Let AppKit finish detaching the first sheet before opening the next one.
        DispatchQueue.main.async { done(reply) }
      }
    } else {
      done(a.runModal())
    }
  }
  private func inform(_ title: String) {
    let a = NSAlert()
    a.messageText = "MacLink Update"
    a.informativeText = title
    a.addButton(withTitle: "OK")
    present(a) { _ in }
  }
  private func begin(_ id: String, _ token: UUID, _ release: LocalRelease) {
    guard receiving == nil, !installing else { return }
    do {
      let free =
        (try FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())[.systemFreeSize]
        as? NSNumber)?.uint64Value ?? 0
      guard free > UInt64(release.size) * 4 + 512 * 1024 * 1024 else { throw LocalUpdateError.disk }
      let d = try LocalDownload(release, token, base: base)
      source = id
      receiving = d
      lastPacket = Date()
      #if DEBUG
        if onVerified != nil {
          request()
          return
        }
      #endif
      let a = NSAlert()
      a.messageText = "MacLink Update"
      a.informativeText = "Downloading from your Mac…"
      a.addButton(withTitle: "Cancel")
      guard
        let w = NSApp.windows.first(where: {
          $0.canBecomeMain && $0.isVisible && $0.attachedSheet == nil
        })
      else {
        stop("Show the MacLink window and check for updates again.")
        return
      }
      window = a
      a.beginSheetModal(for: w) { [weak self, weak a] _ in
        if let self, let a, self.window === a, !self.installing { self.stop(nil) }
      }
      watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
        if let self, Date().timeIntervalSince(self.lastPacket) > 25 {
          self.stop("Download stalled. Check for updates again.")
        }
      }
      request()
    } catch { inform("Couldn’t prepare the update. Check available storage and try again.") }
  }
  private func request() {
    guard let d = receiving, let id = source else { return }
    mesh.postUpdate(.init(kind: .request, transfer: d.transfer, index: d.index), to: id)
  }
  func receive(_ data: Data, from id: String) {
    guard id == source, let d = receiving, !installing, let key else { return }
    do {
      guard try d.append(data) else { return }
      lastPacket = Date()
      if d.received < d.release.size {
        if d.index % UpdateWire.window == 0 {
          let value = "Downloading… \(d.received*100/d.release.size)%"
          if window?.informativeText != value { window?.informativeText = value }
          request()
        }
        return
      }
      watchdog?.invalidate()
      #if DEBUG
        if let onVerified {
          onVerified(d)
          receiving = nil
          source = nil
          return
        }
      #endif
      installing = true
      window?.buttons.first?.isEnabled = false
      window?.informativeText = "Verifying and installing…"
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        let staged = try? LocalInstaller.prepare(d, key: key)
        DispatchQueue.main.async { self?.install(staged) }
      }
    } catch { stop("Update verification failed. The installed app was left in place.") }
  }
  private func install(_ app: URL?) {
    let installed = Bundle.main.bundleURL
    guard let app, !busy(), !mesh.training.active,
      ["/Applications", NSHomeDirectory() + "/Applications"].contains(
        installed.deletingLastPathComponent().path),
      (try? LocalInstaller.swap(app, installed)) != nil
    else {
      stop("Couldn’t install. Keep MacLink in Applications and retry while idle.")
      return
    }
    window?.informativeText = "Restarting MacLink…"
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: installed, configuration: config) {
      [self] process, error in
      DispatchQueue.main.async {
        guard process != nil, error == nil else {
          if (try? LocalInstaller.swap(app, installed)) != nil {
            self.stop("Couldn’t relaunch. The previous build was restored.")
          } else {
            self.window?.informativeText = "Reopen MacLink from Applications."
            self.installing = false
          }
          return
        }
        self.receiving?.discard()
        NSApp.terminate(nil)
      }
    }
  }
  private func stop(_ reason: String?) {
    watchdog?.invalidate()
    watchdog = nil
    if let id = source, let transfer = receiving?.transfer {
      mesh.postUpdate(.init(kind: .cancel, transfer: transfer), to: id)
    }
    receiving?.discard()
    receiving = nil
    source = nil
    installing = false
    let old = window
    window = nil
    if let w = old?.window {
      w.sheetParent?.endSheet(w)
      w.orderOut(nil)
    }
    if let reason { inform(reason) }
  }
}
