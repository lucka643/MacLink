import AppKit
import Sparkle

/// Only a user-initiated check may download, install and relaunch.
@MainActor final class Updates: NSObject, SPUUserDriver {
  private lazy var updater = SPUUpdater(
    hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil)
  private var started = false
  private var requested = false
  private var cancelAction: (() -> Void)?
  private var progress: NSAlert?
  private var total: UInt64 = 0
  private var bytes: UInt64 = 0
  private var previous = -1
  func check() {
    guard !requested else {
      progress?.window.makeKeyAndOrderFront(nil)
      return
    }
    do {
      if !started {
        try updater.start()
        started = true
      }
      guard updater.canCheckForUpdates else { return }
      requested = true
      updater.checkForUpdates()
    } catch { alert("Couldn’t check for updates", error.localizedDescription) }
  }

  private func alert(_ title: String, _ body: String) {
    hide()
    let a = NSAlert()
    a.messageText = title
    a.informativeText = body
    a.addButton(withTitle: "OK")
    a.runModal()
  }
  private func showStatus(_ title: String, cancel: (() -> Void)? = nil) {
    cancelAction = cancel
    if progress == nil, let w = NSApp.mainWindow {
      let a = NSAlert()
      a.messageText = "MacLink Update"
      a.informativeText = title
      a.addButton(withTitle: "Cancel")
      progress = a
      a.beginSheetModal(for: w) { [weak self, weak a] result in
        guard let self, let a, progress === a, result == .alertFirstButtonReturn else { return }
        progress = nil
        let stop = cancelAction
        cancelAction = nil
        requested = false
        stop?()
      }
    }
    progress?.informativeText = title
    progress?.buttons.first?.isEnabled = cancel != nil
  }
  private func hide() {
    cancelAction = nil
    if let sheet = progress?.window {
      progress = nil
      sheet.sheetParent?.endSheet(sheet)
      sheet.orderOut(nil)
    }
  }
  func show(
    _ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void
  ) {
    reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
  }
  func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
    showStatus("Checking for updates…", cancel: cancellation)
  }
  func showUpdateFound(
    with item: SUAppcastItem, state: SPUUserUpdateState,
    reply: @escaping (SPUUserUpdateChoice) -> Void
  ) {
    guard requested && state.userInitiated else {
      reply(.dismiss)
      return
    }
    reply(.install)
  }
  func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
  func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
  func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
    alert(
      "You’re up to date",
      "MacLink \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") is the latest available version."
    )
    acknowledgement()
  }
  func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
    alert("Update unavailable", error.localizedDescription)
    acknowledgement()
  }
  func showDownloadInitiated(cancellation: @escaping () -> Void) {
    total = 0
    bytes = 0
    previous = -1
    showStatus("Downloading the update…", cancel: cancellation)
  }
  func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { total = length }
  func showDownloadDidReceiveData(ofLength length: UInt64) {
    bytes += length
    guard total > 0 else { return }
    let percent = Int(min(100, 100 * Double(bytes) / Double(total)))
    if percent != previous {
      previous = percent
      progress?.informativeText = "Downloading… \(percent)%"
    }
  }
  func showDownloadDidStartExtractingUpdate() { showStatus("Preparing the update…") }
  func showExtractionReceivedProgress(_ progress: Double) {}
  func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
    guard requested else {
      reply(.dismiss)
      return
    }
    hide()
    reply(.install)
  }
  func showInstallingUpdate(
    withApplicationTerminated terminated: Bool,
    retryTerminatingApplication retry: @escaping () -> Void
  ) {
    if !terminated { showStatus("Restarting MacLink…", cancel: retry) }
  }
  func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
    acknowledgement()
  }
  func dismissUpdateInstallation() {
    hide()
    requested = false
  }
}
