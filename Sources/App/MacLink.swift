import SwiftUI

@main
struct MacLink: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @State private var accessPresented = false
  private let updates = Updates()
  var body: some Scene {
    Window("MacLink", id: "main") {
      ContentView(accessPresented: $accessPresented).frame(minWidth: 790, minHeight: 530)
    }.defaultSize(width: 1110, height: 720)
      .commands {
        CommandGroup(after: .appInfo) {
          Button("Access…") { accessPresented = true }.disabled(accessPresented)
          Button("Check for Updates…") {
            if NearbyUpdates.current?.check() != true { updates.check() }
          }
        }
      }
  }
}
final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    if CommandLine.arguments.contains("--fullscreen") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
        if let w = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }),
          !w.styleMask.contains(.fullScreen)
        {
          w.toggleFullScreen(nil)
        }
      }
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
