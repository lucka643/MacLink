// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "MacLink", platforms: [.macOS(.v14)], targets: [
    .binaryTarget(name: "Sparkle",
      url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
      checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"),
    .executableTarget(name: "MacLink", dependencies: ["Sparkle"], path: "Sources",
      linkerSettings: [.unsafeFlags(["-Xlinker","-rpath","-Xlinker","@executable_path/../Frameworks"])]),
    .testTarget(name: "MacLinkTests", dependencies: ["MacLink"], path: "Tests")
])
