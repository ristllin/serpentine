// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Serpentine",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CUSB", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .target(name: "RazerKit", dependencies: ["CUSB"]),
        .executableTarget(name: "serpentine-cli", dependencies: ["RazerKit"], path: "Sources/SerpentineCLI"),
        .executableTarget(name: "SerpentineApp", dependencies: ["RazerKit"]),
        .testTarget(name: "RazerKitTests", dependencies: ["RazerKit"]),
        .testTarget(name: "SerpentineAppTests", dependencies: ["SerpentineApp", "RazerKit"]),
    ],
    swiftLanguageModes: [.v5]
)
