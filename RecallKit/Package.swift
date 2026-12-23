// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RecallKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "RecallKit", targets: ["RecallCore", "RecallProviders", "RecallAudio", "RecallLibrary"]),
        .executable(name: "recall-lab", targets: ["recall-lab"]),
    ],
    targets: [
        .target(name: "RecallCore"),
        .target(name: "RecallProviders", dependencies: ["RecallCore"]),
        .target(name: "RecallAudio", dependencies: ["RecallCore"]),
        .target(name: "RecallLibrary", dependencies: ["RecallCore"]),
        .executableTarget(
            name: "recall-lab",
            dependencies: ["RecallCore", "RecallProviders", "RecallAudio", "RecallLibrary"]
        ),
        .testTarget(name: "RecallCoreTests", dependencies: ["RecallCore"]),
        .testTarget(name: "RecallProvidersTests", dependencies: ["RecallProviders"]),
    ],
    swiftLanguageModes: [.v6]
)
