// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Swoopbar",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "SwoopbarCore"),                                   // pure logic, unit tested
        .target(name: "CDockSwipe"),                                        // adapted, see THIRD-PARTY.md
        .target(name: "SwoopbarUI", dependencies: ["SwoopbarCore"]),  // SwiftUI views
        .executableTarget(name: "Swoopbar", dependencies: ["CDockSwipe", "SwoopbarCore", "SwoopbarUI"]),
        .executableTarget(name: "ReplayTouches", dependencies: ["SwoopbarCore"]),
        .executableTarget(name: "RenderSamples", dependencies: ["SwoopbarCore", "SwoopbarUI"]),
        .executableTarget(name: "OverviewCheck", dependencies: ["SwoopbarCore", "SwoopbarUI"]),
        .testTarget(name: "SwoopbarCoreTests", dependencies: ["CDockSwipe", "SwoopbarCore"]),
    ],
    swiftLanguageModes: [.v5]
)
