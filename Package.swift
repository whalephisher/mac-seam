// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacSeam",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MacSeam", targets: ["MacSeam"]),
    ],
    targets: [
        // Pure geometry plus the event tap. No AppKit, so it can be driven from tests and the self-test tool.
        .target(name: "MacSeamCore"),
        .executableTarget(name: "MacSeam", dependencies: ["MacSeamCore"]),
        // Engine checks (no permissions) and a live event tap test against a fake layout. XCTest and Swift Testing
        // need a full Xcode install, so this is a plain executable: `swift run MacSeamSelfTest engine|live`.
        .executableTarget(name: "MacSeamSelfTest", dependencies: ["MacSeamCore"]),
    ],
    swiftLanguageModes: [.v5]
)
