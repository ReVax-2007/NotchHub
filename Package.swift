// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotchHub",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NotchHub", targets: ["NotchHub"]),
        // Loaded by /usr/bin/perl, not by the app: see MediaRemoteStream.
        .library(name: "NowPlayingBridge", type: .dynamic, targets: ["NowPlayingBridge"]),
    ],
    targets: [
        .target(name: "NowPlayingBridge", path: "Sources/NowPlayingBridge",
                linkerSettings: [.linkedFramework("Foundation")]),
        .executableTarget(
            name: "NotchHub",
            path: "Sources/NotchHub",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ScreenCaptureKit"),
            ]
        ),
        .testTarget(name: "NotchHubTests", dependencies: ["NotchHub"], path: "Tests/NotchHubTests"),
    ],
    swiftLanguageModes: [.v6]
)
