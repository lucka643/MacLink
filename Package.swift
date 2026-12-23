// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "MacLink", platforms: [.macOS(.v14)], targets: [
    .executableTarget(name: "MacLink", path: "Sources"),
    .testTarget(name: "MacLinkTests", dependencies: ["MacLink"], path: "Tests")
])
