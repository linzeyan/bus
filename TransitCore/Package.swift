// swift-tools-version: 6.0
// Planning core kept as a package so its tests run with `swift test` on the Mac
// in seconds, without booting a simulator.
import PackageDescription

let package = Package(
    name: "TransitCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "TransitCore", targets: ["TransitCore"])],
    targets: [
        .target(name: "TransitCore"),
        .testTarget(name: "TransitCoreTests", dependencies: ["TransitCore"]),
    ]
)
