// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    // Everything that doesn't touch macOS frameworks, so it can be tested on Linux too.
    .target(name: "NotchCore"),
    .testTarget(name: "NotchCoreTests", dependencies: ["NotchCore"]),
]

#if os(macOS)
targets.append(.executableTarget(name: "Notch", dependencies: ["NotchCore"]))
#endif

let package = Package(
    name: "Notch",
    platforms: [.macOS(.v14)],
    products: [.library(name: "NotchCore", targets: ["NotchCore"])],
    targets: targets
)
