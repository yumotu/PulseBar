// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PulseBar",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "PulseBar", targets: ["PulseBar"])],
    targets: [
        .target(name: "CPlatform", linkerSettings: [.linkedFramework("SystemConfiguration")]),
        .target(name: "PulseCore", dependencies: ["CPlatform"], linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "PulseBar", dependencies: ["PulseCore"], linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("ServiceManagement"), .linkedLibrary("sqlite3")
        ]),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore", "CPlatform"])
    ],
    swiftLanguageModes: [.v5]
)
