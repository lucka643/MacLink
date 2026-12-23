import SwiftUI

@main
struct MacLink: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  var body: some Scene {
    Window("MacLink", id: "main") {
      ContentView().frame(minWidth: 790, minHeight: 530)
    }.defaultSize(width: 1110, height: 720)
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
