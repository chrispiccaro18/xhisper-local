// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Xhisper",
    platforms: [.macOS(.v14)],
    dependencies: [
        // traits []: speech recognition and VAD only, no TTS or diarization
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: [])
    ],
    targets: [
        // Pure logic, no AppKit: what the tests cover
        .target(name: "XhisperCore"),
        .executableTarget(
            name: "Xhisper",
            dependencies: ["XhisperCore", .product(name: "FluidAudio", package: "FluidAudio")]
        ),
        .testTarget(name: "XhisperCoreTests", dependencies: ["XhisperCore"]),
    ],
    swiftLanguageModes: [.v5]
)
