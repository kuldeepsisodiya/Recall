// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RecallKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "RecallKit", targets: ["RecallCore", "RecallProviders", "RecallAudio", "RecallLibrary", "RecallVoices", "RecallLive"]),
        .executable(name: "recall-lab", targets: ["recall-lab"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
    ],
    targets: [
        .target(name: "RecallCore"),
        .target(name: "RecallProviders", dependencies: ["RecallCore"]),
        .target(name: "RecallAudio", dependencies: ["RecallCore"]),
        .target(name: "RecallLibrary", dependencies: ["RecallCore", .product(name: "GRDB", package: "GRDB.swift")]),
        .binaryTarget(name: "onnxruntime", path: "Vendor/onnxruntime.xcframework"),
        .target(name: "CRecallONNX", dependencies: ["onnxruntime"]),
        .target(name: "RecallVoices", dependencies: ["RecallAudio", "RecallCore", "CRecallONNX"]),
        .target(name: "RecallLive", dependencies: ["RecallCore", "RecallAudio", "RecallLibrary"]),
        .executableTarget(
            name: "recall-lab",
            dependencies: ["RecallCore", "RecallProviders", "RecallAudio", "RecallLibrary", "RecallVoices", "RecallLive"]
        ),
        .testTarget(name: "RecallCoreTests", dependencies: ["RecallCore"]),
        .testTarget(name: "RecallLiveTests", dependencies: ["RecallLive"]),
        .testTarget(name: "RecallLibraryTests", dependencies: ["RecallLibrary"]),
        .testTarget(name: "RecallProvidersTests", dependencies: ["RecallProviders"]),
    ],
    swiftLanguageModes: [.v6]
)
