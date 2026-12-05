// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PulseBar",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "PulseBar", targets: ["PulseBar"])],
    targets: [
        .target(name: "CPlatform", linkerSettings: [.linkedFramework("SystemConfiguration")]),
        // Only the decoder is built; the assembler source of upstream is left out for the same reason.
        .target(name: "CZstd", cSettings: [.define("ZSTD_LEGACY_SUPPORT", to: "0")]),
        .target(name: "PulseCore", dependencies: ["CPlatform", "CZstd"], linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "PulseBar", dependencies: ["PulseCore"], linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("ServiceManagement"), .linkedLibrary("sqlite3")
        ]),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore", "CPlatform"])
    ],
    swiftLanguageModes: [.v5]
)
