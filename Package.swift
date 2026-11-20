// swift-tools-version:6.0
import PackageDescription

// Core: pure logic (testable with `swift run CoreChecks`; XCTest/Swift Testing are unavailable under CLT).
// App: the menu-bar app (AppKit, AX, ScreenCaptureKit, Network). Swift 5 mode: ported AppKit/AX code
// predates strict concurrency.
let package = Package(
    name: "OverTheShoulder",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Core"),
        .executableTarget(name: "App", dependencies: ["Core"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "CoreChecks", dependencies: ["Core"]),
        .executableTarget(name: "Bridge", swiftSettings: [.swiftLanguageMode(.v5)]),  // ots-mcp stdio bridge
        .executableTarget(name: "GuideDemo", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "PrivateStub", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
