// swift-tools-version: 6.2
import PackageDescription

// Turns the recording of a call into words and speakers. On its own, so the app stays small and none of this is in memory between calls.
let package = Package(
    name: "NotchCalls",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: ["Diarizer"]),
    ],
    targets: [
        .executableTarget(name: "NotchCalls", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
